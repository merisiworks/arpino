import Foundation
import MerisiCore

/// Guided shares the Quick reader. A cell proposal additionally requires
/// complete coverage of the cell, with the same choices on confirmation.
/// The explicit C key and final grid point use Core's distance and tie rules.
public final class LinuxGuidedTargetProvider: GuidedTargetProviding, @unchecked Sendable {
    private struct Selection: Sendable {
        let query: GuidedTargetQuery
        let lease: LinuxGuidanceWindow
        let reader: LinuxControlReader
        let catalog: LinuxControlCatalog
        let proposals: [GuidedTargetProposal]
    }

    private let windows: LinuxWindowProvider
    private let connect: LinuxQuickModeProvider.Connect
    private let now: @Sendable () -> UInt64
    private let queue = DispatchQueue(label: "works.merisi.arpino.guidance", qos: .userInitiated)
    private let lock = NSLock()
    private var lastAttempt: UInt64 = 0
    private var active: UInt64?
    private var selection: Selection?
    private var confirmation: UUID?

    public init(windows: LinuxWindowProvider, now: @escaping @Sendable () -> UInt64,
                connect: @escaping LinuxQuickModeProvider.Connect) {
        self.windows = windows
        self.now = now
        self.connect = connect
    }

    deinit { selection?.lease.finish() }

    public func propose(_ query: GuidedTargetQuery,
                        completion: @escaping @Sendable (GuidedTargetQueryOutcome) -> Void) {
        let deadline = LinuxControlReader.deadline(from: now(), budget: 500_000_000)
        let started = lock.withLock {
            guard query.attempt > lastAttempt else { return false }
            retireLocked()
            lastAttempt = query.attempt
            active = query.attempt
            return true
        }
        guard started else { completion(.unavailable); return }
        queue.async { [self] in
            let outcome = scan(query, deadline: deadline)
            completion(isCurrent(query.attempt) ? outcome : .unavailable)
        }
    }

    private func isCurrent(_ attempt: UInt64) -> Bool { lock.withLock { active == attempt } }

    private func scan(_ query: GuidedTargetQuery, deadline: UInt64) -> GuidedTargetQueryOutcome {
        guard isCurrent(query.attempt), now() < deadline,
              let lease = windows.guidanceWindow(in: query.displayFrame) else { return .unavailable }
        var retained = false
        defer { if !retained { lease.finish() } }

        let window = lease.window, frame = window.geometry.targetFrame
        if query.kind == .singleTargetCell {
            guard let cell = query.selectedCell, cell.intersection(frame) != nil else { return .outsideActiveWindow }
        } else {
            guard query.selectedCell == nil, frame.contains(query.anchor) else { return .outsideActiveWindow }
        }
        guard isCurrent(query.attempt), window.current(), now() < deadline,
              let app = connect(window.client.pid, deadline) else { return .unavailable }
        let reader = LinuxControlReader(app: app, window: window, now: now)
        guard let catalog = try? reader.discover(generation: query.attempt, area: nil, guidance: query,
            deadline: deadline, current: { self.isCurrent(query.attempt) }) else { return .incomplete }
        guard !catalog.controls.isEmpty else { return .noSupportedButtons }

        let choices: [LinuxAccessibleControl]
        if query.kind == .singleTargetCell {
            choices = catalog.controls.sorted {
                if $0.point.y != $1.point.y { return $0.point.y < $1.point.y }
                return $0.point.x < $1.point.x
            }
            guard !zip(choices, choices.dropFirst()).contains(where: { $0.point == $1.point })
            else { return .incomplete }
        } else {
            let search = NearestTargetQuery(anchor: query.anchor, allowedBounds: query.displayFrame,
                                            maximumDistance: query.maximumEdgeDistance)
            switch NearestTargetSelector.select(catalog.controls.map(\.candidate), query: search) {
            case .ambiguous: return .ambiguous
            case .noCandidateInRange: return .noCandidate
            case .invalidQuery: return .unavailable
            case .selected(let match):
                guard let control = catalog.controls.first(where: { $0.candidate == match.candidate })
                else { return .incomplete }
                choices = [control]
            }
        }
        let proposals = choices.map {
            GuidedTargetProposal(attempt: query.attempt, target: $0.point, controlFrame: $0.candidate.frame,
                                 token: $0.candidate.token)
        }
        guard proposals.allSatisfy({ query.admits(target: $0.target, controlFrame: $0.controlFrame) })
        else { return query.kind == .singleTargetCell ? .incomplete : .buttonTooFar }
        guard let first = proposals.first, now() < deadline, window.current() else { return .unavailable }
        retained = lock.withLock {
            guard active == query.attempt else { return false }
            selection = Selection(query: query, lease: lease, reader: reader, catalog: catalog, proposals: proposals)
            return true
        }
        return proposals.count == 1 ? .proposed(first) : .multiple(proposals)
    }

    public func confirm(_ proposal: GuidedTargetProposal,
                        completion: @escaping @Sendable (GuidedTargetConfirmationOutcome) -> Void) {
        let deadline = LinuxControlReader.deadline(from: now(), budget: 150_000_000), number = UUID()
        let held = lock.withLock { () -> Selection? in
            guard active == proposal.attempt, let selection, selection.proposals.contains(proposal) else { return nil }
            confirmation = number
            return selection
        }
        guard let held, let control = held.catalog.controls.first(where: { $0.candidate.token == proposal.nativeToken })
        else { completion(.changed); return }
        let valid: @Sendable () -> Bool = { [weak self] in
            guard let self, self.now() < deadline, held.lease.window.current() else { return false }
            return self.lock.withLock { self.confirmation == number && self.active == proposal.attempt }
        }
        let probe: @Sendable () -> Bool = { [weak self] in
            guard valid(), held.reader.verify(control, root: held.catalog.root, deadline: deadline),
                  held.lease.verify(control.point), valid() else {
                if let self { self.lock.withLock { if self.confirmation == number { self.confirmation = nil } } }
                return false
            }
            return true
        }
        queue.async { [now] in
            if held.query.kind == .singleTargetCell {
                // A newly arrived second control must prevent an automatic
                // move even if the original control itself is unchanged.
                let fresh = try? held.reader.discover(generation: held.query.attempt, area: nil, guidance: held.query,
                                                       deadline: deadline, current: valid)
                guard fresh == held.catalog else { completion(now() >= deadline ? .expired : .changed); return }
            }
            guard probe(), held.lease.arm(), valid() else {
                completion(now() >= deadline ? .expired : .changed)
                return
            }
            completion(.confirmed(GuidedConfirmedTarget(target: control.point,
                                                         submissionProbe: probe, submissionCheck: valid)))
        }
    }

    public func cancel(attempt: UInt64) { retireSynchronously(attempt: attempt) }

    public func retireSynchronously(attempt: UInt64) {
        lock.withLock {
            lastAttempt = max(lastAttempt, attempt)
            if active == attempt { retireLocked() }
        }
    }

    private func retireLocked() {
        active = nil
        confirmation = nil
        if let old = selection {
            selection = nil
            old.lease.finish() // only revokes the watch, native cleanup is queued
            queue.async { withExtendedLifetime(old) {} }
        }
    }
}
