@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// macOS counts the clicks of a mouse, but not those that an app posts. Finder opens a file only on a click with the
/// number 2. So the button keys of Free Mode must count on by themselves.
@Suite("The number of a click with a button key")
struct MacButtonKeyPressTests {
    /// The app's output with button keys. The double-click time is half a second.
    private final class ButtonKeys {
        let mouse = FakeMouse()
        let output: MacPointerEffectOutput
        /// Free Mode, from its opening to its end.
        var session = clickThatEndsFreeMode.session

        init() { output = pointerOutput(mouse, doubleClickInterval: { 0.5 }) }

        /// The numbers of all events, in order.
        var numbers: [Int64] { mouse.events.map(\.clickState) }

        func wait(milliseconds: UInt64) { mouse.wait(milliseconds: milliseconds) }

        /// A press and its release. The drag key names the place of its item.
        func tap(_ button: PointerButton = .primary, held milliseconds: UInt64 = 50,
                 movesTo target: DesktopPoint? = nil, picksUp item: DesktopPoint? = nil) {
            let owner = PointerDragOwner(
                session: session, button: button, isPickup: item != nil,
                generations: nativePointerRequest().generations)
            step(.buttonDown, owner, at: item)
            if let target { step(.move(to: target), owner) }
            wait(milliseconds: milliseconds)
            step(.buttonUp, owner)
        }

        func perform(_ request: PointerEffectRequest) {
            let results = output.perform(request)
            #expect(!results.isEmpty && results.allSatisfy { $0 == .posted })
        }

        /// The last check has read the key as up, and its release has not come yet.
        func tryToPress(_ button: PointerButton = .primary) {
            #expect(post(.buttonDown, nativeDragOwner(button), keysPermit: false) == .withheld)
        }

        private func step(
            _ primitive: PointerDragPrimitive, _ owner: PointerDragOwner, at place: DesktopPoint? = nil
        ) {
            #expect(post(primitive, owner, at: place) == .posted)
        }

        private func post(
            _ primitive: PointerDragPrimitive, _ owner: PointerDragOwner, at place: DesktopPoint? = nil,
            keysPermit: Bool = true
        ) -> PointerPrimitiveOutputResult {
            output.postDrag(
                primitive, owner: owner, from: place, submissionProbe: { _ in true }, submissionIsCurrent: { true },
                holdIsCurrent: { keysPermit }, didSubmit: {})
        }
    }

    @Test("Quick taps at one place count on", arguments: PointerButton.allCases)
    func quickTaps(button: PointerButton) {
        let keys = ButtonKeys()
        keys.tap(button)
        keys.wait(milliseconds: 100)
        keys.tap(button)
        // The time counts from press to press, and this one is just in time.
        keys.wait(milliseconds: 450)
        keys.tap(button)
        #expect(keys.numbers == [1, 1, 2, 2, 3, 3])
    }

    @Test("Presses that have to wait for the release of their key count as well")
    func veryShortTaps() {
        let keys = ButtonKeys()
        for _ in 1...3 {
            keys.tryToPress()
            keys.tap()
        }
        #expect(keys.numbers == [1, 1, 2, 2, 3, 3])
    }

    /// Measured with the mouse of a virtual Mac: macOS counts from the first click, so a series cannot wander off.
    @Test("Taps count on while a trackball rolls a little, as macOS counts the clicks of a mouse", arguments: [
        ([(2, 1)], [1, 2]), ([(-2, -1)], [1, 2]), ([(0, 2)], [1, 1]), ([(0, -2)], [1, 1]), ([(3, 0)], [1, 1]),
        ([(-3, 0)], [1, 1]), ([(2, 0), (4, 0)], [1, 2, 1]), ([(2, 1), (-2, -1)], [1, 2, 3]),
        ([(3, 0), (5, 1)], [1, 1, 2]),
    ] as [([(Double, Double)], [Int64])])
    func pointerRolls(places: [(Double, Double)], numbers: [Int64]) {
        let keys = ButtonKeys(), start = nativePointerTarget
        keys.tap()
        for (x, y) in places {
            keys.mouse.pointer = DesktopPoint(x: start.x + x, y: start.y + y)
            keys.tap()
        }
        #expect(keys.numbers == numbers.flatMap { [$0, $0] })
    }

    /// What makes the second of two taps a new click.
    enum Difference: CaseIterable {
        case comesTooLate, otherButton, otherPlace, pointerMovedAndCameBack, pageScrolled
        /// The person can have clicked with the mouse in between, and that click closes Free Mode.
        case freeModeWasClosed
        case firstOneDragged, firstOneWasLong
    }

    @Test("A tap begins to count again if anything is different", arguments: Difference.allCases)
    func newClick(difference: Difference) {
        let keys = ButtonKeys(), place = nativePointerTarget
        let elsewhere = DesktopPoint(x: place.x + 6, y: place.y)
        switch difference {
        case .firstOneDragged: keys.tap(movesTo: elsewhere)
        case .firstOneWasLong: keys.tap(held: 501)
        default: keys.tap()
        }
        switch difference {
        case .comesTooLate: keys.wait(milliseconds: 451)
        case .otherPlace: keys.mouse.pointer = elsewhere
        case .pointerMovedAndCameBack:
            keys.perform(nativePointerRequest(plan: .moveOnly(target: elsewhere)))
            keys.perform(nativePointerRequest(plan: .moveOnly(target: place)))
        case .pageScrolled:
            keys.perform(requestInFreeMode(.lineScrollOnly(PointerLineScrollDelta(horizontal: 0, vertical: 3))))
        case .freeModeWasClosed: keys.session = SessionToken(number: keys.session.number + 1, mode: .free)
        case .otherButton, .firstOneDragged, .firstOneWasLong: break
        }
        keys.tap(difference == .otherButton ? .secondary : .primary)
        #expect(keys.numbers.suffix(2) == [1, 1])
    }

    @Test("The release ends no click if the pointer has moved, or if the key was held for long")
    func releaseWithoutAClick() {
        let place = nativePointerTarget
        let keys = ButtonKeys()
        keys.tap(movesTo: DesktopPoint(x: place.x + 6, y: place.y))
        #expect(keys.numbers == [1, 1, 0])
        keys.tap(held: 501)
        #expect(keys.numbers.suffix(2) == [1, 0])
        keys.tap(held: 500)
        #expect(keys.numbers.suffix(2) == [1, 1])
    }

    /// Such a drag selects whole words.
    @Test("A drag that begins with the second press of a double-click has its number, also in a marker")
    func dragWithADoubleClick() {
        let keys = ButtonKeys()
        keys.tap()
        keys.mouse.next(.arrives, .isLate(100))
        keys.tap(movesTo: DesktopPoint(x: nativePointerTarget.x - 60, y: nativePointerTarget.y))
        #expect(keys.numbers == [1, 1, 2, 2, 0] && keys.mouse.markers.map(\.clickState) == [2])
    }

    @Test("The drag key only picks up its item, also right after a click")
    func dragKey() {
        let keys = ButtonKeys()
        keys.tap()
        keys.tap(picksUp: nativePointerTarget)
        #expect(keys.numbers == [1, 1, 1, 0])
        keys.tap()
        #expect(keys.numbers.suffix(2) == [1, 1])
    }

    @Test("Return after a quick tap makes a double-click, too")
    func clickThatClosesFreeMode() {
        let keys = ButtonKeys()
        keys.perform(clickThatEndsFreeMode)
        #expect(keys.numbers == [1, 1])
        keys.tap()
        keys.perform(clickThatEndsFreeMode)
        #expect(keys.numbers == [1, 1, 1, 1, 2, 2])
    }
}
