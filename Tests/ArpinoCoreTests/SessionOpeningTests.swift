import Testing
@testable import ArpinoCore

/// A session is one open mode. The kernel opens it, or it refuses, and only one can be open at a time.
@Suite("Whether a mode may open")
struct SessionOpeningTests {
    private let stage = KernelStage()
    private var kernel: SafetyKernel { stage.kernel }

    // MARK: Opening

    /// The kernel only says what the shortcut means. The runtime opens the mode.
    @Test("Each shortcut means its own mode, whether something is open or not",
          arguments: [nil, .grid, .quick, .free] as [SessionMode?])
    func shortcuts(open: SessionMode?) throws {
        kernel.setKeyMap(.testing(settings: try .testing(["shortcuts.freeMode": "control+shift+M"])))
        _ = try open.map(kernel.open)
        for (key, modifiers, mode) in [
            ("Space", [.shift, .command], .grid), ("Space", [.control, .shift, .command], .quick),
            ("M", [.control, .shift], .free),
        ] as [(String, Set<KeyModifier>, SessionMode)] {
            #expect(kernel.press(key, modifiers) == .consume(.openMode(mode)))
            #expect(kernel.keepHolding(key, modifiers) == .consume())
            #expect(kernel.release(key) == .consume())
        }
    }

    @Test("Once a mode is open, its keys belong to it, and after its end they go to the app in front")
    func fromOpenToClosed() throws {
        #expect(kernel.press("A") == .passThrough)
        kernel.release("A")
        let session = try #require(kernel.openSession(.grid, .window, .testing))
        #expect(session.mode == .grid && session.scope == .window)
        #expect(kernel.press("A") == .consume(.selectionKey("A")))
        kernel.release("A")
        kernel.forceFailOpen()
        #expect(kernel.press("A") == .passThrough)
    }

    @Test("Nothing of the last mode is left when the next one opens in its place", arguments: [SessionMode.grid, .free])
    func nextMode(last: SessionMode) throws {
        let first = try kernel.open(last)
        kernel.press("Return")
        if last == .grid { #expect(kernel.setLettersNudge(true)) }
        let second = try kernel.open(.grid)
        #expect(first != second && !isOpen(first) && isOpen(second))
        #expect(kernel.release("Return") == .consume(), "The grid did not get its press")
        #expect(kernel.press("W") == .consume(.selectionKey("W")), "The letters choose a spot")
    }

    // MARK: What keeps every mode closed

    @Test("Nothing opens while one of these stands in the way, and the app in front gets the whole shortcut",
          arguments: Obstacle.allCases)
    private func obstacles(_ obstacle: Obstacle) throws {
        try obstacle.arise(on: stage)
        #expect(kernel.observeInput(.shortcutDown) == .passThrough)
        #expect(kernel.observeInput(.shortcutUp) == .passThrough)
        #expect(kernel.openSession(.grid, .display, .testing) == nil)
    }

    @Test("Before the kernel has started and has the settings, and after they are gone, nothing opens")
    func notReady() {
        let withoutStart = SafetyKernel.withoutOutput()
        withoutStart.setKeyMap(.testing())
        let withoutSettings = SafetyKernel.withoutOutput()
        withoutSettings.start()
        let notAnyMore = SafetyKernel.ready()
        notAnyMore.setKeyMap(nil)
        for kernel in [withoutStart, withoutSettings, notAnyMore] {
            #expect(kernel.observeInput(.shortcutDown) == .passThrough)
            #expect(kernel.openSession(.grid, .display, .testing) == nil)
        }
    }

    @Test("A shortcut that was already down when Arpino started opens nothing")
    func heldFromBefore() {
        #expect(kernel.keepHolding("Space", [.shift, .command]) == .passThrough)
        #expect(kernel.release("Space") == .passThrough)
    }

    @Test("If the next mode cannot open, the open one closes all the same, and Arpino keeps the shortcut")
    func obstacleComesLater() throws {
        try kernel.open(.grid)
        stage.secureTypingIsOn.value = true
        #expect(kernel.observeInput(.shortcutDown) == .consume(.openMode(.grid)))
        #expect(kernel.openSession(.grid, .window, .testing) == nil && !kernel.hasOpenMode())
        #expect(kernel.observeInput(.shortcutUp) == .consume())
    }

    // MARK: What the last mode leaves behind

    /// Free Mode posts many small moves, and one of them can still be on its way to macOS when the next mode opens.
    @Test("The next mode stays open, whatever becomes of the last move of Free Mode", arguments: LastMove.allCases)
    private func lastMove(_ move: LastMove) throws {
        let session = try stage.openSession(freeMode: true), kernel = kernel, opened = Collector<SessionToken?>()
        move.arrange(on: stage.pointer) { opened.append(kernel.openSession(.grid, .display, .testing)) }
        #expect(try !session.perform(
            .moveOnly(target: .somewhere), completionPolicy: .continueFreeModeSession).isComplete)
        let next = try #require(try opened.first())
        #expect(isOpen(next))
    }

    @Test("While the button of the last mode comes up, nothing opens. Once it is up, everything can open")
    func buttonComesUp() throws {
        let session = try stage.openSession(freeMode: true), letGo = Hook()
        _ = try session.pickUp()
        letGo.once(kernel.holdPointerCleanupForTests())
        #expect(kernel.openSession(.grid, .display, .testing) == nil)
        #expect(stage.pointer.heldButtons == [.primary] && !kernel.hasOpenMode())
        letGo.pass()
        kernel.drainPointerOutputForTests()
        #expect(stage.pointer.heldButtons.isEmpty)
        try kernel.open(.grid)
    }

    // MARK: Helpers

    private func isOpen(_ session: SessionToken) -> Bool { kernel.heldContributions(for: session) != nil }
}

