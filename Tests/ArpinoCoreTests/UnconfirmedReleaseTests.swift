import Testing
@testable import ArpinoCore

/// macOS can refuse to let go of a button, or give no answer. Then the button may still be down. The menu says so, no
/// mode opens, every key goes to the front app, and Arpino tries again.
@Suite("Releases that macOS does not confirm")
struct UnconfirmedReleaseTests {
    // MARK: Until the release is confirmed

    /// How an event goes wrong.
    enum Failure: CaseIterable { case refusal, noAnswer }

    /// A click on a plain spot goes on if nothing confirms its move (`UnconfirmedMoveTests`).
    static let failedEvents = ClickStep.allCases.flatMap { step in Failure.allCases.map { (step, $0) } }
        .filter { $0 != (.moveToSpot, .noAnswer) }

    @Test("If an event fails, the mode closes, and the menu says if a button may still be down",
          arguments: failedEvents)
    func failedEvent(step: ClickStep, failure: Failure) {
        let stage = step.make(at: .preparing) { $0.failNextEvent(failure) }
        let isRelease = step.eventsThrough.last?.isRelease == true
        // Without an answer, the worst is true: a press or a move has arrived, and a release has not.
        let arrived = failure == .noAnswer && !isRelease ? step.eventsThrough : step.eventsBefore
        let mayBeDown = arrived.withRelease != arrived
        // What the menu says once every button is up.
        let closed: RuntimeStatus = switch (step, failure) {
        case (.moveToSpot, _), (.moveToItem, _): .modeClosed(.pointerDidNotMove)
        case (.firstPress, .noAnswer), (.firstRelease, _), (.secondPress, .refusal): .modeClosed(.clickWasCutShort)
        case (.move, .noAnswer), (.smallMove, .noAnswer), (.destination, .noAnswer), (.wayToTheDrop, .noAnswer):
            .modeClosed(.dragIsUncertain)
        default: .ready
        }
        #expect(stage.pointer.primitives == arrived && stage.frame == nil)
        #expect(stage.status == (mayBeDown ? .releaseWarning : closed))

        stage.confirmReleases()
        #expect(stage.pointer.primitives == arrived.withRelease && stage.status == closed)
        stage.openGrid()
        #expect(stage.frame?.stage == .fullGrid)
    }

