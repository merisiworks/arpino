import Foundation
import MerisiCore

/// One request per Quick session, scoped to the compositor's current object.
/// Cancellation never waits for a D-Bus call. A later request supersedes all
/// outstanding discovery, confirmation and pointer proofs of the earlier one.
public final class LinuxQuickModeProvider: RuntimeQuickModeProviding, @unchecked Sendable {
    public let supportsExtendedSelection: Bool
    public typealias Connect = @Sendable (_ pid: Int32, _ deadline: UInt64) -> (any LinuxAccessibleApplication)?
    private let windows: LinuxWindowProvider
    private let connect: Connect
    private let now: @Sendable () -> UInt64
    private let queue = DispatchQueue(label: "works.merisi.arpino.quick", qos: .userInitiated)
    private let lock = NSLock()
    private var lastGeneration: UInt64 = 0
    private var current: Discovery?

    public init(windows: LinuxWindowProvider, now: @escaping @Sendable () -> UInt64,
                supportsExtendedSelection: Bool = false, connect: @escaping Connect) {
        self.windows = windows
        self.now = now
        self.supportsExtendedSelection = supportsExtendedSelection
        self.connect = connect
    }

    public func discover(sessionGeneration: UInt64, scope: DesktopRect,
                         completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void) {
        discover(sessionGeneration: sessionGeneration, scope: scope, area: nil, onLabels: { _ in },
                 completion: completion)
    }

    public func discover(sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
                         onLabels: @escaping @Sendable (QuickModeCatalogRequest) -> Void,
                         completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void) {
        let deadline = LinuxControlReader.deadline(from: now(), budget: 650_000_000)
        guard let window = windows.observedWindow(in: scope) else { completion(.unavailable); return }
        let task = Discovery(generation: sessionGeneration, window: window)
        let started = lock.withLock {
            guard sessionGeneration > lastGeneration else { return false }
            lastGeneration = sessionGeneration
            current?.cancel()
            current = task
            return true
        }
        guard started else { completion(.cancelled); return }
        queue.async { [connect, now] in
            guard task.isCurrent else { completion(.cancelled); return }
            guard now() < deadline else { completion(.timedOut); return }
            guard let app = connect(window.client.pid, deadline) else { completion(.unavailable); return }
            let reader = LinuxControlReader(app: app, window: window, now: now)
            do {
                let catalog = try reader.discover(generation: sessionGeneration, area: area, deadline: deadline,
                                                  current: { task.isCurrent })
                guard task.isCurrent else { completion(.cancelled); return }
                guard !catalog.controls.isEmpty else { completion(.empty); return }
                let request = QuickModeCatalogRequest(
                    sessionGeneration: sessionGeneration, requestGeneration: sessionGeneration,
                    scope: window.geometry.targetFrame, candidates: catalog.controls.map(\.candidate), isComplete: true)
                var names = [TargetCandidateToken: String]()
                if catalog.canSearch {
                    onLabels(request)
                    let start = now()
                    if start < deadline, deadline - start > 20_000_000 {
                        let until = min(deadline - 20_000_000,
                                        LinuxControlReader.deadline(from: start, budget: 80_000_000))
                        names = reader.buttonNames(catalog, deadline: until, current: { task.isCurrent })
                    }
                }
                guard task.isCurrent else { completion(.cancelled); return }
                guard now() < deadline else { completion(.timedOut); return }
                task.contents = (reader, catalog, names)
                completion(.complete(RuntimeQuickModeCatalog(identity: task.identity, request: request.withNames(names))))
            } catch LinuxControlReadError.overflow { completion(.overflow) }
              catch LinuxControlReadError.incomplete { completion(.incomplete) }
              catch LinuxControlReadError.cancelled { completion(.cancelled) }
              catch LinuxControlReadError.timedOut { completion(.timedOut) }
              catch { completion(now() >= deadline ? .timedOut : .unavailable) }
        }
    }

    public func confirm(catalogIdentity: UUID, hint: QuickModeHint,
                        completion: @escaping @Sendable (RuntimeQuickModeConfirmation) -> Void) {
        let deadline = LinuxControlReader.deadline(from: now(), budget: 150_000_000)
        guard let task = lock.withLock({ current }), task.identity == catalogIdentity,
              let number = task.beginConfirmation() else { completion(.changed); return }
        queue.async { [now] in
            guard task.permits(number), let (reader, catalog, names) = task.contents,
                  let control = catalog.controls.first(where: { $0.candidate == hint.candidate }),
                  control.point == hint.advisoryActionPoint else { completion(.changed); return }
            let expected = names[control.candidate.token]
            let valid: @Sendable () -> Bool = { task.permits(number) && now() < deadline }
            let verify: @Sendable () -> Bool = {
                valid() && reader.verify(control, root: catalog.root, deadline: deadline,
                                         expectedName: expected, current: valid) && valid()
            }
            guard verify() else { completion(.changed); return }
            completion(.confirmed(RuntimeQuickModeConfirmedTarget(
                point: control.point,
                submissionProbe: {
                    guard verify() else {
                        task.revoke(number)
                        return false
                    }
                    return true
                },
                submissionCheck: valid)))
        }
    }

    public func retireConfirmation(sessionGeneration: UInt64) {
        lock.withLock {
            if current?.generation == sessionGeneration { current?.revoke(nil) }
        }
    }

    public func cancel(sessionGeneration: UInt64) {
        lock.withLock {
            lastGeneration = max(lastGeneration, sessionGeneration)
            if let task = current, task.generation == sessionGeneration {
                task.cancel()
                current = nil
                // Release the private connection away from the runtime lock.
                queue.async { withExtendedLifetime(task) {} }
            }
        }
    }
}

private final class Discovery: @unchecked Sendable {
    let identity = UUID()
    let generation: UInt64
    let window: LinuxObservedWindow
    // Session-local. Names are never persisted, logged or sent to the guide.
    var contents: (LinuxControlReader, LinuxControlCatalog, [TargetCandidateToken: String])?
    private let lock = NSLock()
    private var active = true
    private var confirmation: UUID?

    init(generation: UInt64, window: LinuxObservedWindow) {
        self.generation = generation
        self.window = window
    }

    var isCurrent: Bool { lock.withLock { active } && window.current() }
    func cancel() { lock.withLock { active = false; confirmation = nil } }

    func beginConfirmation() -> UUID? {
        lock.withLock {
            guard active else { return nil }
            confirmation = UUID()
            return confirmation
        }
    }

    func permits(_ number: UUID) -> Bool {
        lock.withLock { active && number == confirmation } && window.current()
    }

    func revoke(_ number: UUID?) {
        lock.withLock { if number == nil || number == confirmation { confirmation = nil } }
    }
}
