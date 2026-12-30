import Foundation
@testable import ArpinoCore
import Testing

@Test("Free Mode takes its speeds from the settings")
func freeModeSpeeds() throws {
    let standard = ArpinoSettings.defaults.runtime.freeMode
    #expect(standard.pointerSpeed == 600 && standard.easeInMilliseconds == 250)
    #expect(standard.scrollLines == 3 && standard.scrollSpeed == 600)
    let other = try ArpinoSettings.with([
        "freeMode.speed": 0.125, "freeMode.easeInMilliseconds": 0, "freeMode.scrollLines": 7,
        "freeMode.scrollSpeed": 123.5,
    ]).runtime.freeMode
    #expect(other.pointerSpeed == 0.125 && other.easeInMilliseconds == 0)
    #expect(other.scrollLines == 7 && other.scrollSpeed == 123.5)
}

@Test("Free Mode stays open for the time in the settings, and zero means that it never closes by itself")
func freeModeTimeLimitFromSettings() throws {
    #expect(ArpinoSettings.defaults.runtime.freeMode.autoOffSeconds == 10)
    for (seconds, limit) in [(2.5, 2.5), (3600, 3600), (0, nil)] as [(Double, Double?)] {
        let settings = try ArpinoSettings.with(["freeMode.closeAfterSeconds": JSONValue(seconds)])
        #expect(settings.runtime.freeMode.autoOffSeconds
            == limit)
    }
}

@Test("The settings accept as many lines as one event can scroll", arguments: [0, 1, 100, 101])
func scrollLinesInRange(lines: Int) {
    let settings = try? ArpinoSettings.with(["freeMode.scrollLines": .number(Decimal(lines))])
    #expect((settings != nil) == PointerEffectPlan.lineScrollOnly(PointerLineScrollDelta(.down, lines: lines)).isValid)
}
