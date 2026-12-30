import Testing
@testable import ArpinoCore

/// An app that gets the press of a key but not its release believes that the key is still down. So a release always
/// goes where its press went, whatever opens or closes in between.
@Suite("Whoever gets the press of a key also gets its release")
struct KeyBalanceTests {
    // MARK: A key that is held while a mode opens

    @Test("A key that was down before the mode opened stays with the app in front", arguments: [
        ModeKey(.grid, "A"), ModeKey(.grid, "Delete"), ModeKey(.grid, "Return"), ModeKey(.grid, "Escape"),
        ModeKey(.quick, "A"), ModeKey(.free, "W"), ModeKey(.free, "J"), ModeKey(.free, "Comma"),
        ModeKey(.free, "R"),
    ])
    private func heldBefore(_ held: ModeKey) throws {
        let kernel = SafetyKernel.ready()
        #expect(kernel.press(held.key) == .passThrough)
        try kernel.open(held.mode)
        #expect(kernel.keepHolding(held.key) == .passThrough)
        #expect(kernel.release(held.key) == .passThrough)

        // The next press is one of the open mode.
        #expect(kernel.press(held.key).routing == .consume)
    }

    /// It is the last letter of the spot.
    @Test("A letter that is still held when the nudge begins does not move the spot")
    func letterHeldBeforeTheNudge() throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        kernel.press("W")
        kernel.press("Return")
        #expect(kernel.setLettersNudge(true))
        #expect(kernel.keepHolding("W") == .consume())
        #expect(kernel.release("W") == .consume(.selectionKeyRelease("W")))
        #expect(kernel.press("W") == .consume(.nudge(.up, steps: 1)))
    }

    // MARK: Once a key is up

    /// The threat model promises that. H means nothing in Free Mode, so it goes to the app in front.
    @Test("The kernel remembers nothing about a key that is up, also if its mode has closed before", arguments: [
        (nil, "H"), (.grid, "H"), (.grid, "Space"), (.grid, "ArrowRight"), (.quick, "H"), (.free, "H"), (.free, "D"),
        (.free, "J"), (.free, "Comma"), (.free, "Space"), (.free, "ArrowRight"),
    ] as [(SessionMode?, String)], [false, true])
    func released(key: (mode: SessionMode?, name: String), closesFirst: Bool) throws {
        let (mode, key) = key
        let stage = RuntimeStage(.steady)
        switch mode {
        case .grid?: stage.openGrid()
        case .quick?: try stage.openQuickMode()
        case .free?: stage.openFreeMode()
        case nil: break
        }
        #expect(stage.kernel.rememberedKeys.isEmpty)
        stage.press(key)
        #expect(stage.kernel.rememberedKeys == [key])
        for _ in 1...2 {
            stage.advance(by: .milliseconds(90))
            stage.send(.repeated(key))
        }
        if closesFirst { stage.tap("Escape") }
        stage.release(key)
        #expect(stage.phase != .modeOpen || !closesFirst)
        #expect(stage.kernel.rememberedKeys.isEmpty)
    }

    // MARK: A key that the app in front gets while a mode is open

    /// H is a letter of the grid.
    @Test("A key that went to the app in front from Free Mode stays with that app when the grid opens")
    func passedOnBeforeTheGrid() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        #expect(kernel.press("H") == .passThrough)
        try kernel.open(.grid)
        #expect(kernel.keepHolding("H") == .passThrough && kernel.release("H") == .passThrough)
        #expect(kernel.press("H") == .consume(.selectionKey("H")))
    }

    @Test("A key that went to the app in front from the grid stays with that app when the drag key takes every key")
    func passedOnBeforeADrag() {
        let stage = RuntimeStage()
        stage.openGrid()
        #expect(stage.press("F5") == .passThrough)
        stage.tap("U")
        #expect(stage.send(.repeated("F5")) == .passThrough && stage.release("F5") == .passThrough)
        #expect(stage.press("F5") == .consume, "while the drag is under way")
    }

    // MARK: A key that is held while a mode closes

    @Test("A key that Arpino kept stays with Arpino after the mode has closed", arguments: [
        ModeKey(.grid, "A"), ModeKey(.grid, "Return"), ModeKey(.grid, "Space"), ModeKey(.grid, "Escape"),
        ModeKey(.quick, "A"), ModeKey(.free, "W"), ModeKey(.free, "J"), ModeKey(.free, "Comma"),
        ModeKey(.free, "R"),
    ])
    private func heldAfter(_ held: ModeKey) throws {
        let kernel = try SafetyKernel.withOpen(held.mode)
        #expect(kernel.press(held.key).routing == .consume)
        kernel.forceFailOpen()

        // Its release means nothing any more. Other keys go to the app in front at once.
        #expect(kernel.press("S") == .passThrough)
        #expect(kernel.keepHolding(held.key) == .consume())
        #expect(kernel.release(held.key) == .consume())
        #expect(kernel.press(held.key) == .passThrough)
    }

    @Test("A key that is still held when another mode takes the place of its own one means nothing there", arguments: [
        ModeKey(.grid, "A"), ModeKey(.grid, "Return"), ModeKey(.grid, "Z"), ModeKey(.grid, "Tab"), ModeKey(.grid, "U"),
        ModeKey(.quick, "Return"), ModeKey(.free, "W"), ModeKey(.free, "J"), ModeKey(.free, "Comma"),
        ModeKey(.free, "R"), ModeKey(.free, "U"),
    ], [SessionMode.grid, .quick, .free])
    private func heldIntoTheNextMode(_ held: ModeKey, next: SessionMode) throws {
        let kernel = try SafetyKernel.withOpen(held.mode)
        kernel.press(held.key)
        try kernel.open(next)
        #expect(kernel.keepHolding(held.key) == .consume() && kernel.release(held.key) == .consume())
    }

    @Test("A key that clicks and is still held from the last mode does not keep the other ones from clicking")
    func clickKeyHeldIntoTheNextMode() throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        kernel.press("Z")
        try kernel.open(.grid)
        #expect(kernel.press("Return").intent.clickKey?.key == "Return")
        try kernel.open(.free)
        kernel.press("Space")
        try kernel.open(.free)
        #expect(kernel.press("R") == .consume(.freeModeButton(.secondary, isHeld: true)))
    }

    @Test("An arrow key that is still held from the last mode does not nudge in the next one",
          arguments: [SessionMode.grid, .free])
    func arrowHeldIntoTheNextMode(next: SessionMode) throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        #expect(kernel.press("ArrowRight") == .consume(.nudge(.right, steps: 1)))
        kernel.forceFailOpen()
        try kernel.open(next)
        #expect(kernel.keepHolding("ArrowRight") == .consume() && kernel.release("ArrowRight") == .consume())
    }

    // MARK: The shortcut

    @Test("However long the shortcut is held, it opens one mode, and the app in front gets nothing of it")
    func heldShortcut() throws {
        let kernel = SafetyKernel.ready()
        #expect(kernel.observeInput(.shortcutDown) == .consume(.openMode(.grid)))
        try kernel.open(.grid)
        #expect(kernel.keepHolding("Space", [.shift, .command]) == .consume())
        #expect(kernel.press("A") == .consume(.selectionKey("A")))
        #expect(kernel.release("A") == .consume(.selectionKeyRelease("A")))
        // The modifiers can come up first.
        #expect(kernel.keepHolding("Space") == .consume())
        #expect(kernel.release("Space") == .consume())
        #expect(kernel.release("Space") == .passThrough)
    }

    @Test("The app in front gets nothing of a shortcut that Arpino has taken, whatever becomes of its mode",
          arguments: [false, true])
    func shortcutOfAClosedMode(hasOpened: Bool) throws {
        let kernel = SafetyKernel.ready()
        kernel.press("Space", [.shift, .command])
        if hasOpened { try kernel.open(.grid) }
        kernel.forceFailOpen()
        #expect(kernel.keepHolding("Space", [.shift, .command]) == .consume())
        #expect(kernel.observeInput(.shortcutUp) == .consume())
        #expect(kernel.rememberedKeys.isEmpty)
    }

    // MARK: A key that goes down again while an earlier tap of it still waits

    /// All of these keys wait behind a search by name. After the click, F13 opens the grid.
    @Test("A key that the app in front gets during a click stays with that app, also if a tap of the same key waits",
          arguments: ["Slash", "Slash H", "Slash Space"], [true, false])
    func pressDuringAClick(keys: String, areTypedBefore: Bool) throws {
        let stage = RuntimeStage(ModeChangeTests.Way.functionKeys.settings)
        try stage.openQuickMode()
        stage.tap("A", "Space")
        let keys = keys.split(separator: " ").map(String.init), key = try #require(keys.last)
        if areTypedBefore { for key in keys { stage.tap(key) } }
        stage.pointer.once(.submitted, of: \.primitive.isPress) {
            #expect(stage.meanwhile(.down(key)) == .passThrough)
        }
        try stage.confirmControl()
        stage.open(.grid)
        #expect(stage.frame?.content == .grid(.fullGrid))
        #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
        #expect(stage.send(.repeated(key)) == .passThrough && stage.release(key) == .passThrough)
        #expect(stage.kernel.rememberedKeys.isEmpty)
        #expect(stage.press(key) == .consume)
    }

    /// When the app in front gets the release of the shortcut.
    enum ShortcutRelease: CaseIterable {
        case beforeTheTapCounts
        /// The press of the tap has counted then, and its release has not.
        case inTheMiddleOfTheTap
        case afterIt
    }

    /// With Option, an arrow key belongs to the app in front in every mode.
    @Test("The same is true for a shortcut with a key that waits. What was typed before the shortcut still counts",
          arguments: ShortcutRelease.allCases)
    func shortcutBehindATap(release: ShortcutRelease) throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "S", "ArrowRight")
        #expect(stage.press("ArrowRight", [.option]) == .passThrough)
        #expect(stage.send(.repeated("ArrowRight", [.option])) == .passThrough)
        let framesOfTheCell = Locked(0)
        switch release {
        case .beforeTheTapCounts: #expect(stage.release("ArrowRight") == .passThrough)
        case .inTheMiddleOfTheTap:
            stage.screen.once(before: { frame in
                frame.content == .grid(.cellSelected) && framesOfTheCell.update { $0 += 1; return $0 } == 2
            }) {
                #expect(stage.meanwhile(.repeated("ArrowRight", [.option])) == .passThrough)
                #expect(stage.meanwhile(.up("ArrowRight")) == .passThrough)
            }
        case .afterIt: break
        }
        try stage.windows.latest().find()
        stage.settle()
        if release == .afterIt {
            #expect(stage.send(.repeated("ArrowRight", [.option])) == .passThrough)
            #expect(stage.release("ArrowRight") == .passThrough)
        }
        let other = RuntimeStage()
        try other.openWindowGrid()
        other.tap("A", "S", "ArrowRight")
        #expect(stage.frame?.content == other.frame?.content && stage.frame?.markedPoint == other.frame?.markedPoint)
        #expect(stage.kernel.rememberedKeys.isEmpty)
    }

    /// Space clicks, and with ⇧⌘ it opens the grid that comes after the click.
    @Test("A shortcut that is still held stays with Arpino, also if a tap of the same key before it counts meanwhile")
    func shortcutBehindItsOwnKey() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "A", "Space")
        stage.press("Space", [.shift, .command])
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry.scope == .display)
        #expect(stage.send(.repeated("Space")) == .consume && stage.release("Space") == .consume)
        #expect(stage.kernel.rememberedKeys.isEmpty)
    }

    // MARK: Releases that never come

    @Test("If the stream of key events breaks, no key counts as held any more", arguments: [false, true])
    func brokenStream(releasesAreLost: Bool) throws {
        let kernel = SafetyKernel.ready()
        // The app in front has the P. Arpino has the other two.
        kernel.press("P")
        try kernel.open(.grid)
        kernel.press("A")
        kernel.press("Escape")
        kernel.inputStreamDisconnected()
        if !releasesAreLost {
            #expect(["P", "A", "Escape"].allSatisfy { kernel.release($0) == .passThrough })
        }
        #expect(kernel.rememberedKeys.isEmpty)
    }

    @Test("If the permission goes away, no key counts as held any more")
    func lostPermission() throws {
        let hasPermission = Locked(true)
        let kernel = try KernelSession(
            output: FakePointer(), freeMode: false, hasPermission: { hasPermission.value }).kernel
        kernel.press("A")
        hasPermission.value = false
        #expect(kernel.release("A") == .passThrough && kernel.press("S") == .passThrough)

        // The permission comes back while S is still down.
        hasPermission.value = true
        #expect(!kernel.hasOpenMode())
        try kernel.open(.grid)
        #expect(kernel.keepHolding("S") == .passThrough && kernel.release("S") == .passThrough)
    }

    @Test("While Settings records a key, the app in front gets every key and every release")
    func keyRecording() throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        kernel.press("A")
        kernel.setPassesEveryKey(true)
        #expect(kernel.press("S") == .passThrough && kernel.keepHolding("S") == .passThrough)
        #expect(kernel.press("D") == .passThrough && kernel.release("D") == .passThrough)

        // The recording ends while A and S are still down.
        kernel.setPassesEveryKey(false)
        try kernel.open(.grid)
        for key in ["A", "S"] {
            #expect(kernel.keepHolding(key) == .passThrough && kernel.release(key) == .passThrough)
        }
        #expect(kernel.rememberedKeys.isEmpty)
    }

    /// This can happen after the stream of key events has broken.
    @Test("A key whose press nobody saw does nothing when it repeats or goes up", arguments: [
        ModeKey(.grid, "A"), ModeKey(.grid, "Return"), ModeKey(.grid, "Z"), ModeKey(.grid, "Tab"), ModeKey(.grid, "U"),
        ModeKey(.grid, "ArrowUp"), ModeKey(.quick, "A"), ModeKey(.quick, "Return"), ModeKey(.quick, "Tab"),
        ModeKey(.free, "W"), ModeKey(.free, "J"), ModeKey(.free, "Comma"), ModeKey(.free, "Space"),
        ModeKey(.free, "G"),
    ])
    private func repeatWithoutItsPress(_ key: ModeKey) throws {
        let kernel = try SafetyKernel.withOpen(key.mode)
        #expect(kernel.keepHolding(key.key) == .consume())
        #expect(kernel.release(key.key).routing == .consume)
        // Nothing but the route counts here, and nobody knows it.
        #expect(kernel.route(.repeated("Home")) == .passThrough && kernel.route(.up("Home")) == .passThrough)
    }

    // MARK: Releases that macOS hides, for example while a password field has the keyboard

    @Test("While a mode is open, a second press without a release counts like the first, with its own modifiers",
          arguments: ["A", "Delete", "Return", "Space"])
    func secondPressInTheMode(key: String) throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        kernel.press(key, [.control])
        let second = kernel.press(key), first = try SafetyKernel.withOpen(.grid).press(key)
        #expect(second.intent != .none && second == first)
        #expect(kernel.release(key).intent != .none || key == "Delete")
        #expect(kernel.release(key) == .passThrough, "nothing is left of the first press")
    }

    /// Nobody knows then when the key came up, so nobody knows where an item should have dropped.
    @Test("A second press of a key that drags closes the mode", arguments: [
        ModeKey(.free, "Space"), ModeKey(.free, "R"), ModeKey(.grid, "U"),
    ])
    private func secondPressOfADragKey(_ key: ModeKey) throws {
        let kernel = try SafetyKernel.withOpen(key.mode)
        kernel.press(key.key)
        #expect(kernel.press(key.key) == .consume(.cancel))
        #expect(!kernel.hasOpenMode())
        #expect(kernel.release(key.key) == .consume())
    }

    /// The kernel reads the held keys of Free Mode itself, because macOS can hide a release.
    @Test("Once the kernel has read that a key is up, its late repeats and its late release mean nothing")
    func lateRelease() throws {
        let kernel = SafetyKernel.ready(), session = try kernel.open(.free)
        kernel.setKeyStateProbe { _ in false }
        kernel.press("W")
        #expect(kernel.confirmHeldInput(for: session) == .confirmed)
        #expect(kernel.heldContributions(for: session) == HeldContributions())
        #expect(kernel.keepHolding("W") == .consume() && kernel.release("W") == .consume())

        #expect(kernel.press("W") == .consume(.freeModeDirection(.up, isHeld: true)))
    }

    /// The last check of a step has read W then, and nothing else knows of it yet.
    @Test("A press of a key that was read as up counts as a new one")
    func pressAfterAHiddenRelease() throws {
        let kernel = SafetyKernel.ready(), session = try kernel.open(.free)
        kernel.setKeyStateProbe { _ in false }
        kernel.press("W")
        let step = kernel.heldInputAuthorization(
            for: session, owner: nil, motion: HeldContributions(directions: [.up]))
        guard case .authorized(let keys) = step else { throw SessionRefused() }
        keys.probe()

        #expect(kernel.press("W") == .consume(.freeModeDirection(.up, isHeld: true)))
    }

    /// A key reads as up a moment before its release arrives. But a release that comes much later was hidden.
    @Test("Once a mouse-button key reads as up, its release counts for 30 ms. After that, it closes Free Mode",
          arguments: [(Duration.milliseconds(30) - .nanoseconds(1), true), (.milliseconds(30), false)])
    func lateReleaseOfAButtonKey(wait: Duration, clicks: Bool) throws {
        let stage = KernelStage(), kernel = stage.kernel, session = try stage.openSession(freeMode: true).token
        kernel.setKeyStateProbe { _ in false }
        kernel.press("Space")
        #expect(kernel.confirmHeldInput(for: session) == .confirmed)
        stage.letPass(wait)
        #expect(kernel.release("Space") == .consume(clicks ? .freeModeButton(.primary, isHeld: false) : .cancel))
        #expect(kernel.hasOpenMode() == clicks)
    }

    @Test("When nothing is open, a second press without a release goes to the app in front")
    func secondPressAfterTheMode() throws {
        let kernel = try SafetyKernel.withOpen(.grid)
        kernel.press("A")
        kernel.forceFailOpen()
        #expect(kernel.press("A") == .passThrough)
        #expect(kernel.keepHolding("A") == .passThrough && kernel.release("A") == .passThrough)
    }

    @Test("A key whose release never came works in the next mode as always", arguments: [
        ModeKey(.grid, "A"), ModeKey(.grid, "Return"), ModeKey(.grid, "Z"), ModeKey(.grid, "U"),
        ModeKey(.free, "W"), ModeKey(.free, "J"), ModeKey(.free, "Comma"), ModeKey(.free, "R"),
    ])
    private func nextModeAfterAHiddenRelease(_ held: ModeKey) throws {
        let kernel = try SafetyKernel.withOpen(held.mode)
        kernel.press(held.key)
        kernel.forceFailOpen()
        try kernel.open(held.mode)
        #expect(kernel.press(held.key).intent != .none && kernel.release(held.key).intent != .none)
    }

    @Test("A mouse-button key whose release never came is a plain letter in the next grid")
    func letterAfterAHiddenRelease() throws {
        let kernel = try SafetyKernel.withOpen(.free)
        kernel.press("R")
        kernel.forceFailOpen()
        try kernel.open(.grid)
        #expect(kernel.press("R") == .consume(.selectionKey("R")))
        #expect(kernel.release("R") == .consume(.selectionKeyRelease("R")))
    }

    /// Space opens the grid with ⇧⌘, and it clicks there.
    @Test("If the release of the shortcut never came, its key works all the same", arguments: [true, false])
    func shortcutAfterAHiddenRelease(clicks: Bool) throws {
        let kernel = SafetyKernel.ready()
        kernel.press("Space", [.shift, .command])
        try kernel.open(.grid)
        if clicks {
            #expect(kernel.press("Space").intent.clickKey != nil && kernel.release("Space").intent.clickKey != nil)
        } else {
            #expect(kernel.observeInput(.shortcutDown) == .consume(.openMode(.grid)))
        }
    }

    @Test("The first Escape closes a mode, even if the release of an earlier Escape never came",
          arguments: EarlierEscape.allCases)
    private func escapeAfterAHiddenRelease(_ earlier: EarlierEscape) throws {
        let kernel = try earlier.kernel()
        try kernel.open(.grid)
        #expect(kernel.press("Escape") == .consume(.cancel))
        #expect(kernel.release("Escape") == .consume())
    }

    @Test("An Escape that is really still held stays where its press went, and closes nothing",
          arguments: EarlierEscape.allCases)
    private func escapeStillHeld(_ earlier: EarlierEscape) throws {
        let kernel = try earlier.kernel()
        try kernel.open(.grid)
        #expect(kernel.keepHolding("Escape").routing == earlier.routing)
        #expect(kernel.release("Escape").routing == earlier.routing)
        #expect(kernel.press("Escape") == .consume(.cancel))
    }
}

// MARK: - Helpers

/// A key of an open mode.
private struct ModeKey: CustomTestStringConvertible, Sendable {
    let mode: SessionMode
    let key: String

    var testDescription: String { "\(key) in \(mode)" }

    init(_ mode: SessionMode, _ key: String) {
        self.mode = mode
        self.key = key
    }
}

/// An Escape whose release has not come yet.
private enum EarlierEscape: CaseIterable {
    /// It closed a grid, so Arpino kept it.
    case closedAGrid
    /// Nothing was open, so the app in front got it.
    case wentToTheApp

    var routing: KeyRouting { self == .closedAGrid ? .consume : .passThrough }

    func kernel() throws -> SafetyKernel {
        let kernel = try self == .closedAGrid ? SafetyKernel.withOpen(.grid) : .ready()
        #expect(kernel.press("Escape").routing == routing)
        kernel.forceFailOpen()
        return kernel
    }
}
