import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// The window owner and its undecorated client area. Wayland applications
/// can report reliable control bounds relative to this origin.
public struct LinuxWindowClient: Sendable, Equatable {
    public let pid: Int32
    public let frame: DesktopRect
    /// The surface can extend beyond the client to draw a window shadow.
    public let bufferOrigin: DesktopPoint

    public init?(pid: Int32, frame: DesktopRect, bufferOrigin: DesktopPoint? = nil) {
        guard pid > 0, frame.isFiniteAndPositive, bufferOrigin?.isFinite != false else { return nil }
        self.pid = pid
        self.frame = frame
        self.bufferOrigin = bufferOrigin ?? DesktopPoint(x: frame.x, y: frame.y)
    }
}

/// The compositor retains the *object* that was active when watch began.
/// No caption, application name, window contents or global list crosses the bus.
public protocol LinuxWindowSource: AnyObject, Sendable {
    func watch(_ id: Int32, changed: @escaping @Sendable () -> Void) -> DesktopRect?
    /// The same window must be active and topmost. For the final press
    /// check, the pointer must also still be at the requested reading.
    func check(_ id: Int32, at point: DesktopPoint, cursorAt: DesktopPoint?) -> DesktopRect?
    func client(_ id: Int32) -> LinuxWindowClient?
    func unwatch(_ id: Int32)
}

public extension LinuxWindowSource {
    func client(_ id: Int32) -> LinuxWindowClient? { nil }
}

/// The counterpart of MacActiveWindowRuntimeAdapter. Queries run away from
/// the keyboard thread. Revoking the authority never waits for the compositor.
public final class LinuxWindowProvider: RuntimeActiveWindowProviding, @unchecked Sendable {
    private let source: any LinuxWindowSource
    private let layout: @Sendable () -> LinuxDisplayLayout?
    private let now: @Sendable () -> UInt64
    private let onEnd: @Sendable () -> Void
    private let worker = DispatchQueue(label: "works.merisi.arpino.window", qos: .userInitiated)
    private let lock = NSLock()
    private var serial: Int32 = 0
    private var current: WindowWatch?
    private var session: WindowSession?

    public init(
        source: any LinuxWindowSource, layout: @escaping @Sendable () -> LinuxDisplayLayout?,
        now: @escaping @Sendable () -> UInt64, onEnd: @escaping @Sendable () -> Void = {}
    ) {
        self.source = source
        self.layout = layout
        self.now = now
        self.onEnd = onEnd
    }

    /// Core is briefly Ready while the second tap waits for the window. The
    /// keyboards must stay with this session until it opens or is cancelled.
    public var isObserving: Bool { lock.withLock { current?.forGuidance == false } }

    /// A window may not move at all when a different output is rescaled.
    /// Retire pending lookups and proofs even if the old layout later returns.
    public func displaysChanged() { lock.withLock { current }?.revoke() }

    /// A discovery must stay bound to the exact window that opened Quick
    /// Mode, including when a different window has the same owner and size.
    func observedWindow(in scope: DesktopRect) -> LinuxObservedWindow? {
        guard let session = lock.withLock({ session }), !session.watch.forGuidance,
              scope == WindowsDisplayMapper.logicalFrame(of: session.geometry.entry.monitor)
        else { return nil }
        return clientWindow(session)
    }

    private func clientWindow(_ session: WindowSession) -> LinuxObservedWindow? {
        guard session.isCurrent, let client = source.client(session.watch.id),
              client.frame.x >= session.geometry.frame.x, client.frame.y >= session.geometry.frame.y,
              client.frame.maxX <= session.geometry.frame.maxX, client.frame.maxY <= session.geometry.frame.maxY
        else { return nil }
        return LinuxObservedWindow(geometry: session.geometry, client: client,
                                   current: { [weak session] in session?.isCurrent == true })
    }