    @Test("Until the release is confirmed, every key goes to the front app, also the shortcuts that open a mode")
    func keysDuringTheWarning() {
        let stage = DragKind.buttonKey.begin()
        stage.refuseReleases()
        stage.tap("Escape")
        #expect(stage.release("Space") == .consume)
        for key in ["Space", "D", "U", "Return"] {
            #expect(stage.press(key) == .passThrough)
            #expect(stage.release(key) == .passThrough)
        }
        // The shortcuts of the grid and of Quick Mode.
        for modifiers: Set<KeyModifier> in [[.shift, .command], [.control, .shift, .command]] {
            #expect(stage.press("Space", modifiers) == .passThrough)
            #expect(stage.release("Space") == .passThrough)
        }
        #expect(stage.frame == nil && stage.status == .releaseWarning)
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])
    }

    @Test("After a drag, another Escape makes Arpino try again")
    func escapeDuringTheWarning() {
        let stage = DragKind.buttonKey.begin()
        stage.refuseReleases()
        stage.tap("Escape")
        #expect(stage.status == .releaseWarning)
        stage.pointer.decide { _ in .arrives }
        #expect(stage.press("Escape") == .passThrough)
        #expect(stage.pointer.primitives == .click() && stage.status == .ready)
    }

    /// How the person opens a mode.
    enum Opening: CaseIterable {
        case gridShortcut, gridTap, quickModeShortcut

        var settings: RuntimeSettings {
            self == .gridTap ? .testing.withTaps(grid: .oneCommandTap) : .testing
        }

        func happens(on stage: RuntimeStage) {
            switch self {
            case .gridShortcut, .gridTap: stage.openGrid()
            case .quickModeShortcut:
                stage.press("Space", [.control, .shift, .command])
                stage.release("Space")
            }
            stage.settle()
        }
    }

    @Test("During the warning, whoever wants to open a mode makes Arpino try again, and after that the mode opens",
          arguments: Opening.allCases, [true, false])
    func openingDuringTheWarning(opening: Opening, isDrag: Bool) throws {
        let stage = RuntimeStage(opening.settings)
        stage.openFreeMode()
        if isDrag { stage.press("Space") }
        stage.refuseReleases()
        stage.tap(isDrag ? "Escape" : "Return")
        stage.release("Space")
        opening.happens(on: stage)
        #expect(stage.frame == nil && stage.status == .releaseWarning)
        #expect(stage.pointer.primitives == [.buttonDown(.primary)])

        stage.pointer.decide { _ in .arrives }
        opening.happens(on: stage)
        #expect(stage.pointer.primitives == .click() && stage.frame == nil && stage.status == .ready)
        opening.happens(on: stage)
        if opening == .quickModeShortcut { try stage.windows.latest().find(nil) }
        #expect(stage.frame != nil)
    }

    /// Nothing opens then, but the button matters more.
    @Test("Arpino also tries again if a password field has the keyboard", arguments: Opening.allCases)
    func openingBesideAPassword(opening: Opening) {
        let stage = RuntimeStage(opening.settings)
        stage.openFreeMode()
        stage.refuseReleases()
        stage.tap("Return")
        #expect(stage.status == .releaseWarning)
        stage.secureTypingIsOn.value = true
        stage.pointer.decide { _ in .arrives }
        opening.happens(on: stage)
        #expect(stage.pointer.primitives == .click() && stage.frame == nil && stage.status == .ready)
    }

    @Test("Until the release is confirmed, neither the end of a pause nor new settings make Arpino ready")
    func resumeAndNewSettings() {
        let stage = DragKind.buttonKey.begin()
        stage.refuseReleases()
        stage.tap("Escape")
        stage.runtime.setPaused(true)
        stage.runtime.setPaused(false)
        #expect(stage.status == .releaseWarning && stage.phase == .unavailable)
        stage.runtime.replaceEnvironment(stage.environment.with(\.configurationGeneration, 8))
        #expect(stage.status == .releaseWarning && stage.phase == .unavailable)

        stage.confirmReleases()
        #expect(stage.pointer.primitives == .click() && stage.status == .ready)
    }

    /// It asks for a token and then reads the permission again.
    @Test("Check Permissions in the menu lets go of the button, and then Arpino is ready")
    func checkPermissions() {
        let stage = DragKind.buttonKey.begin()
        stage.refuseReleases()
        stage.tap("Escape")
        #expect(stage.status == .releaseWarning)
        _ = stage.runtime.issueExplicitRecoveryToken()
        stage.confirmReleases()
        #expect(stage.pointer.primitives == .click() && stage.status == .ready && stage.phase == .ready)
    }

    @Test("Escape goes to the front app while Arpino tries to let go, and the overlay closes all the same")
    func escapeDuringTheCleanup() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.pointer.once(.preparing, of: { $0.primitive.isPress }) { stage.failNextEvent(.noAnswer) }
        stage.pointer.once(.posted, of: { $0.isCleanup }) {
            #expect(stage.meanwhile(.down("Escape")) == .passThrough)
        }
        stage.tap("A", "Space")
        #expect(stage.release("Escape") == .passThrough)
        #expect(stage.frame == nil && stage.status == .releaseWarning)
    }

    @Test("While Arpino tries to let go of the button of a last click, the app in front gets every key, also a slash")
    func typingDuringTheCleanup() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.pointer.once(.preparing, of: \.primitive.isRelease) { stage.failNextEvent(.noAnswer) }
        stage.pointer.once(.posted, of: \.isCleanup) {
            for key in ["Slash", "H", "I"] {
                #expect(stage.meanwhile(.down(key)) == .passThrough && stage.meanwhile(.up(key)) == .passThrough)
            }
        }
        stage.tap("A", "Space")
        try stage.confirmControl()
        #expect(stage.frame == nil && stage.status == .releaseWarning)
    }

    @Test("If a pause asks for a release that is already under way, the button comes up once")
    func twoReleasesAtOnce() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.pointer.decide { $0.primitive.isPress ? .isUnconfirmed(arrived: true) : .arrives }
        stage.pointer.once(.posted, of: { $0.isCleanup }) {
            stage.runtime.setPaused(true)
            #expect(stage.releaseIsUnconfirmed)
        }
        stage.tap("A", "Space")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 720, y: 28)))
        #expect(stage.status == .paused && !stage.releaseIsUnconfirmed)
    }

    /// The runtime closes the mode when it hears of the failure. That is no reason for more releases.
    @Test("If a button does not come up, Arpino asks for it three times more, and again when the person pauses it",
          arguments: [SessionMode.grid, .free], Failure.allCases)
    func threeMoreReleases(mode: SessionMode, failure: Failure) {
        let stage = RuntimeStage(), releases = Locked(0)
        stage.pointer.decide { event in
            guard event.primitive.isRelease else { return .arrives }
            releases.increment()
            return failure == .refusal ? .isRefused : .isUnconfirmed(arrived: false)
        }
        // A click in the grid, and a tap of the key that holds the button of a drag.
        if mode == .grid {
            stage.openGrid()
            stage.tap("A", "Y", "H")
        } else {
            stage.openFreeMode()
        }
        stage.tap("Space")
        #expect(stage.status == .releaseWarning && releases.value == 4)
        for pauses in 1...2 {
            stage.runtime.setPaused(true)
            stage.settle()
            #expect(stage.status == .paused && stage.releaseIsUnconfirmed && releases.value == 4 + 3 * pauses)
        }
    }

    // MARK: When the release is confirmed

    @Test("Arpino is ready again when the release is confirmed, not when it is posted", arguments: DragKind.allCases)
    func readyAfterTheConfirmation(kind: DragKind) {
        let stage = kind.begin()
        let before = stage.statuses
        let pause = PausePoint()
        stage.pointer.once(.posted, of: { $0.isCleanup }) { pause.stop() }
        stage.meanwhile(.down("Escape"))
        #expect(pause.waitUntilReached())
        #expect(stage.frame == nil && stage.phase == .unavailable)
        #expect(stage.statuses == before + [.releaseWarning])
        pause.resume()
        stage.settle()
        #expect(stage.statuses == before + [.releaseWarning, .ready])
        stage.expectAtRest()
    }

    @Test("If the release is confirmed before the menu changes, there is no warning")
    func quickConfirmation() {
        let stage = RuntimeStage(kernel: QuickKernel.init)
        stage.openFreeMode()
        stage.press("Space")
        let before = stage.statuses
        stage.tap("Escape")
        #expect(stage.statuses == before + [.ready])
    }

    @Test("While a press is on its way, its button may go down, so the warning comes then, too",
          arguments: [ClickStep.firstPress, .pressOfReturn, .press, .pickup], [true, false])
    func pressOnItsWay(step: ClickStep, arrives: Bool) {
        let stage = step.make(at: arrives ? .posted : .checked) { stage in
            if !arrives { stage.pointer.decide { $0.primitive.isPress ? .isRefused : .arrives } }
            stage.meanwhile(.down("Escape"))
            #expect(stage.frame == nil && stage.status == .releaseWarning)
        }
        #expect(stage.pointer.primitives == (arrives ? step.eventsThrough : step.eventsBefore).withRelease)
        #expect(stage.statuses.suffix(2) == [.releaseWarning, .ready])
        stage.expectAtRest()
    }

    @Test("Nothing opens while a press of the mode before is still on its way",
          arguments: [FakePointer.Moment.checked, .posted, .submitted])
    func openingDuringAPress(moment: FakePointer.Moment) {
        let stage = RuntimeStage()
        stage.openFreeMode()
        stage.pointer.once(moment) {
            stage.meanwhile(.down("Escape"))
            #expect(stage.meanwhile(.down("Space", [.shift, .command])) == .passThrough)
            stage.meanwhile(.up("Space"))
        }
        stage.tap("Return")
        #expect(stage.pointer.primitives == .click() && stage.frame == nil)
        stage.openGrid()
        #expect(stage.frame?.stage == .fullGrid)
    }

    // MARK: A pause or a failure

    /// What stops Arpino until a Resume.
    enum Stop: CaseIterable {
        case pause, lostPermission, tapFailure, lockedScreen, brokenKeyStream

        var status: RuntimeStatus {
            switch self {
            case .pause: .paused
            case .lostPermission: .unavailable(.permissionLost)
            case .tapFailure, .brokenKeyStream: .unavailable(.tapFailure)
            case .lockedScreen: .unavailable(.systemSessionUnavailable)
            }
        }

        func happens(on stage: RuntimeStage) {
            switch self {
            case .pause: stage.runtime.setPaused(true)
            case .lostPermission: stage.runtime.handleSafetyFailure(.permissionLost)
            case .tapFailure: stage.runtime.handleSafetyFailure(.tapFailure)
            case .lockedScreen: stage.runtime.handleSafetyFailure(.systemSessionUnavailable)
            case .brokenKeyStream: stage.runtime.inputStreamDisconnected()
            }
            stage.settle()
        }
    }

    @Test("A pause or a failure keeps its own words, and the menu shows the release beside them",
          arguments: Stop.allCases, [true, false])
    func ownWords(stop: Stop, warningCameFirst: Bool) {
        let stage = DragKind.buttonKey.begin()
        stage.refuseReleases()
        if warningCameFirst { stage.tap("Escape") }
        stop.happens(on: stage)
        #expect(stage.status == stop.status && stage.releaseIsUnconfirmed)
        #expect(stage.statuses.contains(.releaseWarning) == warningCameFirst)

        // Arpino tries again, and macOS refuses again.
        let statuses = stage.statuses
        stage.kernel.permissionDidRefresh()
        stage.settle()
        #expect(stage.statuses == statuses && stage.releaseIsUnconfirmed)

        // Then the menu gets the same words without the release, and nothing starts by itself.
        stage.confirmReleases()
        #expect(stage.statuses == statuses + [stop.status] && !stage.releaseIsUnconfirmed)
        #expect(stage.phase == (stop == .pause ? .paused : .unavailable))
    }

    @Test("If the release is confirmed before the menu changes, only the words of the pause or the failure appear",
          arguments: Stop.allCases)
    func quickConfirmationBeforeAStop(stop: Stop) {
        let stage = RuntimeStage(kernel: QuickKernel.init)
        stage.openFreeMode()
        stage.press("Space")
        let before = stage.statuses
        stop.happens(on: stage)
        #expect(stage.statuses == before + [stop.status] && !stage.releaseIsUnconfirmed)
    }

    @Test("When Arpino quits, a late confirmation changes nothing more")
    func quit() {
        let stage = DragKind.buttonKey.begin()
        stage.refuseReleases()
        stage.tap("Escape")
        stage.runtime.prepareForTermination { _ in }
        stage.settle()
        let statuses = stage.statuses
        stage.confirmReleases()
        #expect(stage.pointer.primitives == .click())
        #expect(stage.statuses == statuses && stage.status == .quitting && stage.phase == .quitting)
    }
}

