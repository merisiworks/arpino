import ArpinoLinuxNative
import ArpinoWindowsLogic
import Foundation
import Glibc
import MerisiCore

private struct Picture {
    let name: String
    let keys: [UInt16]
    var held: [UInt16] = []
    var preview = false
}

private let pictures = [
    Picture(name: "grid", keys: []),
    Picture(name: "row-chosen", keys: [30]),
    Picture(name: "cell-chosen", keys: [30, 31]),
    Picture(name: "free-mode", keys: [50]),
    Picture(name: "drag-ready", keys: [22, 31, 17, 32]),
    Picture(name: "drag-held", keys: [22, 31, 17, 32, 22]),
    Picture(name: "free-pending", keys: [50], held: [57], preview: true),
    Picture(name: "free-drag", keys: [50], held: [57, 17], preview: true),
]

/// Opens the real grid on fake keyboards and keeps what it would draw.
func saveOverlayCommands(to folder: String) -> Int32 {
    do {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let keyboard = try FakeKeyboard()
        let preference = WindowsPointerActionsPreference(savedOn: true, save: { _ in true }, show: { _ in })
        let fixture = try Fixture(pointerActions: preference, legacy: true)
        defer { fixture.end(); keyboard.unplug() }
        var preview = false
        for picture in pictures {
            if preview != picture.preview {
                fixture.onUI { $0.setPointerActionsEnabled(!picture.preview) }
                try wait(3, "preview to start") { fixture.phase == .ready }
                preview = picture.preview
            }
            fixture.clearCaught()
            try fixture.openGrid(keyboard)
            for key in picture.keys { keyboard.tap(key) }
            for key in picture.held { keyboard.set(key, true); usleep(30_000) }
            usleep(300_000)
            let commands = fixture.overlay.current
            try require(!commands.isEmpty, "missing \(picture.name) overlay")
            if picture.name == "drag-held" {
                try require(fixture.down == ["button 272"], "no held drag")
            }
            let origin = commands.contains { if case .pendingDragOrigin = $0 { true } else { false } }
            try require(origin == (picture.name == "free-drag"), "unexpected drag marker for \(picture.name)")
            try JSONEncoder().encode(commands).write(to: URL(fileURLWithPath: "\(folder)/\(picture.name).json"))
            report(picture.name, "saved", "\(commands.count) drawing commands")
            for key in picture.held.reversed() { keyboard.set(key, false); usleep(30_000) }
            if picture.name == "drag-held" {
                try saveDrag(fixture, keyboard, to: folder)
            } else {
                keyboard.tap(1)
            }
            try fixture.waitClosed()
            usleep(100_000)
            try require(fixture.down.isEmpty && (!preview || fixture.sent.isEmpty), "unexpected output after \(picture.name)")
        }
        return 0
    } catch {
        report("commands", "FAILED", "\(error)")
        return 1
    }
}

/// Save only the synthetic mouse frames caught by Fixture, while the
/// fake keyboard selects a second point on the right and drops on the
/// left. A separate private KWin can exercise GTK with that exact path.
private func saveDrag(_ fixture: Fixture, _ keyboard: FakeKeyboard, to folder: String) throws {
    for row: UInt16 in [32, 17] {
        for key in [row, row == 32 ? 17 : 31, 32] { keyboard.tap(key) }
        try wait(2, "the held item to arrive") {
            guard fixture.overlay.says("Held"), let (x, y) = fixture.caught.last?.absolute else { return false }
            return row == 32 ? (x > 45_000 && y > 8_000) : (x < 8_000 && y > 44_000)
        }
        try require(fixture.down == ["button 272"], "drag released before drop")
    }
    keyboard.tap(22)
    try wait(2, "drop") { fixture.sent.last == "button 272 up" }
    let lines = try fixture.caught.map { event in
        if let (x, y) = event.absolute { return "move \(x) \(y)" }
        if event.text == "button 272 down" { return "down" }
        if event.text == "button 272 up" { return "up" }
        throw Failed("unexpected drag event")
    }
    try require(lines.filter { !$0.hasPrefix("move ") } == ["down", "up"], "unbalanced drag")
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: folder + "/drag.txt"))
}

/// Shows saved drawings on the compositor of WAYLAND_DISPLAY, one per line
/// read from standard input. Meant for a nested KWin.
func showOverlayCommands(from folder: String) -> Int32 {
    do {
        let compositor = try LinuxCompositor()
        guard let output = compositor.layout?.monitors.first?.deviceName else { throw Failed("no usable output") }
        for picture in pictures {
            let data = try Data(contentsOf: URL(fileURLWithPath: "\(folder)/\(picture.name).json"))
            let commands = try JSONDecoder().decode([WindowsDrawCommand].self, from: data)
            var times: [String] = []
            for _ in 0..<3 {
                try require(compositor.show(on: output, commands: commands), "the overlay was not shown")
                let facts = compositor.facts
                times.append(String(format: "%.1f+%.1f", facts.drawMilliseconds, facts.commitMilliseconds))
            }
            let facts = compositor.facts
            _ = renderLinuxOverlay(commands, width: facts.bufferWidth, height: facts.bufferHeight,
                                   png: "\(folder)/\(picture.name).direct.png")
            report(picture.name, "shown", "buffer \(facts.bufferWidth)x\(facts.bufferHeight) on surface \(facts.surfaceWidth)x\(facts.surfaceHeight), compositor scale \(facts.preferredScale), draw+commit ms \(times.joined(separator: " "))")
            _ = readLine()
        }
        try require(compositor.hide() && compositor.overlayCount == 0, "the overlay was not confirmed gone")
        report("hide", "passed", "confirmed by the compositor")
        _ = readLine()
        return 0
    } catch {
        report("overlay", "FAILED", "\(error)")
        return 1
    }
}

