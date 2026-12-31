import ArpinoCore
import ArpinoLinuxLogic
import ArpinoLinuxNative
import Foundation

/// The private GTK and Firefox fixtures use real windows. Only the native
/// validation callbacks run. This process opens no keyboard or pointer device.
func checkPublicControls(_ step: String) -> Int32 {
    guard ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true,
          ["disable", "rename", "right-control", "firefox"].contains(step) else { return 3 }
    do {
        let compositor = try LinuxCompositor()
        guard let layout = compositor.layout else { throw Failed("missing outputs") }
        let cursor = try LinuxKWinCursor()
        defer { cursor.stop() }
        cursor.setNeeded(true)
        try require(cursor.position(within: 1) != nil, "missing cursor reading")
        let provider = LinuxWindowProvider(source: cursor.windows, layout: { layout }, now: { nowNanoseconds() })
        let targets = makeLinuxCoreTargets(windows: provider, monitors: { layout.monitors }, now: { nowNanoseconds() })
        let displays = LinuxCoreGeometry.displays(layout.monitors, generation: 1)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var window: (any RuntimeWindow)?
        let lookup = targets.acquire(in: displays, within: 1_000_000_000, invalidated: {}) { result in
            window = try? result.get()
            ready.signal()
        }
        defer { lookup.cancel() }
        guard ready.wait(timeout: .now() + 2) == .success, let window else { throw Failed("no front window") }
        defer { window.cancel() }
        nonisolated(unsafe) var result: RuntimeQuickModeDiscovery?
        targets.discover(sessionGeneration: 1, scope: window.geometry.display.frame, area: nil) {
            result = $0
            ready.signal()
        }
        defer { targets.cancel(sessionGeneration: 1) }
        guard ready.wait(timeout: .now() + 2) == .success, case .complete(let catalog) = result else {
            throw Failed("the front window did not provide a catalog")
        }
        if step == "firefox" {
            try checkFirefox(catalog, targets, window)
            return 0
        }
        guard catalog.candidates.count == 6, let first = catalog.candidates.first else {
            throw Failed("expected six usable controls in the private test window")
        }
        try require(first.role == .button && window.isOnTop(at: first.point), "incorrect first control")
        if step == "rename" {
            try require(catalog.names[first.token] == "First", "no button name for the name check")
        }
        let check = targets.checks(for: first)
        try require(check.look(.beforeTheMove, first.point) == .isThere && check.isCurrent(), "initial look failed")
        let point = first.point
        let cell = DesktopRect(x: point.x - 24, y: point.y - 8, width: 48, height: 16)
        nonisolated(unsafe) var response: GuidedTargetQueryOutcome?
        targets.propose(.init(attempt: 1, kind: .wholeCell, anchor: point, area: cell)) {
            response = $0
            ready.signal()
        }
        defer { targets.cancel(attempt: 1) }
        guard ready.wait(timeout: .now() + 1) == .success, case .found(let candidates, _) = response,
              let proposal = candidates.first, candidates.count == 1, proposal.target == point,
              proposal.controlFrame == first.frame else {
            throw Failed("guided target missed the button")
        }
        let guidance = targets.checks(for: proposal)
        try require(guidance.look(.beforeTheMove, point) == .isThere, "guided look failed")
        report("Public Quick Mode and Guided", "shown", "verified six controls and the full outline of the first button")
        guard readLine() == "changed" else { throw Failed("no change") }
        try require(check.look(.beforeThePress, point) == .hasChanged, "Quick Mode would click a changed button")
        if step != "rename" {
            try require(guidance.look(.beforeThePress, point) == .hasChanged, "Guided would click a disabled button")
        }
        try require(window.isCurrent, "a different window obscured the target check")
        report("Public Quick Mode and Guided", "passed", "refused the changed target (\(step))")
        return 0
    } catch {
        report("Public Quick Mode and Guided", "FAILED", String(describing: error))
        return 1
    }
}
