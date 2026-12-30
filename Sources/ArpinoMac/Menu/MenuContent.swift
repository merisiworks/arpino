import ArpinoCore

/// The facts that the menu and its icon show. The app looks at all of them at the same time, so what they say fits
/// together.
public struct MenuContent: Equatable, Sendable {
    public var listening: ListeningState
    /// The opening keys in use.
    public var shortcuts: ActivationShortcuts
    public var permission = MacPermission.granted
    public var pointerActionsAreOn = false
    public var canTurnOnPointerActions = false
    /// Pointer Actions was on at the last quit, and comes back when Arpino can use the settings file.
    public var savedChoiceWaits = false
    /// Nil until macOS has given them to Arpino.
    public var pauseKeys: KeyChord?
    /// Another app has reserved the Pause keys, so only the menu resumes Arpino.
    public var pauseKeysAreTaken = false
    /// macOS hides all keys from Arpino now, for example while someone types a password.
    public var secureTypingIsOn = false
    /// Why the last mode closed. See `ClosingNotice`.
    public var closingReason: ClosingReason?
    /// Arpino could not quit, and waits for the next Quit.
    public var quitFailure: MacQuitCoordinator.Failure?
    /// What is wrong with the settings file.
    public var settingsProblem: String?

    public init(_ listening: ListeningState, shortcuts: ActivationShortcuts) {
        self.listening = listening
        self.shortcuts = shortcuts
    }

    /// The line below Pause and Resume, if the keys do not work for both.
    var pauseKeysReason: String? {
        guard pauseKeysAreTaken else { return nil }
        return "Another app has taken its keys, so they pause but don't resume. Choose other ones in "
            + "Settings → Shortcuts."
    }

    /// The line below Turn On Pointer Actions: what the person must do first, or why the choice of the last time waits.
    var pointerActionsReason: String? {
        if pointerActionsAreOn { return nil }
        if canTurnOnPointerActions {
            guard savedChoiceWaits else { return nil }
            return "It comes back when Arpino can use your settings file. Until then, all keys have their defaults."
        }
        switch listening.runtime.phase {
        // The first lines say it.
        case .stopped, .quitting: return nil
        case .modeOpen: return "Press Escape to close the overlay first."
        case .ready, .paused, .unavailable:
            if permission != .granted { return "Choose Check Permissions… below first." }
            return listening.pauseItem == .resume ? "Choose Resume Arpino first." : "Arpino isn't listening yet."
        }
    }
}
