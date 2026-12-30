import Testing
@testable import ArpinoCore

/// A press of a scroll key scrolls three lines at once. If the key stays down, the page then scrolls smoothly, 6 pixels
/// in each step of 10 milliseconds. On macOS, up and left are positive.
@Suite("Scrolling in Free Mode")
struct FreeModeScrollingTests {
    // MARK: Lines

    @Test("A tap of a scroll key scrolls three lines its own way", arguments: [
        ("M", 0, 3), ("Comma", 0, -3), ("Period", 3, 0), ("Slash", -3, 0),
    ] as [(String, Int32, Int32)])
    func lines(key: String, horizontal: Int32, vertical: Int32) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.tap(key)
        #expect(stage.pointer.lineScrolls == [PointerLineScrollDelta(horizontal: horizontal, vertical: vertical)])
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.count == 1 && stage.frame?.content == .freeMode)
    }

    @Test("The repeats that macOS sends for a held key scroll no more lines")
    func repeats() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        for _ in 1...5 { #expect(stage.send(.repeated("Comma")) == .consume) }
        #expect(stage.pointer.lineScrolls == [.down])
    }

    @Test("The M that opens Free Mode does not scroll, however long it is held")
    func openingKeyDoesNotScroll() {
        let stage = RuntimeStage(.steady)
        stage.openGrid()
        stage.press("M")
        stage.send(.repeated("M"))
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.requests.isEmpty)
        stage.release("M")
        stage.tap("M")
        #expect(stage.pointer.lineScrolls == [.up])
    }

    // MARK: Pixels

    @Test("A held scroll key goes on smoothly until its release")
    func holding() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        stage.advance(by: .milliseconds(30))
        stage.release("Comma")
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.primitives == [
            .lineScroll(.down), .scroll(.down(6)), .scroll(.down(6)), .scroll(.down(6)),
        ])
    }

    @Test("Two opposite scroll keys hold the page still")
    func oppositeKeys() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        stage.press("M")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.primitives == [.lineScroll(.down), .lineScroll(.up)])
        stage.release("M")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.pixelScrolls == [.down(6)])
    }

    @Test("A speed key changes the smooth scroll, but not the lines", arguments: [
        ("J", 15), ("K", 120), ("L", 240), ("Semicolon", 480),
    ] as [(String, Int32)])
    func speedKeys(key: String, pixels: Int32) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press(key)
        stage.press("Comma")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.lineScrolls == [.down])
        #expect(stage.pointer.pixelScrolls.reduce(0) { $0 + $1.vertical } == -pixels)
    }

    @Test("The page scrolls at a new speed from the moment of its key")
    func newSpeed() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        stage.advance(by: .milliseconds(5))
        stage.press("K")
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.pixelScrolls == [.down(12)])
    }

    @Test("What is less than a pixel counts for the next step, even after a tap of another key", arguments: ["D", "K"])
    func partOfPixel(tapped: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("J")
        stage.press("Comma")
        // At a quarter of the speed, a step has 1.5 pixels.
        stage.advance(by: .milliseconds(10))
        stage.tap(tapped)
        stage.advance(by: .milliseconds(20))
        #expect(stage.pointer.pixelScrolls == [.down(1), .down(2), .down(1)])
    }

    @Test("What is less than a pixel is lost when the direction changes")
    func partOfPixelIsLost() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("J")
        for key in ["Comma", "Slash", "Comma", "Slash"] {
            // One step of 1.5 pixels.
            stage.press(key)
            stage.advance(by: .milliseconds(10))
            stage.release(key)
        }
        #expect(stage.pointer.pixelScrolls == [.down(1), .right(1), .down(1), .right(1)])
    }

    @Test("However fast the page scrolls, one step never has more than 100 pixels")
    func fastest() throws {
        let stage = RuntimeStage(try .testing(["freeMode.scrollSpeed": 10_000]))
        stage.openFreeMode()
        stage.press("Semicolon")
        stage.press("Comma")
        stage.advance(by: .milliseconds(20))
        #expect(stage.pointer.pixelScrolls == [.down(100), .down(100)])
    }

    @Test("The settings decide which keys scroll and how far")
    func settings() throws {
        let stage = RuntimeStage(try .testing([
            "freeMode.keys.scrollDown": "H", "freeMode.scrollLines": 7, "freeMode.scrollSpeed": 1_200,
        ]))
        stage.openFreeMode()
        #expect(stage.press("H") == .consume && stage.press("Comma") == .passThrough)
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == [
            .lineScroll(PointerLineScrollDelta(horizontal: 0, vertical: -7)), .scroll(.down(12)),
        ])
    }

    // MARK: Together with movement

    @Test("If keys for both are held, moving and scrolling take turns")
    func turns() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("D")
        stage.press("Comma")
        stage.advance(by: .milliseconds(40))
        #expect(stage.pointer.primitives == [
            .lineScroll(.down),
            .scroll(.down(6)), .move(to: DesktopPoint(x: 106, y: 100)),
            .scroll(.down(6)), .move(to: DesktopPoint(x: 112, y: 100)),
        ])
    }

    @Test("A tap of a scroll key does not slow the pointer down")
    func tapWhileMoving() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.press("D")
        for _ in 1...10 {
            stage.advance(by: .milliseconds(24))
            stage.tap("Comma")
        }
        stage.advance(by: .milliseconds(10))
        // As without the taps: half of what 600 points per second give in this time, because of the slow start.
        #expect(stage.pointer.location == DesktopPoint(x: 175, y: 100))
        #expect(stage.pointer.lineScrolls.count == 10)
    }

    // MARK: While the overlay is late

    @Test("Every press scrolls its lines, in order, although the overlay shows the keys late")
    func pressesBeforeFrame() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.screen.holdAnswers()
        for key in ["Comma", "Slash", "M"] { stage.press(key) }
        #expect(stage.pointer.lineScrolls == [.down], "the frame of the first press is on screen already")
        stage.screen.answerAll()
        stage.settle()
        #expect(stage.pointer.lineScrolls == [.down, .right, .up])
    }

    @Test("Twenty taps in a tenth of a second scroll sixty lines, although the overlay is late")
    func fastTaps() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.holdFrames()
        for _ in 1...20 {
            // The key is up again before anybody can read the keyboard.
            stage.send(.down("Comma"))
            stage.advance(by: .milliseconds(1))
            stage.send(.up("Comma"))
            stage.advance(by: .milliseconds(4))
        }
        #expect(stage.pointer.lineScrolls == [.down], "the first tap has its frame on screen already")
        stage.showFrames()
        #expect(stage.pointer.lineScrolls == [.down, PointerLineScrollDelta(horizontal: 0, vertical: -57)])
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.events.count == 2 && stage.frame?.content == .freeMode)
    }

    @Test("A tap before the first frame scrolls its lines as soon as that frame is on screen")
    func tapBeforeFirstFrame() {
        let stage = RuntimeStage(.steady)
        stage.openGrid()
        stage.holdFrames()
        stage.tap("M", "Comma")
        #expect(stage.pointer.requests.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.lineScrolls == [.down])
    }

    @Test("Taps of opposite scroll keys all count, each in its turn")
    func oppositeTaps() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Comma", "M", "M", "Comma")
        stage.showFrames()
        #expect(stage.pointer.lineScrolls
            == [.down, PointerLineScrollDelta(horizontal: 0, vertical: 6), .down])
    }

    @Test("Taps that wait never scroll more than 100 lines in one event")
    func longestEvent() throws {
        let stage = RuntimeStage(try .testing(["freeMode.scrollLines": 30]))
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Comma", "Comma", "Comma", "Comma", "Comma")
        stage.showFrames()
        #expect(stage.pointer.lineScrolls.map(\.vertical) == [-30, -90, -30])
    }

    @Test("A key that presses a button drops the lines that still wait", arguments: ["Space", "Return"])
    func buttonKeyDropsLines(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.holdFrames()
        stage.tap("Comma", "Comma", key)
        stage.showFrames()
        #expect(stage.pointer.primitives == [.lineScroll(.down)] + .click())
    }

    @Test("The time until the overlay shows the key scrolls no pixel")
    func timeBeforeFrame() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.screen.holdAnswers()
        stage.press("Comma")
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.primitives == [.lineScroll(.down)])
        stage.screen.answerAll()
        stage.settle()
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.primitives == [.lineScroll(.down), .scroll(.down(6))])
    }

    @Test("The person can move the mouse while a scroll key is down. The scroll goes on wherever the pointer is")
    func mouseMovesMeanwhile() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        for x in [200.0, 300, 400] {
            let earlier = stage.pointer.events.count
            stage.pointer.location = DesktopPoint(x: x, y: 100)
            stage.advance(by: .milliseconds(10))
            #expect(stage.pointer.events.count > earlier)
        }
        #expect(stage.frame?.content == .freeMode)
    }

    // MARK: Passwords

    @Test("A password field that gets the focus ends a held scroll")
    func passwordField() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        stage.advance(by: .milliseconds(20))
        stage.secureTypingIsOn.value = true
        let events = stage.pointer.events
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events == events)
        stage.expectAtRest()
        // The key is still down. It is no scroll key any more.
        stage.secureTypingIsOn.value = false
        stage.expectAtRest()
    }
}
