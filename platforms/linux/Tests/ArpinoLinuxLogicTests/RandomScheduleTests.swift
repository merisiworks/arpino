import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

/// Random schedules of everything that can happen around a tap, a session and
/// its end, and after each step the rules that must hold whatever the order,
/// checked against what the simulated kernel and desktop know.
///
/// `ARPINO_SCHEDULES` sets how many (100,000 unless told otherwise) and
/// `ARPINO_SEED` the first seed. A failure names its seed; to repeat just that
/// one, set both.
@Suite("Random schedules")
struct RandomScheduleTests {
    private static let environment = ProcessInfo.processInfo.environment
    static let count = environment["ARPINO_SCHEDULES"].flatMap(UInt64.init) ?? 100_000
    /// Half are the same in every run, half are new ones.
    static let first = environment["ARPINO_SEED"].flatMap(UInt64.init)
    static let fresh = first ?? UInt64(Date().timeIntervalSince1970) * 1_000_000

    @Test func theRulesHoldInEveryOrder() {
        let shards = max(1, min(16, ProcessInfo.processInfo.activeProcessorCount - 2))
        let lock = NSLock()
        nonisolated(unsafe) var broken: [String] = [], total = Tally()
        DispatchQueue.concurrentPerform(iterations: shards) { shard in
            var tally = Tally(), mine: [String] = []
            for index in stride(from: UInt64(shard), to: Self.count, by: shards) where mine.count < 3 {
                let isFresh = Self.first != nil || index >= Self.count / 2
                let schedule = Schedule(seed: isFresh ? Self.fresh + index : index)
                if let fault = schedule.run() { mine.append(fault) }
                tally.add(schedule.tally)
            }
            lock.withLock { broken += mine; total.add(tally) }
        }
        print("random schedules: \(Self.count), of them seeds 0 to \(Self.count / 2) and from \(Self.fresh); \(total)")
        for fault in broken.prefix(5) { Issue.record("\(fault)") }
        // A rule that is never put to the test proves nothing.
        if Self.count >= 10_000 { #expect(total.isMeaningful, "\(total)") }
    }
}

/// Several threads write and several stop them, with writes and removals of any
/// length. Once a stop has said that it is complete, nothing that was let through
/// before it may still come out.
@Suite("Overlapping stops")
struct OverlappingStopTests {
    private final class Device: @unchecked Sendable {
        private let lock = NSLock()
        private var isRemoved = false, users = 0
        /// What a write does at its end: it counts unless the device is gone.
        func write(_ effect: () -> Void) -> Bool {
            lock.withLock {
                if !isRemoved { effect() }
                return !isRemoved
            }
        }
        func remove() { lock.withLock { isRemoved = true } }
    }

    @Test func nothingComesOutAfterAnyStopHasReturned() {
        let count = 6_000, seed = RandomScheduleTests.fresh
        let lock = NSLock()
        nonisolated(unsafe) var late: [String] = [], tally = (written: 0, removed: 0, stopped: 0, pending: 0)
        // How often each case comes up depends on how busy the computer is. So
        // it goes on until each came up often enough, or is out of reach.
        func isEnough() -> Bool { tally.written > 500 && tally.removed > 500 && tally.stopped > 5000 && tally.pending > 100 }
        var first = seed
        while first == seed || (!isEnough() && late.isEmpty && first < seed + UInt64(10 * count)) {
            let start = first
            DispatchQueue.concurrentPerform(iterations: 6) { shard in
                for number in stride(from: start + UInt64(shard), to: start + UInt64(count), by: 6) {
                    let result = Self.run(seed: number)
                    lock.withLock {
                        if let fault = result.fault { late.append("seed \(number): \(fault)") }
                        tally = (tally.0 + result.written, tally.1 + result.removed, tally.2 + result.stopped, tally.3 + result.pending)
                    }
                }
            }
            first += UInt64(count)
        }
        print("overlapping stops: \(first - seed) schedules from seed \(seed), \(tally)")
        #expect(late.isEmpty, "\(late.prefix(3))")
        #expect(isEnough(), "\(tally)")
    }

