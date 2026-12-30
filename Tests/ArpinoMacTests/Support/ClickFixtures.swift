import CoreGraphics
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

// For tests that follow a person from the first key to the click. Nothing appears on the screen, and nothing is
// clicked.

/// The listener of the app. macOS shows it every event before the other apps get it.
final class FakeEventStream: @unchecked Sendable {
    private let router: MacActivationTapEventRouter

    init(runtime: AppRuntime, pageMotion: PageMotion = PageMotion()) {
        router = MacActivationTapEventRouter(
            runtime: runtime, pageMotion: pageMotion, reportTapFailure: {}, isDown: { _ in false },
            stopCurrentRunLoop: {})
    }

    /// A modifier key changes its state. The other apps always get this event.
    func modifier(_ keyCode: Int, to flags: CGEventFlags) {
        #expect(isPassed(.modifier(keyCode, flags: flags)))
    }

    /// The person presses and releases a key. The answers say whether the app in front gets the two events.
    func key(_ keyCode: Int, with flags: CGEventFlags) -> [Bool] {
        [true, false].map { isPassed(.key(keyCode, isDown: $0, flags: flags)) }
    }

    /// One scroll event. The app in front always gets it.
    func scroll(_ kind: ScrollKind) { #expect(isPassed(.scroll(kind))) }

    private func isPassed(_ event: CGEvent) -> Bool { router.route(type: event.type, event: event) === event }
}

extension [PointerEffectPrimitive] {
    /// One click with the left button.
    static func click(at point: DesktopPoint) -> Self { [.move(to: point), .buttonDown(.primary), .buttonUp(.primary)] }
}
