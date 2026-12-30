import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// Which frame is on the screen, and when it goes. The runtime may ask from any thread, so each request waits for the
/// main queue, and by then a newer one can count.

// MARK: Hiding

@MainActor
@Test("A hide waits for the next turn of the main queue")
func hideWaitsForTheMainQueue() async throws {
    let screen = try RecordedPresenter()
    let presenter: any OverlayPresenting = screen.presenter
    await screen.present(.inRow(generation: 81))
    #expect(screen.host.visibleFrame != nil)

    presenter.hide(generation: 81)
    #expect(screen.host.hideCount == 0)
    await mainQueueTurn()
    #expect(screen.host.hideCount == 1)
    #expect(screen.host.visibleFrame == nil)
}

@MainActor
@Test("Hiding an overlay that was never shown makes no panel, and is reported each time")
func hidingNothingMakesNoPanel() async throws {
    let screen = try RecordedPresenter()
    var reported: [OverlayFrame?] = []
    screen.presenter.frameObserver = { reported.append($0) }
    screen.presenter.hide(generation: 82)
    await screen.hide(82)
    #expect(screen.displayReads == 0 && screen.hostsMade == 0)
    #expect(reported == [nil, nil])
}

@MainActor
@Test("A frame that still waits is never shown after a hide")
func hideEndsAWaitingFrame() async throws {
    let screen = try RecordedPresenter()
    screen.queue(.inRow(generation: 84))
    await screen.hide(84)
    #expect(screen.presented.values.isEmpty)
    #expect(screen.hostsMade == 0)
}

@MainActor
@Test("A hide that comes while a frame is drawn wins, so that nobody sees or hears that frame")
func hideWhileAFrameIsDrawn() async throws {
    let screen = try RecordedPresenter()
    var reported: [OverlayFrame?] = []
    screen.presenter.frameObserver = { reported.append($0) }
    screen.host.duringPrepare.once { [presenter = screen.presenter] in presenter.hide(generation: 85) }
    await screen.present(.inRow(generation: 84))
    await mainQueueTurn()
    #expect(screen.host.presentedFrames.isEmpty && screen.presented.values.isEmpty)
    #expect(screen.host.hideCount == 1 && reported == [nil])
}

@MainActor
@Test("Of two frames, only the newer one is shown if it comes while the first one is drawn")
func newerFrameWhileOneIsDrawn() async throws {
    let screen = try RecordedPresenter()
    screen.host.duringPrepare.once { MainActor.assumeIsolated { screen.queue(.inRow(generation: 85)) } }
    await screen.present(.inRow(generation: 84))
    await mainQueueTurn()
    #expect(screen.host.presentedFrames == [.inRow(generation: 85)])
    #expect(screen.presented.values == [.presented(generation: 85)] && screen.host.hideCount == 0)
}

@MainActor
@Test("Two hides in a row hide once")
func twoHidesHideOnce() async throws {
    let screen = try RecordedPresenter()
    await screen.present(.inRow(generation: 84))
    screen.presenter.hide(generation: 85)
    await screen.hide(86)
    #expect(screen.host.hideCount == 1)
    #expect(screen.host.visibleFrame == nil)
}

@MainActor
@Test("A hide that is asked for during a hide runs too, also with the highest number")
func hideDuringAHideRunsToo() async throws {
    let screen = try RecordedPresenter()
    await screen.present(.inRow(generation: 1))
    screen.host.duringHide.once { [presenter = screen.presenter] in presenter.hide(generation: .max) }
    await screen.hide(1)
    // The second hide waits for a turn of its own.
    await mainQueueTurn()
    #expect(screen.host.hideCount == 2)
}

@MainActor
@Test("A newer frame wins over an older hide")
func newerFrameWinsOverAnOlderHide() async throws {
    let screen = try RecordedPresenter()
    await screen.present(.inRow(generation: 86))
    screen.presenter.hide(generation: 87)
    await screen.present(.inRow(generation: 88))
    #expect(screen.presented.values == [.presented(generation: 86), .presented(generation: 88)])
    #expect(screen.host.hideCount == 0)
    #expect(screen.host.visibleFrame != nil)

    let gate = OverlayGenerationGate()
    #expect(gate.acceptsFrame(1))
    gate.noteHide(1)
    #expect(gate.acceptsFrame(2))
    #expect(gate.isCurrentFrame(2) && !gate.isCurrentHide(1))
}

@MainActor
@Test("A presenter that is gone does not hide")
func releasedPresenterDoesNotHide() async throws {
    let host = RecordingOverlayHost()
    let display = try OverlayDisplay.inRow(100)
    var presenter: LiveOverlayPresenter? = LiveOverlayPresenter(displays: { [display] }, makeHost: { _ in host })
    presenter?.present(.inRow(generation: 89)) { _ in }
    await mainQueueTurn()
    #expect(host.visibleFrame != nil)

    presenter?.hide(generation: 90)
    presenter = nil
    await mainQueueTurn()
    #expect(host.hideCount == 0)
}

// MARK: Frames that are not shown

@MainActor
@Test("If a frame cannot be shown, the one before it goes too")
func refusedFrameEndsTheFrameBeforeIt() async throws {
    let screen = try RecordedPresenter()
    await screen.present(.inRow(generation: 91))
    #expect(screen.host.visibleFrame != nil)
    screen.displays = []
    await screen.present(.inRow(generation: 92))
    #expect(screen.presented.values == [.presented(generation: 91), .unavailable(generation: 92)])
    #expect(screen.host.hideCount == 1)
    #expect(screen.host.visibleFrame == nil)
}

