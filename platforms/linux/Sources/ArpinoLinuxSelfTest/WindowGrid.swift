import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Synchronization

private func testTheme() throws -> VisualTheme {
    guard let data = loadPackagedLinuxDefault(), let configuration = ConfigurationCompiler
        .compileCompleteDocument(ConfigurationDocument(data: data), requestedPlatform: .linux).normalizedConfiguration,
          case .success(let input) = configuration.appearanceInput(),
          let theme = WindowsEnvironmentBuilder.theme(
            generation: 1, input: input, systemAppearance: currentLinuxAppearance(), lastKnownGood: nil)
    else { throw Failed("cannot load the packaged theme") }
    return theme
}

/// The test fixture tells us the centre of the practice button relative to
/// the Qt window. Draw there and let the guide independently verify the mark.
func checkGuide() -> Int32 {
    guard ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true
    else { report("Getting Started", "skipped", "needs the isolated window-check.py desktop"); return 3 }
    do {
        let compositor = try LinuxCompositor()
        guard let layout = compositor.layout, layout.entries.count == 1, let entry = layout.entries.first
        else { throw Failed("no isolated screen") }
        let ui = LinuxUIThread()
        let guide = LinuxGettingStarted(ui: ui) { state in
            if state == .failed { ui.quit(exitCode: 1) }
            if state == .closed { ui.quit(exitCode: 0) }
        }
        guide.show()
        defer { guide.close() }
        guide.update(status: "Arpino is ready.", actions: false, bindings: nil)
        report("Getting Started", "shown", "waiting for the practice button")
        let activations = Mutex<[Int32]>([])
        let cursor = try LinuxKWinCursor(onFrontAppChange: { number in
            activations.withLock { $0.append(number) }
        })
        defer { cursor.stop() }
        cursor.setNeeded(true)
        let coordinates = readLine()?.split(separator: " ").compactMap { Double($0) }
        guard let coordinates, coordinates.count == 2, cursor.position(within: 1) != nil,
              cursor.windows.watch(1, changed: {}) != nil, let client = cursor.windows.client(1)
        else { throw Failed("missing guide geometry") }
        let screen = entry.output
        let inset = OverlayGeometry.fieldInset
        let mark = NormalizedGridPoint(
            x: (client.frame.x + coordinates[0] - Double(screen.logicalX) - inset) / (Double(screen.logicalWidth) - 2 * inset),
            y: (client.frame.y + coordinates[1] - Double(screen.logicalY) - inset) / (Double(screen.logicalHeight) - 2 * inset))
        let frame = OverlayFrame(presentationGeneration: 1, configurationGeneration: 1,
            displayGeneration: 1, desktopContextGeneration: 1, geometryGeneration: 1, capabilityGeneration: 1,
            scope: .pointerSelectedDisplay, displayID: WindowsDisplayMapper.displayID(deviceName: screen.name),
            displayViewport: .full, displayPosition: "", hasFullFieldBoundary: true, cells: [],
            presentationState: .targetPreview, reticle: mark, theme: try testTheme())
        let commands = WindowsOverlayDrawList.commands(for: frame, monitorPixelSize: (
            Int32(entry.monitor.monitorRect.width), Int32(entry.monitor.monitorRect.height)), scale: entry.scale)
        try require(compositor.show(on: screen.name, commands: commands), "no practice overlay")
        defer { _ = compositor.hide() }
        guard let x = Int32(exactly: (client.frame.x + coordinates[0]).rounded()),
              let y = Int32(exactly: (client.frame.y + coordinates[1]).rounded()),
              let practice = layout.pixel(atLogicalX: x, y: y)
        else { throw Failed("practice button is off screen") }
        activations.withLock { $0.removeAll() }
        try require(cursor.windows.focusTarget(at: practice, in: layout) != nil, "could not register the guide target")
        guide.presented(frame, layout: layout)
        try require(readLine() == "covered", "expected a temporary foreground window")
        try require(cursor.position(within: 1) != nil && activations.withLock { $0 == [0] },
                    "a different app covered the target without a focus warning")
        guide.presented(frame, layout: layout)
        guard readLine() == "uncovered", let number = cursor.windows.focusTarget(at: practice, in: layout)
        else { throw Failed("could not register the exposed target behind the foreground app") }
        report("Window focus", "targeted", "waiting for the guide to come forward")
        try require(readLine() == "again", "expected the guide to regain focus")
        try require(cursor.position(within: 1) != nil && activations.withLock { $0 == [0, number] },
                    "the focus report did not identify the expected window")
        guide.presented(frame, layout: layout)
        try require(readLine() == "hide" && compositor.hide(), "practice overlay did not close")
        guide.presented(nil, layout: layout)
        try require(ui.run() == 0, "guide exited with an error")
        report("Getting Started", "passed", "aim, covered target, return and close at scale \(entry.scale)")
        return 0
    } catch {
        report("Getting Started", "FAILED", "\(error)")
        return 1
    }
}