    private static func run(seed: UInt64) -> (fault: String?, written: Int, removed: Int, stopped: Int, pending: Int) {
        var random = SplitMix(state: seed)
        // In every fourth schedule nobody waits long enough for a removal.
        let gate = LinuxOutputGate(patience: 0.0004, removalPatience: seed % 4 == 0 ? 0.0003 : 0.2)
        let lock = NSLock()
        nonisolated(unsafe) var closed: UInt64 = 0, fault: String?, written = 0, removed = 0, stopped = 0, pending = 0
        let all = DispatchGroup()
        func spawn(_ delay: UInt32, _ body: @escaping @Sendable () -> Void) {
            all.enter()
            DispatchQueue.global().async { usleep(delay); body(); all.leave() }
        }
        nonisolated(unsafe) var device = Device()
        gate.authorise(startedAt: gate.epoch)
        let first = gate.epoch
        for _ in 0..<2 + random.next() % 3 {
            let (length, removal) = (UInt32(random.next() % 1500), UInt32(random.next() % 1200))
            spawn(UInt32(random.next() % 600)) {
                let mine = lock.withLock { device }, epoch = gate.epoch
                _ = gate.submit(plannedIn: epoch, removing: {
                    usleep(removal)
                    mine.remove()
                    lock.withLock { removed += 1 }
                }) {
                    usleep(length)
                    return mine.write {
                        lock.withLock {
                            written += 1
                            if closed >= epoch { fault = "a write of run \(epoch) came out after run \(closed) was stopped" }
                        }
                    }
                }
            }
        }
        for _ in 0..<2 + random.next() % 3 {
            let startsAgain = random.next() % 3 == 0
            spawn(UInt32(random.next() % 1500)) {
                let last = gate.epoch
                // Only a stop that says that it is complete promises anything.
                let ending = gate.revoke()
                lock.withLock {
                    if ending == .complete { closed = max(closed, last); stopped += 1 } else { pending += 1 }
                }
                guard startsAgain else { return }
                let now = gate.epoch
                lock.withLock { device = Device() }
                gate.authorise(startedAt: now)
            }
        }
        // The late end of an old run neither stops anything nor waits.
        gate.revoke(ending: first &- 1)
        all.wait()
        return (fault, written, removed, stopped, pending)
    }

    /// The reviewer's case: the first stop is still removing the device when
    /// the second one comes.
    @Test func aSecondStopWaitsForTheFirst() {
        let gate = LinuxOutputGate()
        gate.authorise(startedAt: gate.epoch)
        let epoch = gate.epoch
        let writing = DispatchSemaphore(value: 0), removing = DispatchSemaphore(value: 0), done = DispatchGroup()
        nonisolated(unsafe) var isRemoved = false, removals = 0
        for body in [
            { @Sendable in _ = gate.submit(plannedIn: epoch, removing: {
                removals += 1; removing.signal(); usleep(100_000); isRemoved = true
            }) { writing.signal(); usleep(400_000); return !isRemoved } },
            { @Sendable in writing.wait(); gate.revoke() },
        ] { done.enter(); Thread { body(); done.leave() }.start() }
        removing.wait()
        // One of the old run knows that it is not its turn any more.
        let start = Date()
        gate.revoke(ending: epoch)
        #expect(-start.timeIntervalSinceNow < 0.02 && !isRemoved)
        // Nor may a new run begin beside the old write.
        #expect(!gate.authorise(startedAt: gate.epoch))
        gate.revoke()
        #expect(isRemoved)
        #expect(gate.authorise(startedAt: gate.epoch))
        done.wait()
        #expect(removals == 1)
    }

