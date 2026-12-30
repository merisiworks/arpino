import Testing
@testable import ArpinoCore

/// A page that moves under a click is a risk. So if a scroll key is pressed together with a button key or the drag key,
/// Free Mode closes. That would look like a mistake, so a note says why.
@Suite("Scroll keys and buttons at the same time")
struct KeyClashMessageTests {
    // MARK: The scroll key comes first

    @Test("While a page scrolls, a button key or the drag key closes Free Mode", arguments: [
        (DragKind.buttonKey, FreeModeKeyClash.scrollAndClick),
        (.toggleInFreeMode, .scrollAndDrag), (.holdInFreeMode, .scrollAndDrag),
    ])
    func scrollKeyFirst(kind: DragKind, clash: FreeModeKeyClash) {
        let stage = RuntimeStage(kind.settings)
        stage.openFreeMode()
        stage.press("Slash")
        stage.advance(by: .milliseconds(10))
        let events = stage.pointer.events
        // The first lines, and one step of 6 pixels.
        #expect(events.count == 2)
        #expect(stage.press(kind.key) == .consume)
        #expect(stage.release(kind.key) == .consume)
        #expect(stage.pointer.events == events && stage.clashes == [clash])
        stage.expectAtRest()
    }

    // MARK: The button key comes first

    /// The ways in which scroll keys can begin to scroll.
    enum ScrollKeys: CaseIterable {
        case pressed, tapped
        /// Slash and Period cancel each other, until Period comes up.
        case oneOfTwoReleased
        /// The same, but macOS hides that release, and a check finds it.
        case oneOfTwoFoundUp

        func prepare(on stage: RuntimeStage) {
            guard self == .oneOfTwoReleased || self == .oneOfTwoFoundUp else { return }
            stage.press("Slash")
            stage.press("Period")
        }

        func scroll(on stage: RuntimeStage) {
            switch self {
            case .pressed: #expect(stage.meanwhile(.down("Slash")) == .consume)
            case .tapped:
                stage.meanwhile(.down("Slash"))
                stage.meanwhile(.up("Slash"))
            case .oneOfTwoReleased: #expect(stage.meanwhile(.up("Period")) == .consume)
            case .oneOfTwoFoundUp:
                stage.hideRelease(of: "Period")
                stage.timers.heldKeys.fireNext()
            }
        }
    }

