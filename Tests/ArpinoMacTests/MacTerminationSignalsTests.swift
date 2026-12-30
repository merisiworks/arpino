@testable import ArpinoMac
import Darwin
import Foundation
import Testing

@Suite("A signal that ends the app")
struct MacTerminationSignalsTests {
    @Test("The first one quits in the usual way, and the main queue can work meanwhile. The next one is left to macOS")
    @MainActor
    func firstAndSecond() {
        // Nothing else sends this one, so it cannot end the tests.
        let number = SIGUSR2
        var quits = 0
        let signals = MacTerminationSignals([number]) { quits += 1 }
        kill(getpid(), number)
        // This test holds the main queue, so only the run loop can bring the signal.
        let limit = Date(timeIntervalSinceNow: 10)
        while quits == 0, Date() < limit { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
        #expect(quits == 1)
        // This sets what happens next, and it returns what would have happened.
        #expect(signal(number, SIG_IGN) == nil)
        withExtendedLifetime(signals) {}
    }
}