    /// Should the kernel hang in both, everyone who stops hears that the end is
    /// not complete, no new run begins, and it is told when it is over: by the
    /// write that comes back, or by the removal that ends at last.
    @Test(arguments: [true, false]) func anEndThatIsNotCompleteIsSaid(byRemoval: Bool) {
        nonisolated(unsafe) var pending: [Bool] = [], isRemoved = false, order: [String] = []
        let gate = LinuxOutputGate(patience: 0.01, removalPatience: 0.02) { pending.append($0) }
        let removal = DispatchSemaphore(value: 0)
        gate.authorise(startedAt: gate.epoch)
        let epoch = gate.epoch, writing = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        Thread {
            _ = gate.submit(plannedIn: epoch, removing: {
                removal.wait(); isRemoved = true
            }) { writing.signal(); resume.wait(); return true }
            done.signal()
        }.start()
        writing.wait()
        let ended = DispatchSemaphore(value: 0)
        #expect(gate.revoke() == .pending)
        gate.whenComplete { order.append("told"); ended.signal() }
        #expect(gate.revoke() == .pending && gate.settle() == .pending)
        #expect(pending == [true] && order.isEmpty)
        #expect(!gate.authorise(startedAt: gate.epoch))
        (byRemoval ? removal : resume).signal()
        ended.wait()
        #expect(pending == [true, false] && isRemoved == byRemoval)
        #expect(gate.settle() == .complete)
        #expect(gate.authorise(startedAt: gate.epoch))
        removal.signal(); resume.signal()
        done.wait()
        gate.close()
        gate.whenComplete { order.append("at once") }
        #expect(order == ["told", "at once"])
    }

    /// `close` waits for nobody. That is how a hanging click does not keep the
    /// keyboards.
    @Test func closingWaitsForNothing() {
        let gate = LinuxOutputGate(), writing = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        gate.authorise(startedAt: gate.epoch)
        let epoch = gate.epoch
        Thread { _ = gate.submit(plannedIn: epoch, removing: {}) { writing.signal(); resume.wait(); return true } }.start()
        writing.wait()
        let start = Date()
        #expect(gate.close(ending: epoch) && !gate.close(ending: epoch))
        #expect(-start.timeIntervalSinceNow < 0.02 && !gate.isOpen)
        resume.signal()
        #expect(gate.settle() == .complete)
    }
}

/// How often what the rules are about came up.
struct Tally: CustomStringConvertible {
    var steps = 0, opened = 0, dropped = 0, plugged = 0, blocked = 0, repaired = 0, owed = 0, ended = 0
    var reused = 0, held = 0, rivals = 0, heard = 0
    mutating func add(_ other: Tally) {
        steps += other.steps; opened += other.opened; dropped += other.dropped; plugged += other.plugged
        blocked += other.blocked; repaired += other.repaired; owed += other.owed; ended += other.ended
        reused += other.reused; held += other.held; rivals += other.rivals; heard += other.heard
    }
    var isMeaningful: Bool { [opened, dropped, plugged, blocked, repaired, owed, ended, reused, held, rivals, heard].allSatisfy { $0 > 50 } }
    var description: String {
        "\(steps) steps, \(opened) sessions, \(dropped) taps dropped, \(plugged) keyboards plugged in during a session, "
            + "\(blocked) steps with one that cannot be read, \(repaired) releases completed, "
            + "\(owed) steps with one still owed, \(ended) runs ended, \(reused) names used again, "
            + "\(held) taps with something held on a mouse, \(rivals) grabs by another program, "
            + "\(heard) keys compared with what Core heard"
    }
}

final class Schedule {
    private let seed: UInt64
    private var random: SplitMix
    private let rig: Rig
    private var kernel: SimulatedKernel { rig.kernel }
    private(set) var tally = Tally()
    private var fault: String?
    private var log: [String] = []
    /// Where the key that asks for the grid went down last.
    private var opener: LinuxDeviceID = Rig.board
    /// What the mice did up to this moment nobody can know.
    private var blindSince: UInt64?
    /// The kernel does not say since then what is down on these mice.
    private var silentSince: [LinuxDeviceID: UInt64] = [:]
    /// Where the session that is open began, in what happened and in what Core heard.
    private var sessionStart = (event: 0, heard: 0)
    private var mouse: LinuxDeviceID { kernel.others.keys.min() ?? 0 }
    private var nextMouse = SimulatedKernel.mouse
    /// The keyboard that comes and goes. Each time it is another device.
    private var extra: LinuxDeviceID = 3

