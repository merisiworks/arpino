import ArpinoCore
import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import Foundation

/// Exercise the same public frames and Cairo/Pango path as the listener
/// without opening a desktop, a camera, or an input device.
func publicOverlayPictures(in directory: String) -> Int32 {
    do {
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let settings = LinuxProfile.defaults
        let theme = VisualTheme(settings.appearance, macOS: .init())
        let display = DisplayDescriptor(id: 1, frame: .init(x: 0, y: 0, width: 1280, height: 800))
        let full = OverlayGeometry(display: display)
        var grid = GridEngine(keyMatrix: settings.runtime.gridKeys)
        func picture(_ name: String, _ frame: OverlayFrame) throws {
            let display = frame.geometry.display
            let width = Int(display.frame.width * display.scaleFactor)
            let height = Int(display.frame.height * display.scaleFactor)
            let commands = LinuxCoreDrawList.commands(for: frame)
            let path = out.appendingPathComponent("public-" + name + ".png")
            try require(!commands.isEmpty, "empty \(name) display")
            try require(renderLinuxOverlay(commands, width: width, height: height, png: path.path),
                        "cannot render \(name)")
            report(name, "saved", "\(commands.count) operations at \(width) × \(height)")
        }
        func frame(_ target: OverlayGeometry? = nil) -> OverlayFrame {
            var f = OverlayFrame(presentationGeneration: 1, theme: theme, geometry: target ?? full, grid: grid.snapshot)
            f.clicksAreOn = true
            return f
        }
        try picture("grid", frame())
        var preview = frame()
        preview.clicksAreOn = false
        try picture("preview", preview)
        let small = OverlayGeometry(display: .init(id: 1, frame: .init(x: 0, y: 0, width: 800, height: 480)))
        try picture("compact", frame(small))
        let scaled = OverlayGeometry(display: .init(id: 1, frame: .init(x: -1024, y: 0, width: 1024, height: 720),
                                                    scaleFactor: 1.5))
        var high = frame(scaled)
        high.theme = .init(settings.appearance, macOS: .init(highContrast: true))
        try picture("contrast", high)
        var quick = frame()
        quick.quickMode = .init(statusFragments: [.state("Quick Mode"), .instruction("Type a label · / to search")],
                                 hints: [
                                    .init(text: "A", position: .init(x: 0.4, y: 0.36), selected: false),
                                    .init(text: "AS", position: .init(x: 0.44, y: 0.5), selected: true,
                                          control: .init(frame: .init(x: 0.5, y: 0.48, width: 0.07, height: 0.04),
                                                         point: .init(x: 0.535, y: 0.5))),
                                    .init(text: "W", position: .init(x: 0.35, y: 0.55), selected: false, size: .small)
                                 ])
        try picture("quick", quick)
        var free = frame()
        var held = FreeModeHeldKeys()
        held.heldButton = .primary
        free.freeMode = .init(held, origin: .init(x: 0.55, y: 0.4), keyHint: "WASD to move")
        try picture("holding", free)
        _ = grid.handle(.toggleContinuousGrid)
        try picture("continuous", frame())
        _ = grid.handle(.toggleContinuousGrid)
        for (key, name) in [("W", "row"), ("L", "cell"), ("J", "target")] {
            let next = grid.handle(.selectionKey(key))
            try require(next.accepted, "default key \(key)")
            try picture(name, frame())
        }
        return 0
    } catch {
        report("public overlay", "FAILED", String(describing: error))
        return 1
    }
}

