import CoreFoundation
import CoreGraphics

/// Whether macOS really runs an event tap. It can hand out a tap that never gets an event. So the keyboard listener
/// counts only when all three are true.
struct MacEventTapNativeState: Equatable, Sendable {
    var portValid: Bool
    var sourceAttached: Bool
    var tapEnabled: Bool

    var isListening: Bool { portValid && sourceAttached && tapEnabled }

    static func live(tap: CFMachPort, source: CFRunLoopSource, runLoop: CFRunLoop) -> Self {
        Self(
            portValid: CFMachPortIsValid(tap),
            sourceAttached: CFRunLoopSourceIsValid(source) && CFRunLoopContainsSource(runLoop, source, .commonModes),
            tapEnabled: CGEvent.tapIsEnabled(tap: tap))
    }
}
