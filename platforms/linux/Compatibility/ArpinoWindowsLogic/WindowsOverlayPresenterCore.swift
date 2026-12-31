import Foundation
import MerisiCore

// Every generation and outcome decision of the Windows overlay presenter.
// Windows is reached only through `WindowsOverlaySurfaces`, so this runs and
// is tested on any machine. Mac counterpart: `LiveOverlayPresenter.swift` and
// its `OverlayPresentationGenerationGate`.
//
// Mac presenter path (line)                                  -> here
//   gate.acceptsPresentation / invalidates / isCurrent* (11-36) -> `Gate`
//   present(_:completion:) (2194)                              -> `present(_:completion:)`
//   apply(_:) (2406) prepare, hide others, commit              -> `drawAndShow`
//   present, apply failed -> clearAllPresentation, unavailable (2231) -> `fail`
//   redrawPresentedFrame (2294) and its commit gate (2316)     -> `redrawPresentedFrame`
//   hide(generation:completion:) (2364)                        -> `hide(generation:completion:)`
//
// Where Windows differs, on purpose:
// - The Mac drops a present that a newer generation already replaced and
//   never calls its completion. Here every call completes exactly once,
//   because the runtime must not wait on a callback that never comes. A
//   replaced present completes `.unavailable` (the presentation enum has no
//   "superseded" case); the newer present owns the visible result.
// - The Mac compares a geometry stamp with the native display. Here the fresh
//   monitor record must equal the one used for the first draw, or a redraw is
//   refused: a moved or rescaled monitor needs a new present.
// - Practice stages and modal confirmation are not on Windows: `presentPractice`
//   keeps Core's default (unavailable), and a Dialog frame has no draw list.
//
// A frame that cannot be drawn (empty draw list: Dialog frames, a window
// spanning several displays, a zero-size monitor) is treated as the Mac treats
// a failed `apply`: every overlay window is hidden and the outcome is
// `.unavailable`. The runtime then fails safe instead of believing an
// invisible overlay is visible.

/// The Windows side of the presenter. Every member except `onUIThread` is
/// called on the UI thread only.
public struct WindowsOverlaySurfaces: Sendable {
    public var supportsGridEffects: Bool
    /// Runs work on the UI thread, in order. Returns false if it could not be queued.
    public var onUIThread: @Sendable (@escaping @Sendable () -> Void) -> Bool
    /// Monitors now, fresh.
    public var monitors: @Sendable () -> [WindowsMonitorRecord]
    /// Draws these commands on the window covering this monitor and shows it.
    /// True when the window is now visible with this content.
    public var show: @Sendable (_ displayID: UInt32, _ monitor: WindowsMonitorRecord, _ commands: [WindowsDrawCommand]) -> Bool
    /// Hides the windows of every display except this one. True only when each
    /// of them is confirmed not visible.
    public var hideOthers: @Sendable (_ keeping: UInt32) -> Bool
    /// Hides every overlay window. True only when every window that exists is
    /// confirmed not visible.
    public var hideAll: @Sendable () -> Bool
    /// Optional feedback for a getting-started guide. UI thread, after
    /// drawing or hiding. This cannot grant or delay input admission.
    public var onPresentation: (@Sendable (OverlayFrame?) -> Void)?

    public init(
        onUIThread: @escaping @Sendable (@escaping @Sendable () -> Void) -> Bool,
        monitors: @escaping @Sendable () -> [WindowsMonitorRecord],
        show: @escaping @Sendable (UInt32, WindowsMonitorRecord, [WindowsDrawCommand]) -> Bool,
        hideOthers: @escaping @Sendable (UInt32) -> Bool,
        hideAll: @escaping @Sendable () -> Bool,
        supportsGridEffects: Bool = false
    ) {
        self.supportsGridEffects = supportsGridEffects
        self.onUIThread = onUIThread
        self.monitors = monitors
        self.show = show
        self.hideOthers = hideOthers
        self.hideAll = hideAll
    }
}