    private static let codes = [
        Key.a, Key.s, Key.leftShift, Key.leftCtrl, Key.leftMeta, Key.volumeUp, Key.rightCtrl,
    ]

    init(seed: UInt64) {
        self.seed = seed
        random = SplitMix(state: seed)
        rig = Rig(bindings: LinuxInputSafetyTests.rightControlTap, devices: [Rig.board, Rig.second])
        rig.runtime.onGesture = { [unowned self] in open() }
        rig.runtime.onKey = { [unowned self] event in hear(event) }
        let ended = rig.runtime.onDisconnect
        rig.runtime.onDisconnect = { [unowned self] in
            if rig.gate.isOpen { fail("output was still possible when the session was ended") }
            ended()
        }
    }

    private func chance(_ of: UInt64) -> Bool { random.next() % of == 0 }
    private func pick<T>(_ all: [T]) -> T { all[Int(random.next() % UInt64(all.count))] }
    private func fail(_ rule: String) {
        if fault == nil { fault = "seed \(seed): \(rule), after \(log.suffix(14).joined(separator: "; "))" }
    }

    // MARK: What Core sees

    private func open() {
        // Within a session the same tap is Core's affair. Here it ends it.
        if rig.sessionActive { rig.sessionActive = false; return }
        rig.sessionActive = true
        tally.opened += 1
        // I1
        let missing = kernel.physical.keys.filter { !kernel.grabbed.contains($0) }
        if !missing.isEmpty { fail("a session opened without keyboards \(missing.sorted())") }
        // I2: from the press on, nothing but the tap itself. More may have
        // happened by now, so it is the release that was being decided on.
        let history = kernel.history, decided = kernel.lock.withLock { kernel.time } - (rig.engine.tookAfter ?? 0)
        guard let up = history.lastIndex(where: { $0.code == Key.rightCtrl && $0.value == 0 && $0.time == decided }),
              let down = history[..<up].lastIndex(where: {
                  $0.code == Key.rightCtrl && $0.value == 1 && $0.device == history[up].device
              }) else { return fail("a session opened without a tap") }
        let (begin, end) = (history[down].time, history[up].time)
        // If only another program saw the release before that press, Arpino counts
        // from the first press, and has watched the mice since then.
        let earlier = history[..<down].lastIndex { $0.code == Key.rightCtrl && $0.device == history[up].device && $0.value == 0 && !$0.isHidden }
        let seenBegin = history[(earlier.map { $0 + 1 } ?? 0)...down].first {
            $0.code == Key.rightCtrl && $0.device == history[up].device && $0.value == 1 && !$0.isHidden
        }?.time ?? begin
        // What is typed between the take and this moment is for Core already.
        sessionStart = (up + 1, rig.runtime.keys.count)
        let others = history.indices.filter {
            $0 != up && $0 != down && !history[$0].isHidden && history[$0].time >= begin && history[$0].time <= end
                && !(history[$0].device == history[up].device && history[$0].code == Key.rightCtrl && history[$0].value == 2)
        }
        if !others.isEmpty { fail("a tap opened the grid although \(others.map { history[$0] }) came in between") }
        if history[down].isHeldElsewhere { fail("a tap opened the grid with something held on a mouse") }
        if let blindSince, blindSince > begin { fail("a tap opened the grid although the mice were not known") }
        if silentSince.contains(where: { kernel.others[$0.key]?.isAskable == false && $0.value <= seenBegin }) { fail("a tap opened the grid although nobody knows what was held on a mouse") }
        if kernel.others.values.contains(where: { !$0.isReadable }) { fail("a tap opened the grid although a mouse cannot be read") }
        if rig.pressDecidedAt > begin + 45_000_000 { fail("a press that was \((rig.pressDecidedAt - begin) / 1_000_000) ms old began a tap") }
        if kernel.time > end + 45_000_000 { fail("a release that was \((kernel.time - end) / 1_000_000) ms old opened the grid") }
    }

