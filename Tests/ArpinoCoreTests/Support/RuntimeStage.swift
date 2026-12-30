import Testing
@testable import ArpinoCore

/// A runtime on the real safety kernel. The person, macOS, the clock and the timers belong to the test, and nothing
/// happens by itself. After each step of the test, everything that it caused has happened. See `settle()`.
///
/// To look into the middle of something, stop it with a `PausePoint` and call the runtime itself from then on. It does
/// not wait for what follows.
final class RuntimeStage: Sendable {
    /// The runtime and the kernel read the same clock.
    let clock: Locked<UInt64>
    let pointer = FakePointer()
    let screen = RecordingOverlayPresenter()
    let timers: ManualRuntimeTimers
    private let desk = AnswerDesk()
    let windows: ManualWindowSearches
    let controls: ManualControlSearches
    let guided: ManualGuidedSearches

    let hasPermission = Locked(true)
    let secureTypingIsOn = Locked(false)
    /// What a direct read of the keyboard finds held. A key can be up here although its event never came.
    let heldKeys = Locked<Set<String>>([])
    /// The main thread of the app hangs, so it no longer reports to the kernel.
    let mainThreadHangs = Locked(false)
    /// macOS is asked where the pointer is, and its answer can take a while.
    let beforePointerRead = Hook()
    private let nextReport = Locked<UInt64>(0)

    private let published = Locked<[RuntimeStatus]>([])
    /// Where the overlay said something else than what the pointer did. See `settle()`.
    private let mistakes = Locked<[String]>([])
    let environment: RuntimeEnvironment
    let kernel: SafetyKernel
    let runtime: AppRuntime

    /// With `isGuided`, Arpino looks for controls near a chosen spot. With `kernel`, a test can put something between
    /// the runtime and the kernel. See `WrappedSafetyKernel`. A test of the app's own searches gives them here.
    /// `controls` or `guided` then never hears of anything.
    init(
        _ settings: RuntimeSettings = .testing, displays: DisplaySnapshot = .oneDisplay, clicksAreOn: Bool = true,
        isGuided: Bool = false, clock: Locked<UInt64> = Locked(1_000_000_000),
        quickModeProvider: (any RuntimeQuickModeProviding)? = nil,
        guidedTargetProvider: (any GuidedTargetProviding)? = nil,
        kernel wrap: (SafetyKernel) -> any SafetyKernelControlling = { $0 }
    ) {
        environment = RuntimeEnvironment.ready.with(\.settings, settings.with(\.isGuided, isGuided))
            .with(\.displaySnapshot, displays)
            .with(\.capability.clicksAreOn, clicksAreOn)
        self.clock = clock
        windows = ManualWindowSearches(at: desk)
        controls = ManualControlSearches(at: desk)
        guided = ManualGuidedSearches(at: desk)
        let pointer = pointer
        pointer.isOpen = clicksAreOn
        timers = ManualRuntimeTimers(now: { clock.value })
        kernel = SafetyKernel(
            monotonicNowNanoseconds: { clock.value }, pointerEffectOutput: pointer,
            hasPermission: { [hasPermission] in hasPermission.value })
        kernel.setKeyStateProbe { [heldKeys] in heldKeys.value.contains($0) }
        kernel.setProtectedInputProbe { [secureTypingIsOn] in secureTypingIsOn.value }
        runtime = AppRuntime(
            safetyKernel: wrap(kernel), overlayPresenter: screen,
            statusHandler: { [published] in published.append($0) },
            guidedTargetProvider: guidedTargetProvider ?? guided, quickModeProvider: quickModeProvider ?? controls,
            frontWindowProvider: windows,
            pointerLocation: { [beforePointerRead] in beforePointerRead.pass(); return pointer.location },
            timers: timers.forRuntime,
            nowNanoseconds: { clock.value })
        pointer.watch { [screen, mistakes] event, place, request in
            guard let frame = screen.currentFrame,
                  let mistake = frame.mistake(about: event.primitive, of: request, at: place) else { return }
            mistakes.append(mistake)
        }
        runtime.start(environment: environment)
    }

