import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

struct Check {
    let name: String
    let run: () throws -> String
}

private let a: UInt16 = 30, s: UInt16 = 31, d: UInt16 = 32, m: UInt16 = 50, w: UInt16 = 17
private let escape: UInt16 = 1, leftControl: UInt16 = 29, rightControl: UInt16 = 97
private let shift: UInt16 = 42, space: UInt16 = 57, volumeUp: UInt16 = 115

private func milliseconds(_ from: UInt64, _ to: UInt64) -> String {
    String(format: "%.1f ms", (Double(to) - Double(from)) / 1e6)
}

/// Starts the app with one keyboard, runs the check, and always cleans up.
private func with(
    packagedDefault: Data? = nil, blocker: @escaping @Sendable () -> Void = {}, core: @escaping @Sendable () -> Void = {}, _ body: (Fixture, FakeKeyboard) throws -> String
) throws -> String {
    let keyboard = try FakeKeyboard()
    let fixture = try Fixture(packagedDefault: packagedDefault, blocker: blocker, core: core)
    defer { fixture.end(); keyboard.unplug() }
    return try body(fixture, keyboard)
}

/// After any session: keyboard free, nothing held, typing goes to the desktop.
private func requireNormal(_ fixture: Fixture, _ keyboard: FakeKeyboard) throws {
    try wait(1.5, "the keyboard to be given back") { !keyboard.isHeld }
    _ = keyboard.desktopKeys()
    let before = fixture.sent.count
    keyboard.tap(s)
    usleep(30_000)
    let seen = keyboard.desktopKeys()
    try require(seen == ["31 down", "31 up"], "typing after the session reached the desktop as \(seen)")
    let extra = fixture.sent.dropFirst(before)
    try require(extra.isEmpty, "Arpino sent \(Array(extra.prefix(6))) for ordinary typing")
    try requireBalanced(fixture)
}

/// Something is stuck since `moment`. Everything must be free within a second:
/// the keyboard, and each thing in `sent` that Arpino held.
private func requireFreed(
    _ fixture: Fixture, _ keyboard: FakeKeyboard, since moment: UInt64, _ held: [String]
) throws -> String {
    try require(held.allSatisfy(fixture.down.contains), "\(held) was not down to begin with, but \(fixture.down)")
    try wait(3, "the keyboard to be given back") { !keyboard.isHeld }
    let free = nowNanoseconds()
    try wait(1, "\(held) to come up (\(fixture.down))") { fixture.down.isEmpty }
    let released = nowNanoseconds()
    try require(released - moment < 1_000_000_000, "it took \(milliseconds(moment, released))")
    return milliseconds(moment, max(free, released))
}

/// Listening came back by itself, or waits for Resume, and then works.
private func requireWorksAgain(_ fixture: Fixture, _ keyboard: FakeKeyboard) throws -> String {
    try wait(9, "the app to settle (\(String(describing: fixture.phase)), \(fixture.statuses))") {
        !fixture.overlay.isVisible && (fixture.phase == .ready || fixture.phase == .unavailable)
    }
    let end = nowNanoseconds() + 2_500_000_000
    while fixture.phase != .ready, nowNanoseconds() < end { usleep(10_000) }
    let byItself = fixture.phase == .ready
    if !byItself {
        fixture.onUI { $0.togglePause() }
        try wait(3, "Resume to work (\(String(describing: fixture.phase)))") { fixture.phase == .ready }
    }
    try openAgain(fixture, keyboard)
    keyboard.tap(escape)
    try fixture.waitClosed()
    try requireNormal(fixture, keyboard)
    return byItself ? "listens again by itself" : "waits for Resume, which works"
}

/// After a restart, a tap may come before the keyboards are open again.
private func openAgain(_ fixture: Fixture, _ keyboard: FakeKeyboard) throws {
    for _ in 0..<15 where !fixture.overlay.isVisible {
        keyboard.tap(rightControl)
        usleep(200_000)
    }
    try require(fixture.overlay.isVisible, "the grid does not open any more (\(fixture.state))")
    try wait(1, "the keyboard to be taken") { keyboard.isHeld }
}

private func requireNoClick(_ fixture: Fixture) throws {
    usleep(400_000)
    try require(!fixture.sent.contains { $0.hasPrefix("button") && $0.hasSuffix("down") }, "Arpino clicked: \(fixture.sent)")
}

private func requireBalanced(_ fixture: Fixture) throws {
    try require(fixture.down.isEmpty, "Arpino left \(fixture.down) down")
}

/// A, S, D pick cell (6, 0). The public engine rounds the centre
/// to (269, 12) in logical coordinates before the 145% scale transform.
private let cellPixel = "at 389,17"

/// What a mouse of Arpino's that the harness holds has sent so far.
private final class Seen: @unchecked Sendable {
    private let reader: DeviceReader
    private var place: (x: Int32, y: Int32) = (0, 0), edges: [String] = []
    init(_ reader: DeviceReader) { self.reader = reader }
    private func read() {
        for event in reader.drain() {
            switch (event.type, event.code) {
            case (EventType.absolute, 0): place.x = event.value
            case (EventType.absolute, 1): place.y = event.value
            case (EventType.key, _): edges.append("\(event.code) " + (event.value == 1 ? "down" : "up"))
            case (EventType.relative, 8): edges.append("wheel")
            default: break
            }
        }
    }
    func presses() -> [String] { read(); return edges }
    func axes() -> (x: Int32, y: Int32) { read(); return place }
}

/// The pointer of a desktop that hears only that mouse.
private final class CaptiveCursor: LinuxCursorSource, @unchecked Sendable {
    private let layout: LinuxDisplayLayout
    var seen: Seen?
    /// The compositor ignores the mouse from now on.
    var isStuck = false { didSet { last = position(within: 0) } }
    private var last: (x: Int32, y: Int32)?
    init(_ layout: LinuxDisplayLayout) { self.layout = layout }
    func setNeeded(_ needed: Bool) {}
    func position(within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        isStuck && last != nil ? last : seen.map { let at = $0.axes(); return (
            Int32((Double(at.x) * Double(layout.logicalWidth) / 65536).rounded()),
            Int32((Double(at.y) * Double(layout.logicalHeight) / 65536).rounded())) }
    }
    func position(reaching x: Int32, _ y: Int32, within limit: TimeInterval) -> (x: Int32, y: Int32)? { position(within: limit) }
}

/// Stands in for the compositor in the real input-thread checks. A separate
/// test exercises the actual compositor with no input devices.
private final class TestWindow: LinuxWindowSource, @unchecked Sendable {
    private let frame = DesktopRect(x: 400, y: 300, width: 960, height: 540)
    private let lock = NSLock()
    private var observation: (@Sendable () -> Void)?
    let asked = DispatchSemaphore(value: 0), answer = DispatchSemaphore(value: 0)
    func watch(_ id: Int32, changed: @escaping @Sendable () -> Void) -> DesktopRect? {
        lock.withLock { observation = changed }
        asked.signal()
        return answer.wait(timeout: .now() + 1) == .success ? frame : nil
    }
    func check(_ id: Int32, at point: DesktopPoint, cursorAt: DesktopPoint?) -> DesktopRect? {
        frame.contains(point) ? frame : nil
    }
    func unwatch(_ id: Int32) { lock.withLock { observation = nil } }
    func change() { lock.withLock { observation }?() }
}

/// Exercise both gestures with the same keyboard, cursor and real input
/// engine. Only Hold needs a change to the packaged layout.
private func dedicatedDragCheck(hold: Bool) throws -> String {
    var profile: Data?
    if hold {
        guard let data = loadPackagedLinuxDefault(),
              var document = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failed("missing Linux profile")
        }
        document["dragControl"] = ["key": "U", "gesture": "hold"]
        profile = try JSONSerialization.data(withJSONObject: document)
    }
    return try with(packagedDefault: profile) { fixture, keyboard in
        let u: UInt16 = 22
        // Row, then column, then part D (2,0) in the 4 x 4 fine grid.
        // Allow for the absolute-coordinate round trip at 145% scaling.
        func at(_ move: String?, _ column: Int, _ row: Int) -> Bool {
            guard let move, move.hasPrefix("at ") else { return false }
            let xy = move.dropFirst(3).split(separator: ",").compactMap { Int($0) }
            return xy.count == 2 && abs(xy[0] - (2 * column + 1) * 3840 / 128) <= 2
                && abs(xy[1] - (2 * row + 1) * 2160 / 128) <= 2
        }
        for finish in [u, escape] {
            fixture.clearCaught()
            try fixture.openGrid(keyboard)
            _ = keyboard.desktopKeys()
            for key in [u, s, w, d] { keyboard.tap(key) }
            try wait(1, "Item selected (\(fixture.state))") { fixture.overlay.says("Item selected") }
            keyboard.set(u, true)
            if !hold {
                usleep(50_000)
                try require(fixture.sent.isEmpty && fixture.down.isEmpty, "picked up before U was released")
                keyboard.set(u, false)
            }
            try wait(2, "pickup (\(fixture.state))") { fixture.down == ["button 272"] && fixture.overlay.says("Holding the item") }
            try require(at(fixture.sent.first, 46, 4), "wrong drag source: \(fixture.sent)")
            for (keys, column, row) in [([d, w, d], 46, 8), ([w, s, d], 6, 44)] {
                for key in keys { keyboard.tap(key) }
                try wait(2, "drag to \(column),\(row) (\(fixture.state))") {
                    at(fixture.sent.last, column, row) && fixture.overlay.says("Holding the item")
                }
                try require(fixture.down == ["button 272"] && keyboard.isHeld, "released on arrival")
            }
            if hold {
                if finish == escape {
                    keyboard.tap(escape)
                    try wait(2, "Escape to release while U is held (\(fixture.state), desktop \(keyboard.desktopKeys()), down \(fixture.down))") { fixture.sent.last == "button 272 up" }
                }
                keyboard.set(u, false)
            } else {
                keyboard.tap(finish)
            }
            try fixture.waitClosed()
            try wait(1, "release") { fixture.sent.last == "button 272 up" }
            let sent = fixture.sent
            try require(sent.dropFirst().first == "button 272 down" &&
                        sent.filter { !$0.hasPrefix("at ") } == ["button 272 down", "button 272 up"] &&
                        at(sent.dropLast().last, 6, 44), "unexpected drag output \(sent)")
            let leaked = keyboard.desktopKeys()
            try require(leaked.isEmpty, "drag ending with \(finish) passed \(leaked) to the desktop")
            try requireNormal(fixture, keyboard)
        }
        return "separate pickup, two destinations, one drop with U or Escape, keyboard returned"
    }
}