public final class WindowsOverlayPresenterCore: OverlayPresenting, @unchecked Sendable {
    private let surfaces: WindowsOverlaySurfaces
    private let lock = NSLock()
    // Guarded by `lock`. Same meaning as the Mac gate.
    private var latestGeneration: UInt64 = 0
    private var invalidatedThrough: UInt64 = 0
    // The frame now visible and the monitor it was drawn for. Touched on the
    // UI thread only in practice, but read under the lock for simplicity.
    private var presented: (frame: OverlayFrame, monitor: WindowsMonitorRecord)?

    public init(surfaces: WindowsOverlaySurfaces) {
        self.surfaces = surfaces
    }

    // MARK: Gate

    private func acceptsPresentation(_ generation: UInt64) -> Bool {
        lock.withLock {
            guard generation > invalidatedThrough else { return false }
            latestGeneration = max(latestGeneration, generation)
            return true
        }
    }

    private func invalidate(_ generation: UInt64) {
        lock.withLock {
            invalidatedThrough = max(invalidatedThrough, generation)
            latestGeneration = max(latestGeneration, generation)
        }
    }

    private func isCurrentPresentation(_ generation: UInt64) -> Bool {
        lock.withLock { generation == latestGeneration && generation > invalidatedThrough }
    }

    private func isCurrentHide(_ generation: UInt64) -> Bool {
        lock.withLock { generation == latestGeneration && generation <= invalidatedThrough }
    }

    private func setPresented(_ value: (frame: OverlayFrame, monitor: WindowsMonitorRecord)?) {
        lock.withLock { presented = value }
    }

    private func currentPresented() -> (frame: OverlayFrame, monitor: WindowsMonitorRecord)? {
        lock.withLock { presented }
    }

    // MARK: Present

    public func present(
        _ frame: OverlayFrame,
        completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void
    ) {
        let generation = frame.presentationGeneration
        let once = Once(completion)
        // A hide already invalidated this generation: nothing may draw.
        guard acceptsPresentation(generation) else {
            once.call(.unavailable(generation: generation))
            return
        }
        let queued = surfaces.onUIThread { [self] in
            // A newer present or a hide arrived while this waited in the queue.
            guard isCurrentPresentation(generation) else {
                once.call(.unavailable(generation: generation))
                return
            }
            guard drawAndShow(frame) else {
                fail()
                once.call(.unavailable(generation: generation))
                return
            }
            // Superseded while drawing: the newer request owns the screen now.
            guard isCurrentPresentation(generation) else {
                once.call(.unavailable(generation: generation))
                return
            }
            once.call(.presented(generation: generation))
            if isCurrentPresentation(generation) { surfaces.onPresentation?(frame) }
        }
        if !queued { once.call(.unavailable(generation: generation)) }
    }

    /// UI thread. Draws on the frame's own display, then hides every other one.
    private func drawAndShow(_ frame: OverlayFrame) -> Bool {
        setPresented(nil)
        let generation = frame.presentationGeneration
        guard let monitor = monitor(for: frame.displayID) else { return false }
        let commands = commands(for: frame, on: monitor)
        // Nothing drawable: refuse, so no one trusts an invisible overlay.
        guard !commands.isEmpty else { return false }
        guard surfaces.show(frame.displayID, monitor, commands) else { return false }
        // One visible selected-display overlay is a shared rule.
        guard surfaces.hideOthers(frame.displayID) else { return false }
        if isCurrentPresentation(generation) { setPresented((frame, monitor)) }
        return true
    }

    private func monitor(for displayID: UInt32) -> WindowsMonitorRecord? {
        let matches = surfaces.monitors().filter {
            WindowsDisplayMapper.displayID(deviceName: $0.deviceName) == displayID
        }
        // Like the Mac's "uniquely matching" lookup: ambiguity is a miss.
        return matches.count == 1 ? matches[0] : nil
    }