/// Commits the production path only inside scripts/linux/nested-kwin.sh.
/// No input or capture permission is needed.
func checkPublicSurfaces() -> Int32 {
    guard ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true
    else { report("Public surfaces", "skipped", "requires a private compositor"); return 2 }
    do {
        let compositor = try LinuxCompositor()
        guard let entry = compositor.layout?.entries.first else { throw Failed("empty desktop") }
        let source = compositor.source(onLost: {})
        let settings = LinuxProfile.defaults
        let output = entry.output
        guard let display = LinuxCoreGeometry.displays([entry.monitor], generation: 1).displays.first
        else { throw Failed("invalid display") }
        let geometry = OverlayGeometry(display: display)
        var grid = GridEngine(keyMatrix: settings.runtime.gridKeys)
        var counter: UInt64 = 0
        func check(_ name: String, contrast: Bool = false, translucent: Bool? = nil, free: Bool = false) throws {
            counter += 1
            var look = settings.appearance
            if let translucent { look.isTranslucent = translucent }
            let theme = VisualTheme(look, macOS: .init(highContrast: contrast))
            var frame = OverlayFrame(presentationGeneration: counter, theme: theme, geometry: geometry,
                                     grid: grid.snapshot)
            if free { frame.freeMode = .init(.init(), origin: .init(x: 0.4, y: 0.5)) }
            let list = LinuxCoreDrawList.commands(for: frame, opening: counter == 1)
            try require(compositor.show(frame, on: entry.monitor, commands: list), "commit \(name)")
            let facts = compositor.facts
            let wantsBlur = translucent == true && !contrast && !free && frame.visiblePart != nil
            try require(facts.requestedBlur == (wantsBlur && facts.canBlur), "wrong effect for \(name)")
            try require(facts.surfaceWidth == Int(output.logicalWidth) && facts.surfaceHeight == Int(output.logicalHeight)
                        && compositor.overlayCount == 1, "incorrect surface geometry")
            report(name, "passed", "blur supported \(facts.canBlur), requested \(facts.requestedBlur)")
        }
        try check("preview")
        try require(compositor.facts.isOpening && !compositor.facts.isSelecting, "missing public grid opening")
        try serviceOverlay(source, for: 150)
        let moving = compositor.facts
        try require(moving.isOpening && moving.animationFrames >= 2, "opening did not advance")
        _ = grid.handle(.selectionKey("W"))
        try check("row")
        try require(!compositor.facts.isOpening && compositor.facts.isSelecting, "row did not interrupt opening")
        try serviceOverlay(source, for: 95)
        try require(compositor.facts.animationFrames > 0, "row did not pulse")
        _ = grid.handle(.selectionKey("L"))
        try check("cell")
        try require(compositor.facts.isSelecting && !compositor.facts.isOpening, "missing cell feedback")
        try serviceOverlay(source, for: 260)
        try require(!compositor.facts.isSelecting && source.wait().deadline == .max, "cell feedback did not settle")
        report("opening and selection", "passed", "a row and cell interrupted a moving grid")
        counter += 1
        let frame = OverlayFrame(presentationGeneration: counter, theme: .init(settings.appearance, macOS: .init()),
                                 geometry: geometry, grid: grid.snapshot)
        guard let plan = LinuxLoupePlan(frame, magnification: 1.5) else { throw Failed("missing loupe") }
        try require(compositor.showLoupe(frame, output: output.name, plan: plan, pixels: nil), "first loupe frame")
        // A synthetic crop exercises the real presentation path without screen access.
        let pixels = [UInt8](repeating: 0x62, count: 4 * Int(plan.source.width) * Int(plan.source.height))
        let shown = pixels.withUnsafeBufferPointer {
            compositor.showLoupe(frame, output: output.name, plan: plan, pixels: $0.baseAddress)
        }
        try require(shown && !compositor.facts.requestedBlur && compositor.overlayCount == 1, "wrong loupe surface")
        report("loupe", "passed", "one layer, unblurred source, synthetic pixels")
        try check("free", free: true)
        _ = grid.handle(.selectionKey("J"))
        try check("target")
        grid = GridEngine(keyMatrix: settings.runtime.gridKeys)
        try check("blur enabled", translucent: true)
        try check("blur disabled", translucent: false)
        try check("high contrast", contrast: true, translucent: true)
        try require(compositor.hide() && compositor.overlayCount == 0, "stale public overlay")
        return 0
    } catch {
        report("Public surfaces", "FAILED", String(describing: error))
        return 1
    }
}
