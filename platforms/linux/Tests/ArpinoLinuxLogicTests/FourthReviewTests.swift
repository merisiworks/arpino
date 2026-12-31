@testable import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

/// What the fourth review found, each as the shortest story that went wrong.
@Suite struct FourthReviewTests {
    private static let mouse = SimulatedKernel.mouse

    private func rig(_ devices: [LinuxDeviceID] = [Rig.board]) -> Rig {
        Rig(bindings: LinuxInputSafetyTests.rightControlTap, devices: devices)
    }
    /// The next plain tap works, and only that one.
    private func expectNextTapCounts(_ rig: Rig) {
        #expect(rig.runtime.gestures.isEmpty)
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.count == 1)
    }

    // MARK: 3: a name that is used again

    /// The mouse goes and a keyboard comes, both before Arpino looks. The name
    /// is known, what is behind it is not.
    @Test(arguments: [true, false], [true, false])
    func aKeyboardWithTheNameOfAMouseIsNoticed(isOpen: Bool, namesAreLost: Bool) {
        let rig = rig()
        if isOpen { rig.setSession(true) }
        rig.kernel.unplug(Self.mouse)
        rig.kernel.plug(Rig.second, as: "event9")
        if namesAreLost { rig.kernel.loseNames() }
        rig.read()
        #expect(!rig.sessionActive && rig.kernel.grabbed.isEmpty)
        #expect(rig.custody.devices.contains(Rig.second))
        if rig.outcome != .running { rig.begin() }
        rig.kernel.key(Key.a, 1, on: Rig.second)
        rig.read()
        rig.tap(Key.rightCtrl)
        rig.up(Key.a, on: Rig.second)
        expectNextTapCounts(rig)
    }

    @Test func aKeyboardWithTheNameOfAKeyboardIsNoticed() {
        let rig = rig([Rig.board, Rig.second])
        rig.setSession(true)
        let name = rig.kernel.node(of: Rig.second)!
        rig.kernel.unplug(Rig.second)
        rig.kernel.plug(7, held: [Key.a], as: name)
        rig.read()
        #expect(!rig.sessionActive && rig.kernel.grabbed.isEmpty)
        if rig.outcome != .running { rig.begin() }
        #expect(rig.custody.devices.contains(7) && !rig.custody.devices.contains(Rig.second))
        rig.tap(Key.rightCtrl)
        rig.up(Key.a, on: 7)
        expectNextTapCounts(rig)
    }

    /// Its file was still there when Arpino looked, and nothing could be found
    /// out about it any more. What is gone keeps nothing closed.
    @Test(arguments: [true, false], [true, false])
    func aDeviceThatGoesWhileItIsLookedAtChangesNothing(isKeyboard: Bool, namesAreLost: Bool) {
        let rig = rig()
        rig.setSession(true)
        rig.kernel.plug(7, isKeyboard: isKeyboard)
        rig.kernel.fleeting = [7]
        if namesAreLost { rig.kernel.loseNames() }
        rig.read()
        #expect(rig.kernel.fleeting.isEmpty)
        #expect(rig.sessionActive && rig.outcome == .running && rig.custody.ownsEveryKeyboard && rig.notes.isEmpty)
        // One that comes after it, by the same name, is noticed.
        rig.kernel.plug(8, as: "event7")
        rig.read()
        #expect(!rig.sessionActive && rig.kernel.grabbed.isEmpty)
        if rig.outcome != .running { rig.begin() }
        #expect(rig.custody.devices.contains(8))
        expectNextTapCounts(rig)
    }

    /// A button was down on it during the tap, or it was clicked. Nobody could
    /// see that, so the tap does not count.
    @Test(arguments: ["before the look", "during it", "and nobody was told"])
    func aMouseThatCameAndWentDuringATapDropsIt(when: String) {
        let rig = rig()
        rig.kernel.plug(7, held: [Key.mouseLeft], isKeyboard: false)
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        if when == "during it" { rig.kernel.fleeting = [7] } else { rig.kernel.unplug(7) }
        if when == "and nobody was told" { rig.kernel.loseNames() }
        rig.read()
        expectNextTapCounts(rig)
    }

    /// Arpino looked at it when it came, and it is nothing for Arpino. When it
    /// goes, a tap in progress still counts.
    @Test(arguments: [true, false]) func aStrangerThatGoesDuringATapDoesNotMatter(isAskedAgain: Bool) {
        let rig = rig()
        rig.kernel.strangers = [7]
        rig.kernel.plug(7, isKeyboard: false)
        rig.read()
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.read()
        if isAskedAgain { rig.kernel.fleeting = [7]; rig.kernel.touch(7) } else { rig.kernel.unplug(7) }
        rig.read()
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.read()
        #expect(rig.runtime.gestures.count == 1 && rig.notes.isEmpty)
        // Whatever comes and goes by that name later is not that device.
        rig.setSession(false)
        rig.kernel.plug(8, held: [Key.mouseLeft], isKeyboard: false, as: "event7")
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.kernel.unplug(8)
        rig.read()
        #expect(rig.runtime.gestures.count == 1)
    }

    /// The news of names was lost and the folder cannot be read. A keyboard may
    /// have come that nobody told of.
    @Test func aListThatCannotBeReadKeepsTheGridClosed() {
        let rig = rig()
        rig.setSession(true)
        rig.kernel.isListable = false
        rig.kernel.plug(Rig.second)
        rig.kernel.loseNames()
        rig.read()
        #expect(!rig.sessionActive && rig.kernel.grabbed.isEmpty)
        if rig.outcome != .running { rig.begin() }
        #expect(rig.notes == [.deviceUnreadable] && rig.rounds.table.hasUnreadable)
        rig.kernel.isListable = true
        rig.read()
        #expect(rig.notes.isEmpty && rig.custody.devices.contains(Rig.second))
        expectNextTapCounts(rig)
    }

    // MARK: 4: something held where Arpino takes nothing

    /// 0x14A is a touch, 0x14B a button of a pen.
    @Test(arguments: [Key.mouseLeft, 0x114, 0x14A, 0x14B, Key.a, Key.leftShift] as [UInt16])
    func whatIsHeldOnAMouseKeepsTheGridClosed(code: UInt16) {
        let rig = rig()
        rig.kernel.toggle(code, on: Self.mouse)
        rig.read()
        rig.tap(Key.rightCtrl)
        rig.kernel.toggle(code, on: Self.mouse)
        rig.read()
        expectNextTapCounts(rig)
    }

    @Test func aHoveringPenIsNothingHeld() {
        let rig = rig()
        rig.kernel.others[Self.mouse]!.held = [0x140, 0x145, 0x14D]
        expectNextTapCounts(rig)
    }

    @Test func aMouseThatDoesNotAnswerKeepsTheGridClosed() {
        let rig = rig()
        rig.kernel.others[Self.mouse]!.isAskable = false
        rig.tap(Key.rightCtrl)
        #expect(rig.runtime.gestures.isEmpty)
        rig.kernel.others[Self.mouse]!.isAskable = true
        rig.read()
        expectNextTapCounts(rig)
    }

    /// Found by the random schedules: held during the whole tap, and let go
    /// before Arpino read any of it. The answer to "what is held" is nothing.
    @Test func aButtonLetGoBeforeTheTapWasReadCounts() {
        let rig = rig()
        rig.kernel.toggle(Key.mouseLeft, on: Self.mouse)
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        rig.kernel.toggle(Key.mouseLeft, on: Self.mouse)
        rig.read()
        expectNextTapCounts(rig)
    }

    @Test(arguments: [true, false]) func aKeyOnAKeyboardThatIsNeverTakenCounts(isLetGoAtOnce: Bool) {
        let rig = rig()
        rig.attach(Rig.second, isExcluded: true)
        rig.kernel.key(Key.a, 1, on: Rig.second)
        if !isLetGoAtOnce { rig.read() }
        rig.kernel.key(Key.rightCtrl, 1, on: Rig.board)
        rig.kernel.key(Key.rightCtrl, 0, on: Rig.board)
        if isLetGoAtOnce { rig.kernel.key(Key.a, 0, on: Rig.second) }
        rig.read()
        if !isLetGoAtOnce { rig.up(Key.a, on: Rig.second) }
        expectNextTapCounts(rig)
    }

    // MARK: 5: news of the mouse that never came

    @Test(arguments: ["dropped", "unplugged"]) func aButtonWhoseReleaseWasLostDoesNotStayDown(how: String) {
        let rig = rig()
        rig.down(Key.rightCtrl)
        rig.kernel.toggle(Key.mouseLeft, on: Self.mouse)
        rig.read()
        if how == "unplugged" {
            rig.kernel.unplug(Self.mouse)
        } else {
            rig.kernel.toggle(Key.mouseLeft, on: Self.mouse)
            rig.kernel.pointer(nil)
        }
        rig.read()
        rig.up(Key.rightCtrl)
        #expect(!rig.watching)
        expectNextTapCounts(rig)
    }

    /// The press was read and waits to be decided on when the news of the
    /// release is dropped. By then the kernel was asked, and says that it is up.
    @Test func aButtonThatWaitedWhenItsReleaseWasLostDoesNotStayDown() {
        let rig = rig()
        rig.down(Key.rightCtrl)
        rig.kernel.toggle(Key.mouseLeft, on: Self.mouse)
        #expect(rig.rounds.round(held: { _ in nil }) == .running)
        #expect(rig.rounds.queue.hasPointers)
        rig.kernel.toggle(Key.mouseLeft, on: Self.mouse)
        rig.kernel.pointer(nil)
        rig.read()
        rig.up(Key.rightCtrl)
        #expect(!rig.watching)
        expectNextTapCounts(rig)
    }

    // MARK: 6: a repair that somebody else swallowed

    /// Written, and still the desktop did not get it: another program took the
    /// keyboard just then. It is owed until the desktop has it.
    @Test func aRepairCountsOnlyWhenTheDesktopHasIt() {
        let rig = rig([Rig.board, Rig.second])
        rig.kernel.busy = [Rig.second]
        rig.kernel.duringGrab = { rig.kernel.key(Key.leftShift, 1, on: Rig.board) }
        rig.kernel.afterGrab = { rig.kernel.key(Key.leftShift, 0, on: Rig.board) }
        rig.kernel.duringUngrab = { rig.kernel.busy = [Rig.board, Rig.second] }
        rig.tap(Key.rightCtrl)
        #expect(!rig.kernel.desktop.isNothingDown && rig.outcome != .running)
        rig.kernel.busy = []
        rig.begin()
        rig.read()
        #expect(rig.kernel.desktop.isNothingDown && rig.notes.isEmpty)
        expectNextTapCounts(rig)
    }

    // MARK: Found on the way

    /// The kernel repeats a key whose press Arpino never saw. It is down all
    /// the same, and once it is up, it is up.
    @Test func aRepeatedKeyIsDownUntilItComesUp() {
        let rig = rig([Rig.board, Rig.second])
        rig.kernel.busy = [Rig.second]
        rig.kernel.key(Key.a, 1, on: Rig.second)
        rig.kernel.busy = []
        rig.kernel.key(Key.a, 2, on: Rig.second)
        rig.read()
        rig.tap(Key.rightCtrl)
        rig.up(Key.a, on: Rig.second)
        expectNextTapCounts(rig)
    }

    // MARK: 9: asleep until somebody says otherwise

    @Test func aSleepThatNobodyEndedWaitsForThePerson() {
        var facts = LinuxSessionFacts()
        _ = facts.replace(with: [])
        #expect(!facts.isWaitingForWake)
        _ = facts.block(.sleeping)
        #expect(facts.isAsleep && !facts.isWaitingForWake)
        // Locked as well: then unlocking comes first.
        _ = facts.replace(with: .lockedHint)
        #expect(!facts.isWaitingForWake)
        _ = facts.replace(with: [])
        #expect(facts.isWaitingForWake && !facts.isUsable)
        _ = facts.block(.lockedHint)
        #expect(!facts.isWaitingForWake)
        _ = facts.replace(with: [])
        facts.awake()
        #expect(!facts.isWaitingForWake && !facts.isAsleep && !facts.isUsable)
        #expect(facts.replace(with: []) == [.resumed] && facts.isUsable)
    }

    // MARK: arpino --watch-tap

    private func report(_ keys: [(UInt16, Int32, String, UInt64)]) -> (LinuxTapReport, [String]) {
        var report = LinuxTapReport()
        let said = keys.compactMap { code, value, device, milliseconds in
            report.add(LinuxKeyEvent(
                device: 1, code: code, value: value, timeNanoseconds: milliseconds * 1_000_000), from: device)
        }
        return (report, said)
    }

    @Test func aTapThatComesOnceIsGood() {
        let (report, said) = report([
            (Key.a, 1, "one", 100), (Key.a, 0, "one", 150),
            (Key.rightCtrl, 1, "one", 300), (Key.rightCtrl, 2, "one", 350), (Key.rightCtrl, 0, "one", 400),
        ])
        #expect(said == ["one: another key", "one: Right Ctrl"])
        #expect(report.taps == [.init(device: "one")] && report.conclusion.hasPrefix("Good"))
    }

    /// The other device may send its key a little before, during or, for as
    /// long as the key is down, after.
    @Test(arguments: [280, 300, 390] as [UInt64], [Key.rightCtrl, Key.a])
    func aTapThatComesTwiceIsNoticed(moment: UInt64, code: UInt16) {
        let keys: [(UInt16, Int32, String, UInt64)] = [
            (Key.rightCtrl, 1, "one", 300), (code, 1, "two", moment),
            (Key.rightCtrl, 0, "one", 400), (code, 0, "two", 401),
        ]
        let (report, said) = report(keys.sorted { $0.3 < $1.3 })
        #expect(said.count == 2 && !said.contains { $0.contains("\(code)") })
        #expect(report.taps.contains(.init(device: "one", others: ["two"])))
        #expect(report.conclusion.contains("one and two"))
    }

    @Test func aTapNobodyMadeSaysNothing() {
        #expect(report([(Key.a, 1, "one", 1), (Key.a, 0, "one", 2)]).0.conclusion.contains("not pressed"))
    }
}