    /// Display Grid has no native window lease of its own. Take a temporary
    /// one for the current suggestion only. In Window Grid borrow the actual
    /// grid's lease and never let a suggestion retire it. Called on the
    /// guidance queue, never from the keyboard or under Core's lock.
    func guidanceWindow(in scope: DesktopRect, within: Bool = false) -> LinuxGuidanceWindow? {
        worker.sync {
            let session: WindowSession
            if let grid = lock.withLock({ self.session }) {
                guard !grid.watch.forGuidance,
                      within ? scope.intersection(grid.geometry.targetFrame) != nil : scope == grid.geometry.targetFrame else { return nil }
                session = grid
            } else {
                guard let layout = layout(),
                      let snapshot = WindowsDisplayMapper.snapshot(
                        monitors: layout.monitors, generation: 1, desktopContextGeneration: 1),
                      let watch = lock.withLock({ () -> WindowWatch? in
                          guard current == nil else { return nil }
                          return startWatch(forGuidance: true, invalidated: {})
                      }) else { return nil }
                guard case .available = resolve(watch, in: snapshot),
                      let found = lock.withLock({ self.session }), found.watch === watch,
                      within ? scope.intersection(found.geometry.targetFrame) != nil :
                        scope == WindowsDisplayMapper.logicalFrame(of: found.geometry.entry.monitor)
                else { watch.cancel(); return nil }
                session = found
            }
            guard let window = clientWindow(session) else {
                if session.watch.forGuidance { session.cancel() }
                return nil
            }
            return LinuxGuidanceWindow(window: window, verify: { target in
                guard let point = session.geometry.destination(target) else { return false }
                return session.verify(point)
            }, arm: { session.watch.arm() }, finish: {
                if session.watch.forGuidance { session.cancel() }
            })
        }
    }

    // Under lock. KWin observes a single object, shared by all modes.
    private func startWatch(forGuidance: Bool, invalidated: @escaping @Sendable () -> Void) -> WindowWatch {
        serial = serial == .max ? 1 : serial + 1
        let watch = WindowWatch(id: serial, forGuidance: forGuidance, invalidated: invalidated) {
            [weak self] id in self?.end(id)
        }
        current = watch
        session = nil
        return watch
    }

    private func resolve(_ watch: WindowWatch, in snapshot: DesktopSpaceSnapshot) -> RuntimeWindowAcquisition {
        guard watch.isCurrent, let layout = layout(),
              let frame = source.watch(watch.id, changed: { [weak watch] in watch?.revoke() }),
              layout == self.layout() else { return .unavailable(.unavailable) }
        switch LinuxWindowGeometry.resolve(frame: frame, layout: layout, snapshot: snapshot, id: watch.id) {
        case .failure(let reason): return .unavailable(reason)
        case .available(let geometry):
            let window = WindowSession(watch: watch, geometry: geometry, source: source,
                                       layout: self.layout, now: now, worker: worker)
            return lock.withLock {
                guard current === watch else { return .unavailable(.changed) }
                session = window
                return .available(window)
            }
        }
    }

    public func acquire(
        in snapshot: DesktopSpaceSnapshot, invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (RuntimeWindowAcquisition) -> Void
    ) -> any RuntimeDeadlineCancellation {
        let (watch, previous) = lock.withLock {
            let previous = current
            return (startWatch(forGuidance: false, invalidated: invalidated), previous)
        }
        previous?.revoke()
        worker.async { [self, watch] in
            let result = resolve(watch, in: snapshot)
            if watch.isCurrent { completion(result) }
            if case .unavailable = result { watch.cancel() }
        }
        return watch
    }

    func acquireFront(
        monitors: [WindowsMonitorRecord], generation: UInt64, invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (LinuxFrontLease?, Bool) -> Void
    ) -> (any RuntimeDeadlineCancellation)? {
        guard let snapshot = WindowsDisplayMapper.snapshot(
            monitors: monitors, generation: generation, desktopContextGeneration: 1) else { return nil }
        return acquire(in: snapshot, invalidated: invalidated) { result in
            guard case .available(let acquired) = result, let window = acquired as? WindowSession else {
                if case .unavailable(.spanningDisplays) = result { completion(nil, true) }
                else { completion(nil, false) }
                return
            }
            completion(LinuxFrontLease(
                id: UInt64(window.watch.id), frame: window.geometry.targetFrame,
                current: { window.isCurrent }, check: { target in
                    guard let point = window.geometry.destination(target) else { return false }
                    return window.verify(point)
                }, cancel: { window.cancel() }), false)
        }
    }

    /// The shared pointer planner calls this after reading the cursor back,
    /// just before its final bounded authorization. A new popup over the
    /// destination must block even a press following a successful move.
    public func permitsPress(at pixel: WindowsPhysicalPixel) -> Bool {
        let (watch, window) = lock.withLock { (current, session) }
        // A lookup for a suggestion can still be on the wire when a user
        // refines the cell or leaves Guided. It has no claim on an ordinary
        // Display Grid click until a suggestion is actually confirmed.
        guard let watch, watch.requiresPressCheck else { return true }
        guard let window, let destination = window.geometry.destination(pixel) else { return false }
        let expected = DesktopPoint(x: destination.x.rounded(), y: destination.y.rounded())
        return window.verify(destination, cursorAt: expected)
    }