    /// Core hears nothing during a session that the desktop has too.
    private func hear(_ event: NormalizedInputEvent) {
        guard rig.sessionActive, event.phase == .down, !event.isRepeat else { return }
        let time = event.timestampNanoseconds
        if kernel.history.contains(where: { $0.time == time && $0.value == 1 && $0.toDesktop && $0.device != nil }),
           !kernel.history.contains(where: { $0.time == time && $0.value == 1 && !$0.toDesktop }) {
            fail("Core heard \(event.physicalKey) in a session, which the desktop got too")
        }
    }

    /// Core hears everything on the keyboards it has, in order: each edge, and
    /// each repeat. Two keyboards count as one. `A` and `S` are the keys here
    /// that it knows by name.
    private func compareWithWhatCoreHeard() {
        let events = kernel.history[sessionStart.event...].filter { !$0.isHidden && !$0.toDesktop }
        // Of two at the same moment nobody can say which came first.
        guard zip(events, events.dropFirst()).allSatisfy({ $0.time != $1.time }) else { return }
        var holders: [UInt16: Set<LinuxDeviceID>] = [:], expected: [String] = []
        for event in events {
            guard let device = event.device, let name = [Key.a: "A", Key.s: "S"][event.code] else { continue }
            switch event.value {
            case 1:
                expected.append(name + (holders[event.code, default: []].isEmpty ? " down" : " repeat"))
                holders[event.code, default: []].insert(device)
            case 0:
                holders[event.code]?.remove(device)
                if holders[event.code]?.isEmpty == true { expected.append(name + " up") }
            default: expected.append(name + " repeat")
            }
        }
        tally.heard += expected.count
        let heard = Array(rig.runtime.keys[sessionStart.heard...])
        if heard != expected { fail("Core heard \(heard) in a session instead of \(expected)") }
    }

    // MARK: What must hold

    /// The releases that Arpino knows it still owes the desktop on this keyboard.
    private func owes(_ id: LinuxDeviceID) -> Set<UInt16> {
        var openings = rig.unsettled.filter { $0.id == id }.map(\.opening)
        if let current = kernel.current(id), current.isUnsettled { openings.append(current) }
        return openings.reduce(into: []) { $0.formUnion($1.view.seenDown) }
    }