    @Test("Until macOS has confirmed that the button is down, scrolling closes Free Mode",
          arguments: ScrollKeys.allCases, [FakePointer.Moment.preparing, .posted])
    func duringThePress(keys: ScrollKeys, moment: FakePointer.Moment) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        keys.prepare(on: stage)
        let lines = stage.pointer.primitives
        stage.pointer.once(moment, of: { $0.primitive.isPress }) { keys.scroll(on: stage) }
        stage.press("Space")
        // A press that waits is never made. One that macOS has already gets its release.
        #expect(stage.pointer.primitives == lines + (moment == .posted ? .click() : []))
        #expect(stage.clashes == [.scrollAndClick])
        #expect(stage.release("Space") == .consume)
        stage.expectAtRest()
    }

    /// Where the click or the drag is when its button key comes up. The button cannot come up yet.
    enum Unfinished: CaseIterable {
        case waitsForTheOverlay, pressWaits, pressIsPosted, moveWaits, moveIsPosted, releaseWaits

        var events: [PointerEffectPrimitive] {
            switch self {
            case .waitsForTheOverlay, .pressWaits: []
            case .pressIsPosted, .moveWaits, .releaseWaits: .click()
            case .moveIsPosted: [.buttonDown(.primary), .move(to: DesktopPoint(x: 106, y: 100)), .buttonUp(.primary)]
            }
        }

        /// Begins the click or the drag, and does the rest in the middle of it.
        func run(on stage: RuntimeStage, _ rest: @escaping @Sendable () -> Void) {
            switch self {
            case .waitsForTheOverlay:
                stage.holdFrames()
                stage.press("Space")
                rest()
                stage.showFrames()
            case .pressWaits, .pressIsPosted:
                stage.pointer.once(self == .pressWaits ? .preparing : .posted, rest)
                stage.press("Space")
            case .moveWaits, .moveIsPosted:
                stage.press("Space")
                stage.press("D")
                stage.pointer.once(self == .moveWaits ? .preparing : .posted, rest)
                stage.advance(by: .milliseconds(10))
            case .releaseWaits:
                stage.press("Space")
                stage.pointer.once(.preparing, rest)
                stage.release("Space")
            }
        }
    }

    @Test("Scrolling also closes Free Mode if the button key is up again, but its button is not",
          arguments: Unfinished.allCases, [true, false])
    func beforeTheRelease(click: Unfinished, isTapped: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        click.run(on: stage) {
            if click != .releaseWaits { #expect(stage.meanwhile(.up("Space")) == .consume) }
            stage.meanwhile(.down("Slash"))
            if isTapped { stage.meanwhile(.up("Slash")) }
        }
        #expect(stage.pointer.primitives == click.events && stage.clashes == [.scrollAndClick])
        stage.expectAtRest()
    }

    static let keysBeforeTheScrollKey = ["Space", "R", "K", "J", "D", "ArrowDown"]

    /// Taps Space, and in the middle of its click also another key and a scroll key.
    private func click(_ key: String, _ moment: FakePointer.Moment, ofEvent event: Int) -> RuntimeStage {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.pointer.once(moment, ofEvent: event) {
            // The first event is the press, which comes while the key is still down.
            if event == 0 { stage.meanwhile(.up("Space")) }
            stage.typeMeanwhile(key)
            #expect(stage.meanwhile(.down("Slash")) == .consume)
        }
        stage.press("Space")
        if event == 1 { stage.release("Space") }
        return stage
    }

    /// The other key waits until the click is done. If the scroll key waited behind it, the mode would stay open.
    @Test("That is also true if another key was tapped before the scroll key", arguments: keysBeforeTheScrollKey, [
        (0, .preparing), (0, .checked), (0, .posted), (0, .submitted), (1, .preparing),
    ] as [(Int, FakePointer.Moment)])
    func afterAnotherKey(key: String, place: (event: Int, moment: FakePointer.Moment)) {
        let stage = click(key, place.moment, ofEvent: place.event)
        // A press that waits is never made.
        #expect(stage.pointer.primitives == (place == (0, .preparing) ? [] : .click()))
        #expect(stage.clashes == [.scrollAndClick])
        stage.expectAtRest()
    }

    @Test("Once the button comes up, the scroll key scrolls, unless another button key was tapped before it",
          arguments: keysBeforeTheScrollKey, [FakePointer.Moment.checked, .posted, .submitted])
    func afterTheLastCheck(key: String, moment: FakePointer.Moment) {
        let stage = click(key, moment, ofEvent: 1), isButton = ButtonKey(rawValue: key) != nil
        #expect(stage.pointer.primitives.filter { $0.isPress || $0.isRelease } == .click())
        #expect(stage.clashes == (isButton ? [.scrollAndClick] : []) && (stage.frame == nil) == isButton)
        if !isButton { #expect(stage.pointer.lineScrolls.count == 1) }
    }

    @Test("If a scroll key waits for the end of a click, the next button key closes Free Mode, too")
    func buttonKeyBeforeTheLines() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Space")
        stage.pointer.once(.posted, of: { $0.primitive.isRelease }) {
            stage.meanwhile(.down("Slash"))
            stage.holdFrames()
        }
        stage.release("Space")
        #expect(stage.pointer.primitives == .click() && stage.frame?.content == .freeMode)
        #expect(stage.press("Space") == .consume)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click() && stage.clashes == [.scrollAndClick])
        stage.expectAtRest()
    }

    // MARK: The message

    @Test("The reason comes as soon as every button is up",
          arguments: [Unfinished.waitsForTheOverlay, .pressWaits, .pressIsPosted])
    func order(click: Unfinished) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        click.run(on: stage) { stage.meanwhile(.down("Slash")) }
        let afterFreeMode = stage.statuses.drop { $0 == .ready }.drop { $0 == .modeOpen }
        // Once macOS has the press, Arpino cannot say that it is ready.
        #expect(Array(afterFreeMode) == (click == .pressIsPosted ? [.unavailable(.pointerReleaseUnconfirmed)] : [])
            + [.modeClosed(.keyClash(.scrollAndClick))])
    }

    @Test("The reason comes once, and not again after the next Free Mode")
    func nextFreeMode() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Slash")
        stage.tap("Space")
        stage.release("Slash")
        #expect(stage.clashes == [.scrollAndClick])
        stage.openFreeMode()
        stage.tap("Escape")
        #expect(stage.clashes == [.scrollAndClick])
        stage.expectAtRest()
    }

    @Test("A pause is more important. If it comes before the reason, there is none after Resume",
          arguments: [true, false])
    func pauseIsFaster(isBeforeTheClash: Bool) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        if isBeforeTheClash {
            stage.press("Slash")
            stage.runtime.setPaused(true)
            stage.press("Space")
        } else {
            Unfinished.pressIsPosted.run(on: stage) {
                stage.meanwhile(.down("Slash"))
                stage.runtime.setPaused(true)
            }
        }
        #expect(stage.status == .paused)
        stage.runtime.setPaused(false)
        #expect(stage.status == .ready && stage.clashes.isEmpty)
    }

    /// Other ends of Free Mode, also with scroll keys and a button.
    enum OtherEnd: CaseIterable {
        case escape, escapeDuringADrag, scrollKeyDuringADrag, scrollKeysAroundAClick, timeLimit, backToTheGrid
        case hiddenRelease, hiddenReleaseAndScrollKeys

        func happens(on stage: RuntimeStage) {
            switch self {
            case .escape: stage.tap("Escape")
            case .escapeDuringADrag:
                stage.press("Space")
                stage.tap("Escape")
            case .scrollKeyDuringADrag:
                stage.press("Space")
                stage.tap("Slash")
                stage.tap("Escape")
            case .scrollKeysAroundAClick:
                stage.press("Slash")
                stage.press("Period")
                stage.tap("Space")
                stage.tap("Escape")
            case .timeLimit: stage.advance(by: .seconds(10))
            case .backToTheGrid: stage.tap("G", "Escape")
            case .hiddenRelease:
                stage.press("Space")
                stage.hideRelease(of: "Space")
                stage.advance(by: .milliseconds(80))
            case .hiddenReleaseAndScrollKeys:
                stage.press("Slash")
                stage.press("Period")
                stage.press("Space")
                stage.hideRelease(of: "Space")
                stage.advance(by: .milliseconds(50))
                stage.hideRelease(of: "Period")
                stage.advance(by: .milliseconds(30))
            }
        }
    }

    @Test("If Free Mode ends in any other way, there is no reason", arguments: OtherEnd.allCases)
    func otherEnd(end: OtherEnd) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        end.happens(on: stage)
        #expect(stage.clashes.isEmpty)
        stage.expectAtRest()
    }
}

private extension RuntimeStage {
    /// The clashes that the app got.
    var clashes: [FreeModeKeyClash] {
        statuses.compactMap { if case .modeClosed(.keyClash(let clash)) = $0 { clash } else { nil } }
    }
}