@MainActor
@Test("A frame is shown only while macOS reports its display once, with the same place and scale")
func frameIsShownOnlyOnItsDisplay() async throws {
    let frame = OverlayFrame.inRow(generation: 41)
    let display = try OverlayDisplay.inRow(100)
    #expect([display].display(of: frame) == display)
    let moved = try OverlayDisplay.inRow(100, movedBy: 20), scaled = try OverlayDisplay.inRow(100, scale: 2)
    let same = try OverlayDisplay.inRow(100, movedBy: 20, scale: 2)
    for displays in [[moved], [scaled], [], [display, same]] {
        let screen = RecordedPresenter(displays: [display])
        screen.queue(frame)
        // The display changes while the frame waits.
        screen.displays = displays
        await mainQueueTurn()
        #expect(screen.presented.values == [.unavailable(generation: 41)])
        #expect(screen.host.presentedFrames.isEmpty)
    }
}

@MainActor
@Test("A display is found only if its number is there exactly once")
func displayIsFoundByItsNumber() throws {
    let frame = OverlayFrame.inRow(generation: 41)
    let display = try OverlayDisplay.inRow(100), other = try OverlayDisplay.inRow(200)
    let sameNumber = try OverlayDisplay.inRow(100, movedBy: 20, scale: 2)
    #expect([other, display].display(of: frame) == display)
    #expect([other].display(of: frame) == nil)
    #expect([display, sameNumber].display(of: frame) == nil)
}

@Test("A display needs a whole, positive number that fits into 32 bits")
func displayNeedsAUsableNumber() {
    func display(_ number: NSNumber) -> OverlayDisplay? {
        OverlayDisplay(
            screenNumber: number, panelFrame: NSRect(x: 0, y: 0, width: 1_024, height: 640), scaleFactor: 1)
    }
    #expect(display(41)?.displayID == 41)
    for number: NSNumber in [0, -1, 1.5, NSNumber(value: UInt64(UInt32.max) + 2)] { #expect(display(number) == nil) }
}

@Test("The place of the pointer counts from the top left corner of the display")
func placeOfThePointer() throws {
    // It stands beside the main display and higher, as AppKit counts.
    let display = try #require(OverlayDisplay(
        displayID: 2, panelFrame: NSRect(x: 1_440, y: 200, width: 1_024, height: 640), scaleFactor: 1))
    #expect(display.place(of: NSPoint(x: 1_450, y: 820)) == CGPoint(x: 10, y: 20))
}

// MARK: Search results and password fields

/// Whether a password field is active.
private final class PasswordField: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    var isActive: Bool {
        get { lock.withLock { active } }
        set { lock.withLock { active = newValue } }
    }

    /// Quick Mode with the results of a search by name. They may be shown only while the password field is not active.
    func searchResults(generation: UInt64) throws -> OverlayFrame {
        try OverlayFrame.inRow(generation: generation).inWindow().with(\.quickMode, .init(
            statusFragments: [.state("Quick Mode"), .state("Search ex")],
            hints: [.init(text: "D", position: .init(x: 0.5, y: 0.4), selected: true)],
            nameGuard: QuickModeNameGuard { !self.isActive }))
    }
}

@MainActor
@Test("Search results are shown only while no password field is active")
func passwordFieldHidesSearchResults() async throws {
    let field = PasswordField(), screen = try RecordedPresenter()
    let frame = try field.searchResults(generation: 41)
    #expect(frame.quickMode?.nameGuard != nil)
    await screen.present(frame)
    field.isActive = true
    await screen.present(try field.searchResults(generation: 42))
    #expect(screen.presented.values == [.presented(generation: 41), .unavailable(generation: 42)])
    #expect(screen.host.presentedFrames == [frame])
}

enum MomentOfAFrame: CaseIterable, Sendable {
    case whileItWaits, whileDisplaysAreRead, whileItIsDrawn
}

@MainActor
@Test("Search results are not shown if a password field becomes active just before that",
      arguments: MomentOfAFrame.allCases)
func passwordFieldStopsSearchResults(moment: MomentOfAFrame) async throws {
    let field = PasswordField()
    let screen = try RecordedPresenter()
    switch moment {
    case .whileItWaits: break
    case .whileDisplaysAreRead: screen.duringDisplayRead.once { field.isActive = true }
    case .whileItIsDrawn: screen.host.duringPrepare.once { field.isActive = true }
    }
    screen.queue(try field.searchResults(generation: 41))
    if moment == .whileItWaits { field.isActive = true }
    await mainQueueTurn()
    #expect(field.isActive)
    #expect(screen.presented.values == [.unavailable(generation: 41)])
    #expect(screen.host.presentedFrames.isEmpty)
}

// MARK: Getting Started

@MainActor
@Test("Getting Started learns what is on the screen and when it goes, and changes nothing")
func gettingStartedLearnsWhatIsOnTheScreen() async throws {
    let screen = try RecordedPresenter()
    var reported: [OverlayFrame?] = []
    screen.presenter.frameObserver = { reported.append($0) }
    let frame = OverlayFrame.inRow(generation: 41)
    await screen.present(frame)
    #expect(screen.presented.values == [.presented(generation: 41)])
    #expect(screen.host.presentedFrames == [frame])
    #expect(reported == [frame])
    await screen.hide(42)
    #expect(reported == [frame, nil])
}