    /// After every step, whether or not Arpino has looked since.
    private func check(hasLooked: Bool) {
        guard kernel.handsOver else { return }      // a release is on its way
        tally.steps += 1
        let owed = !rig.unsettled.isEmpty || rig.custody.devices.contains { kernel.current($0)?.isUnsettled == true }
        for (id, held) in kernel.physical {
            // I3: what the desktop sees down on a keyboard is down, unless
            // Arpino knows better and is still at it.
            let stuck = (kernel.desktop.down[id] ?? []).subtracting(held).subtracting(kernel.stolen[id] ?? [])
            if !stuck.isSubset(of: owes(id)) { fail("the desktop sees \(stuck) down on keyboard \(id), and Arpino knows only of \(owes(id))") }
            if kernel.grabbed.contains(id), kernel.desktop.down[id]?.isSubset(of: kernel.stolen[id] ?? []) == false {
                fail("keyboard \(id) is held while the desktop has a key of it")
            }
        }
        if owed { tally.owed += 1 }
        if let wrong = kernel.wrongCompletions.first { fail("Arpino let key \(wrong) go, which the desktop did not need") }
        let isOver = rig.outcome != .running || rig.custody.wasForceReleased
        if isOver {
            if !kernel.grabbed.isEmpty { fail("a run ended with keyboards held") }
            if rig.gate.isOpen { fail("a run ended with output possible") }
            if rig.custody.ownsEveryKeyboard { fail("a run that ended still claims its keyboards") }
        }
        let sent = kernel.desktop.down[SimulatedDesktop.arpinoKeyboard] ?? []
        if isOver, !sent.isEmpty { fail("a run ended with \(sent) down on Arpino's keyboard") }
        guard hasLooked, !isOver else { return }
        // I1, for a session that goes on.
        if rig.sessionActive {
            let missing = kernel.physical.keys.filter { !kernel.grabbed.contains($0) }
            if !missing.isEmpty { fail("a session goes on without keyboards \(missing.sorted())") }
            if owed { fail("a session goes on although a key may be stuck") }
            compareWithWhatCoreHeard()
        }
        let really = kernel.physical.filter { kernel.grabbed.contains($0.key) }.values.reduce(into: Set()) { $0.formUnion($1) }
        if !sent.isSubset(of: really) { fail("Arpino's keyboard holds \(sent), but only \(really) are down") }
        let isBlocked = !kernel.unopenable.isDisjoint(with: kernel.physical.keys) || !rig.unsettled.isEmpty
        // Of a mouse that does not work Arpino knows once it has asked it.
        let mayBeBlocked = isBlocked || kernel.others.values.contains { !$0.isReadable || !$0.isAskable }
        if rig.notes.contains(.deviceUnreadable) ? !mayBeBlocked : isBlocked { fail("the tray says \(rig.notes)") }
        if isBlocked { tally.blocked += 1 }
    }

    // MARK: Steps

    private func toggle(_ code: UInt16, on device: LinuxDeviceID) {
        guard let held = kernel.physical[device] else { return }
        kernel.nextIsTied = chance(12)
        if held.contains(code), chance(3) { kernel.key(code, 2, on: device) }
        kernel.key(code, held.contains(code) ? 0 : 1, on: device)
    }

    private func somethingElse() {
        kernel.nextIsTied = chance(4)
        switch random.next() % 5 {
        case 0, 1:
            let code = pick([Key.mouseLeft, Key.mouseLeft + 1, Key.leftShift, Key.a])
            kernel.toggle(code, on: mouse)
            if !chance(4) { kernel.toggle(code, on: mouse) }
        case 2: kernel.pointer(.scroll)
        case 3: toggle(pick(Self.codes), on: pick([Rig.board, Rig.second, extra]))
        default:
            guard kernel.others[mouse] != nil else { return }
            kernel.pointer(nil)
            blindSince = kernel.time
        }
    }

    private func wait() {
        kernel.lock.withLock { kernel.time += pick([0, 0, 50_000, 3_000_000, 20_000_000, 45_000_000, 80_000_000]) }
    }

    /// The tap that asks for a grid, with whatever may go wrong around it.
    private func tap() {
        let device = pick([Rig.board, Rig.second])
        guard kernel.physical[device]?.contains(Key.rightCtrl) == false else { return }
        let before = tally.opened, isDirty = !chance(3)
        if kernel.others.values.contains(where: { !$0.held.isEmpty }) { tally.held += 1 }
        kernel.key(Key.rightCtrl, 1, on: device)
        if isDirty, chance(6) { wait() }
        if isDirty, chance(3) { somethingElse() }
        if chance(2) { look() }
        if isDirty, chance(3) { wait() }
        if isDirty, chance(3) { somethingElse() }
        if isDirty, chance(3) { aroundTheTake() }
        guard kernel.physical[device] != nil else { return }
        kernel.nextIsTied = isDirty && chance(8)
        kernel.key(Key.rightCtrl, 0, on: device)
        if isDirty, chance(3) { somethingElse() }
        if isDirty, chance(5) { wait() }
        look()
        if tally.opened == before { tally.dropped += 1 }
    }

