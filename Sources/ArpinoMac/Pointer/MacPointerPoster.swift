import CoreGraphics

/// Gives events to macOS. Nothing else in Arpino posts one.
///
/// macOS does not say whether it delivers an event. So `true` means only that macOS has it. Whether it has arrived is
/// the question of `MacPointerArrivals`.
struct MacPointerPoster: Sendable {
    /// Whether macOS permits planned events now. Each of them needs a new yes. macOS may take time for its answer, so
    /// this is asked before the last checks of an event, and never under a lock that a release needs.
    let permitsPlannedEvents: @Sendable () -> Bool
    /// Whether macOS takes a release for recovery now. Nothing else can stop that release. This can take time too, so
    /// it is asked before `postRecovery`, and under no lock.
    let permitsRecovery: @Sendable () -> Bool
    let submit: @Sendable (CGEvent) -> Void

    static let live = MacPointerPoster(
        // macOS can go on answering yes to the other question after the permission is gone.
        permitsPlannedEvents: { MacPermission.now() == .granted },
        permitsRecovery: { MacPermission.allowsPointerEvents() },
        submit: { $0.post(tap: .cghidEventTap) })

    /// Posts a planned event if `isStillCurrent` returns true. Nothing comes between that answer and the event.
    func postPlanned(_ event: CGEvent, if isStillCurrent: () -> Bool) -> Bool {
        guard isStillCurrent() else { return false }
        submit(event)
        return true
    }

    /// Posts a marker behind an event (`MacPointerArrivals`). It is part of the wait for that event, which everybody
    /// has agreed to. The caller knows whether it is still wanted.
    func postMarker(_ event: CGEvent) { submit(event) }

    /// Posts a release that lets a button go for recovery, after `permitsRecovery` has said yes.
    func postRecovery(_ event: CGEvent) { submit(event) }
}
