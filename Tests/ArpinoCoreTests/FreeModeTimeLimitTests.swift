import Testing
@testable import ArpinoCore

/// Free Mode closes by itself after a time without a key. With the defaults that is ten seconds.
@Suite("The time limit of Free Mode")
struct FreeModeTimeLimitTests {
    @Test("The settings decide after which time Free Mode closes", arguments: [
        ([:], 10_000), (["freeMode.closeAfterSeconds": 2.5], 2_500),
    ] as [([SettingsPlace: JSONValue], Int)])
    func settings(values: [SettingsPlace: JSONValue], milliseconds: Int) throws {
        let stage = RuntimeStage(try .testing(values))
        stage.openFreeMode()
        #expect(stage.frame?.freeMode?.closesAfterSeconds == Double(milliseconds) / 1_000)
        stage.advance(by: .milliseconds(milliseconds - 1))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        #expect(stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("With a limit of 0 seconds, Free Mode stays open")
    func noLimit() throws {
        let stage = RuntimeStage(try .testing(["freeMode.closeAfterSeconds": 0]))
        stage.openFreeMode()
        #expect(stage.frame?.freeMode?.closesAfterSeconds == nil && stage.timers.pending.isEmpty)
        stage.advance(by: .seconds(100))
        #expect(stage.frame?.content == .freeMode)
    }

    // MARK: What renews it

    @Test("The press of a key renews the limit, and its release does too", arguments: ["D", "Comma", "K", "Space"])
    func renewal(key: String) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.advance(by: .seconds(9))
        stage.press(key)
        stage.advance(by: .seconds(9))
        stage.release(key)
        stage.advance(by: .milliseconds(9_999))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        stage.expectAtRest()
    }

    @Test("A held key does not renew the limit, although the pointer moves", arguments: ["D", "Comma"])
    func heldKey(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press(key)
        stage.advance(by: .milliseconds(9_999))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        #expect(stage.release(key) == .consume, "its press belonged to Free Mode")
        stage.expectAtRest()
    }

    @Test("A key that renews the limit renews it also for the step that waits just then")
    func keyDuringStep() {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.press("Comma")
        stage.advance(by: .milliseconds(9_980))
        let steps = stage.pointer.pixelScrolls.count
        stage.pointer.once(.preparing) {
            stage.meanwhile(.down("D"))
            stage.clock.update { $0 += Duration.milliseconds(20).nanoseconds }
        }
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.pixelScrolls.count == steps + 1 && stage.frame?.content == .freeMode)
    }

    @Test("A key that changes nothing does not renew the limit")
    func keysWithoutMeaning() {
        let stage = RuntimeStage()
        // K is already down when Free Mode opens, so its release means nothing there.
        stage.openGrid()
        stage.press("K")
        stage.tap("M")
        stage.press("A")
        stage.advance(by: .seconds(5))
        #expect(stage.press("Z") == .passThrough && stage.release("Z") == .passThrough)
        #expect(stage.send(.repeated("A")) == .consume)
        stage.release("K")
        stage.advance(by: .milliseconds(4_999))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .milliseconds(1))
        #expect(stage.frame == nil)
    }

    @Test("There is only one timer, however many keys come")
    func oneTimer() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        for _ in 1...20 {
            stage.tap("D", "Comma")
            stage.advance(by: .seconds(1))
            #expect(stage.timers.limits.delays.count == 1)
        }
    }

    // MARK: The end

    @Test("A key that comes after the end, but before the timer, closes Free Mode and does nothing else", arguments: [
        "D", "Comma", "Space", "G",
    ])
    func keyAfterEnd(key: String) {
        let stage = RuntimeStage(.steady)
        stage.openFreeMode()
        stage.advanceWithoutTimers(by: .seconds(10))
        #expect(stage.press(key) == .consume)
        #expect(stage.frame == nil && stage.phase == .ready)
        #expect(stage.release(key) == .consume)
        #expect(stage.pointer.requests.isEmpty)
        stage.expectAtRest()
    }

    @Test("The next Free Mode knows nothing of the keys that were held at the end")
    func nextFreeMode() {
        let stage = RuntimeStage()
        stage.openFreeMode()
        for key in ["A", "K", "Comma"] { stage.press(key) }
        stage.advance(by: .seconds(10))
        #expect(stage.frame == nil)
        stage.pointer.location = DesktopPoint(x: 720, y: 450)
        stage.openFreeMode()
        #expect(stage.frame?.freeMode?.keys == FreeModeHeldKeys())
        #expect(stage.frame?.freeMode?.origin == NormalizedGridPoint(x: 0.5, y: 0.5))
        let events = stage.pointer.events
        stage.advance(by: .milliseconds(100))
        #expect(stage.pointer.events == events)
    }

    @Test("The timer of a Free Mode that is closed does not close the next one")
    func timerOfModeBefore() throws {
        let stage = RuntimeStage()
        stage.openFreeMode()
        let late = try #require(stage.timers.limits.takeNext())
        stage.tap("Escape")
        stage.openFreeMode()
        stage.advanceWithoutTimers(by: .seconds(10))
        late()
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .zero)
        #expect(stage.frame == nil, "its own timer")
    }
}