/// scripts/linux/window-check.py supplies a real window in its own virtual
/// compositor. No input device, simulated or otherwise, is opened here.
func checkWindowGrid(quick: Bool = false, qt: Bool = false, expectedOutput: String? = nil) -> Int32 {
    guard ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true
    else { report("Window Grid", "skipped", "needs the isolated window-check.py desktop"); return 3 }
    do {
        let compositor = try LinuxCompositor()
        guard let layout = compositor.layout, layout.entries.count == (expectedOutput == nil ? 1 : 2),
              let snapshot = WindowsDisplayMapper.snapshot(
                monitors: layout.monitors, generation: 1, desktopContextGeneration: 1)
        else { throw Failed("no isolated screen") }
        let cursor = try LinuxKWinCursor()
        defer { cursor.stop() }
        cursor.setNeeded(true)
        try require(cursor.position(within: 1) != nil, "no cursor reading")
        let provider = LinuxWindowProvider(source: cursor.windows, layout: { [weak compositor] in compositor?.layout },
                                           now: { nowNanoseconds() })
        compositor.onLayoutChange = { provider.displaysChanged() }
        let events = compositor.source(onLost: {})
        let read = DispatchSemaphore(value: 0), changed = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var window: (any RuntimeWindowSessionAuthorizing)?
        nonisolated(unsafe) var refusal: RuntimeWindowFailure?
        let task = provider.acquire(in: snapshot, invalidated: { changed.signal() }) { result in
            if case .available(let found) = result { window = found }
            if case .unavailable(let reason) = result { refusal = reason }
            read.signal()
        }
        defer { task.cancel() }
        try require(read.wait(timeout: .now() + 1) == .success, "KWin did not answer")
        if expectedOutput == "spanning" {
            try require(window == nil && refusal == .spanningDisplays && compositor.overlayCount == 0,
                        "expected a spanning-window refusal, got \(String(describing: refusal))")
            report("Window Grid", "passed", "a spanning window created no target or overlay")
            return 0
        }
        guard let session = window,
              case .resolved(let geometry) = session.geometryAuthority.resolve(in: snapshot, pointerLocation: nil),
              let entry = layout.entries.first(where: {
                  WindowsDisplayMapper.displayID(deviceName: $0.output.name) == geometry.display.id
              })
        else { throw Failed("KWin did not supply an active window") }
        try require(expectedOutput == nil || expectedOutput == entry.output.name, "wrong output \(entry.output.name)")
        let frame = geometry.targetFrame
        if qt {
            try checkQtControls(provider: provider, geometry: geometry)
            report("Qt Quick Mode", "passed", "only enabled controls, fresh hit tests at every label")
            return 0
        }
        let theme = try testTheme()
        let environment = RuntimeEnvironment(configurationGeneration: 1, displaySnapshot: snapshot,
            overlayGeometryAuthority: session.geometryAuthority,
            capability: CapabilitySnapshot(generation: 1, inputMonitoring: true, activeFiltering: true, pointerPosting: true),
            theme: theme)
        let engine = InteractionEngine(gridResolution: .activeWindow(targetFrame: frame, on: geometry.display))
        guard let grid = GridFrameFactory.makeGridFrame(presentationGeneration: 1, environment: environment,
            geometry: geometry, interaction: engine.snapshot) else { throw Failed("no grid") }
        let labels = quick ? try QuickCheck(provider: provider, geometry: geometry, fontSize: theme.fontSize) : nil
        defer { labels?.cancel() }
        let annotated = labels.map { grid.annotatingQuickMode($0.annotation) } ?? grid
        let commands = WindowsOverlayDrawList.commands(for: annotated, monitorPixelSize: (
            Int32(entry.monitor.monitorRect.width), Int32(entry.monitor.monitorRect.height)),
            scale: geometry.display.scaleFactor, supportsGridEffects: true)
        try require(compositor.show(on: entry.output.name, commands: commands), "no visible window grid")
        defer { _ = compositor.hide() }
        let center = labels?.point ?? DesktopPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        let verified = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var proof: (any RuntimeWindowSubmissionAuthorizing)?
        session.prepareSubmission(target: center) { proof = $0; verified.signal() }
        guard verified.wait(timeout: .now() + 1) == .success, let authorization = proof, authorization.isCurrent,
              let pixel = WindowsPixelTransform(monitor: entry.monitor)?.physicalPixel(forLogical: center),
              let point = layout.logicalPoint(of: pixel)
        else { throw Failed("the centre under the transparent layer was refused") }
        if let labels {
            try labels.checkChange { target, disable, range in
                try require(expectedOutput == "Virtual-1", "click requires the isolated dual display test")
                try checkVirtualClick(target, disable: disable, range: range, layout: layout, cursor: cursor,
                                      windows: provider, window: session)
            }
            try require(session.isCurrent, "a window change masked the control check")
            report("Quick Mode and Guided", "passed", "target checks and button name policy verified")
            return 0
        }
        guard let position = cursor.position(within: 0.1) else { throw Failed("cursor queries stopped") }
        // Keep the virtual pointer exactly where KWin started it. Test the
        // last-moment check with a stale reading, then with a fresh one.
        let destination = DesktopPoint(x: point.x, y: point.y)
        let expected = DesktopPoint(x: Double(position.x), y: Double(position.y))
        let stale = DesktopPoint(x: expected.x + 5, y: expected.y)
        try require(cursor.windows.check(1, at: destination, cursorAt: stale) == nil,
                    "the cursor moved but the check passed")
        let underCursor = cursor.windows.client(1)?.frame.contains(expected) == true
        let permitted = cursor.windows.check(1, at: destination, cursorAt: expected) != nil
        try require(permitted == underCursor, "last check disagreed with the cursor's window at \(expected)")
        report("Window Grid", "shown", "\(entry.output.name), window \(frame), scale \(entry.scale)")
        let end = nowNanoseconds() + 6_000_000_000
        while changed.wait(timeout: .now() + 0.01) != .success {
            try require(nowNanoseconds() < end && events.process(), "the change did not revoke the grid")
        }
        try require(!session.isCurrent && !authorization.isCurrent && !provider.isObserving, "stale authorization")
        try require(compositor.hide() && compositor.overlayCount == 0, "grid still visible")
        report("Window Grid", "passed", "window and point verified, change revoked the session")
        return 0
    } catch {
        report(qt ? "Qt Quick Mode" : quick ? "Quick Mode" : "Window Grid", "FAILED", "\(error)")
        return 1
    }
}
