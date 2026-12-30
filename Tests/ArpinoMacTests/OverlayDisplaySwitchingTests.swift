import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// The key `]` moves the overlay to the next display. Each frame waits for the main queue, and meanwhile a display, the
/// Space or the owner of the overlay can change.

extension RecordedRuntime {
    private var generation: UInt64? { runtime.snapshot.activePresentationGeneration }

    /// Opens the grid on display 100, types A and keeps Y down, the key that chooses a cell. Returns the generation of
    /// the frame with the cell.
    fileprivate func openAndHoldACell() async throws -> UInt64 {
        #expect(pressShortcut())
        await mainQueueTurn()
        #expect(type("A"))
        #expect(send("Y", .down) == .consume)
        await mainQueueTurn()
        #expect(screen.hostsMade == 1)
        #expect(screen.host.visibleDisplayIDs == [100])
        #expect(screen.host.visibleFrame?.stage == .cellSelected)
        return try #require(generation)
    }

    /// The app takes the release of a key that went down in the overlay, and only once.
    fileprivate func expectOneReleaseOfY() {
        #expect(send("Y", .up) == .consume)
        #expect(send("Y", .up) == .passThrough)
    }

    /// Presses this key and expects a newer frame than `generation`. Returns the generation of that frame.
    fileprivate func expectNewerFrame(than generation: UInt64?, after key: String) throws -> UInt64 {
        #expect(type(key))
        let newer = try #require(self.generation)
        #expect(newer > generation ?? 0)
        return newer
    }

    fileprivate func openAgain(framesBefore: Int) async {
        #expect(pressShortcut())
        await mainQueueTurn()
        #expect(screen.hostsMade == 1)
        #expect(screen.host.visibleDisplayIDs == [100])
        #expect(screen.host.visibleFrame?.stage == .fullGrid)
        #expect(screen.host.presentedFrames.count == framesBefore + 1)
        #expect(showedOnlyDisplayGridsWithoutClicks)
    }

    fileprivate func closeWithEscape() async {
        #expect(send("Escape", .down) == .consume)
        await mainQueueTurn()
        #expect(runtime.snapshot.phase == .ready)
        #expect(screen.host.visibleDisplayIDs.isEmpty)
    }
}

@MainActor
@Test("The overlay goes to the next display in the same panel, and the keys go on there")
func overlayGoesToTheNextDisplay() async throws {
    let app = try RecordedRuntime(displays: [100, 200])
    let host = app.screen.host
    #expect(app.screen.hostsMade == 0)
    #expect(app.pressShortcut())
    await mainQueueTurn()
    let first = try #require(app.runtime.snapshot.activePresentationGeneration)
    #expect(host.presentedDisplayIDs == [100])

    _ = try app.expectNewerFrame(than: first, after: "RightBracket")
    await mainQueueTurn()
    #expect(app.screen.hostsMade == 1)
    #expect(host.visibleDisplayIDs == [200])
    #expect(host.presentedDisplayIDs == [100, 200])
    #expect(host.presentedDisplays.map(\.displayID) == [100, 200])
    #expect(host.visibleFrame?.stage == .fullGrid)

    // A hide of the first frame that comes late changes nothing.
    await app.screen.hide(first)
    #expect(host.visibleDisplayIDs == [200])
    #expect(host.hideCount == 0)

    #expect(app.type("A", "Y", "H"))
    await mainQueueTurn()
    #expect(app.runtime.snapshot.phase == .modeOpen)
    #expect(host.visibleDisplayIDs == [200])
    #expect(host.visibleFrame?.stage == .resolved)
    #expect(app.showedOnlyDisplayGridsWithoutClicks)
    await app.closeWithEscape()
    #expect(host.hideCount == 1)
}

