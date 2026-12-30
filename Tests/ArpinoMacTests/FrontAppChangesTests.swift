import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// The reports of macOS come from the test. It also says which app lies under a click, and what time it is.
@Suite("Another app comes to the front")
struct FrontAppChangesTests {
    private let center = NotificationCenter(), name = Notification.Name("another app is in front")
    private let clock = Locked<UInt64>(1_000_000_000), changes = Locked(0)
    /// The app that gets the next click. Nil if macOS does not say it in time.
    private let appOnTop = Locked<pid_t?>(700)
    /// How long each question about it may take.
    private let waits = Collector<UInt64>()
    private let source: FrontAppChanges

    init() {
        source = FrontAppChanges(
            center: center, name: name, process: { ($0.object as? NSNumber)?.int32Value },
            processOnTop: { [appOnTop, waits] _, time in
                waits.append(time)
                return appOnTop.value
            },
            now: { [clock] in clock.value })
        source.start { [changes] in changes.increment() }
    }

    private func comesToTheFront(_ process: pid_t) { center.post(name: name, object: NSNumber(value: process)) }

    /// Arpino presses a button of the mouse over this app, or the last check refuses that.
    private func pressButton(over process: pid_t? = 700, isRefused: Bool = false) {
        appOnTop.value = process
        let isPosted = source.pressWillFollow(at: DesktopPoint(x: 100, y: 100))
        if !isRefused { isPosted() }
    }

    @Test("Each change is reported, until the stop")
    func reports() {
        comesToTheFront(700)
        comesToTheFront(800)
        #expect(changes.value == 2)
        source.start { [changes] in changes.value = 10 }
        comesToTheFront(700)
        #expect(changes.value == 10, "the second start replaces the first")
        source.stop()
        changes.value = 0
        comesToTheFront(700)
        #expect(changes.value == 0)
    }

    @Test("A click brings its own app to the front. Only that is not reported, and only once")
    func click() {
        pressButton()
        comesToTheFront(700)
        #expect(changes.value == 0)
        comesToTheFront(700)
        #expect(changes.value == 1)
    }

    @Test("A press that was refused explains no change")
    func refusedPress() {
        pressButton(isRefused: true)
        comesToTheFront(700)
        #expect(changes.value == 1)
    }

    @Test("If another app comes first, the click does not explain the change after that")
    func otherAppFirst() {
        pressButton()
        comesToTheFront(800)
        comesToTheFront(700)
        #expect(changes.value == 2)
    }

    @Test("Quick clicks each explain the change of their own app")
    func quickClicks() {
        for process in [700, 800, 700] as [pid_t] { pressButton(over: process) }
        for process in [700, 800, 700] as [pid_t] { comesToTheFront(process) }
        #expect(changes.value == 0)
    }

    /// A click in the app that is in front already changes nothing.
    @Test("When a click has explained a change, the clicks before it explain none", arguments: [1, 2])
    func olderClicks(count: Int) {
        for _ in 0..<count { pressButton(over: 700) }
        pressButton(over: 800)
        comesToTheFront(800)
        #expect(changes.value == 0)
        comesToTheFront(700)
        #expect(changes.value == 1)
    }

    @Test("That holds for one second after the press", arguments: [
        (Duration.seconds(1), false), (.seconds(1) + .nanoseconds(1), true),
    ])
    func lateChange(time: Duration, isReported: Bool) {
        let isPosted = source.pressWillFollow(at: DesktopPoint(x: 100, y: 100))
        // The last look at a control can take a while.
        clock.update { $0 += 500_000_000 }
        isPosted()
        clock.update { $0 += time.nanoseconds }
        comesToTheFront(700)
        #expect(changes.value == (isReported ? 1 : 0))
    }

    @Test("The app that lay there before the press counts, and not what the click has opened there")
    func openedByTheClick() {
        let isPosted = source.pressWillFollow(at: DesktopPoint(x: 100, y: 100))
        appOnTop.value = 800
        isPosted()
        comesToTheFront(800)
        #expect(changes.value == 1)
    }

    @Test("If macOS does not say in 50 ms which app gets the click, each change is reported")
    func noAnswer() {
        pressButton(over: nil)
        comesToTheFront(700)
        #expect(changes.value == 1 && waits.values == [50_000_000])
    }
}
