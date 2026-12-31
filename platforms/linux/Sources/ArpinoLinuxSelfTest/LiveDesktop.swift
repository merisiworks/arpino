// The only checks that touch the real desktop: where KWin puts the pointer,
// how fast that can be read back, and that a click passes through the overlay.
//
// The owner may be at the machine, so this
// - never runs beside Arpino or another self-test;
// - gives up if any key or button is held to begin with, then watches every
//   input device for 60 seconds (keys, mice, touch, game controllers,
//   Sunshine's too) and gives up at the first sign of life;
// - goes on watching them, new devices and the session to the end, and stops
//   at once when anything is used, plugged in, locked or no longer certain;
// - before every single press asks the compositor afresh whether the pointer
//   is on its own window and at the right pixel, and then, with nothing left to
//   wait for, once more whether anybody is here (`LiveHand`, which a check
//   of its own tries out with a mouse held back from the desktop);
// - sends no keys, puts the pointer back only if nobody touched anything, and
//   is killed 15 seconds after the quiet minute.
import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import CArpinoLinux
import CArpinoSelfTest
import Foundation
import Glibc
import MerisiCore

private func milliseconds(_ from: UInt64, _ to: UInt64) -> Double { Double(to &- from) / 1e6 }
private func summary(_ values: [Double]) -> String {
    let sorted = values.sorted()
    guard let last = sorted.last else { return "none" }
    return String(format: "median %.2f, longest %.2f ms", sorted[sorted.count / 2], last)
}

func runLiveDesktop() -> Int32 {
    do {
        guard let folder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"],
              arpino_lock_file(folder + "/arpino.lock") >= 0
        else { throw Skipped("Arpino or another self-test is running") }
        alarm(90)  // each step below has a limit too; this is for one that hangs
        let gate = LinuxOutputGate(), bus = LinuxDesktopBus()
        bus.onUnusable = { gate.revoke() }
        try bus.open()
        defer { bus.close() }
        let owner = try OwnerWatch(nodes: OwnerWatch.everyNode) { bus.processWaiting() && bus.isSessionUsable }
        try owner.requireAlone()
        report("quiet", "watching", "60 seconds without touching anything, please")
        let end = arpino_now() + 60_000_000_000
        while arpino_now() < end { try owner.requireAlone(waiting: 250) }
        alarm(15)  // ends the process, and with it the window and the mouse
        try checkDesktop(owner, gate)
        return 0
    } catch let skipped as Skipped {
        report("live desktop", "skipped", skipped.description)
        return 3
    } catch {
        report("live desktop", "FAILED", "\(error)")
        return 1
    }
}