@MainActor
@Test("After two quick presses, only the last display gets the overlay")
func onlyTheLastDisplayGetsTheOverlay() async throws {
    let app = try RecordedRuntime(displays: [100, 200, 300])
    let host = app.screen.host
    let cell = try await app.openAndHoldACell()
    let framesBefore = host.presentedFrames.count, hidesBefore = host.hideCount
    let statusesBefore = app.statuses.values

    let second = try app.expectNewerFrame(than: cell, after: "RightBracket")
    let third = try app.expectNewerFrame(than: second, after: "RightBracket")
    #expect(host.visibleDisplayIDs == [100])
    app.screen.presenter.hide(generation: second)
    app.expectOneReleaseOfY()
    await mainQueueTurn()
    await mainQueueTurn()

    #expect(app.screen.hostsMade == 1)
    #expect(app.runtime.snapshot.phase == .modeOpen)
    #expect(app.runtime.snapshot.activePresentationGeneration == third)
    #expect(app.runtime.snapshot.visiblyPresentedGeneration == third)
    #expect(host.visibleDisplayIDs == [300])
    #expect(host.visibleFrame?.stage == .fullGrid)
    #expect(host.hideCount == hidesBefore)
    #expect(host.presentedFrames.count == framesBefore + 1)
    #expect(!host.presentedDisplayIDs.contains(200))
    #expect(app.statuses.values == statusesBefore + [.modeOpen])

    // Nothing else was waiting.
    let state = app.runtime.snapshot
    await mainQueueTurn()
    #expect(app.runtime.snapshot == state)
    #expect(host.presentedFrames.count == framesBefore + 1 && host.hideCount == hidesBefore)
    #expect(app.statuses.values == statusesBefore + [.modeOpen])

    #expect(app.type("A"))
    await mainQueueTurn()
    #expect(host.visibleDisplayIDs == [300])
    #expect(host.visibleFrame?.stage == .rowSelected)
    #expect(!host.presentedDisplayIDs.contains(200))
    #expect(app.showedOnlyDisplayGridsWithoutClicks)
    #expect(app.pointer.requests.isEmpty)
    await app.closeWithEscape()
}

enum NextDisplay: CaseIterable, Sendable { case isGone, hasChanged }

@MainActor
@Test("If the next display is gone or has changed, the overlay closes until the app has checked the displays",
      arguments: NextDisplay.allCases)
func overlayClosesIfTheNextDisplayIsNotThere(nextDisplay: NextDisplay) async throws {
    let app = try RecordedRuntime(displays: [100, 200])
    let host = app.screen.host
    let cell = try await app.openAndHoldACell()
    let framesBefore = host.presentedFrames.count
    _ = try app.expectNewerFrame(than: cell, after: "RightBracket")
    #expect(host.visibleDisplayIDs == [100])
    #expect(app.runtime.snapshot.phase == .modeOpen)

    let first = try OverlayDisplay.inRow(100), changed = try OverlayDisplay.inRow(200, movedBy: 20, scale: 2)
    app.screen.displays = nextDisplay == .isGone ? [first] : [first, changed]
    await mainQueueTurn()
    await mainQueueTurn()
    #expect(app.runtime.snapshot.phase == .unavailable)
    #expect(app.runtime.snapshot.activePresentationGeneration == nil)
    #expect(app.runtime.snapshot.visiblyPresentedGeneration == nil)
    #expect(app.statuses.values.last == .unavailable(.noDisplay))
    #expect(host.visibleDisplayIDs.isEmpty)
    #expect(host.hideCount > 0)

    // The keys go to other apps now, except for the release of Y.
    app.expectOneReleaseOfY()
    let shortcut = [
        app.send("Space", .down, modifiers: [.command, .shift]),
        app.send("Space", .up),
    ]
    #expect(shortcut == [.passThrough, .passThrough])
    await mainQueueTurn()
    #expect(host.visibleDisplayIDs.isEmpty)

    // New facts about the displays are not enough. The app must also ask for a new start.
    app.screen.displays = [first]
    #expect(app.runtime.replaceEnvironment(.inRow([100])))
    #expect(app.runtime.snapshot.phase == .unavailable)
    let token = app.runtime.issueExplicitRecoveryToken()
    #expect(app.runtime.replaceEnvironment(.inRow([100]), explicitRecoveryToken: token))
    #expect(app.runtime.snapshot.phase == .ready)
    #expect(host.visibleDisplayIDs.isEmpty)
    #expect(host.presentedFrames.count == framesBefore)
    #expect(!host.presentedDisplayIDs.contains(200))
    await app.openAgain(framesBefore: framesBefore)
    await app.closeWithEscape()
}

