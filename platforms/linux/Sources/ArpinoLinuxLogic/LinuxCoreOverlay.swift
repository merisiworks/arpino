import ArpinoCore
import ArpinoWindowsLogic
import Foundation

/// Only the most recent generation may become visible. The UI callback
/// acknowledges a frame after Wayland has accepted the complete draw list.
public final class LinuxCoreOverlay: OverlayPresenting, @unchecked Sendable {
    public typealias Draw = @Sendable (OverlayFrame, WindowsMonitorRecord, [WindowsDrawCommand]) -> Bool
    private let draw: Draw
    private let surfaces: WindowsOverlaySurfaces
    private let shown: @Sendable (OverlayFrame?) -> Void
    private let lock = NSLock()
    private var latest: UInt64 = 0
    private var hiddenThrough: UInt64 = 0
    private var notice: UInt64 = 0
    private var noticeVisible = false
    private var previous: OverlayFrame? // UI thread only

    public init(surfaces: WindowsOverlaySurfaces, draw: Draw? = nil,
                shown: @escaping @Sendable (OverlayFrame?) -> Void = { _ in }) {
        self.surfaces = surfaces
        self.draw = draw ?? { frame, monitor, list in surfaces.show(frame.geometry.display.id, monitor, list) }
        self.shown = shown
    }

    private func current(_ generation: UInt64) -> Bool {
        lock.withLock { generation == latest && generation > hiddenThrough }
    }

    public func present(_ frame: OverlayFrame, completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void) {
        let generation = frame.presentationGeneration
        let accepted = lock.withLock {
            guard generation > hiddenThrough, generation >= latest else { return false }
            latest = generation
            return true
        }
        guard accepted, surfaces.onUIThread({ [self] in
            guard current(generation) else { completion(.unavailable(generation: generation)); return }
            noticeVisible = false
            let display = frame.geometry.display, monitors = surfaces.monitors()
            guard let monitor = monitors.first(where: { WindowsDisplayMapper.displayID(deviceName: $0.deviceName) == display.id }),
                  LinuxCoreGeometry.displays(monitors, generation: 1).displays.contains(display),
                  frame.quickMode?.mayBeShown != false else {
                clear()
                completion(.unavailable(generation: generation))
                return
            }
            let opening = previous?.geometry != frame.geometry || previous?.stage != .fullGrid
            let list = LinuxCoreDrawList.commands(for: frame, opening: opening && surfaces.supportsGridEffects)
            guard !list.isEmpty, current(generation), frame.quickMode?.mayBeShown != false,
                  surfaces.hideOthers(display.id), draw(frame, monitor, list) else {
                clear()
                completion(.unavailable(generation: generation))
                return
            }
            guard current(generation), frame.quickMode?.mayBeShown != false else {
                clear()
                completion(.unavailable(generation: generation))
                return
            }
            previous = frame
            shown(frame)
            completion(.presented(generation: generation))
        }) else { completion(.unavailable(generation: generation)); return }
    }

    public func hide(generation: UInt64) {
        lock.withLock { hiddenThrough = max(hiddenThrough, generation) }
        _ = surfaces.onUIThread { [self] in
            guard lock.withLock({ latest <= hiddenThrough }) else { return }
            clear()
        }
    }

    // Closing notices use the same click-through surface, but never enter
    // the runtime's presentation or input handshake. UI thread only.
    func showNotice(_ text: String, near pixel: WindowsPhysicalPixel, theme: VisualTheme,
                    schedule: @escaping @Sendable (UInt64, @escaping @Sendable () -> Void) -> Void) {
        dismissNotice()
        let monitors = surfaces.monitors()
        guard previous == nil, lock.withLock({ latest <= hiddenThrough }),
              let id = WindowsDisplayMapper.displayID(containingPixel: pixel, monitors: monitors),
              let monitor = monitors.first(where: { WindowsDisplayMapper.displayID(deviceName: $0.deviceName) == id })
        else { return }
        let commands = LinuxClosingNotice.draw(text, near: pixel, on: monitor, theme: theme)
        guard !commands.isEmpty, surfaces.hideOthers(id), surfaces.show(id, monitor, commands) else { return }
        noticeVisible = true
        notice &+= 1
        let serial = notice
        schedule(2_000_000_000) { [weak self] in
            guard let self, self.notice == serial else { return }
            self.dismissNotice()
        }
    }

    func dismissNotice() {
        guard noticeVisible else { return }
        noticeVisible = false
        _ = surfaces.hideAll()
    }

    private func clear() {
        noticeVisible = false
        _ = surfaces.hideAll()
        previous = nil
        shown(nil)
    }
}

/// A narrow handoff to Getting Started. Never send the overlay itself,
/// control names, search text, or raw keys to a separate process.
public enum LinuxGuidePreview: Sendable {
    case hidden, other, grid
    case mark(display: UInt32, x: Double, y: Double)

    public init(_ frame: OverlayFrame?) {
        guard let frame else { self = .hidden; return }
        guard frame.geometry.scope == .display, frame.quickMode == nil, frame.freeMode == nil else {
            self = .other
            return
        }
        guard let point = frame.guidance?.proposedPoint ?? (frame.stage == .resolved ? frame.reticle : nil)
        else { self = .grid; return }
        self = .mark(display: frame.geometry.display.id, x: point.x, y: point.y)
    }
}