private func checkDesktop(_ owner: OwnerWatch, _ gate: LinuxOutputGate) throws {
    let begun = arpino_now()
    let compositor = try LinuxCompositor()
    guard let layout = compositor.layout, let entry = layout.entries.first else { throw Failed("no usable screen") }
    let cursor = try LinuxKWinCursor()
    defer { cursor.stop() }
    guard let reading = cursor.position(within: 1),
          let home = LinuxCursorReading.pixel(x: reading.x, y: reading.y, lastTarget: nil, layout: layout)
    else { throw Failed("where the pointer is now is not known, so it could not be put back") }
    try owner.requireAlone()
    guard gate.authorise(startedAt: gate.epoch) else { throw Skipped("the session changed") }
    // A name no other device has, to know it by.
    let ownPath = LinuxDeviceClassifier.ownPathPrefix + "/live-" + UUID().uuidString
    let making = arpino_now()
    let output = try LinuxPointerOutput(
        cursor: cursor, gate: gate, layout: { layout }, physicalPath: ownPath)
    guard let ownNode = output.node else { throw Failed("Arpino's mouse has no node") }
    owner.expect(ownNode)
    guard compositorHasOpened([ownNode], within: 2) else { throw Failed("KWin did not open Arpino's mouse") }
    let ready = milliseconds(making, arpino_now())

    guard let window = arpino_test_window_open(entry.output.name) else { throw Failed("the test window did not open") }
    var windowIsOpen = true
    defer { output.releaseButtons(); if windowIsOpen { arpino_test_window_close(window) } }
    var state: ArpinoTestWindowState { arpino_test_window_state(window).pointee }
    let hand = LiveHand(output: output, gate: gate, layout: layout, owner: owner, window: LiveWindow(
        sync: { arpino_test_window_sync(window) == 0 }, update: { arpino_test_window_pump(window, 0) >= 0 },
        isUnderPointer: { state.closed == 0 && state.inside == 1 }))

    func pump(until done: () -> Bool, _ limit: Double = 200) -> Bool {
        let end = arpino_now() + UInt64(limit * 1e6)
        while !done() {
            guard arpino_now() < end, arpino_test_window_pump(window, 5) >= 0 else { return false }
        }
        return true
    }
    let screen = entry.monitor.monitorRect
    /// The pixel the window saw, from its logical units.
    func seen() -> (Double, Double) { (state.x * entry.scale, state.y * entry.scale) }

    // 1. The mapping and the read-back.
    var confirm: [Double] = [], windowSaw: [Double] = [], error = 0.0, wrong: [String] = []
    // Away from the edges, where KWin has hot corners and hidden panels.
    let points = (0..<40).map { i in
        WindowsPhysicalPixel(
            x: screen.left + 200 + Int32(i * 1223 % Int(screen.width - 400)),
            y: screen.top + 200 + Int32(i * 709 % Int(screen.height - 400)))
    }
    for (index, point) in points.enumerated() {
        try owner.requireAlone()
        // A confirmation means something only if the reading was elsewhere.
        let before = cursor.position(within: 0.1)
        guard let before, LinuxCursorReading.pixel(x: before.x, y: before.y, lastTarget: nil, layout: layout)
            .map({ abs($0.x - point.x) + abs($0.y - point.y) > 10 }) == true
        else { throw Failed("the pointer was already at \(point), or could not be read") }
        let sent = arpino_now()
        try hand.move(to: point)
        let landed = hand.place(near: point) == point
        if index > 0 { confirm.append(milliseconds(sent, arpino_now())) }
        if !landed { wrong.append("\(point.x),\(point.y)") }
        let wanted = (Double(point.x - screen.left), Double(point.y - screen.top))
        _ = pump(until: { state.inside == 1 && abs(seen().0 - wanted.0) < 1 && abs(seen().1 - wanted.1) < 1 })
        error = max(error, abs(seen().0 - wanted.0), abs(seen().1 - wanted.1))
        if index > 0 { windowSaw.append(milliseconds(sent, state.lastNs)) }
    }
    try require(state.inside == 1, "the pointer never reached the test window")
    try require(wrong.isEmpty, "not confirmed at \(wrong.joined(separator: " "))")
    try require(error < 1.5, "the window saw the pointer \(error) pixels away")
    report("pointer lands where it is sent", "passed", String(
        format: "40 points; the window saw it at most %.2f pixels off; new mouse usable after %.0f ms", error, ready))
    report("reading the pointer back", "passed", "sent to confirmed: " + summary(confirm)
        + "; the window had read it by: " + summary(windowSaw))

    // The other way round: KWin does not get this move, so it must not be
    // confirmed. Only Arpino's own mouse is held back.
    try owner.requireAlone()
    guard let holder = openVerified(ownNode, path: ownPath) else { throw Failed("\(ownNode) is not Arpino's mouse") }
    defer { close(holder) }
    try require(arpino_input_grab(holder, 1) == 0, "Arpino's mouse could not be held back")
    let nowhere = WindowsPhysicalPixel(x: screen.left + 300, y: screen.top + 300)
    let asked = arpino_now()
    try hand.move(to: nowhere)
    let answer = hand.place(near: nowhere)
    let gaveUp = milliseconds(asked, arpino_now())
    try require(arpino_input_grab(holder, 0) == 0, "Arpino's mouse could not be let go")
    try require(answer != nil && answer != nowhere, "a move KWin never got was confirmed")
    report("a move that never arrives", "passed", String(format: "not confirmed; given up after %.0f ms", gaveUp))

    // 2. Clicks through the overlay.
    let target = WindowsPhysicalPixel(x: screen.left + Int32(screen.width / 2), y: screen.top + Int32(screen.height / 2))
    try hand.move(to: target)
    try require(hand.place(near: target) == target, "the middle of the screen was not confirmed")
    _ = pump(until: { false }, 30)
    let leaves = state.leaves
    let dim = WindowsDrawCommand.fillRect(
        rect: WindowsDrawRect(x: 0, y: 0, width: Double(screen.width), height: Double(screen.height)),
        color: WindowsDrawColor(red: 0, green: 0, blue: 0, alpha: 0.35))
    let showing = arpino_now()
    try require(compositor.show(on: entry.output.name, commands: [dim]), "the overlay was not shown")
    let shown = milliseconds(showing, arpino_now())
    _ = pump(until: { false }, 100)
    try require(state.inside == 1 && state.leaves == leaves, "the overlay took the pointer")
    var arrivals: [Double] = []
    for (index, button) in [PointerButton.primary, .secondary, .middle].enumerated() {
        let sent = try hand.press(button, at: target)
        try require(pump(until: { arpino_test_window_state(window).pointee.count(index) == (1, 1) }),
                    "\(button) did not arrive once: \(state.count(index))")
        arrivals.append(milliseconds(sent, state.lastNs))
        try require(abs(state.pressX * entry.scale - Double(target.x - screen.left)) < 1.5
                        && abs(state.pressY * entry.scale - Double(target.y - screen.top)) < 1.5,
                    "\(button) arrived at the wrong place")
    }
    report("clicks pass through the overlay", "passed",
           "left, right and middle arrived once each at the right pixel; " + summary(arrivals)
               + String(format: "; overlay shown in %.1f ms", shown))

    // 3. Double click, and the wheel.
    for _ in 0..<2 { try hand.press(.primary, at: target) }
    try require(pump(until: { arpino_test_window_state(window).pointee.count(0) == (3, 3) }), "a double click arrived as \(state.count(0))")
    try hand.turnWheel(-WindowsMouseInput.WHEEL_DELTA, at: target)
    try require(pump(until: { state.notches120 != 0 }), "the wheel did not arrive")
    _ = pump(until: { false }, 50)
    try require(state.notches120 == 120, "one notch down arrived as \(state.notches120) of 120")
    report("double click and wheel", "passed", "both clicks; one notch down is one notch, \(state.scrollY) units")

    let hiding = arpino_now()
    try require(compositor.hide() && compositor.overlayCount == 0, "the overlay was not confirmed gone")
    report("overlay goes", "passed", String(format: "confirmed after %.1f ms", milliseconds(hiding, arpino_now())))

    // 4. The pointer goes back, then the window. Whatever threw before this
    // point left the pointer where it was: somebody may be using it.
    // Without that the check has not passed.
    try hand.putBack(to: home, from: target)
    report("pointer put back", "passed", "to \(home.x),\(home.y)")
    arpino_test_window_close(window)
    windowIsOpen = false
    report("live desktop", "passed", String(format: "%.1f seconds on the desktop", milliseconds(begun, arpino_now()) / 1000))
}