    /// Keys that go down and up inside the calls that take and give back.
    private func aroundTheTake() {
        let device = pick([Rig.board, Rig.second]), code = pick([Key.a, Key.leftShift])
        func edges(_ most: UInt64) -> () -> Void {
            let count = random.next() % (most + 1)
            return { [unowned self] in for _ in 0..<count { toggle(code, on: device) } }
        }
        if chance(3) { kernel.duringRestCheck = edges(2) }
        if chance(2) { kernel.duringGrab = edges(2) }
        if chance(2) { kernel.afterGrab = edges(2) }
        if chance(3) { kernel.duringUngrab = edges(2) }
        if chance(3) { rival(pick([Rig.board, Rig.second])) }
        if chance(6) { kernel.duringUngrab = { [unowned self] in edges(2)(); rival(device); edges(1)() } }
        if chance(6) { kernel.ungrabWorks = false }
        if chance(6) { kernel.completionWorks = false }
        if chance(6) { kernel.handsOver = false }
    }

    /// Another program takes a keyboard. It cannot while Arpino has it.
    private func rival(_ device: LinuxDeviceID) {
        guard kernel.physical[device] != nil, !kernel.grabbed.contains(device) else { return }
        kernel.busy.insert(device)
        tally.rivals += 1
    }

    /// Something goes, and what comes next has its name before anyone looks.
    private func reuse() {
        let old = kernel.physical[extra] != nil && chance(2) ? extra : mouse
        guard let node = kernel.node(of: old) else { return plugMouse() }
        if chance(2) { kernel.toggle(Key.mouseLeft, on: old) }
        kernel.unplug(old)
        if old == mouse, kernel.physical[extra] == nil, chance(2) { plugKeyboard(as: node) } else { plugMouse(as: node) }
        if rig.sessionActive { tally.plugged += 1 }
        if chance(4) { kernel.loseNames() }
        tally.reused += 1
        blindSince = kernel.time
    }

    private func plugMouse(as node: String? = nil) {
        nextMouse += 1
        kernel.plug(nextMouse, held: chance(4) ? [Key.mouseLeft] : [], isKeyboard: false, as: node)
        if chance(8) { kernel.fleeting = [nextMouse] } else if chance(8) { kernel.unplug(nextMouse) }
        blindSince = kernel.time
    }

    private func plugKeyboard(as node: String? = nil) {
        extra += 1
        kernel.plug(extra, held: chance(2) ? [pick(Self.codes)] : [], as: node)
        kernel.desktop.down[extra] = kernel.physical[extra]
        if chance(3) { kernel.unopenable = [extra] }
        if chance(8) { kernel.fleeting = [extra] }
    }

    private func look() {
        rig.read()
        if !kernel.handsOver { kernel.handsOver = true; rig.read() }   // it takes microseconds
        check(hasLooked: rig.outcome == .running)
    }