    private func commands(
        for frame: OverlayFrame, on monitor: WindowsMonitorRecord
    ) -> [WindowsDrawCommand] {
        guard monitor.dpi > 0, monitor.monitorRect.hasPositiveSize,
              monitor.monitorRect.width <= Int64(Int32.max),
              monitor.monitorRect.height <= Int64(Int32.max)
        else { return [] }
        return WindowsOverlayDrawList.commands(
            for: frame,
            monitorPixelSize: (Int32(monitor.monitorRect.width), Int32(monitor.monitorRect.height)),
            scale: Double(monitor.dpi) / 96, supportsGridEffects: surfaces.supportsGridEffects)
    }

    /// UI thread. Mac `clearAllPresentation`: leave nothing visible.
    private func fail() {
        setPresented(nil)
        _ = surfaces.hideAll()
        surfaces.onPresentation?(nil)
    }

    // MARK: Redraw

    public func redrawPresentedFrame(
        generation: UInt64,
        authorizeCommit: @escaping OverlayRedrawCommitAuthorization,
        completion: @escaping @Sendable (OverlayRedrawOutcome) -> Void
    ) {
        let once = Once(completion)
        let queued = surfaces.onUIThread { [self] in
            var refusal = OverlayRedrawOutcome.unavailable(generation: generation)
            // All reads and the one native mutation sit inside the owner's gate.
            let committed = authorizeCommit {
                guard isCurrentPresentation(generation) else {
                    refusal = .superseded(generation: generation)
                    return false
                }
                guard let shown = currentPresented(),
                      shown.frame.presentationGeneration == generation,
                      let monitor = monitor(for: shown.frame.displayID),
                      monitor == shown.monitor
                else { return false }
                let commands = commands(for: shown.frame, on: monitor)
                guard !commands.isEmpty else { return false }
                let redrawn = surfaces.show(shown.frame.displayID, monitor, commands)
                // A hide or newer present during the draw wins; never report the old frame.
                guard isCurrentPresentation(generation) else {
                    refusal = .superseded(generation: generation)
                    return false
                }
                return redrawn
            }
            switch committed {
            case nil: once.call(.superseded(generation: generation))
            case false?: once.call(refusal)
            case true?: once.call(.redrawn(generation: generation))
            }
        }
        if !queued { once.call(.unavailable(generation: generation)) }
    }

    // MARK: Hide

    public func hide(generation: UInt64) {
        hide(generation: generation) { _ in }
    }

    public func hide(
        generation: UInt64,
        completion: @escaping @Sendable (OverlayHideOutcome) -> Void
    ) {
        let once = Once(completion)
        // Before any queued work, so a waiting present of this or an older
        // generation can no longer draw after this hide.
        invalidate(generation)
        let queued = surfaces.onUIThread { [self] in
            guard isCurrentHide(generation) else {
                once.call(.superseded(generation: generation))
                return
            }
            let confirmed = surfaces.hideAll()
            setPresented(nil)
            if !isCurrentHide(generation) {
                once.call(.superseded(generation: generation))
            } else if confirmed {
                once.call(.hidden(generation: generation))
                if isCurrentHide(generation) { surfaces.onPresentation?(nil) }
            } else {
                once.call(.unavailable(generation: generation))
            }
        }
        if !queued { once.call(.unavailable(generation: generation)) }
    }

    /// Calls its completion at most once, from whichever path gets there first.
    private final class Once<Outcome>: @unchecked Sendable {
        private let lock = NSLock()
        private var completion: (@Sendable (Outcome) -> Void)?
        init(_ completion: @escaping @Sendable (Outcome) -> Void) { self.completion = completion }
        func call(_ outcome: Outcome) {
            let run = lock.withLock { () -> (@Sendable (Outcome) -> Void)? in
                defer { completion = nil }
                return completion
            }
            run?(outcome)
        }
    }
}