/// Only questions, each answered with a position read after it was asked.
func askPointer() -> Int32 {
    do {
        guard let folder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"],
              arpino_lock_file(folder + "/arpino.lock") >= 0
        else { throw Skipped("Arpino or another self-test is running") }
        let cursor = try LinuxKWinCursor()
        defer { cursor.stop() }
        var times: [Double] = []
        for _ in 0..<500 {
            let asked = arpino_now()
            guard cursor.position(within: 1) != nil else { throw Failed("no answer to question \(times.count + 1)") }
            times.append(milliseconds(asked, arpino_now()))
            usleep(2_000)
        }
        report("asking where the pointer is", "passed", String(format: "first answer, with loading the script: %.2f ms; ", times[0])
            + "499 more: " + summary(Array(times.dropFirst())))
        return 0
    } catch {
        report("asking where the pointer is", error is Skipped ? "skipped" : "FAILED", "\(error)")
        return error is Skipped ? 3 : 1
    }
}

private extension ArpinoTestWindowState {
    func count(_ button: Int) -> (Int32, Int32) {
        withUnsafeBytes(of: presses) { p in
            withUnsafeBytes(of: releases) { r in
                (p.load(fromByteOffset: button * 4, as: Int32.self), r.load(fromByteOffset: button * 4, as: Int32.self))
            }
        }
    }
}