    deinit { desk.close() }

    // MARK: What the person sees

    var frame: OverlayFrame? { screen.currentFrame }
    /// What VoiceOver has said by itself while the overlay was open.
    var announcements: [String] {
        var frames = screen.frames[...], before: OverlayFrame?
        return screen.events.compactMap { event in
            switch event {
            case .presented:
                let frame = frames.removeFirst()
                defer { before = frame }
                return frame.announcement(after: before)
            case .hidden(let number):
                if let frame = before, number >= frame.presentationGeneration { before = nil }
                return nil
            case .rejected: return nil
            }
        }
    }
    var phase: RuntimePhase { runtime.snapshot.phase }
    /// The last status that the app got.
    var status: RuntimeStatus? { statuses.last }
    var statuses: [RuntimeStatus] { published.value }
    /// Whether the menu says that a button may still be held.
    var releaseIsUnconfirmed: Bool { runtime.condition.releaseIsUnconfirmed }

    /// Nothing is open and no button is down. A second later, that is still so, and no timer is left.
    func expectAtRest(sourceLocation: SourceLocation = #_sourceLocation) {
        let events = pointer.events
        expectNothingIsOpen("at once", sourceLocation: sourceLocation)
        advance(by: .seconds(1))
        expectNothingIsOpen("a second later", sourceLocation: sourceLocation)
        #expect(pointer.events == events, sourceLocation: sourceLocation)
        #expect(timers.pending.isEmpty, sourceLocation: sourceLocation)
    }

    private func expectNothingIsOpen(_ moment: Comment, sourceLocation: SourceLocation) {
        #expect(phase == .ready && frame == nil, moment, sourceLocation: sourceLocation)
        #expect(pointer.heldButtons.isEmpty && kernel.pointerButtonCleanupLedgerIsEmpty, moment,
                sourceLocation: sourceLocation)
    }

    // MARK: What the person does

    @discardableResult
    func press(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyRouting {
        heldKeys.update { _ = $0.insert(key) }
        return send(.down(key, modifiers))
    }

    @discardableResult
    func release(_ key: String, _ modifiers: Set<KeyModifier> = []) -> KeyRouting {
        heldKeys.update { _ = $0.remove(key) }
        return send(.up(key, modifiers))
    }

    func tap(_ keys: String...) {
        for key in keys { press(key); release(key) }
    }

    func tap(_ key: String, with modifiers: Set<KeyModifier>) {
        press(key, modifiers)
        release(key, modifiers)
    }

    @discardableResult
    func send(_ event: KeyEvent) -> KeyRouting {
        let routing = runtime.handleKey(event)
        settle()
        return routing
    }

    /// Presses the shortcut of a mode, or taps its key if the settings say so.
    func open(_ mode: SessionMode) {
        switch environment.settings.shortcuts.of(mode) {
        case .tap(let tap): self.tap(tap)
        case .press(let chord):
            press(chord.physicalKey, chord.modifiers)
            release(chord.physicalKey)
        }
    }

    /// Opens the grid of the display. While that is open, this asks for the grid of the front window.
    func openGrid() { open(.grid) }

    /// The person taps a modifier key.
    func tap(_ tap: ModifierActivationGesture) {
        runtime.handleTap(tap)
        settle()
    }

    func openFreeMode() {
        openGrid()
        tap("M")
    }

    /// Opens the grid of the front window.
    @discardableResult
    func openWindowGrid(in window: ManualWindow? = nil) throws -> ManualWindow {
        openGrid()
        openGrid()
        defer { settle() }
        return try windows.latest().find(window)
    }

    /// Opens Quick Mode with its shortcut, in a front window that has these controls.
    @discardableResult
    func openQuickMode(
        _ found: ManualControlSearches.Controls = .oneButton, in window: ManualWindow? = nil
    ) throws -> ManualWindow {
        open(.quick)
        let window = try windows.latest().find(window)
        try controls.latest().find(found)
        settle()
        return window
    }

    // MARK: Time

    /// Lets time pass. Every timer fires at its moment, and the app reports to the kernel as usual.
    func advance(by duration: Duration) {
        let end = clock.value + duration.nanoseconds
        while true {
            let timer = timers.nextDue ?? .max, report = max(nextReport.value, clock.value)
            guard min(timer, report) <= end else { break }
            clock.update { $0 = max($0, min(timer, report)) }
            if timer <= report {
                timers.fireNextDue()
            } else {
                reportToTheKernel()
            }
            settle()
        }
        // What happened can have taken time itself.
        clock.update { $0 = max($0, end) }
    }

    /// The watchdog of the app looks as often as the main thread reports.
    private func reportToTheKernel() {
        nextReport.value = clock.value + 100_000_000
        if !mainThreadHangs.value { runtime.renewSafetyHeartbeat() }
        if kernel.runtimeHeartbeatWatchdogTick() == .tripped { runtime.runtimeHeartbeatWatchdogDidTrip() }
    }

    /// Waits until the kernel has done all that was asked of it, the runtime has heard of it, and nothing more comes of
    /// that. If a last look waits for the test, this returns at once. It must not be called while a `PausePoint` stops
    /// the kernel.
    ///
    /// Whatever a test does, the mark and the action on the overlay must be right for every event in between.
    func settle() {
        var requests: UInt64, isDone = true
        repeat {
            requests = runtime.requestCount
            // The first round also waits for an answer that the runtime is just handling, and the second one for the
            // step that this answer asks for. If that step closes the mode, the kernel lets go of the button in the
            // third.
            for _ in 0..<3 where isDone { isDone = kernel.drainPointerOutput(at: desk) }
        } while isDone && runtime.requestCount != requests
        let mistakes = mistakes.update { mistakes in
            defer { mistakes = [] }
            return mistakes
        }
        for mistake in mistakes { Issue.record("\(mistake)") }
    }
}