// MARK: Changes while frames wait

/// Notes each frame that the runtime hands over, and each answer that it gets.
private final class WatchedPresenter: OverlayPresenting {
    private let presenter: any OverlayPresenting
    let queued = Collector<OverlayFrame>()
    let answers = Collector<OverlayPresentationOutcome>()

    init(_ presenter: any OverlayPresenting) { self.presenter = presenter }

    func present(_ frame: OverlayFrame, completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void) {
        queued.append(frame)
        presenter.present(frame) { [answers] outcome in
            answers.append(outcome)
            completion(outcome)
        }
    }

    func hide(generation: UInt64) { presenter.hide(generation: generation) }
}

enum DisplayChange: CaseIterable, Sendable { case removed, removedAndBack }

@MainActor
@Test("A removed display ends the overlay, and no frame that still waits is shown", arguments: DisplayChange.allCases)
func displayChangeEndsTheOverlay(change: DisplayChange) async throws {
    var watched: WatchedPresenter?
    let app = try RecordedRuntime(displays: [100, 200], watch: { presenter in
        let presenter = WatchedPresenter(presenter)
        watched = presenter
        return presenter
    })
    let presenter = try #require(watched), host = app.screen.host
    let cell = try await app.openAndHoldACell()
    let framesBefore = host.presentedFrames.count, hidesBefore = host.hideCount
    let statusesBefore = app.statuses.values
    let queuedBefore = presenter.queued.values.count, answersBefore = presenter.answers.values
    let next = try app.expectNewerFrame(than: cell, after: "RightBracket")
    _ = try app.expectNewerFrame(than: next, after: "A")
    #expect(host.visibleDisplayIDs == [100])
    let waiting = presenter.queued.values.dropFirst(queuedBefore)
    #expect(waiting.map(\.geometry.display.id) == [200, 200])
    #expect(waiting.map(\.stage) == [.fullGrid, .rowSelected])

    let environments: [RuntimeEnvironment] = switch change {
    case .removed: [.inRow([100], displayGeneration: 12)]
    case .removedAndBack: [.inRow([100], displayGeneration: 12), .inRow([100, 200], displayGeneration: 13)]
    }
    for environment in environments { #expect(app.runtime.replaceEnvironment(environment)) }
    // The runtime is ready again at once. The panel goes with the next turn of the main queue.
    let ready = environments.map { _ in RuntimeStatus.ready }
    #expect(app.runtime.snapshot.phase == .ready)
    #expect(app.runtime.snapshot.activePresentationGeneration == nil)
    #expect(app.runtime.snapshot.visiblyPresentedGeneration == nil)
    #expect(app.statuses.values == statusesBefore + ready)
    #expect(host.visibleDisplayIDs == [100])
    app.expectOneReleaseOfY()
    await mainQueueTurn()
    await mainQueueTurn()

    #expect(app.runtime.snapshot.phase == .ready)
    #expect(host.visibleDisplayIDs.isEmpty)
    #expect(host.hideCount > hidesBefore)
    #expect(app.statuses.values == statusesBefore + ready)
    #expect(presenter.answers.values == answersBefore)
    #expect(app.send("A", .down) == .passThrough && app.send("A", .up) == .passThrough)
    await mainQueueTurn()
    #expect(host.visibleDisplayIDs.isEmpty)
    #expect(host.presentedFrames.count == framesBefore)
    #expect(!host.presentedDisplayIDs.contains(200))

    await app.openAgain(framesBefore: framesBefore)
    #expect(host.visibleFrame?.displayPosition == (change == .removed ? nil : "Display 1 of 2"))
    #expect(app.pointer.requests.isEmpty)
    await app.closeWithEscape()
}
