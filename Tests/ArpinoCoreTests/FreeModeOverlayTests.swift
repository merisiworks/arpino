import Testing
@testable import ArpinoCore

/// What the person sees in Free Mode, and what is still chosen after it.
@Suite("The overlay of Free Mode")
struct FreeModeOverlayTests {
    @Test("It shows the held keys, also while clicks are off, and marks where the pointer was at the beginning")
    func heldKeys() {
        let stage = RuntimeStage(clicksAreOn: false)
        let middle = NormalizedGridPoint(x: 0.5, y: 0.5)
        stage.pointer.location = DesktopPoint(x: 720, y: 450)
        stage.openFreeMode()
        #expect(stage.frame?.freeMode?.keys == FreeModeHeldKeys() && stage.frame?.freeMode?.origin == middle)

        stage.press("Space")
        stage.press("W")
        #expect(stage.frame?.freeMode?.keys.heldButton == .primary && stage.frame?.freeMode?.keys.direction == .up)
        stage.release("W")
        stage.release("Space")
        stage.press("Comma")
        #expect(stage.frame?.freeMode?.keys.scrollDirection == .down)
        stage.release("Comma")
        #expect(stage.frame?.freeMode?.keys == FreeModeHeldKeys() && stage.frame?.freeMode?.origin == middle)
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("The mark goes away with the first exact step and with a drag. It could cover what lies under the pointer",
          arguments: ["ArrowRight", "U"])
    func markIsGone(key: String) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        #expect(stage.frame?.freeMode?.origin != nil)
        stage.tap(key)
        #expect(stage.frame?.content == .freeMode && stage.frame?.freeMode?.origin == nil)
    }

    /// None of these keys has moved the pointer.
    @Test("The mark stays while keys that move or scroll go up again", arguments: ["D", "J", "Comma"])
    func markStays(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        let origin = stage.frame?.freeMode?.origin
        stage.tap(key)
        #expect(origin != nil && stage.frame?.freeMode?.origin == origin)
    }

    @Test("While a button key is down, the mark shows where the button went down. After that it is gone")
    func markOfAButton() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.pointer.location = DesktopPoint(x: 360, y: 225)
        stage.press("Space")
        let quarter = NormalizedGridPoint(x: 0.25, y: 0.25)
        #expect(stage.frame?.freeMode?.origin == quarter)
        stage.press("D")
        stage.advance(by: .milliseconds(200))
        #expect(stage.pointer.location != DesktopPoint(x: 360, y: 225) && stage.frame?.freeMode?.origin == quarter)
        stage.release("D")
        stage.release("Space")
        #expect(stage.frame?.content == .freeMode && stage.frame?.freeMode?.origin == nil)
    }

    @Test("While clicks are off, it marks nothing if the pointer was on no display", arguments: [
        // The lower right corner is just outside the display of 1440 by 900 points.
        DesktopPoint(x: -1, y: -1), DesktopPoint(x: 1_440, y: 900),
    ])
    func pointerOutside(pointer: DesktopPoint) {
        let stage = RuntimeStage(clicksAreOn: false)
        stage.pointer.location = pointer
        stage.openFreeMode()
        #expect(stage.frame?.content == .freeMode && stage.frame?.freeMode?.origin == nil)
    }
}