func serviceOverlay(_ source: LinuxUIThread.Source, for milliseconds: UInt64) throws {
    let end = nowNanoseconds() + milliseconds * 1_000_000
    while true {
        try require(source.process(), "lost compositor")
        let wait = source.wait()
        let now = nowNanoseconds()
        if now >= end { return }
        let until = min(wait.deadline, end / 1_000)
        var fd = pollfd(fd: wait.descriptors[0].0, events: Int16(POLLIN), revents: 0)
        let timeout = max(0, Int64(until) - Int64(now / 1_000))
        _ = poll(&fd, 1, Int32(timeout / 1_000 + 1))
    }
}

/// Replay the same grid and its first selection as the static pictures.
/// Block at each checkpoint so the compositor capture sees a known frame.
func checkGridOpenings(from folder: String) -> Int32 {
    guard ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true
    else { report("Opening", "skipped", "needs the isolated overlay-pictures.sh desktop"); return 3 }
    do {
        func load(_ name: String) throws -> [WindowsDrawCommand] {
            let data = try Data(contentsOf: URL(fileURLWithPath: "\(folder)/\(name).json"))
            return try JSONDecoder().decode([WindowsDrawCommand].self, from: data)
        }
        var grid = try load("grid")
        let selection = try load("row-chosen")
        let cell = try load("cell-chosen")
        guard case .gridOpening(let field, let columns, let rows, .current, 600, let scale, let expansion?) = grid.last
        else { throw Failed("the default grid did not request its opening") }
        let current = grid
        let compositor = try LinuxCompositor()
        guard let output = compositor.layout?.monitors.first?.deviceName else { throw Failed("no usable output") }
        let source = compositor.source(onLost: {})
        func show(_ commands: [WindowsDrawCommand]) throws {
            try require(compositor.show(on: output, commands: commands, animate: true), "show failed")
        }
        func checkpoint(_ name: String) throws {
            report(name, "shown", "\(compositor.facts.animationFrames) animation frames")
            try require(readLine() != nil, "capture stopped")
        }
        for style in GridOpeningStyle.allCases {
            let buckets = style == .renderBuckets2D
            grid[grid.count - 1] = .gridOpening(field: field, columns: columns, rows: rows,
                style: style, milliseconds: buckets ? 700 : 600, startScale: buckets ? 1 : scale,
                expansion: buckets ? nil : expansion)
            try show(grid)
            let first = compositor.facts
            try require(first.isOpening && source.wait().deadline != .max, "no opening")
            let timing = String(format: "initial draw %.1f ms, prepare and commit %.1f ms",
                                first.drawMilliseconds, first.commitMilliseconds)
            FileHandle.standardError.write(Data("\(style.rawValue) — \(timing)\n".utf8))
            try serviceOverlay(source, for: buckets ? 300 : 225)
            let live = compositor.facts
            try require(live.isOpening && live.animationFrames >= 2,
                        "\(style.rawValue) stopped after \(live.animationFrames) frames, active \(live.isOpening)")
            try checkpoint(buckets ? "buckets-opening" : "current-opening")
            try serviceOverlay(source, for: 740)
            try require(!compositor.facts.isOpening && source.wait().deadline == .max, "effect still running")
            try checkpoint(buckets ? "buckets-settled" : "current-settled")
            try require(compositor.hide(), "hide after opening")
        }
        // An unresponsive compositor must not leave the first dimmed frame up.
        try show(grid)
        try require(compositor.facts.isOpening, "no initial frame")
        usleep(750_000)
        try require(source.process() && !compositor.facts.isOpening, "late frame did not settle")
        try checkpoint("opening-delayed")
        try require(compositor.hide(), "hide after late frame")
        try show(current)
        try serviceOverlay(source, for: 65)
        try show(selection)
        try require(!compositor.facts.isOpening && compositor.facts.isSelecting, "selection did not replace opening")
        try checkpoint("selection-enter")
        try serviceOverlay(source, for: 260)
        try require(!compositor.facts.isSelecting && source.wait().deadline == .max, "selection kept animating")
        try checkpoint("opening-selected")
        try show(cell)
        try serviceOverlay(source, for: 70)
        try require(compositor.facts.isSelecting && compositor.facts.animationFrames >= 2, "no cell pulse")
        try checkpoint("selection-pulse")
        try show(cell)
        try require(!compositor.facts.isSelecting && source.wait().deadline == .max, "same cell restarted pulse")
        try serviceOverlay(source, for: 260)
        try checkpoint("selection-settled")
        let instant = selection.filter { if case .selectionFeedback = $0 { false } else { true } }
        try show(instant)
        try require(!compositor.facts.isSelecting && source.wait().deadline == .max, "instant selection animated")
        try checkpoint("selection-instant")
        try require(compositor.hide(), "hide selection")
        try show(current)
        try require(compositor.hide() && source.wait().deadline == .max, "hide did not cancel opening")
        try serviceOverlay(source, for: 750)
        try require(compositor.overlayCount == 0, "stale animation restored overlay")
        // KWin can retain a just-hidden grid while another one opens. The
        // final frame must remain available whether an effect fits or not.
        for index in 0..<12 {
            try show(index % 2 == 0 ? current : grid)
            if index % 4 < 2 { try show(selection) }
            try require(compositor.hide() && source.wait().deadline == .max, "stale frame after reopen \(index)")
        }
        try serviceOverlay(source, for: 750)
        try require(compositor.overlayCount == 0, "rapid reopen retained a surface")
        try checkpoint("opening-hidden")
        return 0
    } catch {
        report("Opening", "FAILED", "\(error)")
        return 1
    }
}
