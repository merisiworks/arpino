import ArpinoCore
@testable import ArpinoMac
import Testing

@MainActor
@Suite("The log about stops and starts")
struct MacLifecycleLogTests {
    /// The statuses that get a line when they come one after the other.
    private func lines(_ statuses: RuntimeStatus...) -> [RuntimeStatus] {
        var lines: [RuntimeStatus] = []
        for status in statuses where MacLifecycleLog.isNews(status, after: lines.last) { lines.append(status) }
        return lines
    }

    @Test("The log has each stop, each start after it, and each mode that closed by itself")
    func stopsAndStarts() {
        #expect(lines(.ready, .paused, .ready, .unavailable(.noDisplay), .ready, .modeClosed(.controlChanged))
            == [.ready, .paused, .ready, .unavailable(.noDisplay), .ready, .modeClosed(.controlChanged)])
        #expect(lines(.unavailable(.noPermission), .unavailable(.noPermission)).count == 2)
    }

    @Test("A mode that the person opens and closes leaves no line")
    func ordinaryUse() {
        #expect(lines(.ready, .modeOpen, .ready, .modeOpen, .ready) == [.ready])
        #expect(lines(.modeClosed(.controlChanged), .modeOpen, .ready) == [.modeClosed(.controlChanged)])
        #expect(lines(.quitting, .stopped).isEmpty)
    }
}
