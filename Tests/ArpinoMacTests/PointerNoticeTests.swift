import AppKit
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// The short notice near the pointer. `ClosingNotice` has the reasons that it shows.

private let words = "Free Mode closed: scroll and button keys were pressed together"
private let otherWords = "Free Mode closed: scroll and drag keys were pressed together"
/// The longest words that a notice has.
private let longestWords = ClosingReason.pointerDidNotMove.words

private let still = VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true))
private let moving = VisualTheme.defaults

// MARK: How long it is there

@MainActor
@Test("The notice is there for two seconds, fades out within 0.3 seconds, and then goes")
func noticeFadesOutAfterTwoSeconds() throws {
    let notice = NoticeFixture(), start = CACurrentMediaTime()
    notice.presenter.show(words, theme: moving)
    let card = try #require(notice.host.card)
    #expect(card.words == words)
    let fade = try #require(card.animation(forKey: "arpino.pointerNotice.fade") as? CABasicAnimation)
    #expect(fade.keyPath == "opacity" && fade.toValue as? Int == 0 && fade.duration == 0.3)
    #expect(fade.beginTime >= start + 2 && fade.beginTime <= CACurrentMediaTime() + 2)
    // The card stays invisible until it goes.
    #expect(fade.fillMode == .forwards && !fade.isRemovedOnCompletion)

    #expect(notice.timers.running.map(\.seconds) == [2.3])
    notice.timers.running[0].work.perform()
    #expect(notice.host.card == nil)
}

@MainActor
@Test("With Reduce Motion the notice disappears after two seconds, without a fade")
func noticeDoesNotFadeWithReduceMotion() throws {
    let notice = NoticeFixture()
    notice.presenter.show(words, theme: still)
    #expect(try #require(notice.host.card).animationKeys() == nil)
    #expect(notice.timers.running.map(\.seconds) == [2])
}

@MainActor
@Test("A hide ends the notice at once, and a hide without a notice does nothing")
func hideEndsTheNotice() {
    let notice = NoticeFixture()
    notice.presenter.hide()
    #expect(notice.host.hideCount == 0)
    notice.presenter.show(words, theme: moving)
    notice.presenter.hide()
    notice.presenter.hide()
    #expect(notice.host.card == nil && notice.host.hideCount == 1 && notice.timers.running.isEmpty)
}

@MainActor
@Test("A new notice takes the place of the one before it, whose time then does not count")
func newNoticeReplacesTheOneBefore() {
    let notice = NoticeFixture()
    notice.presenter.show(words, theme: moving)
    let earlier = notice.timers.running
    notice.presenter.show(otherWords, theme: moving)
    #expect(notice.timers.running.count == 1)
    earlier[0].work.perform()
    #expect(notice.host.card?.words == otherWords)
}

@MainActor
@Test("With VoiceOver on, the notice waits until VoiceOver is back in the app in front, and it is there for longer")
func noticeForVoiceOver() throws {
    let notice = NoticeFixture(voiceOverIsOn: true)
    notice.presenter.show(words, theme: moving)
    #expect(notice.host.card == nil && notice.timers.running.map(\.seconds) == [0.5])
    let start = CACurrentMediaTime()
    notice.timers.running[0].work.perform()
    let card = try #require(notice.host.card)
    #expect(try #require(card.animation(forKey: "arpino.pointerNotice.fade")).beginTime >= start + 6)
    #expect(card.words == words && notice.timers.running.last?.seconds == 6.3)
    notice.timers.running.last?.work.perform()
    #expect(notice.host.card == nil)

    // An overlay that opens meanwhile ends a notice that waits.
    notice.presenter.show(otherWords, theme: moving)
    let waiting = try #require(notice.timers.running.last)
    notice.presenter.hide()
    #expect(waiting.work.isCancelled)
}

@MainActor
@Test("VoiceOver finds the words of the notice in its panel")
func wordsForVoiceOver() throws {
    let notice = NoticeFixture()
    notice.presenter.show(words, theme: moving)
    #expect(notice.host.wordsForVoiceOver == words)

    let host = PointerNoticeHost()
    host.prepare(CALayer(), words: words, frame: CGRect(x: 0, y: 0, width: 200, height: 30))
    let text = try #require(host.panel.contentView)
    #expect(text.isAccessibilityElement() && text.accessibilityRole() == .staticText)
    #expect(text.accessibilityValue() as? String == words)
    host.hide()
    #expect(text.accessibilityValue() == nil)
}

