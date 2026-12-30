import Foundation

// What the menu shows, and the wait for a mouse button that may still be down.
extension AppRuntime {
    // MARK: Publishing

    /// Makes the next status. While the kernel still owes the release of a button, Arpino is not ready, whatever closed
    /// the mode. So the release warning comes first, and the wanted status follows when the kernel has confirmed the
    /// release. A pause or a failure keeps its own words, and the menu shows the release beside them.
    func prepareStatusLocked(_ wanted: RuntimeStatus) -> PreparedStatus {
        var status = wanted
        var release: PreparedStatus.Release?
        let buttonMayBeDown = !safetyKernel.pointerReleaseDebtIsSettled
        switch runtimeSnapshot.phase {
        case .ready where buttonMayBeDown:
            safetyGeneration += 1
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            status = .unavailable(.pointerReleaseUnconfirmed)
            release = .inPlace(of: wanted)
        case .paused where buttonMayBeDown, .unavailable where buttonMayBeDown:
            release = .besideStatus
        case .stopped, .ready, .modeOpen, .paused, .unavailable, .quitting: break
        }
        let prepared = PreparedStatus(status, release: release)
        currentStatus = prepared
        return prepared
    }

    /// Hands the status to the app, unless a newer one has replaced it. The second lock keeps the statuses in order.
    func publishStatus(_ prepared: PreparedStatus) {
        statusDeliveryLock.withLock {
            if lock.withLock({ currentStatus === prepared }) { deliverStatus(prepared.status) }
        }
    }

    // MARK: A button that may still be down

    /// The kernel has confirmed every release that it owed. The release warning gives way to the status that waits for
    /// it. Any other status is shown again without the note about the release.
    func pointerReleaseConfirmed() {
        change {
            guard let release = currentStatus.release, safetyKernel.pointerReleaseDebtIsSettled else { return nil }
            switch release {
            case .besideStatus:
                return FollowUp(status: prepareStatusLocked(currentStatus.status))
            case .inPlace(let status):
                return environment.map { becomeReadyLocked(in: $0, status) }
            }
        }
    }

    var releaseWarningIsShownLocked: Bool {
        if case .inPlace = currentStatus.release { true } else { false }
    }

    // MARK: What the app asks

    /// How Arpino stands now. A status arrives in the app a moment later, so whoever decides something asks here.
    public var condition: RuntimeCondition {
        lock.withLock {
            RuntimeCondition(
                phase: runtimeSnapshot.phase, status: currentStatus.status,
                releaseIsUnconfirmed: currentStatus.release != nil,
                missing: environment.flatMap(missingRequirement))
        }
    }
}
