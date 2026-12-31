import ArpinoCore
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// Match the public Mac control rules using the roles AT-SPI can verify.
/// Keep the whole visible control for the outline and constrain only the
/// action point to the intersection with the selected area.
enum LinuxCoreSearch {
    case labels
    case suggestions(ArpinoCore.GuidedTargetQuery)

    var isGuided: Bool {
        if case .suggestions = self { return true }
        return false
    }

    func point(in bounds: MerisiCore.DesktopRect, role: MerisiCore.TargetControlRole) throws -> MerisiCore.DesktopPoint? {
        let frame = ArpinoCore.DesktopRect(bounds)
        let center = ArpinoCore.DesktopPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        switch self {
        case .labels:
            return frame.wholePoint(clamping: center)?.host
        case .suggestions(let query):
            guard let part = frame.intersection(query.area) else { return nil }
            if query.kind == .wholeCell {
                // A sliver along the edge is not enough to suggest this
                // control. Still admit a complete control smaller than 8 pt.
                guard part.width >= min(8, frame.width), part.height >= min(8, frame.height) else { return nil }
            }
            let aim = role == .selectableItem || role == .textField ? query.anchor : center
            guard let point = part.wholePoint(clamping: aim) else { throw LinuxControlReadError.incomplete }
            return point.host
        }
    }

    static func rank(_ frame: ArpinoCore.DesktopRect, for query: ArpinoCore.GuidedTargetQuery) -> (Double, Double) {
        if query.kind == .wholeCell { return (frame.y, frame.x) }
        let point = query.anchor
        let dx = max(frame.x - point.x, point.x - frame.maxX, 0)
        let dy = max(frame.y - point.y, point.y - frame.maxY, 0)
        return (hypot(dx, dy), frame.width * frame.height)
    }
}

private final class LinuxFrontSearch: RuntimeCancellation, @unchecked Sendable {
    private let lock = NSLock()
    private var work: (any RuntimeDeadlineCancellation)?
    private var cancelled = false
    private var delivered = false

    func set(_ handle: any RuntimeDeadlineCancellation) {
        let stop = lock.withLock {
            if !cancelled && !delivered { work = handle }
            return cancelled && !delivered
        }
        if stop { handle.cancel() }
    }

    func take() -> Bool {
        lock.withLock {
            guard !cancelled && !delivered else { return false }
            delivered = true
            work = nil
            return true
        }
    }

    func cancel() {
        let old = lock.withLock { () -> (any RuntimeDeadlineCancellation)? in
            cancelled = true
            defer { work = nil }
            return work
        }
        old?.cancel()
    }
}

private final class LinuxFrontWindow: ArpinoCore.RuntimeWindow {
    let geometry: ArpinoCore.OverlayGeometry
    let lease: LinuxFrontLease
    let isReplacement = false
    var isCurrent: Bool { lease.current() }
    init(geometry: ArpinoCore.OverlayGeometry, lease: LinuxFrontLease) {
        self.geometry = geometry
        self.lease = lease
    }
    func isOnTop(at point: ArpinoCore.DesktopPoint) -> Bool { lease.check(point.host) }
    func cancel() { lease.cancel() }
}

