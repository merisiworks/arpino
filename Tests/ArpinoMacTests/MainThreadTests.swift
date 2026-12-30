import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@Suite("Questions for the main thread")
struct MainThreadTests {
    @Test("Another thread gets the answer of the main thread")
    func answer() throws {
        let answer = onAnotherThread { MainThread.ask(within: 5_000_000_000) { Thread.isMainThread } }
        #expect(try answer.first() == true)
    }

    @Test("On the main thread itself, the question is asked at once")
    @MainActor
    func onTheMainThread() {
        #expect(MainThread.ask(within: 0) { Thread.isMainThread } == true)
    }

    /// A menu can keep the main thread busy, for example.
    @Test("If the main thread is busy for too long, there is no answer, and nothing is asked afterwards")
    @MainActor
    func tooLate() async {
        let wasAsked = Locked(false)
        let answer = onAnotherThread {
            MainThread.ask(within: 10_000_000) {
                wasAsked.value = true
                return 1
            }
        }
        // This holds the main thread until the other one has given up.
        #expect(answer.waitForCount(1) && answer.values == [nil])
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        #expect(!wasAsked.value)
    }
}
