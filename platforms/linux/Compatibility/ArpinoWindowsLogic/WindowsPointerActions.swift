/// The host owns the preference and its menu. The shared runtime owns the
/// capability, including cancellation of any selection made before a change.
public struct WindowsPointerActionsPreference: Sendable {
    let savedOn: Bool
    let save: @Sendable (Bool) -> Bool
    let show: @Sendable (WindowsPointerActionsStatus) -> Void

    public init(savedOn: Bool, save: @escaping @Sendable (Bool) -> Bool,
                show: @escaping @Sendable (WindowsPointerActionsStatus) -> Void) {
        self.savedOn = savedOn
        self.save = save
        self.show = show
    }
}

public struct WindowsPointerActionsStatus: Equatable, Sendable {
    public let enabled: Bool
    /// For the tray. A saved opt-in can outlive a pause or a screen lock.
    public let listening: Bool
    public let canEnable: Bool
    public let savedOn: Bool
    public let emergencyLocked: Bool
    public let saveFailed: Bool
}

/// UI thread only. A saved choice can restore once, after listening starts.
/// A fault cannot restore it a second time. Emergency Release locks out even
/// a manual Turn On until the next launch, as on the Mac.
package struct WindowsPointerActionsChoice {
    package let preference: WindowsPointerActionsPreference?
    package var enabled: Bool
    package var savedOn: Bool
    package var restorePending: Bool
    package var emergencyLocked = false
    package var saveFailed = false

    package init(_ preference: WindowsPointerActionsPreference?) {
        self.preference = preference
        enabled = preference == nil
        savedOn = preference?.savedOn == true
        restorePending = savedOn
    }

    package mutating func save(_ value: Bool) {
        restorePending = false
        saveFailed = preference?.save(value) != true
        if !saveFailed { savedOn = value }
    }

    package func present(canEnable: Bool, listening: Bool) {
        preference?.show(WindowsPointerActionsStatus(
            enabled: enabled, listening: listening, canEnable: canEnable, savedOn: savedOn,
            emergencyLocked: emergencyLocked, saveFailed: saveFailed))
    }
}