/// What keeps every mode closed.
private enum Obstacle: CaseIterable {
    case noPermission, secureTyping
    /// Settings records a key.
    case keyRecording
    /// macOS refused the release of a button that Arpino had pressed.
    case buttonIsStillDown
    /// The main thread of the app did not report while a mode was open.
    case mainThreadHung
    case quitting

    func arise(on stage: KernelStage) throws {
        switch self {
        case .noPermission: stage.hasPermission.value = false
        case .secureTyping: stage.secureTypingIsOn.value = true
        case .keyRecording: stage.kernel.setPassesEveryKey(true)
        case .buttonIsStillDown:
            stage.pointer.decide { $0.primitive.isRelease ? .isRefused : .arrives }
            #expect(try stage.openSession().perform(.click()).outcome == .cleanupUncertain)
        case .mainThreadHung:
            _ = try stage.openSession()
            stage.letPass(.seconds(1))
            #expect(stage.kernel.runtimeHeartbeatWatchdogTick() == .tripped)
        case .quitting:
            #expect(try stage.kernel.shutDown() == .safeToTerminate)
            // Something else in the app may still want to start it.
            stage.kernel.start()
        }
    }
}

/// What becomes of the last move of Free Mode. The person opens the grid while it is on its way.
private enum LastMove: CaseIterable, Sendable {
    case arrives, isRefused, isUnconfirmed
    /// The output is not there any more when the move begins.
    case pointerActionsGoOff

    func arrange(on pointer: FakePointer, openGrid: @escaping @Sendable () -> Void) {
        if self == .pointerActionsGoOff {
            pointer.beforeBegin.once {
                openGrid()
                pointer.isOpen = false
            }
        } else {
            pointer.once(.checked, openGrid)
        }
        pointer.decide { _ in
            switch self {
            case .isRefused: .isRefused
            case .isUnconfirmed: .isUnconfirmed(arrived: true)
            case .arrives, .pointerActionsGoOff: .arrives
            }
        }
    }
}
