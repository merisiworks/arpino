import Testing
@testable import ArpinoCore

/// After each click the next grid opens by itself, and one key repeats the last click.
@Suite("Continuous Grid")
struct ContinuousGridTests {
    // MARK: On and off

    @Test("B turns it on and off. Both times the grid begins anew, and the chosen click stays")
    func onAndOff() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageDown", "V", "A")
        for isOn in [true, false] {
            stage.tap("B")
            #expect(stage.frame?.isContinuous == isOn && stage.frame?.stage == .fullGrid)
            #expect(stage.frame?.action == .click(.secondary, .two))
        }
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("Each click opens the next grid with the same click. Once B has turned it off, a click closes the grid")
    func clicks() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("PageDown", "B")
        for count in 1...2 {
            stage.tap("A", "Y", "H")
            #expect(stage.pointer.primitives.count == 3 * count)
            #expect(stage.frame?.stage == .fullGrid && stage.frame?.isContinuous == true)
        }
        stage.tap("B", "A", "Y", "H")
        let click = [PointerEffectPrimitive].click(.secondary, at: spot)
        #expect(stage.pointer.primitives == click + click + click)
        stage.expectAtRest()
    }

    @Test("The next grid also follows a click in the middle, with or without a nudge",
          arguments: ["Return", "Space"], [false, true])
    func clickInTheMiddle(key: String, isNudged: Bool) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B")
        stage.press(key)
        if isNudged { stage.tap("ArrowRight") }
        stage.release(key)
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: isNudged ? 721 : 720, y: 450)))
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.isContinuous == true)
    }

    @Test("Here Guided suggests nothing. Each last letter clicks its spot at once")
    func guided() {
        let stage = RuntimeStage(isGuided: true)
        stage.openGrid()
        stage.tap("B", "A", "Y", "H")
        #expect(stage.pointer.primitives == .click(at: spot) && stage.frame?.content == .grid(.fullGrid))
        #expect(stage.guided.searches.isEmpty && stage.guided.cellSearches.isEmpty)
    }

    /// Then no click opens the next grid.
    @Test("While clicks are off, the next letter begins the next spot, and B ends it at any time",
          arguments: [["A", "Y", "H"], ["A", "Y", "Space"], ["A", "Return"], ["Space"]])
    func clicksAreOff(keys: [String]) {
        let stage = RuntimeStage(clicksAreOn: false)
        stage.openGrid()
        stage.tap("B")
        for _ in 1...2 {
            keys.dropLast().forEach { stage.tap($0) }
            // The next letter can also come before the last key is up.
            stage.press(keys.last!)
            #expect(stage.frame?.stage == .resolved)
            stage.press("S")
            stage.release(keys.last!)
            stage.release("S")
            #expect(stage.frame?.stage == .rowSelected && stage.frame?.isContinuous == true)
            stage.tap("Delete")
            #expect(stage.frame?.stage == .fullGrid)
        }
        keys.forEach { stage.tap($0) }
        #expect(stage.frame?.stage == .resolved)
        stage.tap("B")
        #expect(stage.frame?.stage == .fullGrid && stage.frame?.isContinuous == false)
        keys.forEach { stage.tap($0) }
        stage.tap("S", "B")
        #expect(stage.frame?.stage == .resolved && stage.frame?.isContinuous == false)
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("Free Mode and another display end it", arguments: [["M", "G"], ["RightBracket"]])
    func end(keys: [String]) {
        let stage = stageAfterClick(displays: .twoDisplays)
        for key in keys { stage.tap(key) }
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.isContinuous == false)
        #expect(stage.frame?.gridRepeatKeyName == nil, "the last click is forgotten")
    }

    // MARK: Fast typing. `FastTypingTests` compares whole sequences.

    @Test("A key that is still down from the choice does not stop the click")
    func heldKey() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B")
        stage.press("A")
        stage.tap("Y", "H")
        #expect(stage.pointer.primitives == .click(at: spot) && stage.frame?.content == .grid(.fullGrid))
        stage.release("A")
        #expect(stage.frame?.content == .grid(.fullGrid), "the A belongs to the click")
    }

    @Test("The keys that come during a click wait. Meanwhile, the overlay keeps showing the click")
    func keysDuringAClick() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "Y")
        stage.press("H")
        let clicking = stage.frame
        stage.pointer.once(.preparing) {
            stage.runtime.tap("PageDown", "S", "Y", "Delete")
            #expect(stage.frame == clicking)
        }
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: spot))
        #expect(stage.frame?.stage == .rowSelected && stage.frame?.action == .click(.secondary, .one))
    }

    /// A macro types without any pause. So a key can go down again when its press has just counted, and its release
    /// still waits behind that.
    @Test("No click is lost if its key is pressed again before its release has counted")
    func keyBehindItsOwnRelease() {
        let stage = RuntimeStage(), slow = RuntimeStage()
        for stage in [stage, slow] {
            stage.openGrid()
            stage.tap("B", "A", "Y")
        }
        stage.pointer.once(.preparing) {
            stage.typeMeanwhile("S", "D", "F")
            stage.screen.once(before: { $0.stage == .resolved }) {
                stage.typeMeanwhile("F", "D", "S", "Tab")
                stage.screen.once(before: { $0.gridRepeat != nil }) { stage.typeMeanwhile("Tab") }
            }
        }
        stage.tap("H")
        slow.tap("H", "S", "D", "F")
        slow.tap("F", "D", "S", "Tab", "Tab")
        #expect(slow.pointer.pressPlaces.count == 5)
        #expect(stage.pointer.primitives == slow.pointer.primitives && stage.frame == slow.frame)
    }

    @Test("If the keys behind a click are forgotten at that moment, the click whose key is up already is still made",
          arguments: [[], ["Tab"]])
    func forgottenBehindARelease(keys: [String]) {
        let stage = stageAfterClick()
        stage.pointer.once(.preparing) {
            for key in ["Tab"] + keys { stage.typeMeanwhile(key) }
            stage.meanwhile(.down("A"))
            // The release of this A is lost, so nobody knows what was typed.
            stage.screen.once(before: { $0.gridRepeat != nil }) { stage.meanwhile(.down("A")) }
        }
        stage.tap("Tab")
        #expect(stage.pointer.pressPlaces == [spot, spot, spot] && stage.frame?.content == .grid(.fullGrid))
        stage.advance(by: .milliseconds(400))
        stage.release("A")
        stage.tap("Tab")
        #expect(stage.pointer.pressPlaces.count == 4, "no key is left down")
    }

    /// The mode closes in the middle of a click, and the person has typed on already.
    enum Closing: CaseIterable {
        case escape, shortcut, mouse, refusedClick

        func happens(on stage: RuntimeStage) {
            switch self {
            case .escape: stage.meanwhile(.down("Escape"))
            case .shortcut: stage.meanwhile(.down("P", [.command]))
            case .mouse: stage.runtime.mouseButtonPressed()
            case .refusedClick: stage.pointer.decide { _ in .isRefused }
            }
        }
    }

    @Test("If the grid closes meanwhile, the keys that wait do nothing, also not in the next grid",
          arguments: Closing.allCases)
    func closing(_ closing: Closing) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "Y")
        stage.pointer.once(.preparing) {
            stage.runtime.tap("A", "Y", "Space")
            closing.happens(on: stage)
        }
        stage.tap("H")
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
        stage.openGrid()
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    // MARK: The repeat key

    @Test("Tab shows the last click, and its release repeats it, whatever is chosen now")
    func repeatKey() {
        let stage = stageAfterClick(choosing: ["PageDown", "V"])
        let click = [PointerEffectPrimitive].click(.secondary, count: 2, at: spot)
        #expect(stage.frame?.gridRepeatKeyName == "Tab")
        stage.tap("PageDown")
        for count in 1...2 {
            stage.press("Tab")
            #expect(stage.frame?.gridRepeat?.action == .click(.secondary, .two))
            #expect(stage.frame?.markedPoint == spot)
            #expect(stage.send(.repeated("Tab")) == .consume)
            #expect(stage.pointer.primitives.count == 5 * count, "nothing is clicked before the release")
            stage.release("Tab")
            #expect(stage.pointer.primitives.suffix(5) == click[...])
            #expect(stage.frame?.gridRepeat == nil && stage.frame?.action == .click(.middle, .two))
        }
        #expect(stage.pointer.primitives.count == 15)
    }

    @Test("The settings decide which key repeats")
    func otherRepeatKey() throws {
        let stage = stageAfterClick(try .testing(["grid.repeatKey": "I"]))
        #expect(stage.frame?.gridRepeatKeyName == "I")
        stage.tap("Tab")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.tap("I")
        #expect(stage.pointer.primitives == .click(at: spot) + .click(at: spot))
    }

    /// The moments when there is nothing to repeat.
    enum NothingToRepeat: CaseIterable {
        case noClickYet, turnedOff, turnedOffAndOn, rowIsChosen

        func stage() -> RuntimeStage {
            let stage = RuntimeStage()
            stage.openGrid()
            switch self {
            case .noClickYet: stage.tap("B")
            case .turnedOff: stage.tap("B", "A", "Y", "H", "B")
            case .turnedOffAndOn: stage.tap("B", "A", "Y", "H", "B", "B")
            case .rowIsChosen: stage.tap("B", "A", "Y", "H", "A")
            }
            return stage
        }
    }

    @Test("Tab does nothing while there is nothing to repeat", arguments: NothingToRepeat.allCases)
    func nothingToRepeat(moment: NothingToRepeat) {
        let stage = moment.stage(), frame = stage.frame, events = stage.pointer.events
        stage.tap("Tab")
        #expect(stage.frame == frame && stage.pointer.events == events && stage.phase == .modeOpen)
    }

    @Test("If Tab comes up before the overlay shows the click, the click waits for that")
    func releaseBeforeTheOverlay() {
        let stage = stageAfterClick()
        stage.holdFrames()
        stage.tap("Tab")
        #expect(stage.pointer.primitives == .click(at: spot) && stage.frame?.gridRepeat != nil)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: spot) + .click(at: spot))
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.isContinuous == true)
    }

    @Test("The next spot can begin while Tab is still down. It counts after the click of Tab")
    func nextSpotDuringTab() {
        let stage = stageAfterClick()
        stage.press("Tab")
        stage.tap("A")
        #expect(stage.frame?.gridRepeat != nil && stage.frame?.content == .grid(.fullGrid))
        stage.release("Tab")
        #expect(stage.pointer.primitives == .click(at: spot) + .click(at: spot))
        #expect(stage.frame?.gridRepeat == nil && stage.frame?.stage == .rowSelected)
    }

    @Test("Delete takes the click of Tab back while Tab is down. After that, it counts for the next spot")
    func takingBack() {
        let stage = stageAfterClick()
        stage.press("Tab")
        stage.tap("Delete")
        #expect(stage.frame?.gridRepeat == nil)
        stage.release("Tab")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.holdFrames()
        stage.tap("Tab", "A", "S", "Delete")
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: spot) + .click(at: spot), "it can still be repeated")
        #expect(stage.frame?.stage == .rowSelected)
    }

    @Test("As long as the key of a click is down, Delete takes the click back, also behind letters for the next spot",
          arguments: ["H", "Space"], [0, 2])
    func takingBackBehindTheNextLetters(key: String, steps: Int) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "Y")
        stage.press(key)
        for _ in 0..<steps { stage.tap("ArrowRight") }
        stage.tap("S", "D", "Delete")
        stage.release(key)
        #expect(stage.pointer.events.isEmpty && stage.frame?.content == .grid(.cellSelected))
        // The letters were meant for the next grid.
        stage.tap("F")
        #expect(stage.frame?.content == .grid(.cellSelected))
        stage.advance(by: .milliseconds(400))
        stage.tap("H")
        #expect(stage.pointer.primitives == .click(at: spot))
    }

    @Test("That does not depend on the speed. All of it can come while the click before is still on its way",
          arguments: [0, 2])
    func takingBackWhatWasTypedAhead(steps: Int) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "Y")
        stage.pointer.once(.preparing, of: \.primitive.isPress) {
            stage.typeMeanwhile("A", "Y")
            #expect(stage.meanwhile(.down("H")) == .consume)
            for _ in 0..<steps { stage.typeMeanwhile("ArrowRight") }
            stage.typeMeanwhile("S", "Delete")
            #expect(stage.meanwhile(.up("H")) == .consume)
            // These come too late, as they do for a click that did not wait.
            stage.typeMeanwhile("S", "D")
        }
        stage.tap("H")
        #expect(stage.pointer.primitives == .click(at: spot) && stage.frame?.content == .grid(.cellSelected))
        stage.advance(by: .milliseconds(400))
        stage.tap("H")
        #expect(stage.pointer.primitives == .click(at: spot) + .click(at: spot))
    }

    @Test("If nothing was typed between that key and Delete, the next letter counts, however fast it comes",
          arguments: [false, true])
    func letterAfterDelete(isTypedAhead: Bool) {
        let stage = RuntimeStage(), keys: [KeyEvent] = [
            .down("H"), .down("Delete"), .up("Delete"), .up("H"), .down("S"), .up("S"),
        ]
        stage.openGrid()
        stage.tap("B", "A", "Y")
        if isTypedAhead {
            stage.pointer.once(.preparing, of: \.primitive.isPress) {
                stage.typeMeanwhile("A", "Y")
                for key in keys { #expect(stage.meanwhile(key) == .consume) }
            }
        }
        stage.tap("H")
        if !isTypedAhead {
            stage.tap("A", "Y")
            for key in keys { stage.send(key) }
        }
        // The spot of A, Y and S.
        #expect(stage.pointer.primitives == .click(at: spot) + .click(at: DesktopPoint(x: 1384, y: 7)))
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    /// The person means these letters for the next click.
    @Test("While Arpino tries to let go of the button of a click, the letters of the next one stay with Arpino")
    func typingDuringTheCleanup() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("B", "A", "Y")
        stage.pointer.decide { $0.primitive.isRelease && !$0.isCleanup ? .isRefused : .arrives }
        stage.pointer.once(.posted, of: \.isCleanup) {
            #expect(stage.meanwhile(.down("A")) == .consume && stage.meanwhile(.up("A")) == .consume)
        }
        stage.tap("H")
        #expect(stage.pointer.heldButtons.isEmpty && stage.frame == nil)
    }

    // MARK: Helpers

    /// Continuous Grid after one click at the spot of A, Y and H. The keys before choose the click.
    private func stageAfterClick(
        _ settings: RuntimeSettings = .testing, displays: DisplaySnapshot = .oneDisplay,
        choosing keys: [String] = []
    ) -> RuntimeStage {
        let stage = RuntimeStage(settings, displays: displays)
        stage.openGrid()
        for key in keys + ["B", "A", "Y", "H"] { stage.tap(key) }
        #expect(stage.frame?.isContinuous == true && !stage.pointer.events.isEmpty)
        return stage
    }
}

/// The spot of A, Y and H on the display of 1440 by 900 points.
private let spot = DesktopPoint(x: 1384, y: 21)