/// Its buttons are up before the runtime goes on.
private final class QuickKernel: WrappedSafetyKernel {
    let kernel: SafetyKernel
    init(_ kernel: SafetyKernel) { self.kernel = kernel }

    func forceFailOpen() {
        kernel.forceFailOpen()
        kernel.drainPointerCleanupForTests()
    }
}

private extension RuntimeStatus {
    static let releaseWarning = RuntimeStatus.unavailable(.pointerReleaseUnconfirmed)
}

private extension RuntimeStage {
    /// From now on, macOS refuses to let go of a button.
    func refuseReleases() { pointer.decide { $0.primitive.isRelease ? .isRefused : .arrives } }

    /// The next event goes wrong, and macOS confirms no release from then on.
    func failNextEvent(_ failure: UnconfirmedReleaseTests.Failure) {
        let isNext = Locked(true)
        pointer.decide { event in
            let isRelease = event.primitive.isRelease
            let isThisOne = isNext.update { next in
                defer { next = false }
                return next
            }
            if isThisOne, failure == .refusal { return .isRefused }
            return isThisOne || isRelease ? .isUnconfirmed(arrived: !isRelease) : .arrives
        }
    }

    /// macOS takes everything again, and Arpino tries once more, as it does whenever the app has read the permission.
    func confirmReleases() {
        pointer.decide { _ in .arrives }
        kernel.permissionDidRefresh()
        settle()
    }
}
