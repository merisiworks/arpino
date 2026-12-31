@testable import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import Testing

/// What the login session says, and how long the script in the compositor may
/// stay silent. Both as rules that hold after every step of a random story.
@Suite struct SessionAndScriptTests {
    @Test func welcomeRecommendsPracticeOnlyForAUsableListener() {
        func state(
            session: Bool = true, editing: Bool = false, paused: Bool = false, listening: Bool = true,
            notes: Set<LinuxNote> = []
        ) -> LinuxGuideAvailability {
            LinuxGuideAvailability(sessionUsable: session, editing: editing, paused: paused,
                                   listening: listening, notes: notes)
        }
        #expect(state() == .ready)
        #expect(state(listening: false) == .access)
        #expect(state(paused: true, listening: false) == .paused)
        #expect(state(editing: true, paused: true, listening: false) == .editing)
        for note in LinuxNote.allCases {
            let needsAccess = note == .deviceUnreadable || note == .virtualInputUnavailable
            #expect(state(notes: [note]) == (needsAccess ? .access : .waiting))
            #expect(state(session: false, notes: [note]) == .waiting)
        }
        #expect(state(notes: [.deviceUnreadable, .outputPending]) == .waiting)
        #expect(state(editing: true, notes: [.sleepNotEnded]) == .waiting)
    }

    /// Third review, finding 8: news read while the machine goes to sleep.
    @Test func whatIsReadWhileAsleepNeverEndsTheSleep() {
        var facts = LinuxSessionFacts()
        #expect(facts.replace(with: []) == [])
        #expect(facts.block(.sleeping) == [.suspending])
        #expect(facts.replace(with: []) == [])
        #expect(!facts.isUsable)
        facts.awake()
        #expect(!facts.isUsable)
        #expect(facts.replace(with: []) == [.resumed])
        #expect(facts.isUsable)
    }

    @Test func arpinoStartedWhileTheMachineGoesToSleepWaitsForItToWake() {
        var facts = LinuxSessionFacts()
        _ = facts.block(.sleeping)
        _ = facts.replace(with: .sleeping)
        _ = facts.replace(with: [])
        #expect(!facts.isUsable)
        facts.awake()
        _ = facts.replace(with: .sleeping)
        #expect(!facts.isUsable)
    }

    @Test func sleepLastsUntilTheMachineSaysItIsAwake() { RandomStories.run("sleep", Self.sleep) }

    private static func sleep(_ random: inout SplitMix) -> String? {
        var facts = LinuxSessionFacts(), asleep = false, readSinceAwake = true, held = LinuxSessionFacts.Blockers()
        var told: (locked: Bool, away: Bool, asleep: Bool) = (false, false, false)
        for _ in 0..<60 {
            var events: [WindowsSystemEvent] = []
            switch random.below(6) {
            case 0:
                asleep = true
                held.insert(.sleeping)
                events = facts.block(.sleeping)
            case 1:
                facts.awake()
                if asleep { readSinceAwake = false }
                asleep = false
            case 2:
                let one = LinuxSessionFacts.Blockers(rawValue: [1, 2, 4, 16][random.below(4)])
                held.insert(one)
                events = facts.block(one)
            default:
                let read = LinuxSessionFacts.Blockers(rawValue: random.below(2) == 0 ? 0 : random.below(32) & ~8)
                held = read
                readSinceAwake = true
                events = facts.replace(with: read)
            }
            for event in events {
                switch event {
                case .sessionLocked: told.locked = true
                case .sessionUnlocked: told.locked = false
                case .consoleDisconnected: told.away = true
                case .consoleConnected: told.away = false
                case .suspending: told.asleep = true
                case .resumed: told.asleep = false
                default: return "unexpected \(event)"
                }
            }
            let mayAct = !asleep && readSinceAwake && held.isEmpty
            if facts.isUsable != mayAct { return "usable: \(facts.isUsable), should be \(mayAct)" }
            if !(told.locked || told.away || told.asleep) != mayAct { return "told \(told), should be \(mayAct)" }
        }
        return nil
    }

