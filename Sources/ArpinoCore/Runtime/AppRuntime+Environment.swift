import Foundation

// The displays, the permissions and the settings that the runtime works with.
extension AppRuntime {
    // MARK: Changes

    /// Takes a new environment at once and closes what is open. After a failure, only the token of a Resume brings
    /// Arpino back. Returns false if the environment was refused.
    ///
    /// - Parameter asksForRelease: Whether macOS gets three more requests to let go of a button that may still be down.
    ///   After a change of the permission, the kernel has already sent them.
    @discardableResult
    public func replaceEnvironment(
        _ environment: RuntimeEnvironment, explicitRecoveryToken: RuntimeExplicitRecoveryToken? = nil,
        asksForRelease: Bool = true
    ) -> Bool {
        change {
            let phase = runtimeSnapshot.phase
            guard phase != .stopped, phase != .quitting else { return nil }
            if let explicitRecoveryToken, explicitRecoveryToken.safetyGeneration != safetyGeneration { return nil }
            self.environment = environment

            let hide = closeLocked()
            // While the Mac slept or was locked, macOS can have refused to let go of a button. Now it can do that.
            if asksForRelease, missingRequirement(in: environment) == nil { safetyKernel.retryRelease() }
            var followUp = FollowUp()
            switch phase {
            case .paused:
                followUp = FollowUp(status: prepareStatusLocked(.paused))
            case .unavailable where explicitRecoveryToken == nil || missingRequirement(in: environment) != nil
                || !safetyKernel.recoverRuntimeHeartbeatAfterExplicitRestart():
                // The menu keeps the reason that it shows.
                break
            default:
                followUp = becomeReadyLocked(in: environment)
            }
            followUp.hide = hide
            return followUp
        }
    }

    /// Takes new settings, but only if nothing is open, so that no key changes its meaning in the middle of a mode. If
    /// this returns false, the app offers them again after the next status.
    public func adoptEnvironmentIfIdle(_ next: RuntimeEnvironment) -> Bool {
        lock.withLock {
            guard openSession == nil, windowSearch == nil, waiting.isEmpty else { return false }
            switch runtimeSnapshot.phase {
            case .stopped, .modeOpen, .quitting: return false
            // They count after the Resume.
            case .paused, .unavailable: break
            case .ready:
                guard missingRequirement(in: next) == nil else { return false }
                useKeysLocked(of: next)
            }
            environment = next
            return true
        }
    }

    // MARK: Recording a key

    /// While a person records a key in Settings, every key goes to the front app, which is Arpino itself. The open mode
    /// closes first.
    public func setKeyRecording(_ isRecording: Bool) {
        change {
            let closing = isRecording ? cancelSessionLocked() : nil
            safetyKernel.setPassesEveryKey(isRecording)
            return closing
        }
    }

    // MARK: What follows from it

    /// The first thing that Arpino needs and does not have.
    func missingRequirement(in environment: RuntimeEnvironment) -> RuntimeUnavailableReason? {
        if !environment.capability.hasPermission { return .noPermission }
        return environment.displaySnapshot.displays.isEmpty ? .noDisplay : nil
    }

    /// The keys that count from now on. With nil, every key goes to the app in front.
    func useKeysLocked(of environment: RuntimeEnvironment?) {
        keyMap = environment.map {
            KeyMap(
                generation: $0.configurationGeneration, settings: $0.settings,
                opensQuickMode: frontWindowProvider != nil && quickModeProvider != nil)
        }
        safetyKernel.setKeyMap(keyMap)
    }
}
