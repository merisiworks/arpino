@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// Why a mode closed without the click that a person expected, or why it did not open. The note near the pointer says
/// it once, and the menu keeps it until something else happens.
@Suite("Why a mode closed or did not open")
struct ClosingNoticeTests {
    static let reasons: [(ClosingReason, String)] = [
        (.keyClash(.scrollAndClick), "Free Mode closed: scroll and button keys were pressed together"),
        (.keyClash(.scrollAndDrag), "Free Mode closed: scroll and drag keys were pressed together"),
        (.pointerOnOtherDisplay, "Free Mode closed: the pointer is on another display"),
        (.controlChanged, "Nothing was clicked: the control may have moved"),
        (.clickCancelledByKey, "Nothing was clicked: another key came before the click"),
        (.clickCancelledByScroll, "Nothing was clicked: the page was scrolled before the click"),
        (.clickCancelledByAppChange, "Nothing was clicked: another app came to the front first"),
        (.clickCancelledByWindowChange, "Nothing was clicked: the front window may have changed or may be covered"),
        (.dragEndedByWindowChange, "Drag ended: the front window may have changed or may be covered"),
        (.dragEndedByMouse, "Drag ended: the pointer was moved by hand"),
        (.pointerDidNotMove, "The pointer did not move: an app may hold it, or this Mac is very busy"),
        (.clickWasCutShort, "Not all clicks were made: check the result before you try again"),
        (.dragIsUncertain, "Drag ended: macOS did not confirm the move, so check where the item is"),
        (.window(.unavailable), "Nothing opened: Arpino found no front window that it can read"),
        (.window(.spanningDisplays), "Nothing opened: the front window is on more than one display"),
        (.window(.tooSmall), "Nothing opened: the front window is too small for the grid"),
    ]

    @Test("The note shows the words once, and the menu keeps the reason until something else happens",
          arguments: reasons)
    func shownOnce(reason: ClosingReason, words: String) {
        for next in [RuntimeStatus.modeOpen, .paused, .quitting, .unavailable(.tapFailure)] {
            var notice = ClosingNotice()
            #expect(notice.take(.ready, phase: .ready) == .keep && notice.reason == nil)
            #expect(notice.take(.modeClosed(reason), phase: .ready) == .show(words) && notice.reason == reason)
            #expect(notice.take(.ready, phase: .ready) == .keep && notice.reason == reason)
            #expect(notice.take(next, phase: .ready) == .hide && notice.reason == nil, "\(next)")
            #expect(notice.take(.ready, phase: .ready) == .keep && notice.reason == nil, "\(next)")
        }
    }

    @Test("The next reason takes the place of the last one")
    func nextReason() {
        var notice = ClosingNotice()
        for (reason, words) in Self.reasons {
            #expect(notice.take(.modeClosed(reason), phase: .ready) == .show(words) && notice.reason == reason)
        }
    }

    @Test("If the person has opened the next mode or paused before the reason arrives, no note appears, now or later",
          arguments: [(RuntimeStatus.modeOpen, RuntimePhase.modeOpen), (.paused, .paused)])
    func late(next: RuntimeStatus, phase: RuntimePhase) {
        var notice = ClosingNotice()
        for status in [.modeOpen, .modeClosed(.controlChanged), next] {
            #expect(notice.take(status, phase: phase) == .hide)
        }
        #expect(notice.take(.ready, phase: .ready) == .keep && notice.reason == nil)
    }

    @Test("The menu begins with the same words, and it also tells what to do", arguments: reasons)
    func menu(reason: ClosingReason, words: String) {
        var content = MenuContent.example(.ready)
        content.closingReason = reason
        let status = MenuStatus(content)
        #expect(words.hasPrefix(status.headline + ": ") && !status.detail.isEmpty && status.advice != nil)
    }
}
