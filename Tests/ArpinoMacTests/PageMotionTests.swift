import Carbon.HIToolbox
@preconcurrency import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// An app goes on moving its page after the event that asked for it. So Quick Mode and Guided look for controls only
/// when the page in front is still, and they click only if nothing has moved since.
@Suite("Which input can move a page, and for how long")
struct PageMotionTests {
    /// What the listener of Arpino can see.
    enum Input: CaseIterable {
        case wheel, fingers, glide, endOfAGlide, scrollOfArpino
        case arrowKey, shortcut, endKey
        /// The person lets go of Command first.
        case shortcutWithALateRelease
        /// It writes if a text field has the keyboard. Otherwise it can do anything.
        case letter
        case restingFingers, modifierKey, appSwitcher, pictureOfTheScreen, mouseButton

        var events: [CGEvent] {
            switch self {
            case .wheel: [.scroll(.wheel)]
            case .fingers: [.scroll(.fingers)]
            case .glide: [.scroll(.coasting)]
            case .endOfAGlide: [.scroll(.coastingEnds)]
            case .scrollOfArpino: [.scroll(.wheel).fromArpino()]
            case .arrowKey: Self.key(kVK_DownArrow)
            case .shortcut: Self.key(kVK_ANSI_LeftBracket, flags: .leftCommand)
            case .endKey: Self.key(kVK_End)
            case .shortcutWithALateRelease:
                [.key(kVK_ANSI_LeftBracket, flags: .leftCommand), .key(kVK_ANSI_LeftBracket, isDown: false)]
            case .letter: Self.key(kVK_ANSI_J)
            case .restingFingers: [.scroll(.restingFingers)]
            case .modifierKey: [.modifier(kVK_Shift, flags: .leftShift), .modifier(kVK_Shift, flags: [])]
            case .appSwitcher: [.key(kVK_Tab, flags: .leftCommand), .key(kVK_Tab, isDown: false)]
            case .pictureOfTheScreen:
                [.key(kVK_ANSI_3, flags: [.leftCommand, .leftShift]), .key(kVK_ANSI_3, isDown: false)]
            case .mouseButton: [.button(.leftMouseDown), .button(.leftMouseUp)]
            }
        }

        private static func key(_ code: Int, flags: CGEventFlags = []) -> [CGEvent] {
            [.key(code, flags: flags), .key(code, isDown: false, flags: flags)]
        }

        var canMoveThePage: Bool {
            switch self {
            case .restingFingers, .modifierKey, .appSwitcher, .pictureOfTheScreen, .mouseButton: false
            default: true
            }
        }

        /// The same if a text field has the keyboard.
        var canMoveThePageOfAWriter: Bool { canMoveThePage && self != .letter }
    }

    @Test("After input that can move the page, it counts as still when nothing has moved it for 0.35 seconds",
          arguments: Input.allCases)
    func pause(after input: Input) {
        let listener = KeyboardListener(), motion = listener.pageMotion, clock = listener.mac.clock
        let before = motion.revision
        #expect(motion.isStill(since: before))
        for event in input.events { listener.expectPassed(event) }
        #expect(motion.rest(keysWrite: false) == (input.canMoveThePage ? 350_000_000 : nil))
        #expect(motion.rest(keysWrite: true) == (input.canMoveThePageOfAWriter ? 350_000_000 : nil))
        // A letter does not prevent a click. The last look at the control finds out whether it has moved.
        #expect(motion.isStill(since: motion.revision) != input.canMoveThePageOfAWriter)

        clock.advance(by: PageMotion.pause - 1)
        #expect(motion.rest(keysWrite: false) == (input.canMoveThePage ? 1 : nil))
        clock.advance(by: 1)
        #expect(motion.rest(keysWrite: false) == nil)
        #expect(motion.isStill(since: motion.revision))
        #expect(motion.isUnchanged(since: before) != input.canMoveThePageOfAWriter)
        #expect(motion.isStill(since: before) != input.canMoveThePageOfAWriter)
    }

    @Test("While a key is held, the page can move all the time, also before macOS repeats the key for the first time")
    func heldKey() {
        let listener = KeyboardListener(), motion = listener.pageMotion, clock = listener.mac.clock
        let repeated = CGEvent.key(kVK_DownArrow)
        repeated.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        listener.expectPassed(.key(kVK_DownArrow))
        for milliseconds in [500, 90, 90] as [UInt64] {
            clock.advance(by: milliseconds * 1_000_000)
            #expect(motion.rest(keysWrite: false) != nil)
            listener.expectPassed(repeated)
        }
        // Scrolling meanwhile does not make this time shorter.
        listener.expectPassed(.scroll(.wheel))
        #expect(motion.rest(keysWrite: false) == PageMotion.held)
        listener.expectPassed(.key(kVK_DownArrow, isDown: false))
        #expect(motion.rest(keysWrite: false) == PageMotion.pause)
    }

    @Test("If the release does not come, for example because a password field has the keyboard, the time ends too")
    func missingRelease() {
        let listener = KeyboardListener()
        listener.expectPassed(.key(kVK_Tab))
        listener.mac.clock.advance(by: PageMotion.held)
        #expect(listener.pageMotion.rest(keysWrite: false) == nil)
    }

    @Test("Of several held keys, the last one counts, because macOS repeats only that one")
    func overlappingKeys() {
        let listener = KeyboardListener(), motion = listener.pageMotion
        for key in [kVK_ANSI_J, kVK_ANSI_K] { listener.expectPassed(.key(key)) }
        listener.expectPassed(.key(kVK_ANSI_J, isDown: false))
        #expect(motion.rest(keysWrite: false) == PageMotion.held)
        listener.expectPassed(.key(kVK_ANSI_K, isDown: false))
        #expect(motion.rest(keysWrite: false) == PageMotion.pause)
    }

    @Test("If the person moves the page, the labels of Quick Mode go. They stay on the screen for a picture of it",
          arguments: Input.allCases.filter {
              // Quick Mode keeps the letter, and the other two close it.
              ![.letter, .appSwitcher, .mouseButton].contains($0)
          })
    func labels(input: Input) throws {
        let listener = KeyboardListener(.oneOptionTap, opens: .quick)
        listener.performGesture()
        try listener.windows.latest().find()
        try listener.controls.latest().find()
        for event in input.events { listener.expectPassed(event) }
        let hasMoved = input.canMoveThePage && input != .glide && input != .scrollOfArpino
        #expect(listener.presenter.currentFrame?.quickMode?.hints.isEmpty == hasMoved)
        #expect((listener.controls.searches.count > 1) == hasMoved)
    }
}