    @Test func aSlowCompositorGetsMoreTimeUntilItHasAnswered() {
        var watch = LinuxScriptWatch(), given: [UInt64] = []
        for _ in 0..<7 {
            given.append(watch.givesUp(since: 0) / 1_000_000)
            let isOverdue = watch.isOverdue(since: 0, at: watch.givesUp(since: 0))
            #expect(isOverdue)
        }
        #expect(given == [100, 200, 400, 800, 1600, 1600, 1600])
        watch.didNotStart(at: 0)
        #expect(watch.nextStart == 1_600_000_000)
        watch.answered()
        #expect(watch.givesUp(since: 0) == 100_000_000)
        #expect(watch.nextStart == 0)
    }

    /// A compositor that refuses, stays silent, answers late or ends, and is
    /// well again from some moment on. Arpino never waits without a limit,
    /// never hammers it, and gets its answer soon after.
    @Test func aSilentScriptIsReplacedAndAWorkingOneIsFound() { RandomStories.run("script", Self.script) }

    private static func script(_ random: inout SplitMix) -> String? {
        var watch = LinuxScriptWatch(), now: UInt64 = 1_000_000_000
        let well = now + UInt64(random.below(20_000)) * 1_000_000
        var owes: UInt64?, speaks: UInt64?, isAsked = false, starts: [UInt64] = []
        func delay() -> UInt64? {
            now >= well ? UInt64(random.below(60)) * 1_000_000
                : random.below(3) == 0 ? nil : UInt64(random.below(400)) * 1_000_000
        }
        while true {
            if let since = owes {
                let end = watch.givesUp(since: since)
                if end - since > LinuxScriptWatch.longest || end - since < LinuxScriptWatch.shortest { return "waits \(end - since)" }
                if let at = speaks, at < end {
                    now = max(now, at)
                    if watch.isOverdue(since: since, at: now) { return "given up too soon" }
                    if isAsked {
                        watch.answered()
                        if now >= well { break }
                        // Now and then it dies with an answer on its way.
                        if random.below(4) == 0 { owes = nil; continue }
                    }
                    isAsked = true
                    owes = now
                    speaks = delay().map { now + $0 }
                } else {
                    now = end
                    if !watch.isOverdue(since: since, at: now) { return "not given up" }
                    owes = nil
                }
            } else {
                now = max(now, watch.nextStart)
                starts.append(now)
                if now < well, random.below(3) == 0 {
                    watch.didNotStart(at: now)
                    if watch.nextStart <= now { return "tried again at once" }
                } else {
                    owes = now
                    isAsked = false
                    speaks = delay().map { now + $0 }
                }
            }
            if now > well + 3_000_000_000 { return "no answer from a well compositor" }
        }
        // Far fewer than one attempt every 100 ms while nothing works.
        for (index, start) in starts.enumerated().dropFirst(12) where start < well {
            if start - starts[index - 12] < 100_000_000 { return "hammers" }
        }
        return nil
    }
}

/// Many short stories, each from a seed of its own, on all processors.
enum RandomStories {
    static func run(_ name: String, _ story: @Sendable (inout SplitMix) -> String?) {
        let lock = NSLock(), shards = 16, count = RandomScheduleTests.count, first = RandomScheduleTests.fresh
        nonisolated(unsafe) var broken: [String] = []
        DispatchQueue.concurrentPerform(iterations: shards) { shard in
            for index in stride(from: UInt64(shard), to: count, by: shards) {
                let seed = RandomScheduleTests.first != nil || index >= count / 2 ? first + index : index
                var source = SplitMix(state: seed)
                if let fault = story(&source) {
                    lock.withLock { broken.append("\(name), seed \(seed): \(fault)") }
                    return
                }
            }
        }
        print("random stories, \(name): \(count), of them seeds 0 to \(count / 2) and from \(first)")
        for fault in broken { Issue.record("\(fault)") }
    }
}

extension SplitMix {
    mutating func below(_ limit: Int) -> Int { Int(next() % UInt64(limit)) }
}