@MainActor
@Test("An overlay that opens hides the notice at once")
func openingAnOverlayHidesTheNotice() async throws {
    let notice = NoticeFixture()
    let presenter = LiveOverlayPresenter(displays: { [] }, pointerNotice: notice.presenter)
    presenter.showPointerNotice(words, theme: moving)
    #expect(notice.host.card != nil)
    presenter.present(try .inWindow(theme: still)) { _ in }
    await mainQueueTurn()
    #expect(notice.host.card == nil && notice.timers.running.isEmpty)
}

// MARK: Where it is

/// The usual display, with a menu bar and a Dock. AppKit counts from the bottom.
private let mainScreen = PointerNoticePresenter.Screen(
    frame: CGRect(x: 0, y: 0, width: 1_440, height: 900),
    visibleFrame: CGRect(x: 0, y: 70, width: 1_440, height: 805), backingScale: 2)

/// The area in which the whole notice must lie.
@MainActor
private func usableArea(of screen: PointerNoticePresenter.Screen) -> CGRect {
    screen.visibleFrame.insetBy(dx: PointerNoticePresenter.edgeMargin, dy: PointerNoticePresenter.edgeMargin)
}

@MainActor
@Test("The notice lies beside the pointer, never over it, and always completely on the display")
func noticeLiesBesideThePointer() throws {
    func place(_ x: CGFloat, _ y: CGFloat) throws -> CGRect {
        try #require(PointerNoticePresenter.placement(
            size: CGSize(width: 420, height: 34), pointer: CGPoint(x: x, y: y), screen: mainScreen))
    }
    // Usually below the pointer and to its right.
    let usual = try place(600, 500)
    #expect(usual.minX == 616 && usual.maxY == 480 && !usual.contains(CGPoint(x: 600, y: 500)))
    #expect(try place(1_430, 500).maxX == 1_414, "to the left at the right edge")
    #expect(try place(600, 80).minY == 100, "above at the bottom")
    for (x, y) in [(0, 900), (1_440, 0), (1_440, 900), (0, 0)] as [(CGFloat, CGFloat)] {
        #expect(usableArea(of: mainScreen).contains(try place(x, y)), "in the corner \(x), \(y)")
    }
}

@MainActor
@Test("The notice is on the display with the pointer, and nowhere if the pointer is on none")
func noticeIsOnTheDisplayWithThePointer() throws {
    let left = PointerNoticePresenter.Screen(
        frame: CGRect(x: -1_920, y: -200, width: 1_920, height: 1_080),
        visibleFrame: CGRect(x: -1_920, y: -200, width: 1_920, height: 1_055), backingScale: 1)
    let onTheLeft = NoticeFixture(pointer: CGPoint(x: -100, y: -150), screens: [mainScreen, left])
    onTheLeft.presenter.show(words, theme: moving)
    #expect(usableArea(of: left).contains(try #require(onTheLeft.host.frame)))

    let nowhere = NoticeFixture(pointer: CGPoint(x: 5_000, y: 5_000))
    nowhere.presenter.show(words, theme: moving)
    #expect(nowhere.host.card == nil && nowhere.timers.running.isEmpty)
}

@MainActor
@Test("On a narrow display the words wrap, and none of them is cut off", arguments: [words, longestWords])
func wordsWrapOnANarrowDisplay(words: String) throws {
    let area = CGRect(x: 0, y: 0, width: 320, height: 480)
    let narrow = PointerNoticePresenter.Screen(frame: area, visibleFrame: area, backingScale: 2)
    let notice = NoticeFixture(pointer: CGPoint(x: 300, y: 20), screens: [narrow])
    notice.presenter.show(words, theme: moving)
    let card = try #require(notice.host.card), text = try #require(card.text)
    #expect(usableArea(of: narrow).contains(try #require(notice.host.frame)))
    #expect(card.words == words && card.bounds.contains(text.frame))
}

/// The rule is that of the displays in macOS, which count from the top left: the left and the top edge belong to a
/// display, the right and the bottom edge do not. AppKit counts from the bottom. So the pointer in the top row of the
/// main display has y = 900.
@MainActor
@Test("A pointer on the edge between two displays belongs to exactly one, in whatever order macOS lists them",
      arguments: [false, true])