    private func end(_ id: Int32) {
        let ended = lock.withLock {
            guard current?.id == id else { return false }
            let ownedKeyboard = current?.forGuidance == false
            current = nil
            session = nil
            return ownedKeyboard
        }
        worker.async { [source] in source.unwatch(id) }
        if ended { onEnd() }
    }
}

struct LinuxFrontLease: Sendable {
    let id: UInt64
    let frame: DesktopRect
    let current: @Sendable () -> Bool
    let check: @Sendable (DesktopPoint) -> Bool
    let cancel: @Sendable () -> Void
}

struct LinuxGuidanceWindow: Sendable {
    let window: LinuxObservedWindow
    let verify: @Sendable (DesktopPoint) -> Bool
    let arm: @Sendable () -> Bool
    let finish: @Sendable () -> Void
}

private final class WindowWatch: RuntimeDeadlineCancellation, @unchecked Sendable {
    let id: Int32
    let forGuidance: Bool
    private let lock = NSLock()
    private var live = true
    private var confirmed = false
    private let invalidated: @Sendable () -> Void
    private let end: @Sendable (Int32) -> Void

    init(id: Int32, forGuidance: Bool, invalidated: @escaping @Sendable () -> Void, end: @escaping @Sendable (Int32) -> Void) {
        self.id = id
        self.forGuidance = forGuidance
        self.invalidated = invalidated
        self.end = end
    }

    var isCurrent: Bool { lock.withLock { live } }
    var requiresPressCheck: Bool { !forGuidance || lock.withLock { confirmed } }
    func arm() -> Bool { lock.withLock { confirmed = live; return live } }
    func cancel() { finish(notify: false) }
    func revoke() { finish(notify: true) }

    private func finish(notify: Bool) {
        let wasLive = lock.withLock { defer { live = false }; return live }
        guard wasLive else { return }
        end(id)
        // Never enter Core on the cursor thread. Core itself can be waiting
        // for a cursor reading while it holds its lock.
        if notify { DispatchQueue.global(qos: .userInitiated).async(execute: invalidated) }
    }
}

private final class WindowSession: RuntimeWindowSessionAuthorizing, @unchecked Sendable {
    let watch: WindowWatch
    let geometry: LinuxWindowGeometry
    private let source: any LinuxWindowSource
    private let layout: @Sendable () -> LinuxDisplayLayout?
    private let now: @Sendable () -> UInt64
    private let worker: DispatchQueue
    private var proof: WindowProof? // worker only

    init(watch: WindowWatch, geometry: LinuxWindowGeometry, source: any LinuxWindowSource,
         layout: @escaping @Sendable () -> LinuxDisplayLayout?, now: @escaping @Sendable () -> UInt64,
         worker: DispatchQueue) {
        self.watch = watch
        self.geometry = geometry
        self.source = source
        self.layout = layout
        self.now = now
        self.worker = worker
    }

    var geometryAuthority: OverlayGeometryAuthority { geometry.authority }
    var isCurrent: Bool { watch.isCurrent && layout() == geometry.layout }
    func cancel() { watch.cancel() }

    func verify(_ point: DesktopPoint, cursorAt: DesktopPoint? = nil) -> Bool {
        guard isCurrent, source.check(watch.id, at: point, cursorAt: cursorAt) == geometry.frame,
              isCurrent else {
            watch.revoke()
            return false
        }
        return true
    }

    func prepareSubmission(
        target: DesktopPoint, completion: @escaping @Sendable ((any RuntimeWindowSubmissionAuthorizing)?) -> Void
    ) {
        let start = now()
        worker.async { [self] in
            proof?.invalidate()
            guard let point = geometry.destination(target), verify(point) else { completion(nil); return }
            let next = WindowProof(session: self, start: start, now: now)
            proof = next
            completion(next.isCurrent ? next : nil)
        }
    }
}

private final class WindowProof: RuntimeWindowSubmissionAuthorizing, @unchecked Sendable {
    private weak var session: WindowSession?
    private let start: UInt64
    private let now: @Sendable () -> UInt64
    private let lock = NSLock()
    private var live = true

    init(session: WindowSession, start: UInt64, now: @escaping @Sendable () -> UInt64) {
        self.session = session
        self.start = start
        self.now = now
    }

    // Same 150 ms budget as MacRuntimeWindowSubmissionProof, including the read.
    var isCurrent: Bool {
        let time = now()
        return time >= start && time - start < 150_000_000 && lock.withLock { live } && session?.isCurrent == true
    }
    func invalidate() { lock.withLock { live = false } }
}