private extension OverlayFrame {
    /// What is wrong if this frame is on screen while the pointer does this. In the grid, the mark must show where the
    /// pointer goes, presses and lets go, and the frame must name the click. Nil if everything is right.
    func mistake(
        about primitive: PointerEffectPrimitive, of request: PointerEffectRequest?, at eventPlace: DesktopPoint?
    ) -> String? {
        guard freeMode == nil, quickMode == nil else { return nil }
        // If nothing is chosen, Free Mode opens in the middle of the grid, and the overlay marks nothing there.
        if markedPoint == nil, request?.completionPolicy == .openFreeMode { return nil }
        let place: DesktopPoint? = switch primitive {
        // An item goes to its destination in several steps.
        case .move(let point): request == nil ? markedPoint : point
        case .buttonDown, .buttonUp: eventPlace
        case .scroll, .lineScroll: markedPoint
        }
        let next: PointerAction = switch request?.plan {
        case .moveAndClick(_, let button, let count): .click(button, count)
        case .moveOnly where request?.completionPolicy.isStep == false: .move
        case .moveOnly: action
        default: .primaryClick
        }
        if place == markedPoint, next == action { return nil }
        func words(_ point: DesktopPoint?) -> String { point.map { "(\($0.x), \($0.y))" } ?? "no place" }
        return """
            The overlay shows "\(action.name)" at \(words(markedPoint)), but this is "\(next.name)" at \
            \(words(place)): \(primitive)
            """
    }
}

private extension PointerEffectCompletionPolicy {
    /// The pointer goes to a control or an item first, and what the keys have asked for comes later.
    var isStep: Bool { self == .continueDragPickup || self == .openFreeMode || isGuidedMove }

    private var isGuidedMove: Bool {
        if case .continueGuidedSelection = self { true } else { false }
    }
}

extension AppRuntime {
    /// How many clicks, moves, scrolls and drag steps the runtime has asked for.
    var requestCount: UInt64 { lock.withLock { pointerRequestCount } }
}

extension Duration {
    var nanoseconds: UInt64 {
        UInt64(components.seconds) * 1_000_000_000 + UInt64(components.attoseconds / 1_000_000_000)
    }
}