func edgeBelongsToOneDisplay(reversed: Bool) throws {
    let right = PointerNoticePresenter.Screen(
        frame: CGRect(x: 1_440, y: 0, width: 1_440, height: 900),
        visibleFrame: CGRect(x: 1_440, y: 0, width: 1_440, height: 875), backingScale: 1)
    let above = PointerNoticePresenter.Screen(
        frame: CGRect(x: 0, y: 900, width: 1_920, height: 1_080),
        visibleFrame: CGRect(x: 0, y: 900, width: 1_920, height: 1_055), backingScale: 3)
    let screens = reversed ? [above, right, mainScreen] : [mainScreen, right, above]
    func owner(_ x: CGFloat, _ y: CGFloat) -> PointerNoticePresenter.Screen? {
        PointerNoticePresenter.screen(containing: CGPoint(x: x, y: y), in: screens)
    }
    #expect(owner(1_440, 500) == right && owner(1_439.5, 500) == mainScreen)
    #expect(owner(600, 900) == mainScreen && owner(600, 900.5) == above)
    #expect(owner(1_440, 900) == right, "the corner where all three meet")
    // An outer edge belongs to the display that it touches.
    #expect(owner(2_880, 500) == right && owner(600, 0) == mainScreen && owner(0, 1_980) == above)
    #expect(owner(5_000, 5_000) == nil)

    for (pointer, screen) in [(CGPoint(x: 1_440, y: 500), right), (CGPoint(x: 600, y: 900), mainScreen),
                              (CGPoint(x: 600, y: 900.5), above)] {
        let notice = NoticeFixture(pointer: pointer, screens: screens)
        notice.presenter.show(words, theme: moving)
        #expect(notice.host.card?.text?.contentsScale == screen.backingScale, "\(pointer)")
        #expect(usableArea(of: screen).contains(try #require(notice.host.frame)), "\(pointer)")
    }
}

// MARK: What it looks like

@MainActor
@Test("The notice has the colors of the status card, in every color set and appearance",
      arguments: Colorway.allCases, [false, true])
func noticeHasTheColorsOfTheStatusCard(colorway: Colorway, highContrast: Bool) throws {
    let cards = try [false, true].map { reduceTransparency in
        let theme = try VisualTheme.with(
            ["appearance.colorway": .string(colorway.rawValue)],
            macOS: SystemAppearance(highContrast: highContrast, reduceTransparency: reduceTransparency))
        #expect(theme.isHighContrast == highContrast)
        let card = PointerNoticePresenter.makeCard(words, theme: theme, scale: 2, maximumWidth: 1_000)
        #expect(card.backgroundColor == theme.plate(.labelPlate).cgColor)
        let text = try #require(card.text)
        #expect(text.foregroundColor == theme.color(.labels).cgColor)
        #expect(card.words == words && card.bounds.contains(text.frame))
        return card
    }
    // Nothing shines through, so Reduce Transparency has nothing to change.
    #expect(cards[0].backgroundColor?.alpha == 1 && cards[0].backgroundColor == cards[1].backgroundColor)
}

// MARK: Helpers

private extension CALayer {
    var text: CATextLayer? { sublayers?.compactMap { $0 as? CATextLayer }.first }
    var words: String? { text?.string as? String }
}

/// Keeps the notice that would be on the screen.
@MainActor
private final class RecordingNoticeHost: PointerNoticeHosting {
    private(set) var card: CALayer?
    private(set) var wordsForVoiceOver: String?
    private(set) var frame: CGRect?
    private(set) var hideCount = 0

    func show(_ card: CALayer, words: String, frame: CGRect) {
        (self.card, wordsForVoiceOver, self.frame) = (card, words, frame)
    }
    func hide() {
        (card, frame) = (nil, nil)
        hideCount += 1
    }
}

/// Timers that never fire on their own.
@MainActor
private final class NoticeTimers {
    private var all: [(seconds: Double, work: DispatchWorkItem)] = []
    var running: [(seconds: Double, work: DispatchWorkItem)] { all.filter { !$0.work.isCancelled } }

    func start(_ seconds: Double, _ work: DispatchWorkItem) { all.append((seconds, work)) }
}

/// A presenter with a window, a pointer, displays and timers that the test controls.
@MainActor
private struct NoticeFixture {
    let host = RecordingNoticeHost()
    let timers = NoticeTimers()
    let presenter: PointerNoticePresenter

    init(
        pointer: CGPoint = CGPoint(x: 600, y: 500), screens: [PointerNoticePresenter.Screen] = [mainScreen],
        voiceOverIsOn: Bool = false
    ) {
        presenter = PointerNoticePresenter(
            host: host, pointer: { pointer }, screens: { screens }, voiceOverIsOn: { voiceOverIsOn },
            runLater: { [timers] in timers.start($0, $1) })
    }
}