/// KWin owns the identity of the active window. An AT-SPI object is usable
/// only for that window, with the same bounds and hit test as at discovery.
public final class LinuxCoreTargets: ArpinoCore.RuntimeFrontWindowProviding, ArpinoCore.GuidedTargetProviding,
                                     ArpinoCore.RuntimeQuickModeProviding, @unchecked Sendable {
    public typealias Point = ArpinoCore.DesktopPoint
    public typealias Rect = ArpinoCore.DesktopRect
    private typealias Token = ArpinoCore.TargetCandidateToken
    private let windows: LinuxWindowProvider?
    var isObserving: Bool { windows?.isObserving == true }
    private let monitors: @Sendable () -> [WindowsMonitorRecord]
    private let connect: LinuxQuickModeProvider.Connect
    private let now: @Sendable () -> UInt64
    private let worker = DispatchQueue(label: "works.merisi.arpino.controls", qos: .userInitiated)
    private let lock = NSLock()
    private var guided: Scan?
    private var quick: Scan?
    private var latestGuided: UInt64 = 0
    private var activeGuided: UInt64?
    private var latestQuick: UInt64 = 0
    private var activeQuick: UInt64?

    public init(windows: LinuxWindowProvider?, monitors: @escaping @Sendable () -> [WindowsMonitorRecord],
                now: @escaping @Sendable () -> UInt64, connect: @escaping LinuxQuickModeProvider.Connect) {
        self.windows = windows
        self.monitors = monitors
        self.connect = connect
        self.now = now
    }

    public func acquire(
        in displays: ArpinoCore.DisplaySnapshot, within nanoseconds: UInt64,
        invalidated: @escaping @Sendable () -> Void,
        completion: @escaping @Sendable (Result<any ArpinoCore.RuntimeWindow, ArpinoCore.RuntimeWindowFailure>) -> Void
    ) -> any RuntimeCancellation {
        let search = LinuxFrontSearch(), current = monitors()
        let deadline = LinuxControlReader.deadline(from: now(), budget: nanoseconds)
        guard LinuxCoreGeometry.displays(current, generation: displays.generation) == displays,
              let handle = windows?.acquireFront(monitors: current, generation: displays.generation,
                                                 invalidated: invalidated, completion: { [now, search] lease, spanning in
            guard search.take() else { lease?.cancel(); return }
            guard let lease, now() <= deadline else {
                lease?.cancel()
                completion(.failure(spanning ? .spanningDisplays : .unavailable))
                return
            }
            do {
                let geometry = try ArpinoCore.OverlayGeometry(window: lease.id, frame: Rect(lease.frame), on: displays)
                completion(.success(LinuxFrontWindow(geometry: geometry, lease: lease)))
            } catch {
                lease.cancel()
                completion(.failure(.unavailable))
            }
        }) else { completion(.failure(.unavailable)); return search }
        search.set(handle)
        return search
    }

    public func propose(
        _ query: ArpinoCore.GuidedTargetQuery, completion: @escaping @Sendable (ArpinoCore.GuidedTargetQueryOutcome) -> Void
    ) {
        let end = LinuxControlReader.deadline(from: now(), budget: 500_000_000)
        let accepted = lock.withLock {
            guard query.attempt > latestGuided else { return false }
            latestGuided = query.attempt
            activeGuided = query.attempt
            guided = nil
            return true
        }
        guard accepted else { completion(.unavailable); return }
        worker.async { [self] in
            let current = { [self] in lock.withLock { activeGuided == query.attempt && guided == nil } }
            guard current(), now() < end, let lease = windows?.guidanceWindow(in: query.area.host, within: true)
            else { completion(.outsideFrontWindow); return }
            var retained = false
            defer { if !retained { lease.finish() } }
            let window = lease.window
            guard let app = connect(window.client.pid, end) else { completion(.unavailable); return }
            let reader = LinuxControlReader(app: app, window: window, now: now)
            guard let catalog = try? reader.discover(
                generation: query.attempt, area: nil, search: .suggestions(query),
                deadline: end, current: current) else { completion(.incomplete); return }
            let proposals = catalog.controls.map { item in
                ArpinoCore.GuidedTargetProposal(attempt: query.attempt, target: Point(item.point),
                    controlFrame: Rect(item.candidate.frame), token: Self.token(item))
            }.sorted { a, b in
                LinuxCoreSearch.rank(a.controlFrame, for: query) < LinuxCoreSearch.rank(b.controlFrame, for: query)
            }
            guard !proposals.isEmpty else { completion(.noCandidate); return }
            guard proposals.allSatisfy({ query.admits(target: $0.target, controlFrame: $0.controlFrame) }),
                  Set(proposals.map(\.target)).count == proposals.count, now() < end, window.current() else {
                completion(.incomplete); return
            }
            let result = Scan(reader: reader, catalog: catalog, window: window, lease: lease)
            retained = lock.withLock {
                guard activeGuided == query.attempt, guided == nil else { return false }
                guided = result
                return true
            }
            completion(retained ? .found(proposals, isComplete: true) : .unavailable)
        }
    }

    public func discover(
        sessionGeneration generation: UInt64, scope: Rect, area: Rect?,
        completion: @escaping @Sendable (ArpinoCore.RuntimeQuickModeDiscovery) -> Void
    ) {
        let end = LinuxControlReader.deadline(from: now(), budget: 1_500_000_000)
        let accepted = lock.withLock {
            guard generation > latestQuick else { return false }
            latestQuick = generation
            activeQuick = generation
            quick = nil
            return true
        }
        guard accepted else { completion(.cancelled); return }
        worker.async { [self] in
            let current = { [self] in lock.withLock { activeQuick == generation && quick == nil } }
            guard current(), let window = windows?.observedWindow(in: scope.host) else {
                completion(.windowChanged); return
            }
            guard now() < end, let app = connect(window.client.pid, end) else { completion(.incomplete); return }
            let reader = LinuxControlReader(app: app, window: window, now: now)
            guard let catalog = try? reader.discover(generation: generation, area: area?.host, search: .labels,
                                                     deadline: end, current: current) else { completion(.incomplete); return }
            guard !catalog.controls.isEmpty else { completion(.empty); return }
            let deadline = min(end, LinuxControlReader.deadline(from: now(), budget: 100_000_000))
            let names = catalog.canSearch ? reader.buttonNames(catalog, deadline: deadline, current: current) : [:]
            let scan = Scan(reader: reader, catalog: catalog, window: window, names: names)
            let candidates = catalog.controls.compactMap { item -> ArpinoCore.TargetCandidate? in
                guard let role = ArpinoCore.TargetControlRole(rawValue: item.candidate.role.rawValue) else { return nil }
                let frame = Rect(item.candidate.frame), point = Point(item.point)
                return .init(token: Self.token(item), role: role, frame: frame, point: point,
                             labelEnd: role.labelEnd(in: frame, clickAt: point))
            }
            guard !candidates.isEmpty else { completion(.noLabelableControls); return }
            guard now() < end, window.current(), lock.withLock({
                guard activeQuick == generation, quick == nil else { return false }
                quick = scan
                return true
            }) else { completion(.cancelled); return }
            completion(.complete(.init(
                sessionGeneration: generation, requestGeneration: generation, scope: Rect(window.geometry.targetFrame),
                candidates: candidates, names: Dictionary(uniqueKeysWithValues: names.map {
                    (Token(requestGeneration: $0.key.requestGeneration, ordinal: $0.key.ordinal), $0.value)
                }), hasAllNames: catalog.hasAllNames(names))))
        }
    }

    private static func token(_ control: LinuxAccessibleControl) -> Token {
        let token = control.candidate.token
        return .init(requestGeneration: token.requestGeneration, ordinal: token.ordinal)
    }

    private final class Scan: Sendable {
        let reader: LinuxControlReader
        let catalog: LinuxControlCatalog
        let window: LinuxObservedWindow
        let lease: LinuxGuidanceWindow?
        let names: [MerisiCore.TargetCandidateToken: String]

        init(reader: LinuxControlReader, catalog: LinuxControlCatalog, window: LinuxObservedWindow,
             lease: LinuxGuidanceWindow? = nil, names: [MerisiCore.TargetCandidateToken: String] = [:]) {
            self.reader = reader
            self.catalog = catalog
            self.window = window
            self.lease = lease
            self.names = names
        }
        deinit { lease?.finish() }
    }

    public func checks(for proposal: ArpinoCore.GuidedTargetProposal) -> TargetChecks {
        checks(lock.withLock { guided }, token: proposal.token, at: proposal.target)
    }

    public func checks(for hint: ArpinoCore.QuickModeHint) -> TargetChecks {
        checks(for: hint.candidate)
    }

    package func checks(for candidate: ArpinoCore.TargetCandidate) -> TargetChecks {
        checks(lock.withLock { quick }, token: candidate.token, at: candidate.point)
    }

    private func checks(_ scan: Scan?, token: Token, at point: Point) -> TargetChecks {
        guard let scan, let item = scan.catalog.controls.first(where: { Self.token($0) == token }),
              Point(item.point) == point else {
            return TargetChecks(look: { _, _ in .hasChanged }, isCurrent: { false })
        }
        return TargetChecks(look: { [now] _, place in
            guard place.distance(to: point) <= 1.5, scan.window.current(),
                  scan.lease?.verify(point.host) != false else { return .hasChanged }
            let end = LinuxControlReader.deadline(from: now(), budget: 150_000_000)
            guard scan.reader.verify(item, root: scan.catalog.root, deadline: end,
                                     expectedName: scan.names[item.candidate.token]),
                  now() < end, scan.lease?.arm() != false else { return .hasChanged }
            return .isThere
        }, isCurrent: { scan.window.current() })
    }

    public func cancel(attempt: UInt64) {
        lock.withLock {
            latestGuided = max(latestGuided, attempt)
            if activeGuided == attempt { guided = nil; activeGuided = nil }
        }
    }

    public func cancel(sessionGeneration: UInt64) {
        lock.withLock {
            latestQuick = max(latestQuick, sessionGeneration)
            if activeQuick == sessionGeneration { quick = nil; activeQuick = nil }
        }
    }
}