    private func step() {
        switch random.next() % 36 {
        case 0..<10: log.append("tap"); tap()
        case 10..<18:
            let code = pick(Self.codes), device = pick([Rig.board, Rig.second, extra])
            log.append("key \(code) on \(device)")
            toggle(code, on: device)
            if !chance(4) { look() }
        case 18: log.append("something else"); somethingElse()
        case 19: log.append("wait"); wait(); look()
        case 20, 21: log.append("close"); rig.setSession(false)
        case 22, 23:
            log.append("plug")
            if rig.sessionActive, kernel.physical[extra] == nil { tally.plugged += 1 }
            if kernel.physical[extra] == nil { plugKeyboard() }
            look()
        case 24:
            let device = pick([Rig.second, extra, extra])
            log.append("unplug \(device)")
            guard kernel.physical[device] != nil else { return }
            kernel.unplug(device)
            look()
            if device != extra { kernel.plug(device) }
        case 25: log.append("readable"); kernel.unopenable = []; look()
        case 26:
            let device = pick([Rig.board, Rig.second])
            log.append("loss on \(device)")
            kernel.loseEvents(of: device)
            look()
        case 27: log.append("around"); aroundTheTake()
        case 28: if chance(3) { log.append("send fails"); kernel.emitWorks = false }
        case 29: if chance(3) { log.append("rescue"); rig.rescue() }
        case 30:
            log.append("mouse trouble")
            guard kernel.others[mouse] != nil else { return }
            if chance(2) {
                // Its events wait there. If nobody tried to read them until
                // they can be read again, nothing was missed.
                kernel.others[mouse]!.isReadable.toggle()
                if kernel.others[mouse]!.isReadable {
                    if kernel.others[mouse]!.wasRefused { blindSince = kernel.time }
                    kernel.others[mouse]!.wasRefused = false
                }
            } else {
                kernel.others[mouse]!.isAskable.toggle()
                silentSince[mouse] = kernel.time
            }
        case 31, 32:
            log.append("another device by the same name")
            reuse()
            if !chance(3) { look() }
        case 33:
            log.append("mouse button")
            for (id, other) in kernel.others { for code in other.held { kernel.toggle(code, on: id) } }
            if chance(3) { kernel.toggle(pick([Key.mouseLeft, Key.leftShift]), on: mouse) }
        case 34:
            let device = pick([Rig.board, Rig.second])
            log.append("another program and keyboard \(device)")
            if kernel.busy.remove(device) == nil { rival(device) }
        default: log.append("look"); look()
        }
    }

    private func settle() {
        (kernel.duringRestCheck, kernel.duringGrab, kernel.afterGrab, kernel.duringUngrab) = (nil, nil, nil, nil)
        (kernel.ungrabWorks, kernel.emitWorks, kernel.busy, kernel.handsOver) = (true, true, [], true)
    }

    /// The run is over: Arpino listens again, as the app does by itself.
    private func restartIfOver() {
        guard rig.outcome != .running || rig.custody.wasForceReleased else { return }
        log.append("new run")
        tally.ended += 1
        settle()
        rig.begin()
        check(hasLooked: false)
    }

    /// Runs it. Returns what went wrong, or nil.
    func run() -> String? {
        for _ in 0..<40 where fault == nil {
            step()
            check(hasLooked: false)
            restartIfOver()
        }
        guard fault == nil else { return fault }
        log.append("the end")
        settle()
        for (id, other) in kernel.others where !other.isReadable || !other.isAskable {
            let node = kernel.node(of: id)
            kernel.unplug(id)
            plugMouse(as: node)
        }
        (kernel.completionWorks, kernel.unopenable, kernel.fleeting) = (true, [], [])
        rig.setSession(false)
        restartIfOver()
        for (device, held) in kernel.physical { for code in held { kernel.key(code, 0, on: device); look(); restartIfOver() } }
        // The person presses once more what only the other program saw released,
        // once Arpino has given the keyboards back.
        look()
        for (id, codes) in kernel.stolen {
            for code in codes {
                rig.setSession(false)
                restartIfOver()
                kernel.key(code, 1, on: id); kernel.key(code, 0, on: id)
                look()
            }
        }
        for (id, other) in kernel.others { for code in other.held { kernel.toggle(code, on: id) } }
        look()
        rig.setSession(false)       // the last key to come up may have been a tap
        restartIfOver()
        look()
        if !kernel.grabbed.isEmpty { fail("keyboards are held although nothing is going on") }
        if !kernel.desktop.isNothingDown { fail("the desktop has \(kernel.desktop.down) with every key up") }
        // And with nothing in the way, a tap opens the grid.
        kernel.lock.withLock { kernel.time += 1_000_000_000 }
        rig.tap(Key.a)
        let before = tally.opened
        rig.tap(Key.rightCtrl)
        if tally.opened != before + 1 { fail("a plain tap opens nothing any more (\(rig.outcome), \(rig.notes))") }
        tally.repaired += kernel.completed
        return fault
    }
}
