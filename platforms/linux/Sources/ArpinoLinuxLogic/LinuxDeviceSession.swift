import ArpinoWindowsLogic
import MerisiCore

/// The evdev reader owns devices and their grabs. A session only decides
/// which physical events to route. It never takes a keyboard by itself.
public typealias LinuxOpeningAction = (ModifierGestureRelease, DesktopPoint) -> Void

public protocol LinuxDeviceSession {
    var pointerWatching: Bool { get }
    var shortcutButtonsAreUp: Bool { get }
    func opening(_ chord: InputChord) -> LinuxOpeningAction?
    func releasedShortcutEvidence() -> (ModifierGestureRelease, DesktopPoint)?
    mutating func restartGestures(heldKeyIdentities: [UInt16], heldButtonMask: UInt64,
                                  modifiersNeutral: Bool, cutoffNanoseconds: UInt64)
    mutating func process(_ translation: WindowsKeyTranslation, observeKeyOnly: Bool) -> WindowsHookVerdict
    mutating func observePointer(_ event: WindowsPointerObservation, timestampNanoseconds: UInt64) -> Bool?
    mutating func pointerWatchUnavailable() -> Bool?
    mutating func hookWasLost()
    mutating func stop(disconnectingRuntime: Bool, emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?)
}

extension WindowsHookSession: LinuxDeviceSession {
    public func opening(_ chord: InputChord) -> LinuxOpeningAction? { nil }
}
