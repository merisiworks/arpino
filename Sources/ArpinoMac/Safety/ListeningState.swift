import ArpinoCore

/// Whether Arpino hears keys now. If not, it says why, and whether the person must do something about it.
///
/// The menu, its icon, Getting Started and the Pause keys all ask this one value. So what they say always fits what
/// they do.
public struct ListeningState: Equatable, Sendable {
    public var runtime: RuntimeCondition
    /// macOS runs the keyboard tap. Until then the keys go to the app in front, although the runtime is ready.
    public var tapRuns: Bool
    /// The person chose Pause. Only Resume ends it.
    public var isPausedByPerson: Bool
    /// The same fault came again and again, so Arpino has stopped trying. See `ListeningController`.
    public var hasGivenUp: Bool

    public init(
        _ runtime: RuntimeCondition, tapRuns: Bool = false, isPausedByPerson: Bool = false, hasGivenUp: Bool = false
    ) {
        self.runtime = runtime
        self.tapRuns = tapRuns
        self.isPausedByPerson = isPausedByPerson
        self.hasGivenUp = hasGivenUp
    }

    /// While Arpino reads its settings file for the first time.
    public static let launching = ListeningState(RuntimeCondition(phase: .stopped, status: .stopped))

    var runtimeIsRunning: Bool { runtime.phase == .ready || runtime.phase == .modeOpen }
    public var isListening: Bool { tapRuns && runtimeIsRunning }

    /// What keeps Arpino from listening. A permission or a display that is back is no reason any more, although the
    /// runtime stopped for it.
    var obstacle: RuntimeUnavailableReason? {
        guard runtime.phase == .unavailable, case .unavailable(let reason) = runtime.status else { return nil }
        return switch (reason, runtime.missing) {
        case (.permissionLost, .noPermission): reason
        case (.permissionLost, let missing), (.noPermission, let missing), (.noDisplay, let missing): missing
        case (_, let missing): missing ?? reason
        }
    }

    /// The person can end the stop with a Resume.
    var needsResume: Bool { isPausedByPerson || hasGivenUp }

    public var pauseItem: PauseItem {
        switch runtime.phase {
        case .stopped, .quitting: .unavailable
        case .ready, .modeOpen: .pause
        case .paused, .unavailable: runtime.releaseIsUnconfirmed ? .releaseAndPause : needsResume ? .resume : .pause
        }
    }
}