let checks: [Check] = [
    Check(name: "public profile, preview, third-key release and right-click") {
        let keyboard = try FakeKeyboard()
        let choice = WindowsPointerActionsPreference(savedOn: false, save: { _ in true }, show: { _ in })
        let fixture = try Fixture(pointerActions: choice, profile: #"{"controls":{"guided":false},"actions":{"rightClick":"X","middleClick":"N"}}"#)
        defer { fixture.end(); keyboard.unplug() }
        try fixture.openGrid(keyboard)
        for key in [a, s, d] { keyboard.tap(key) }
        usleep(80_000)
        try require(fixture.sent.isEmpty, "preview sent \(fixture.sent)")
        if fixture.overlay.isVisible { keyboard.tap(escape) }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        fixture.onUI { $0.setPointerActionsEnabled(true) }
        try fixture.openGrid(keyboard)
        keyboard.tap(a); keyboard.tap(s)
        keyboard.set(d, true)
        usleep(50_000)
        try require(!fixture.sent.contains("button 272 down"), "clicked before the last release")
        keyboard.set(d, false)
        try wait(2, "the click (\(fixture.state))") { fixture.sent.contains("button 272 up") }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        try fixture.openGrid(keyboard)
        keyboard.tap(45) // X, swapped with N in this profile
        try wait(2, "the right click (\(fixture.state))") { fixture.sent.contains("button 273 up") }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        let edges = fixture.sent.filter { $0.hasPrefix("button") }
        try require(edges == ["button 272 down", "button 272 up", "button 273 down", "button 273 up"],
                    "unexpected presses \(edges)")
        return "no output before opt-in, one click on release, then one remapped right click"
    },
    Check(name: "public drag, emergency release and preview-only resume") {
        let keyboard = try FakeKeyboard()
        let choice = WindowsPointerActionsPreference(savedOn: true, save: { _ in true }, show: { _ in })
        let fixture = try Fixture(pointerActions: choice, profile: #"{"controls":{"guided":false}}"#)
        defer { fixture.end(); keyboard.unplug() }
        try fixture.openGrid(keyboard)
        keyboard.tap(a); keyboard.tap(s); keyboard.tap(22) // U
        try wait(2, "the drag (\(fixture.state))") { fixture.down.contains("button 272") }
        keyboard.set(leftControl, true); keyboard.set(rightControl, true)
        usleep(20_000)
        keyboard.set(escape, true)
        try wait(1, "the emergency release (\(fixture.state))") {
            fixture.down.isEmpty && !keyboard.isHeld && fixture.phase == .paused
        }
        for key in [escape, leftControl, rightControl] { keyboard.set(key, false) }
        try fixture.waitClosed()
        fixture.onUI { $0.togglePause() }
        try wait(3, "resume (\(fixture.state))") { fixture.phase == .ready }
        try openAgain(fixture, keyboard)
        fixture.clearCaught()
        keyboard.tap(space)
        try requireNoClick(fixture)
        if fixture.overlay.isVisible { keyboard.tap(escape) }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        return "released the button and keyboard, paused and resumed with output off"
    },
    Check(name: "desktop pause chord during Free Mode releases held keys") {
        try with { fixture, keyboard in
            // Use a reassignment within the invisible keyboard's 16 codes.
            fixture.native.input.pauseRoute.update(assignment: "Ctrl+Shift+A")
            try fixture.openGrid(keyboard)
            keyboard.tap(m)
            try wait(1, "Free Mode") {
                fixture.overlay.current.contains {
                    if case .text(let text) = $0 { return text.string.hasPrefix("FREE") }
                    return false
                }
            }
            let chord: [UInt16] = [leftControl, shift, a]
            for key in chord { keyboard.set(key, true); usleep(8_000) }
            try wait(1, "the desktop pause shortcut") { fixture.sent.count >= chord.count }
            try require(fixture.sent == chord.map { "key \($0) down" }, "wrong shortcut \(fixture.sent)")
            // The desktop can signal activation while all keys are held.
            fixture.native.input.revokeOutput()
            fixture.onUI { $0.handle(trayCommand: .pauseOrResume) }
            try wait(1, "pause to release the keyboard and all virtual keys") {
                fixture.phase == .paused && fixture.down.isEmpty && !keyboard.isHeld && !fixture.overlay.isVisible
            }
            for key in chord.reversed() { keyboard.set(key, false) }
            try requireNormal(fixture, keyboard)
            fixture.onUI { $0.handle(trayCommand: .pauseOrResume) }
            try wait(2, "Resume") { fixture.phase == .ready }
            try openAgain(fixture, keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "confirmed shortcut reached the desktop, no stuck keys, Resume opened a new grid"
        }
    },
    Check(name: "direct Free Mode starts only after the shortcut comes up") {
        try with { fixture, keyboard in
            fixture.onUI { _ = $0.setDirectFreeModeEnabled(true) }
            keyboard.set(leftControl, true)
            usleep(10_000)
            keyboard.set(shift, true)
            usleep(10_000)
            keyboard.tap(m)
            keyboard.set(shift, false)
            usleep(30_000)
            try require(!keyboard.isHeld && fixture.phase == .ready, "opened before Ctrl came up")
            keyboard.set(leftControl, false)
            try wait(1, "the Free overlay") {
                fixture.overlay.current.contains {
                    if case .text(let text) = $0 { return text.string.hasPrefix("FREE") }
                    return false
                }
            }
            try require(keyboard.isHeld, "Free Mode has no keyboard")
            let seen = keyboard.desktopKeys()
            try require(seen == ["29 down", "42 down", "50 down", "50 up", "42 up", "29 up"],
                        "the desktop received \(seen)")
            try require(fixture.sent.isEmpty, "unexpected scroll or duplicate press \(fixture.sent)")
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "whole shortcut passed, no scroll or repeated key, Escape restored typing"
        }
    },
    Check(name: "Window Grid keeps the keyboard until the window changes") {
        let keyboard = try FakeKeyboard(), window = TestWindow()
        let fixture = try Fixture(windowSource: window)
        defer { fixture.end(); keyboard.unplug() }
        try fixture.openGrid(keyboard)
        keyboard.tap(rightControl)
        try require(window.asked.wait(timeout: .now() + 1) == .success, "no window lookup")
        usleep(40_000)
        try require(keyboard.isHeld, "keyboard returned during the lookup")
        window.answer.signal()
        try wait(1, "the window grid") { fixture.overlay.showsWindow }
        keyboard.tap(a)
        try require(keyboard.isHeld && !keyboard.desktopKeys().contains("30 down"), "a grid key escaped")
        window.change()
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        // A modifier is always passed through. Only the second tap needs
        // forwarding, since the first was on an ungrabbed keyboard.
        try require(fixture.sent == ["key 97 down", "key 97 up"], "unexpected output \(fixture.sent)")
        return "held across the lookup, released without needing another key"
    },
    Check(name: "physical mouse returns typing to the desktop") {
        let mouse = try FakeKeyboard(path: FakeKeyboard.mousePath)
        defer { mouse.unplug() }
        return try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(a)
            mouse.tap(LinuxKeyTable.leftMouseButton)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            try require(fixture.sent.isEmpty, "unexpected output \(fixture.sent)")
            return "one press dismissed the grid and typing went straight to the desktop"
        }
    },
    Check(name: "Pointer Actions preview, enable, disable and resume") {
        let keyboard = try FakeKeyboard()
        let preference = WindowsPointerActionsPreference(savedOn: false, save: { _ in true }, show: { _ in })
        let fixture = try Fixture(pointerActions: preference)
        defer { fixture.end(); keyboard.unplug() }
        func preview() throws {
            try openAgain(fixture, keyboard)
            fixture.clearCaught()
            for key in [a, s, d, space] { keyboard.tap(key) }
            usleep(80_000)
            try require(fixture.sent.isEmpty, "preview sent \(fixture.sent)")
            if fixture.overlay.isVisible { keyboard.tap(escape) }
            try requireNormal(fixture, keyboard)
        }
        try preview()
        fixture.onUI { $0.setPointerActionsEnabled(true) }
        try fixture.openGrid(keyboard)
        for key in [a, s, d] { keyboard.tap(key) }
        try wait(2, "one click") { fixture.sent.contains("button 272 up") }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        fixture.onUI { $0.setPointerActionsEnabled(false) }
        try preview()
        return "a click only while enabled, and preview works again after disabling"
    },
    Check(name: "disabling Pointer Actions during a held drag when saving fails") {
        let keyboard = try FakeKeyboard()
        let preference = WindowsPointerActionsPreference(savedOn: true, save: { _ in false }, show: { _ in })
        let fixture = try Fixture(pointerActions: preference)
        defer { fixture.end(); keyboard.unplug() }
        try fixture.openGrid(keyboard)
        keyboard.tap(m)
        usleep(150_000)
        keyboard.set(space, true)
        try wait(2, "the kernel to hold the drag") {
            fixture.down.contains("button 272") && fixture.sent.contains("button 272 down")
        }
        fixture.onUI { $0.setPointerActionsEnabled(false) }
        try requireBalanced(fixture)
        try require(!keyboard.isHeld, "the keyboard stayed grabbed after turning off")
        keyboard.set(space, false)
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)

        // The replacement input devices must be usable in preview. Releasing
        // the old Space press cannot click or re-arm the new session.
        try openAgain(fixture, keyboard)
        for key in [a, s, d, space] { keyboard.tap(key) }
        if fixture.overlay.isVisible { keyboard.tap(escape) }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        try require(fixture.sent.filter { $0 == "button 272 down" }.count == 1,
                    "a second press escaped after turning off: \(fixture.sent)")

        fixture.onUI { $0.setPointerActionsEnabled(true) }
        fixture.clearCaught()
        try fixture.openGrid(keyboard)
        for key in [a, s, d] { keyboard.tap(key) }
        try wait(2, "one click after re-enabling") { fixture.sent.contains("button 272 up") }
        try fixture.waitClosed()
        try requireNormal(fixture, keyboard)
        try require(fixture.sent.filter { $0.hasPrefix("button ") } == ["button 272 down", "button 272 up"],
                    "unexpected button events after re-enabling: \(fixture.sent)")
        return "released before returning, preview without a second press, one click after re-enabling"
    },
    Check(name: "idle typing never touches Arpino") {
        try with { fixture, keyboard in
            _ = keyboard.desktopKeys()
            for key in [a, s, shift, d, volumeUp] { keyboard.tap(key) }
            usleep(50_000)
            let seen = keyboard.desktopKeys()
            try require(seen.count == 10, "the desktop saw \(seen)")
            try require(fixture.sent.isEmpty, "Arpino sent \(fixture.sent)")
            try require(!keyboard.isHeld, "Arpino holds the keyboard while idle")
            try require(fixture.cursor.neededCount == 0 && fixture.cursor.askedCount == 0, "typing asked for the pointer position")
            return "10 of 10 key edges reached the desktop directly; nothing resent; pointer never asked"
        }
    },
    Check(name: "grid click, start to finish") {
        try with { fixture, keyboard in
            _ = keyboard.desktopKeys()
            keyboard.set(rightControl, true); usleep(40_000)
            keyboard.set(rightControl, false)
            let released = nowNanoseconds()
            try wait(2, "the grid") { fixture.overlay.isVisible }
            let shown = fixture.overlay.firstShow
            try wait(1, "the keyboard to be taken") { keyboard.isHeld }
            for key in [a, s] { keyboard.tap(key) }
            keyboard.set(d, true); usleep(30_000)
            try require(!fixture.sent.contains { $0.contains("down") }, "a click came before the last key was released")
            keyboard.set(d, false)
            let last = nowNanoseconds()
            try wait(3, "the click (\(fixture.sent))") { fixture.sent.contains("button 272 up") }
            try fixture.waitClosed()
            let seen = keyboard.desktopKeys()
            try require(seen == ["97 down", "97 up"], "the desktop saw \(seen)")
            let sent = fixture.sent
            try require(sent == [cellPixel, "button 272 down", "button 272 up"], "Arpino sent \(sent), expected \(cellPixel) and one click")
            let down = fixture.caught.first { $0.text == "button 272 down" }!.time
            // The overlay may still be fading from the screen: it never takes
            // input, so the click passes it either way (checked by --live-desktop).
            let hidden = fixture.overlay.lastHide
            try requireNormal(fixture, keyboard)
            return "clicked \(cellPixel); grid drawn \(milliseconds(released, shown)) after the tap, click \(milliseconds(last, down)) and grid gone \(milliseconds(last, hidden)) after the last key"
        }
    },
    Check(name: "fast typing right after the tap") {
        try with { fixture, keyboard in
            var good = 0
            for _ in 0..<5 {
                fixture.clearCaught()
                _ = keyboard.desktopKeys()
                keyboard.set(rightControl, true); usleep(30_000); keyboard.set(rightControl, false)
                usleep(20_000)
                for key in [a, s, d] { keyboard.set(key, true); usleep(10_000); keyboard.set(key, false); usleep(10_000) }
                let clicked = (try? wait(1.5, "") { fixture.sent.contains("button 272 up") }) != nil
                let seen = keyboard.desktopKeys()
                try require(seen == ["97 down", "97 up"], "grid keys leaked to the desktop: \(seen)")
                if clicked { good += 1 } else { keyboard.tap(escape) }
                try fixture.waitClosed()
            }
            try requireNormal(fixture, keyboard)
            try require(good == 5, "\(good) of 5 fast selections clicked")
            return "5 of 5 clicked with keys 20 ms after the tap and 10 ms apart; no key leaked"
        }
    },
    Check(name: "other keys pass an open grid, then Shift+click") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            // Modifiers and keys Core has no use for go to the program below.
            keyboard.set(shift, true); usleep(20_000)
            keyboard.tap(volumeUp)
            keyboard.set(shift, false); usleep(20_000)
            let passed = ["key 42 down", "key 115 down", "key 115 up", "key 42 up"]
            try require(fixture.sent == passed, "Arpino sent \(fixture.sent)")
            // The gesture takes its modifiers when the click key goes down.
            keyboard.tap(a); keyboard.tap(s)
            keyboard.set(shift, true); usleep(20_000)
            keyboard.set(space, true); usleep(20_000)
            keyboard.set(space, false)
            try wait(3, "the click (\(fixture.sent), \(String(describing: fixture.phase)))") { fixture.sent.contains("button 272 up") }
            try require(keyboard.isHeld, "the keyboard was given back while Shift was still down")
            keyboard.set(shift, false)
            try requireNormal(fixture, keyboard)
            let sent = Array(fixture.sent.dropFirst(4))
            try require(sent == ["key 42 down", "at 360,68", "button 272 down", "button 272 up", "key 42 up"], "Arpino sent \(sent)")
            return "Shift + volume key reached the program whole; then Shift down, click, Shift up; the keyboard came back when Shift was released"
        }
    },
    Check(name: "Escape closes without a click") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            _ = keyboard.desktopKeys()
            keyboard.tap(escape)
            try fixture.waitClosed()
            try wait(1, "the keyboard to be given back") { !keyboard.isHeld }
            let seen = keyboard.desktopKeys()
            try require(seen.isEmpty, "Escape reached the desktop: \(seen)")
            try requireNormal(fixture, keyboard)
            try require(fixture.sent.isEmpty, "Arpino sent \(fixture.sent)")
            return "nothing sent, Escape not seen by the desktop"
        }
    },
    Check(name: "Toggle drag keeps the button down between selections and releases it once") {
        try dedicatedDragCheck(hold: false)
    },
    Check(name: "Hold drag drops on key release or Escape and cannot release twice") {
        try dedicatedDragCheck(hold: true)
    },
    Check(name: "Free Mode steers and drags") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(m)
            usleep(150_000)
            keyboard.set(w, true); usleep(400_000)
            keyboard.set(space, true); usleep(200_000)
            keyboard.set(space, false); usleep(50_000)
            keyboard.set(w, false); usleep(100_000)
            keyboard.tap(escape)
            try fixture.waitClosed()
            let places = fixture.sent.filter { $0.hasPrefix("at") }.compactMap { Int($0.split(separator: ",")[1]) }
            try require(places.count > 10, "only \(places.count) moves: \(fixture.sent)")
            try require(zip(places, places.dropFirst()).allSatisfy { $0 >= $1 }, "W did not move steadily up: \(places)")
            let sent = fixture.sent
            guard let down = sent.firstIndex(of: "button 272 down"), let up = sent.firstIndex(of: "button 272 up") else {
                throw Failed("Space pressed no button: \(sent.filter { !$0.hasPrefix("at") })")
            }
            try require(up > down + 1, "nothing moved while the button was down")
            try requireNormal(fixture, keyboard)
            return "\(places.count) moves, \(places.first! - places.last!) pixels up, \(up - down - 1) of them dragging"
        }
    },
    Check(name: "quitting during a held drag") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(m)
            usleep(150_000)
            keyboard.set(space, true)
            try wait(2, "the kernel to hold the drag") {
                fixture.down.contains("button 272") && fixture.sent.contains("button 272 down")
            }
            fixture.onUI { $0.beginTermination() }
            try wait(3, "the application loop to exit") { fixture.exitCode != nil }
            // Observe the devices before the fixture's own teardown can
            // release anything. Space is still physically held here.
            try require(fixture.exitCode == 0, "unexpected exit code \(String(describing: fixture.exitCode))")
            try requireBalanced(fixture)
            try require(!keyboard.isHeld, "the keyboard was still grabbed at exit")
            try require(!fixture.overlay.isVisible, "the overlay was still visible at exit")
            keyboard.set(space, false)
            try requireNormal(fixture, keyboard)
            return "no held button, keyboard grab or overlay at exit, and ordinary typing works"
        }
    },
    Check(name: "emergency keys during a drag") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(m); usleep(150_000)
            keyboard.set(space, true)
            try wait(2, "the button (\(fixture.sent))") { fixture.sent.contains("button 272 down") }
            keyboard.set(shift, true); usleep(20_000)
            keyboard.set(leftControl, true); keyboard.set(rightControl, true)
            usleep(20_000)
            let pressed = nowNanoseconds()
            keyboard.set(escape, true)
            try wait(1, "the button and Shift to be let go (\(fixture.down))") { fixture.down.isEmpty }
            let up = nowNanoseconds()
            try wait(1, "the keyboard to be given back") { !keyboard.isHeld }
            for key in [escape, leftControl, rightControl, space, shift] { keyboard.set(key, false) }
            try fixture.waitClosed()
            try wait(1, "the pause (\(String(describing: fixture.phase)))") { fixture.phase == .paused }
            keyboard.tap(rightControl)
            usleep(300_000)
            try require(!fixture.overlay.isVisible, "Arpino still listens after the emergency keys")
            fixture.onUI { $0.togglePause() }
            try wait(3, "Resume to work (\(String(describing: fixture.phase)))") { fixture.phase == .ready }
            usleep(100_000)
            try fixture.openGrid(keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "button let go \(milliseconds(pressed, up)) after Escape; paused; Resume works"
        }
    },
    Check(name: "emergency keys while a move is being confirmed") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            fixture.cursor.answersMoves = false
            keyboard.tap(a); keyboard.tap(s)
            keyboard.set(d, true); usleep(20_000); keyboard.set(d, false)
            try wait(2, "Arpino to ask where the pointer is") { fixture.cursor.isAskedAboutMove }
            for key in [leftControl, rightControl, escape] { keyboard.set(key, true) }
            try wait(1, "the keyboard to be given back") { !keyboard.isHeld }
            // Only now does the compositor say that the pointer has arrived.
            fixture.cursor.answersMoves = true
            try requireNoClick(fixture)
            for key in [escape, leftControl, rightControl] { keyboard.set(key, false) }
            try wait(1, "the pause") { fixture.phase == .paused }
            fixture.onUI { $0.togglePause() }
            try wait(3, "Resume to work") { fixture.phase == .ready }
            return "the move went out, the click that was waiting for it did not; " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "UI thread hangs") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.set(shift, true); usleep(30_000)
            let hung = nowNanoseconds()
            fixture.uiThread.post { usleep(4_000_000) }
            let free = try requireFreed(fixture, keyboard, since: hung, ["key 42"])
            keyboard.set(shift, false)
            return "all free after \(free); " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "input thread hangs") {
        let block = Block()
        return try with(blocker: { block.pass() }) { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.set(shift, true); usleep(30_000)
            block.arm(3)
            let hung = nowNanoseconds()
            keyboard.set(a, true)
            let free = try requireFreed(fixture, keyboard, since: hung, ["key 42"])
            keyboard.set(a, false); keyboard.set(shift, false)
            return "all free after \(free); " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "a Core call hangs") {
        let block = Block()
        return try with(core: { block.pass() }) { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(m); usleep(150_000)
            keyboard.set(space, true)
            try wait(2, "the button (\(fixture.sent.suffix(3)))") { fixture.sent.contains("button 272 down") }
            keyboard.set(shift, true); usleep(30_000)
            block.arm(3)
            let hung = nowNanoseconds()
            keyboard.set(w, true)
            try wait(0.3, "Core to get stuck") { block.wasPassed }
            let free = try requireFreed(fixture, keyboard, since: hung, ["key 42", "button 272"])
            for key in [w, shift, space] { keyboard.set(key, false) }
            return "keyboard, Shift and mouse button free after \(free); " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "a write to Arpino's keyboard hangs") {
        let block = Block()
        return try with { fixture, keyboard in
            fixture.native.keyboard.setBeforeSend { block.pass() }
            try fixture.openGrid(keyboard)
            keyboard.set(shift, true); usleep(30_000)
            block.arm(3)
            let hung = nowNanoseconds()
            keyboard.set(volumeUp, true)
            let free = try requireFreed(fixture, keyboard, since: hung, ["key 42"])
            keyboard.set(volumeUp, false); keyboard.set(shift, false)
            return "all free after \(free); " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "a write to Arpino's mouse hangs") {
        let block = Block()
        return try with { fixture, keyboard in
            fixture.native.pointer.setBeforeWrite { block.pass() }
            try fixture.openGrid(keyboard)
            keyboard.tap(m); usleep(150_000)
            keyboard.set(space, true)
            try wait(2, "the button (\(fixture.sent.suffix(3)))") { fixture.sent.contains("button 272 down") }
            usleep(50_000)
            block.arm(3)
            let hung = nowNanoseconds()
            keyboard.set(w, true)
            let free = try requireFreed(fixture, keyboard, since: hung, ["button 272"])
            keyboard.set(w, false); keyboard.set(space, false)
            return "keyboard and mouse button free after \(free); " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "the kernel is slow to take a keyboard away") {
        let block = Block()
        return try with { fixture, keyboard in
            fixture.native.keyboard.setBeforeSend { block.pass() }
            try fixture.openGrid(keyboard)
            // The write hangs until after the rescue has begun; that takes the
            // keyboard away and then stays in the kernel for longer than a
            // new start needs.
            block.arm(0.82)
            fixture.trouble.slowRemoval.arm(4)
            let hung = nowNanoseconds()
            keyboard.set(volumeUp, true)
            let free = try requireFreed(fixture, keyboard, since: hung, [])
            keyboard.set(volumeUp, false)
            try wait(3, "Arpino to listen again (\(String(describing: fixture.phase)), \(fixture.statuses))") {
                fixture.phase == .ready && fixture.count("running") == 2
            }
            try openAgain(fixture, keyboard)
            try require(fixture.trouble.slowRemoval.isBusy, "it listened again only after the removal was over")
            try wait(4, "the removal to end") { !fixture.trouble.slowRemoval.isBusy }
            usleep(50_000)
            try require(fixture.overlay.isVisible && keyboard.isHeld, "the late end of the removal reached the new session")
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "all free after \(free); listening again, and a new session open, before that removal was over"
        }
    },
    Check(name: "events dropped by the kernel") {
        let block = Block()
        return try with(blocker: { block.pass() }) { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(a); keyboard.tap(s)
            keyboard.set(d, true); usleep(20_000)
            block.arm(0.25)
            keyboard.set(volumeUp, true); usleep(5_000)
            // Far more than the device's queue holds, while nobody reads. The
            // release that would click is among what is lost.
            for _ in 0..<400 { keyboard.set(volumeUp, false); keyboard.set(volumeUp, true) }
            keyboard.set(volumeUp, false)
            keyboard.set(d, false)
            for _ in 0..<50 { keyboard.set(volumeUp, true); keyboard.set(volumeUp, false) }
            try fixture.waitClosed()
            try requireNoClick(fixture)
            return "the session ended without a click; " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "keyboard pulled out with the last key down") {
        try with { fixture, keyboard in
            let second = try FakeKeyboard(path: FakeKeyboard.pathPrefix + "/second")
            usleep(100_000)
            try fixture.openGrid(keyboard)
            try wait(1, "both keyboards to be taken") { second.isHeld && keyboard.isHeld }
            second.tap(a); second.tap(s)
            second.set(shift, true); second.set(d, true); usleep(50_000)
            second.unplug()
            try fixture.waitClosed()
            try requireNoClick(fixture)
            return "no click, its Shift was let go; " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "keyboard plugged in during a session") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.tap(m); usleep(150_000)
            keyboard.set(space, true)
            try wait(1, "the drag") { fixture.down.contains("button 272") }
            let second = try FakeKeyboard(path: FakeKeyboard.pathPrefix + "/second")
            defer { second.unplug() }
            try wait(1, "the drag to end (\(fixture.state), held \(keyboard.isHeld) and \(second.isHeld), down \(fixture.down))") { fixture.down.isEmpty && !keyboard.isHeld && !second.isHeld }
            try fixture.waitClosed()
            keyboard.set(space, false)
            fixture.clearCaught()
            for key in [a, s, d] { second.tap(key) }
            try requireNoClick(fixture)
            return "the drag and the session ended at once; " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "a keyboard that gets the number of a mouse") {
        // The mouse goes and the keyboard comes while Arpino is busy, so that it
        // finds one name, known already, with another device behind it.
        var seen: [String] = []
        for isOpen in [true, false] {
            // The kernel gives the lowest free number. Something else may get it
            // first, or Arpino may look in between. Then once more, with another
            // Arpino: one that had to start anew too often waits for the person.
            for _ in 0..<10 where seen.count == (isOpen ? 0 : 1) {
                let block = Block()
                let node = try with(blocker: { block.pass() }) { fixture, keyboard in
                    let mouse = try FakeKeyboard(path: FakeKeyboard.mousePath)
                    usleep(100_000)
                    if isOpen {
                        try fixture.openGrid(keyboard)
                        keyboard.tap(m); usleep(150_000)
                        keyboard.set(space, true)
                        try wait(1, "the drag") { fixture.down.contains("button 272") }
                    }
                    block.arm(0.45)
                    keyboard.set(volumeUp, true); usleep(5_000)
                    mouse.unplug()
                    let second = try FakeKeyboard(path: FakeKeyboard.pathPrefix + "/second")
                    let isUnseen = block.isBusy
                    keyboard.set(volumeUp, false)
                    if isOpen {
                        try wait(1, "the drag to end (\(fixture.state), held \(keyboard.isHeld) and \(second.isHeld), down \(fixture.down))") { fixture.down.isEmpty && !keyboard.isHeld && !second.isHeld }
                        try fixture.waitClosed()
                        keyboard.set(space, false)
                        try wait(5, "Arpino to listen again (\(String(describing: fixture.phase)))") { fixture.phase == .ready }
                    } else { usleep(500_000) }
                    try openAgain(fixture, keyboard)
                    try require(second.isHeld, "the grid is open without the keyboard at \(second.node)")
                    keyboard.tap(escape)
                    try fixture.waitClosed()
                    try requireNormal(fixture, keyboard)
                    return isUnseen && second.node == mouse.node ? second.node : ""
                }
                if !node.isEmpty { seen.append(node) }
            }
        }
        try require(seen.count == 2, "the kernel never used the number again before Arpino looked")
        return "it ended the drag and the session, and was taken for the next one; also when no grid was open (\(seen.joined(separator: ", ")))"
    },
    Check(name: "something held on the mouse before the tap") {
        let block = Block()
        return try with(blocker: { block.pass() }) { fixture, keyboard in
            let mouse = try FakeKeyboard(path: FakeKeyboard.mousePath)
            defer { mouse.unplug() }
            usleep(100_000)
            for key in [LinuxKeyTable.leftMouseButton, a, shift] {
                mouse.set(key, true); usleep(20_000)
                keyboard.tap(rightControl); usleep(80_000)
                try require(!fixture.overlay.isVisible && !keyboard.isHeld, "the grid opened with key \(key) held on the mouse")
                mouse.set(key, false); usleep(20_000)
                try openAgain(fixture, keyboard)
                keyboard.tap(escape)
                try fixture.waitClosed()
            }
            // The release of the button is among what the kernel drops.
            keyboard.set(rightControl, true); usleep(20_000)
            mouse.set(LinuxKeyTable.leftMouseButton, true); usleep(20_000)
            block.arm(0.15)
            keyboard.set(volumeUp, true); usleep(5_000)
            mouse.set(LinuxKeyTable.leftMouseButton, false)
            mouse.flood(a)
            usleep(200_000)
            keyboard.set(volumeUp, false); keyboard.set(rightControl, false); usleep(100_000)
            try require(!fixture.overlay.isVisible, "the grid opened")
            try openAgain(fixture, keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "no grid while a button or a key is down there; the next tap opens it, also after the release was dropped"
        }
    },
    Check(name: "which device a key press comes from") {
        let one = try FakeKeyboard(), two = try FakeKeyboard(path: FakeKeyboard.pathPrefix + "/second")
        defer { one.unplug(); two.unplug() }
        func watch(_ press: @escaping @Sendable () -> Void) -> ([String], LinuxTapReport) {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.15, execute: press)
            var said: [String] = []
            let report = watchTaps(for: 0.6, seam: FakeKeyboard.seam) { said.append($0) }
            return (said, report)
        }
        nonisolated(unsafe) let first = one, second = two
        let name = { (keyboard: FakeKeyboard) in "Arpino self-test (\((keyboard.node as NSString).lastPathComponent))" }
        let alone = watch { first.tap(rightControl); first.tap(a) }
        try require(alone.0 == [name(one) + ": Right Ctrl", name(one) + ": another key"], "it said \(alone.0)")
        try require(alone.1.taps.map(\.others) == [[]], "it found \(alone.1.taps)")
        let both = watch {
            for isDown in [true, false] { first.set(rightControl, isDown); second.set(rightControl, isDown); usleep(20_000) }
        }
        try require(both.1.taps.count == 2 && both.1.taps.allSatisfy { $0.others.count == 1 }, "it found \(both.1.taps)")
        try require(!one.isHeld && one.desktopKeys().count == 6, "the desktop did not get every key")
        return "told which device and whether Right Ctrl, no more; a press sent by two devices is noticed; nothing taken"
    },
    Check(name: "a keyboard that cannot be opened") {
        try with { fixture, keyboard in
            let path = FakeKeyboard.pathPrefix + "/second"
            fixture.trouble.path = path
            let second = try FakeKeyboard(path: path)
            defer { second.unplug() }
            try wait(2, "a word about it") { fixture.notes.contains(.deviceUnreadable) }
            for _ in 0..<3 { keyboard.tap(rightControl); usleep(100_000) }
            try require(!fixture.overlay.isVisible && !keyboard.isHeld, "the grid opened without that keyboard")
            try require(fixture.phase == .ready, "Arpino ended as \(String(describing: fixture.phase))")
            fixture.trouble.path = nil
            try wait(2.5, "it to be tried again") { !fixture.notes.contains(.deviceUnreadable) }
            try openAgain(fixture, keyboard)
            try require(second.isHeld, "it was not taken")
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "no grid, and a note in the tray; opened by itself once that was possible, and the note went"
        }
    },
    Check(name: "the desktop does not open Arpino's devices") {
        try with { fixture, keyboard in
            func pause() { fixture.onUI { $0.togglePause() } }
            pause()
            fixture.trouble.refuses = true
            pause()
            try wait(1, "a word about it (\(fixture.statuses))") { fixture.notes.contains(.outputNotAccepted) }
            try require(fixture.phase != .ready, "Arpino says that it is ready")
            keyboard.tap(rightControl); usleep(100_000)
            try require(!fixture.overlay.isVisible && !keyboard.isHeld, "the grid opened")
            fixture.trouble.refuses = false
            let said = try requireWorksAgain(fixture, keyboard)
            try require(fixture.notes.isEmpty, "the tray still says \(fixture.notes)")
            // And how long KWin really takes, from the start of listening on.
            var times: [Double] = []
            for _ in 0..<10 {
                pause(); usleep(50_000)
                let begun = nowNanoseconds()
                pause()
                try wait(1, "Resume to work") { fixture.phase == .ready }
                times.append(Double(nowNanoseconds() - begun) / 1e6)
            }
            times.sort()
            return "not ready, no grid, and a note in the tray; then " + said
                + String(format: "; with new devices KWin has opened, ready %.0f ms (median) to %.0f ms after Resume", times[5], times[9])
        }
    },
    Check(name: "a keyboard another program holds") {
        try with { fixture, keyboard in
            let second = try FakeKeyboard(path: FakeKeyboard.pathPrefix + "/second")
            defer { second.unplug() }
            usleep(100_000)
            try require(second.desktop.hold(), "the second keyboard could not be held")
            keyboard.tap(rightControl); usleep(200_000)
            try require(!fixture.overlay.isVisible && !keyboard.isHeld, "the grid opened without every keyboard")
            try require(fixture.notes.contains(.keyboardShared), "nothing was said about it")
            try require(fixture.phase == .ready, "Arpino ended as \(String(describing: fixture.phase))")
            try require(second.desktop.letGo(), "the second keyboard could not be let go")
            try fixture.openGrid(keyboard)
            try require(second.isHeld && !fixture.notes.contains(.keyboardShared), "it was not taken, or the note stayed")
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "no grid, and a note in the tray; both gone once the other program let go"
        }
    },
    Check(name: "how soon after the tap a letter counts") {
        try with { fixture, keyboard in
            var toDesktop: [Double] = [], toGrid: [Double] = [], lost: [Double] = []
            for round in 0..<60 {
                _ = keyboard.desktopKeys()
                keyboard.set(rightControl, true); usleep(30_000)
                keyboard.set(rightControl, false)
                let released = nowNanoseconds()
                let pause = UInt32(round % 20) * 250
                if pause > 0 { usleep(pause) }
                let pressed = nowNanoseconds()
                keyboard.set(a, true); usleep(15_000); keyboard.set(a, false)
                let after = Double(pressed - released) / 1e6
                usleep(10_000)
                let seen = keyboard.desktopKeys().filter { $0.hasPrefix("30 ") }
                // Pressed in the instant between the take and the step back from
                // it, a letter is seen by nobody else. A desktop ignores a release
                // whose press it did not see, so nothing is stuck.
                if seen == ["30 up"] {
                    try require(!fixture.overlay.isVisible, "a grid, and half of a letter at the desktop")
                    lost.append(after)
                    continue
                }
                try require(seen.isEmpty || seen == ["30 down", "30 up"], "half of a letter reached the desktop: \(seen)")
                // The desktop has the letter, so there is no grid; or the grid has it.
                try require(fixture.overlay.isVisible == seen.isEmpty, "the grid is \(seen.isEmpty ? "closed" : "open"), the desktop saw \(seen)")
                guard seen.isEmpty else { toDesktop.append(after); continue }
                toGrid.append(after)
                try require(keyboard.isHeld, "the grid is open and the keyboard is not held; round \(round), " + fixture.state)
                keyboard.tap(escape)
                try fixture.waitClosed()
                try wait(1, "the keyboard to be given back") { !keyboard.isHeld }
            }
            let delays = fixture.native.input.current!.takeDelays.map { Double($0) / 1e6 }.sorted()
            try require(!toGrid.isEmpty && !delays.isEmpty, "no letter reached the grid")
            try require(lost.count <= 3, "\(lost.count) letters were lost, typed \(lost) ms after the tap")
            try requireNormal(fixture, keyboard)
            return String(
                format: "the keyboard was Arpino's %.2f ms (median) to %.2f ms (longest of %d) after the tap; "
                    + "of 60 letters typed 0 to 5 ms after it, %d went whole to the desktop and no grid opened, the latest after %.2f ms, "
                    + "%d to the grid, the earliest after %.2f ms, and %d to nobody, typed in the very instant of the take",
                delays[delays.count / 2], delays.last!, delays.count, toDesktop.count, toDesktop.max() ?? 0,
                toGrid.count, toGrid.min()!, lost.count)
        }
    },
    Check(name: "keys on two keyboards at once") {
        let second = try FakeKeyboard(path: FakeKeyboard.pathPrefix + "/second")
        defer { second.unplug() }
        return try with { fixture, keyboard in
            // A key goes down on the other keyboard around the take.
            var whole = (desktop: 0, arpino: 0), opened = 0
            for round in 0..<30 {
                fixture.clearCaught()
                _ = second.desktopKeys()
                keyboard.set(rightControl, true); usleep(20_000); keyboard.set(rightControl, false)
                if round % 10 > 0 { usleep(UInt32(round % 10) * 150) }
                second.set(volumeUp, true); usleep(30_000)
                if fixture.phase == .previewing { opened += 1 }
                keyboard.set(volumeUp, true); usleep(5_000)
                second.set(volumeUp, false); usleep(5_000)
                keyboard.set(volumeUp, false); usleep(20_000)
                let seen = second.desktopKeys().filter { $0.hasPrefix("115 ") }
                let sent = fixture.sent.filter { $0.hasPrefix("key 115") }
                try require(seen.isEmpty || seen == ["115 down", "115 up"], "half of a key: \(seen), \(sent)")
                try require(sent.isEmpty || sent == ["key 115 down", "key 115 up"], "Arpino sent \(sent) beside \(seen)")
                if seen.isEmpty { whole.arpino += 1 } else { whole.desktop += 1 }
                try require((fixture.phase == .previewing) == seen.isEmpty, "a key of the desktop's, and a grid: \(seen)")
                if fixture.phase == .previewing { keyboard.tap(escape) }
                try fixture.waitClosed()
                try wait(1, "the keyboards to be given back") { !second.isHeld && !keyboard.isHeld }
                try requireBalanced(fixture)
            }
            try requireNormal(fixture, keyboard)
            return "30 of 30 whole: \(whole.desktop) went to the desktop, \(whole.arpino) through Arpino; the grid was open in \(opened)"
        }
    },
    Check(name: "typing right after Escape") {
        try with { fixture, keyboard in
            var lost: [Double] = [], direct = 0, passed = 0
            for round in 0..<60 {
                try fixture.openGrid(keyboard)
                try wait(1, "the keyboard to be taken") { keyboard.isHeld }
                fixture.clearCaught()
                _ = keyboard.desktopKeys()
                keyboard.set(escape, true); usleep(10_000)
                keyboard.set(escape, false)
                let released = nowNanoseconds()
                if round % 30 > 0 { usleep(UInt32(round % 30) * 250) }
                let pressed = nowNanoseconds()
                keyboard.set(a, true); usleep(4_000); keyboard.set(a, false)
                try fixture.waitClosed()
                try wait(1, "the keyboard to be given back") { !keyboard.isHeld }
                usleep(5_000)
                let seen = keyboard.desktopKeys().filter { $0 == "30 down" }.count
                let sent = fixture.sent.filter { $0 == "key 30 down" }.count
                try require(seen + sent <= 1, "one letter was typed \(seen + sent) times")
                if seen + sent == 0 { lost.append(Double(pressed - released) / 1e6) }
                direct += seen
                passed += sent
                try requireBalanced(fixture)
            }
            try requireNormal(fixture, keyboard)
            return String(
                format: "60 letters typed 0 to 7 ms after Escape: none twice, %d directly, %d through Arpino, %d lost%@",
                direct, passed, lost.count,
                lost.isEmpty ? "" : String(format: " (typed %.2f to %.2f ms after it)", lost.min()!, lost.max()!))
        }
    },
    Check(name: "a letter while the pointer answer is slow") {
        try with { fixture, keyboard in
            for _ in 0..<5 {
                fixture.clearCaught()
                _ = keyboard.desktopKeys()
                fixture.cursor.nextDelay = 43_000
                keyboard.set(rightControl, true); usleep(30_000); keyboard.set(rightControl, false)
                usleep(20_000)
                for key in [a, s, d] { keyboard.set(key, true); usleep(10_000); keyboard.set(key, false); usleep(10_000) }
                try wait(2, "the click (\(fixture.sent))") { fixture.sent.contains("button 272 up") }
                let seen = keyboard.desktopKeys()
                try require(seen == ["97 down", "97 up"], "grid keys leaked to the desktop: \(seen)")
                try fixture.waitClosed()
            }
            let delays = fixture.native.input.current!.takeDelays.map { Double($0) / 1e6 }.sorted()
            try requireNormal(fixture, keyboard)
            return String(
                format: "5 of 5 clicked with the first letter 20 ms after the tap and the answer after 43 ms; "
                    + "the keyboard was Arpino's %.2f to %.2f ms after the tap", delays.first ?? -1, delays.last ?? -1)
        }
    },
    Check(name: "Shift sent on, then events dropped") {
        let block = Block()
        return try with(blocker: { block.pass() }) { fixture, keyboard in
            try fixture.openGrid(keyboard)
            keyboard.set(shift, true)
            try wait(1, "Shift to pass") { fixture.down == ["key 42"] }
            keyboard.set(escape, true)
            try fixture.waitClosed()
            // The grid is gone, the keyboard is still Arpino's.
            block.arm(0.15)
            keyboard.set(escape, false); usleep(5_000)
            keyboard.set(shift, false)
            for _ in 0..<400 { keyboard.set(volumeUp, true); keyboard.set(volumeUp, false) }
            try wait(1, "Shift to come up (\(fixture.down))") { fixture.down.isEmpty }
            let sent = fixture.sent
            usleep(200_000)
            try require(!fixture.sent.dropFirst(sent.count).contains { $0.hasSuffix("down") }, "lost keys were sent later")
            return "Shift came up; " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "a stop while a key or click is on its way") {
        let block = Block()
        return try with { fixture, keyboard in
            fixture.native.keyboard.setBeforeSend { block.pass() }
            fixture.native.pointer.setBeforeWrite { block.pass() }
            var longest: UInt64 = 0
            for (keys, stall) in [([shift], 0.12), ([shift], 0.02), ([m, space], 0.12), ([m, space], 0.02)] {
                // The preceding write fault may have recovered in preview.
                if keys.first == m { fixture.onUI { $0.setPointerActionsEnabled(true) } }
                try openAgain(fixture, keyboard)
                for key in keys.dropLast() { keyboard.tap(key); usleep(150_000) }
                fixture.clearCaught()
                block.arm(stall)
                keyboard.set(keys.last!, true)
                try wait(1, "the send for \(keys) at \(stall) to begin (\(fixture.state))") { block.wasPassed }
                let begun = nowNanoseconds()
                fixture.native.input.revokeOutput()
                let revoked = nowNanoseconds()
                longest = max(longest, revoked - begun)
                usleep(300_000)
                let late = fixture.caught.filter { $0.time > revoked && $0.text.hasSuffix(" down") }
                try require(late.isEmpty, "\(late.map(\.text)) came after the stop")
                keyboard.set(keys.last!, false)
                // A key that could not be sent ended this run, and the next is on
                // its way. Otherwise the person's Pause and Resume follow.
                if keys != [shift] || stall < 0.05 {
                    fixture.onUI { $0.togglePause() }
                    try wait(2, "the pause (\(keys), \(stall) s, " + fixture.state + ")") { fixture.phase == .paused }
                    try requireBalanced(fixture)
                    fixture.onUI { $0.togglePause() }
                }
                try wait(3, "Resume to work") { fixture.phase == .ready }
                usleep(50_000)
            }
            return "nothing went down after the stop, which took at most \(milliseconds(0, longest)); " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "emergency keys held when listening starts") {
        try with { fixture, keyboard in
            fixture.onUI { $0.handle(systemEvent: .sessionLocked) }
            for key in [leftControl, rightControl, escape] { keyboard.set(key, true) }
            fixture.onUI { $0.handle(systemEvent: .sessionUnlocked) }
            try wait(3, "the pause (\(String(describing: fixture.phase)))") { fixture.phase == .paused }
            for key in [escape, leftControl, rightControl] { keyboard.set(key, false) }
            keyboard.tap(rightControl); usleep(200_000)
            try require(!fixture.overlay.isVisible, "Arpino listens")
            fixture.onUI { $0.togglePause() }
            return "paused after unlocking; " + (try requireWorksAgain(fixture, keyboard))
        }
    },
    Check(name: "a click read in one go with the tap") {
        let block = Block()
        let mouse = try FakeKeyboard(path: FakeKeyboard.mousePath)
        defer { mouse.unplug() }
        return try with(blocker: { block.pass() }) { fixture, keyboard in
            for stall in [0.02, 0.065] {
                // Arpino is held up while Ctrl, a click and the release happen.
                block.arm(stall)
                keyboard.set(volumeUp, true); usleep(2_000)
                keyboard.set(volumeUp, false)
                keyboard.set(rightControl, true); usleep(3_000)
                mouse.set(LinuxKeyTable.leftMouseButton, true); usleep(2_000)
                mouse.set(LinuxKeyTable.leftMouseButton, false); usleep(3_000)
                keyboard.set(rightControl, false)
                usleep(300_000)
                try require(!fixture.overlay.isVisible, "the grid opened although the mouse was clicked")
            }
            try fixture.openGrid(keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            return "no grid, also when everything is read at once; a plain tap opens it"
        }
    },
    Check(name: "anything on the mouse cancels the tap") {
        let block = Block()
        let mouse = try FakeKeyboard(path: FakeKeyboard.mousePath)
        defer { mouse.unplug() }
        return try with(blocker: { block.pass() }) { fixture, keyboard in
            let button = LinuxKeyTable.leftMouseButton
            // A click, a key, and the grid's own key on it; then so much that
            // the kernel drops most, with the click in the part that is lost.
            let ways: [(String, () -> Void)] = [
                ("a click", { mouse.tap(button) }), ("a key", { mouse.tap(a) }), ("Right Ctrl", { mouse.tap(rightControl) }),
                ("dropped events", { block.arm(0.02); keyboard.set(volumeUp, true); mouse.flood(button); keyboard.set(volumeUp, false) }),
            ]
            for (what, something) in ways {
                keyboard.set(rightControl, true); usleep(40_000)
                something()
                keyboard.set(rightControl, false)
                usleep(200_000)
                try require(!fixture.overlay.isVisible, "the grid opened with \(what) in between")
            }
            mouse.tap(rightControl); usleep(200_000)
            try require(!fixture.overlay.isVisible, "Right Ctrl on the mouse opened the grid")
            try openAgain(fixture, keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            // A refused filter would let mere movement count as a scroll.
            let refused = fixture.native.input.current!.refusedFilters
            try require(refused == 0, "the kernel refused \(refused) event filters")
            return "no grid with a click, a key or dropped events in between, nor for Right Ctrl on the mouse; "
                + "a plain tap right after opens it; both event filters accepted"
        }
    },
    Check(name: "screen lock during a session") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            fixture.onUI { $0.handle(systemEvent: .sessionLocked) }
            try wait(1, "the keyboard to be given back") { !keyboard.isHeld }
            try fixture.waitClosed()
            keyboard.tap(rightControl); usleep(200_000)
            try require(!fixture.overlay.isVisible, "the grid opened on a locked screen")
            fixture.onUI { $0.handle(systemEvent: .sessionUnlocked) }
            try wait(3, "Arpino to be ready again") { fixture.phase == .ready }
            usleep(100_000)
            try fixture.openGrid(keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "everything let go at the lock, nothing opens while locked, works after"
        }
    },
    Check(name: "pointer that does not confirm a move") {
        try with { fixture, keyboard in
            fixture.cursor.reactsToMoves = false
            try fixture.openGrid(keyboard)
            for key in [a, s, d] { keyboard.tap(key) }
            try wait(3, "the session to end") { fixture.phase != .previewing }
            usleep(500_000)
            try require(!fixture.sent.contains("button 272 down"), "Arpino clicked although the pointer never arrived")
            fixture.cursor.reactsToMoves = true
            try wait(1.5, "the keyboard to be given back") { !keyboard.isHeld }
            try require(fixture.phase == .ready, "Arpino ended as \(String(describing: fixture.phase))")
            return "no click; Arpino is ready for the next tap"
        }
    },
    Check(name: "kill -9 while dragging") {
        let keyboard = try FakeKeyboard()
        defer { keyboard.unplug() }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        child.arguments = ["--child"]
        child.environment = ProcessInfo.processInfo.environment.merging(
            ["ARPINO_SELFTEST_ID": "\(getpid())"]) { $1 }
        let output = Pipe()
        child.standardOutput = output
        try child.run()
        let own = FakeKeyboard.pathPrefix + "-own"
        defer { if child.isRunning { kill(child.processIdentifier, SIGKILL) } }
        // The child holds its own devices, and names them once it is ready.
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        let nodes = line.split(separator: " ").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        try require(nodes.count == 2, "the child said \(line)")
        let mouse = DeviceReader(node: nodes[0], path: own + "/pointer")
        func buttonIsDown() -> Bool {
            var held = [UInt8](repeating: 0, count: 96)
            return mouse.map { arpino_input_held($0.descriptor, &held) == 0 && held[34] & 1 != 0 } ?? false
        }
        keyboard.tap(rightControl)
        try wait(2, "the child to take the keyboard") { keyboard.isHeld }
        usleep(200_000)
        keyboard.tap(m); usleep(200_000)
        keyboard.set(space, true)
        try wait(2, "the child's button to go down") { buttonIsDown() }
        let killed = nowNanoseconds()
        kill(child.processIdentifier, SIGKILL)
        try wait(2, "the keyboard to be free") { !keyboard.isHeld }
        let free = nowNanoseconds()
        try wait(2, "the child's devices to vanish") { access(nodes[0], F_OK) != 0 && access(nodes[1], F_OK) != 0 }
        keyboard.set(space, false)
        _ = keyboard.desktopKeys()
        keyboard.tap(s); usleep(30_000)
        try require(keyboard.desktopKeys() == ["31 down", "31 up"], "typing does not reach the desktop")
        return "keyboard free \(milliseconds(killed, free)) after the kill; the held button's device is gone"
    },
    Check(name: "the live check knows that somebody is here") {
        let first = try FakeKeyboard(), second = try FakeKeyboard()
        defer { first.unplug(); second.unplug() }
        var there = [first, second].map { ($0.node as NSString).lastPathComponent }, isUsable = true
        func watch() throws -> OwnerWatch { try OwnerWatch(nodes: { there }, isSessionUsable: { isUsable }) }
        func refusal(_ body: () throws -> Void) -> String {
            do { try body(); return "none" } catch { return "\(error)" }
        }
        func expect(_ part: String, _ body: () throws -> Void) throws {
            let said = refusal(body)
            try require(said.contains(part), "expected \"\(part)\", but it said \"\(said)\"")
        }
        second.set(rightControl, true)
        try expect("held down") { _ = try watch() }
        second.set(rightControl, false)
        // What was used once counts for ever, though all is quiet again.
        var quiet = try watch()
        try quiet.requireAlone()
        first.tap(a)
        for _ in 0..<2 { try expect("was used") { try quiet.requireAlone() } }
        quiet = try watch()
        isUsable = false
        try expect("locked") { try quiet.requireAlone() }
        isUsable = true
        try expect("locked") { try quiet.requireAlone() }
        quiet = try watch()
        there.append("event-new")
        try expect("plugged in") { try quiet.requireAlone() }
        there.removeLast()
        // A key that comes and goes while it asks what is held, too.
        quiet = try watch()
        quiet.beforeAsking = { first.tap(a) }
        try expect("was used") { try quiet.glance() }
        quiet = try watch()
        second.unplug()
        try expect("was used") { try quiet.requireAlone() }
        // And it takes hold of its own mouse only, whatever its node is now.
        let path = FakeKeyboard.pathPrefix + "/keyboard"
        try require(openVerified(first.node, path: path + "-other") == nil, "another device was taken for its own")
        guard let own = openVerified(first.node, path: path) else { throw Failed("its own device was refused") }
        close(own)
        return "a key held before it starts, a key used, a lock, a new and a lost device each stop it for good"
    },
    Check(name: "the live check's own hand") {
        let somebody = try FakeKeyboard(), own = OwnDevices(), gate = LinuxOutputGate()
        defer { somebody.unplug() }
        let layout = LinuxDisplayLayout(outputs: [Fixture.desk])!
        let cursor = CaptiveCursor(layout)
        let output = try LinuxPointerOutput(
            cursor: cursor, gate: gate, layout: { layout }, physicalPath: OwnDevices.pathPrefix + "/pointer",
            prepare: { own.take($0) })
        let seen = Seen(own.all[0].reader)
        defer { output.remove() }
        try require(compositorHasOpened([output.node!], within: 2), "KWin did not open the mouse")
        var isUsable = true, isUnder = true, meanwhile: () -> Void = {}, justBefore: () -> Void = {}
        func hand() throws -> LiveHand {
            let there = (somebody.node as NSString).lastPathComponent
            guard gate.authorise(startedAt: gate.epoch) else { throw Failed("the gate did not open") }
            return LiveHand(
                output: output, gate: gate, layout: layout,
                owner: try OwnerWatch(nodes: { [there] }, isSessionUsable: { isUsable }),
                window: LiveWindow(sync: { meanwhile(); return true }, update: { justBefore(); return true }, isUnderPointer: { isUnder }))
        }
        // The whole run, from the first move on.
        cursor.seen = seen
        let good = try hand()
        for i in 0..<40 {
            let point = WindowsPhysicalPixel(x: Int32(200 + i * 1223 % 3400), y: Int32(200 + i * 709 % 1700))
            try good.move(to: point)
            try require(good.place(near: point) == point, "move \(i) was not confirmed")
        }
        let middle = WindowsPhysicalPixel(x: 1920, y: 1080)
        try good.move(to: middle)
        try require(good.place(near: middle) == middle, "the middle was not confirmed")
        for button in [PointerButton.primary, .secondary, .middle, .primary, .primary] { try good.press(button, at: middle) }
        try good.turnWheel(-WindowsMouseInput.WHEEL_DELTA, at: middle)
        let whole = [272, 273, 274, 272, 272].flatMap { ["\($0) down", "\($0) up"] } + ["wheel"]
        try require(seen.presses() == whole, "it sent \(seen.presses())")
        // And whatever happens while it asks its questions, nothing goes out.
        let stops: [(String, () -> Void, () -> Void)] = [
            ("was used", { somebody.tap(a) }, {}),
            ("was used", { somebody.set(shift, true) }, { somebody.set(shift, false) }),
            ("locked", { isUsable = false }, { isUsable = true }),
            ("session changed", { gate.revoke() }, {}),
            ("not under the pointer", { isUnder = false }, { isUnder = true }),
        ]
        for (word, event, undo) in stops {
            let hand = try hand()
            meanwhile = event
            for attempt in [{ _ = try hand.press(.primary, at: middle) }, { _ = try hand.turnWheel(120, at: middle) }] {
                var said = "nothing"
                do { try attempt() } catch let skipped as Skipped { said = skipped.description }
                try require(said.contains(word), "expected \"\(word)\", but it said \"\(said)\"")
            }
            meanwhile = {}
            undo()
        }
        // Also when a key comes after all of them, right before the press.
        let late = try hand()
        justBefore = { somebody.tap(a) }
        do { try late.press(.primary, at: middle); throw Failed("a key right before the press did not stop it") } catch is Skipped {}
        justBefore = {}
        let last = try hand()
        try last.move(to: WindowsPhysicalPixel(x: 100, y: 100))
        do { try last.press(.primary, at: middle); throw Failed("it pressed away from its target") } catch is Skipped {}
        // The pointer goes back, and that counts only if the desktop says so.
        let end = try hand(), home = WindowsPhysicalPixel(x: 640, y: 480)
        try end.move(to: middle)
        try end.putBack(to: home, from: middle)
        do { try end.putBack(to: middle, from: middle); throw Failed("it moved a pointer that somebody had moved") } catch is Skipped {}
        try end.move(to: middle)
        cursor.isStuck = true
        do { try end.putBack(to: home, from: middle); throw Skipped("") } catch let failed as Failed {
            try require(failed.description.contains("not put back"), "it said \(failed)")
        } catch { throw Failed("a pointer that did not go back was not said to be a failure") }
        usleep(20_000)
        try require(seen.presses() == whole, "it sent \(seen.presses().dropFirst(whole.count)) although it had to stop")
        return "41 moves confirmed, 5 clicks and one notch, each whole; nothing after a key, a lock, a stop, a lost window or a moved pointer; the pointer goes back, or that is a failure"
    },
    Check(name: "impossible screen sizes") {
        var width: Int32 = 0, height: Int32 = 0, stride: Int32 = 0, bytes: Int32 = 0
        func size(_ w: UInt32, _ h: UInt32, _ scale: Double) -> Int32 {
            arpino_buffer_size(w, h, scale, &width, &height, &stride, &bytes)
        }
        try require(size(2649, 1490, 1.45) == 0 && (width, height, stride) == (3841, 2161, 15364) && bytes == stride * height,
                    "an ordinary screen came out as \(width) x \(height), \(stride), \(bytes)")
        for (w, h, scale) in [
            (0, 100, 1), (100, 0, 1), (100, 100, 0), (100, 100, -1), (100, 100, .nan), (100, 100, .infinity),
            (.max, .max, 1), (32_768, 1, 1), (1, 32_768, 1), (20_000, 20_000, 2), (32_767, 32_767, 1),
            (1, 1, 0.1), (.max, .max, 1e300),
        ] as [(UInt32, UInt32, Double)] {
            try require(size(w, h, scale) < 0, "\(w) x \(h) at \(scale) was accepted as \(width) x \(height), \(bytes) bytes")
        }
        return "13 sizes that no screen has, or no picture can hold, are refused"
    },
    Check(name: "other devices come and go beside an open grid") {
        try with { fixture, keyboard in
            try fixture.openGrid(keyboard)
            // Not Arpino's to open. udev touches each file a moment after it
            // came, which wakes Arpino, and many go just as it asks what they are.
            let codes = (0..<16).map { UInt16(0x100 + $0) }, path = "arpino-elsewhere/\(getpid())"
            let lock = NSLock()
            nonisolated(unsafe) var made = 0
            let end = nowNanoseconds() + 6_000_000_000
            DispatchQueue.concurrentPerform(iterations: 4) { part in
                var round = part * 7
                while nowNanoseconds() < end, fixture.overlay.isVisible {
                    let device = arpino_uinput_keyboard("Arpino self-test", path, codes, 16)
                    guard device >= 0 else { return }
                    usleep(UInt32(round % 97) * 41)
                    close(device)
                    lock.withLock { made += 1 }
                    round += 1
                }
            }
            try require(fixture.overlay.isVisible && keyboard.isHeld, "the grid closed after \(made) devices; " + fixture.state)
            try require(made > 100, "only \(made) devices came")
            for key in [a, s, d] { keyboard.tap(key) }
            try wait(3, "the click (" + fixture.state + ")") { fixture.sent.contains("button 272 up") }
            try fixture.waitClosed()
            try requireNormal(fixture, keyboard)
            return "\(made) came and went in 6 s; the grid stayed open, and clicked"
        }
    },
    Check(name: "idle cost over 10 seconds") {
        try with { fixture, keyboard in
            // Once through, so that what a session starts has also ended.
            try fixture.openGrid(keyboard)
            keyboard.tap(escape)
            try fixture.waitClosed()
            usleep(2_500_000)
            let input = fixture.native.input.current!
            try require(input.refusedFilters == 0, "the kernel refused \(input.refusedFilters) event filters")
            let before = (input.wakeUps, fixture.uiThread.wakeUps, processTime())
            sleep(10)
            let after = (input.wakeUps, fixture.uiThread.wakeUps, processTime())
            let cpu = String(format: "%.2f", (after.2 - before.2) * 1000)
            // The shared watchdog looks in once every two seconds while idle.
            try require(after.0 == before.0 && after.1 - before.1 <= 6, "input thread woke \(after.0 - before.0) times, UI thread \(after.1 - before.1)")
            return "input thread 0 wakeups, UI thread \(after.1 - before.1) (the watchdog's idle look), \(cpu) ms CPU (including this harness, which polls 20 times a second)"
        }
    },
]

func processTime() -> Double {
    var time = timespec()
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
    return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
}

/// The app in a process of its own, to be killed.
func runChild() -> Never {
    do {
        let fixture = try Fixture()
        print(fixture.native.pointer.node!, fixture.native.keyboard.node!)
        fflush(stdout)
        sleep(20)
        fixture.end()
    } catch { print("failed: \(error)") }
    exit(0)
}
