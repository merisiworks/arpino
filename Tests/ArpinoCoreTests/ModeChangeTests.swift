import Testing
@testable import ArpinoCore

/// An opening key is a shortcut, or a modifier key that the person taps. In an open mode, M and G are opening keys too.
/// Each one means the same, whatever is open and however fast the person is.
@Suite("Opening a mode from another one")
struct ModeChangeTests {
    /// The three ways to set up the opening keys.
    enum Way: CaseIterable {
        case taps, shortcuts, functionKeys

        var settings: RuntimeSettings {
            switch self {
            case .taps: .testing.withTaps(grid: .oneCommandTap, quick: .twoOptionTaps, free: .oneControlTap)
            case .shortcuts:
                // Not with Space or Return, which are down in some of these tests.
                try! .testing([
                    "shortcuts.grid": "shift+command+J", "shortcuts.quickMode": "control+shift+command+J",
                    "shortcuts.freeMode": "control+shift+M",
                ])
            case .functionKeys:
                try! .testing(["shortcuts.grid": "F13", "shortcuts.quickMode": "F14", "shortcuts.freeMode": "F15"])
            }
        }
    }

    static let modes = [SessionMode.grid, .quick, .free]

    // MARK: Nothing is on its way

    /// What is open when the person presses an opening key.
    enum Start: CaseIterable {
        case nothing, grid, gridWithAChoice, windowGrid, quickMode, freeMode

        func begin(on stage: RuntimeStage) throws {
            switch self {
            case .nothing: break
            case .grid: stage.openGrid()
            case .gridWithAChoice:
                stage.openGrid()
                stage.tap("A", "Y")
            case .windowGrid: try stage.openWindowGrid()
            case .quickMode: try stage.openQuickMode()
            case .freeMode: stage.openFreeMode()
            }
        }

        var isGridOfTheDisplay: Bool { self == .grid || self == .gridWithAChoice }
    }

    @Test("Every opening key means the same, whatever is open", arguments: Start.allCases, Way.allCases)
    func everyChange(start: Start, way: Way) throws {
        for mode in Self.modes {
            let stage = RuntimeStage(way.settings)
            try start.begin(on: stage)
            let searches = stage.controls.searches.count
            stage.open(mode)
            if stage.windows.all.last?.isRunning == true { try stage.windows.latest().find() }
            if mode == .quick { try stage.controls.latest().find() }
            stage.settle()

            // The key of the grid changes between the display and the front window.
            let isInWindow = mode == .quick || mode == .grid && start.isGridOfTheDisplay
            #expect(stage.frame?.mode == mode && stage.frame?.geometry.scope == (isInWindow ? .window : .display))
            if mode == .grid { #expect(stage.frame?.content == .grid(.fullGrid)) }
            #expect(stage.controls.searches.count == searches + (mode == .quick ? 1 : 0), "Quick Mode searches again")
            // Free Mode begins at the chosen place, here in the middle of the cell of A and Y.
            let goesThere = mode == .free && start == .gridWithAChoice
            #expect(stage.pointer.primitives == (goesThere ? [.move(to: DesktopPoint(x: 1395, y: 28))] : []))
            #expect(stage.status == .modeOpen)
            stage.tap("Escape")
            stage.expectAtRest()
        }
    }

    @Test("M opens Free Mode from every grid and from Quick Mode, and G opens a grid of the display from Free Mode",
          arguments: [Start.grid, .gridWithAChoice, .windowGrid, .quickMode])
    func letters(start: Start) throws {
        let stage = RuntimeStage()
        try start.begin(on: stage)
        stage.tap("M")
        #expect(stage.frame?.content == .freeMode && stage.frame?.geometry.scope == .display)
        stage.tap("G")
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry.scope == .display)
        stage.tap("Escape")
        stage.expectAtRest()
    }

    @Test("As long as no item is picked up, an opening key also ends what the drag key has begun",
          arguments: [true, false], Way.allCases)
    func beforeAPickup(inFreeMode: Bool, way: Way) throws {
        for mode in Self.modes {
            let stage = RuntimeStage(way.settings)
            if inFreeMode { stage.openFreeMode() } else { stage.openGrid() }
            stage.press("U")
            #expect(stage.frame?.dragPhase != nil)
            stage.open(mode)
            if stage.windows.all.last?.isRunning == true { try stage.windows.latest().find() }
            #expect(stage.frame?.mode == mode && stage.frame?.dragPhase == nil)
            stage.release("U")
            stage.advance(by: .milliseconds(100))
            #expect(stage.pointer.events.isEmpty && stage.frame?.dragPhase == nil)
            stage.tap("Escape")
            stage.expectAtRest()
        }
    }

    @Test("In Free Mode, its own opening key renews the time limit", arguments: Way.allCases)
    func timeLimit(way: Way) {
        let stage = RuntimeStage(way.settings.with(\.freeMode.autoOffSeconds, 10))
        stage.openFreeMode()
        stage.advance(by: .seconds(9))
        let frames = stage.screen.frames.count
        stage.open(.free)
        #expect(stage.screen.frames.count == frames, "Nothing changes on screen")
        stage.advance(by: .seconds(9))
        #expect(stage.frame?.content == .freeMode)
        stage.advance(by: .seconds(1))
        #expect(stage.frame == nil)
    }

    @Test("An opening key that repeats while it is held opens nothing more")
    func repeats() {
        let stage = RuntimeStage()
        stage.press("Space", [.shift, .command])
        for _ in 0..<3 { #expect(stage.send(.repeated("Space", [.shift, .command])) == .consume) }
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.windows.all.isEmpty)
        #expect(stage.release("Space") == .consume)
        #expect(stage.pointer.events.isEmpty, "Space is also the key that clicks")
    }

    // MARK: A button is down

    @Test("While a key holds an item, no opening key changes anything", arguments: DragKind.allCases, Way.allCases)
    func duringADrag(kind: DragKind, way: Way) {
        let stage = kind.begin(way.settings)
        for mode in Self.modes {
            let frame = stage.frame, events = stage.pointer.events
            stage.open(mode)
            #expect(stage.frame == frame && stage.pointer.events == events)
        }
        #expect(stage.pointer.heldButtons == [.primary])
        stage.tap("Escape")
        stage.release(kind.key)
        stage.expectAtRest()
    }

    @Test("While the pointer is on its way to the item, no opening key changes anything either",
          arguments: Way.allCases)
    func beforeTheButtonGoesDown(way: Way) {
        for mode in Self.modes {
            let stage = RuntimeStage(.steady.with(\.shortcuts, way.settings.shortcuts))
            stage.openGrid()
            stage.tap("U", "A", "Y", "H")
            stage.pointer.once(.preparing) { stage.openMeanwhile(mode) }
            stage.tap("U")
            stage.advance(by: .milliseconds(50))
            #expect(stage.pointer.heldButtons == [.primary] && stage.frame?.dragPhase == "Holding the item")
            stage.tap("Escape")
            stage.expectAtRest()
        }
    }

    @Test("An opening key during the drop opens its mode after it", arguments: DragKind.allCases, Way.allCases)
    func duringTheDrop(kind: DragKind, way: Way) throws {
        for mode in Self.modes {
            let stage = kind.begin(way.settings)
            stage.pointer.once(.preparing, of: \.primitive.isRelease) { stage.openMeanwhile(mode) }
            if DragKind.withHeldKey.contains(kind) { stage.release(kind.key) } else { stage.tap(kind.key) }
            stage.settle()
            #expect(stage.pointer.heldButtons.isEmpty)
            try stage.expectOpen(mode)
        }
    }

    // MARK: A click is on its way

    /// A click that closes its mode.
    enum Click: CaseIterable {
        case lastLetter, confirmKey, rightClickKey, letterInAWindow, label, clickAndExit

        /// Everything until the key is down that clicks.
        func begin(on stage: RuntimeStage) throws {
            switch self {
            case .lastLetter:
                stage.openGrid()
                stage.tap("A", "Y")
            case .confirmKey, .rightClickKey:
                stage.openGrid()
                stage.tap("A")
            case .letterInAWindow:
                try stage.openWindowGrid()
                stage.tap("A", "A")
            case .label:
                try stage.openQuickMode(.named)
                stage.tap("A")
            case .clickAndExit: stage.openFreeMode()
            }
            stage.press(key)
        }

        func end(on stage: RuntimeStage) throws {
            stage.release(key)
            if self == .label { try stage.confirmControl() }
        }

        var key: String {
            switch self {
            case .lastLetter: "H"
            case .confirmKey, .label: "Space"
            case .rightClickKey: "N"
            case .letterInAWindow: "A"
            case .clickAndExit: "Return"
            }
        }
    }

    @Test("While a key is down that will click, an opening key waits. Its mode opens right after the click",
          arguments: Click.allCases, Way.allCases)
    func beforeTheClick(click: Click, way: Way) throws {
        for mode in Self.modes {
            let stage = RuntimeStage(way.settings)
            try click.begin(on: stage)
            let frame = stage.frame
            stage.open(mode)
            #expect(stage.frame == frame && stage.pointer.events.isEmpty)
            try click.end(on: stage)
            #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
            try stage.expectOpen(mode)
        }
    }

    @Test("While a click is on its way, an opening key waits too", arguments: Click.allCases, Way.allCases)
    func duringTheClick(click: Click, way: Way) throws {
        for (mode, moment) in zip(Self.modes, [FakePointer.Moment.preparing, .posted, .submitted]) {
            let stage = RuntimeStage(way.settings)
            stage.pointer.once(moment, of: \.primitive.isPress) { stage.openMeanwhile(mode) }
            try click.begin(on: stage)
            try click.end(on: stage)
            #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
            try stage.expectOpen(mode)
        }
    }

    @Test("M opens Free Mode after the click if it is pressed while the key is still down that clicks",
          arguments: [Click.lastLetter, .confirmKey, .letterInAWindow, .label])
    func letterBeforeTheClick(click: Click) throws {
        let stage = RuntimeStage()
        try click.begin(on: stage)
        stage.tap("M")
        try click.end(on: stage)
        #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
        try stage.expectOpen(.free)
    }

    /// Quick Mode and the grid keep I, because it types a character. Free Mode lets it pass.
    @Test("Once the button of a click is down, the keys after an opening key belong to its mode, or to the app",
          arguments: Click.allCases, Way.allCases)
    func keysDuringTheClick(click: Click, way: Way) throws {
        let stage = RuntimeStage(way.settings)
        stage.pointer.once(.submitted, of: \.primitive.isPress) {
            #expect(stage.meanwhile(.down("G")) == .passThrough && stage.meanwhile(.up("G")) == .passThrough)
            stage.openMeanwhile(.free)
            #expect(stage.meanwhile(.down("I")) == .passThrough && stage.meanwhile(.up("I")) == .passThrough)
            #expect(stage.meanwhile(.down("G")) == .consume && stage.meanwhile(.up("G")) == .consume)
        }
        try click.begin(on: stage)
        try click.end(on: stage)
        #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry.scope == .display)
    }

    /// The mode closes with the click, so the person already types into the app.
    @Test("M and G do nothing any more once the key is up that clicks",
          arguments: [Click.lastLetter, .label, .clickAndExit])
    func letterDuringTheClick(click: Click) throws {
        let stage = RuntimeStage()
        stage.pointer.once(.preparing) { stage.typeMeanwhile("M", "G") }
        try click.begin(on: stage)
        try click.end(on: stage)
        #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
        stage.expectAtRest()
    }

    @Test("Keys after an opening key that waits already count in its mode")
    func keysAfterIt() {
        let stage = RuntimeStage(.steady)
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press("H")
        stage.tap("M")
        stage.press("D")
        #expect(stage.pointer.events.isEmpty)
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 1_384, y: 21)))
        stage.advance(by: .milliseconds(10))
        #expect(stage.pointer.moves.last == DesktopPoint(x: 1_390, y: 21))
        stage.release("D")
        stage.tap("G", "S", "T")
        #expect(stage.frame?.content == .grid(.cellSelected))
    }

    /// Where M has led.
    enum AfterM { case freeMode, search, labels }

    /// M opens Free Mode, and I has no job there. In a search by name, both are letters. A label can only be typed once
    /// it is on screen, so S chooses nothing here, and M does nothing after it.
    @Test("A key that the next mode has no job for goes to the app in front, also if that mode is not open yet",
          arguments: [
              (SessionMode.grid, "S M", AfterM.freeMode), (.quick, "M", .freeMode), (.quick, "Slash M", .search),
              (.quick, "S M", .labels),
          ], [true, false])
    func keyForTheApp(typing: (mode: SessionMode, keys: String, end: AfterM), windowIsLate: Bool) throws {
        let stage = RuntimeStage()
        if typing.mode == .grid { stage.openGrid() }
        stage.open(typing.mode)
        if !windowIsLate { try stage.windows.latest().find() }
        for key in typing.keys.split(separator: " ") { stage.tap(String(key)) }
        let routing: KeyRouting = typing.end == .freeMode ? .passThrough : .consume
        #expect(stage.press("I") == routing && stage.release("I") == routing)
        if windowIsLate { try stage.windows.latest().find() }
        stage.settle()
        if typing.end != .freeMode {
            try stage.controls.latest().find(.named)
            stage.settle()
        }
        #expect((stage.frame?.content == .freeMode) == (typing.end == .freeMode))
        #expect(stage.quickStatus.contains("Search mi") == (typing.end == .search))
        #expect(stage.quickStatus.contains("Type a label") == (typing.end == .labels))
    }

    /// "Grid", "Quick" and "Free" are the shortcuts of these modes, and "Shift7" types "&". The last key is always I,
    /// which means nothing in Free Mode.
    @Test("That depends on all the keys that wait. After a key that can click, nobody knows what is open next",
          arguments: [
              (SessionMode.grid, "A A M", KeyRouting.passThrough), (.grid, "A A A M", .consume),
              (.grid, "A A Grid A M", .passThrough), (.grid, "A A M G A M", .passThrough),
              (.quick, "Slash M", .consume), (.quick, "Slash Quick M", .passThrough),
              (.quick, "Slash Delete M", .passThrough), (.quick, "Slash Space Grid M", .consume),
              (.quick, "Slash 7 Delete M", .consume), (.quick, "Slash Shift7 Delete M", .passThrough),
              // Free Mode does not open after a label or a name that chooses nothing.
              (.quick, "Free", .passThrough), (.quick, "S Free", .consume), (.quick, "Slash S Free", .consume),
              (.quick, "S Quick M", .passThrough),
          ])
    func keyAfterOthers(mode: SessionMode, keys: String, routing: KeyRouting) throws {
        let stage = RuntimeStage(.testing.withTaps(free: .oneControlTap))
        if mode == .grid { stage.openGrid() }
        stage.open(mode)
        for key in keys.split(separator: " ") {
            switch key {
            case "Grid": stage.open(.grid)
            case "Quick": stage.open(.quick)
            case "Free": stage.open(.free)
            case "Shift7": stage.tap("7", with: [.shift])
            default: stage.tap(String(key))
            }
        }
        #expect(stage.press("I") == routing && stage.release("I") == routing)
    }

    /// S means nothing there, so M does not open Free Mode.
    @Test("A letter that came before the labels counts as one also if the window changes right after it")
    func earlyLabelBeforeAChange() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode()
        stage.tap("S")
        try stage.windows.latest().reportChange()
        stage.tap("M")
        #expect(stage.press("I") == .consume && stage.release("I") == .consume)
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.frame?.quickMode != nil && stage.pointer.requests.isEmpty)
    }

    /// The app in front gets an arrow key while Quick Mode is open. In Free Mode, such a key moves the pointer.
    @Test("Behind a click on a checkbox, a label that is on screen counts, and so does M after it")
    func labelBehindAClick() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .button]))
        stage.tap("B", "A", "Space", "S", "M")
        #expect(stage.press("ArrowRight") == .consume && stage.release("ArrowRight") == .consume)
        for _ in 0..<2 { try stage.confirmControl() }
        #expect(stage.frame?.content == .freeMode && stage.pointer.location == DesktopPoint(x: 276, y: 198))
    }

    // MARK: Something ends it

    @Test("Escape takes back the click and what would open after it", arguments: Click.allCases)
    func escape(click: Click) throws {
        let stage = RuntimeStage(Way.taps.settings)
        try click.begin(on: stage)
        stage.open(.quick)
        stage.tap("D")
        #expect(stage.press("Escape") == .consume && stage.frame == nil)
        #expect(stage.release(click.key) == .consume && stage.release("Escape") == .consume)
        #expect(stage.pointer.events.isEmpty && stage.windows.all.allSatisfy { !$0.isRunning })
        stage.expectAtRest()
        #expect(stage.press("A") == .passThrough)
    }

    @Test("Delete also takes both back as long as the key is down that clicks. What was open stays open",
          arguments: [Click.lastLetter, .confirmKey, .rightClickKey, .letterInAWindow, .label], Way.allCases)
    func delete(click: Click, way: Way) throws {
        for mode in Self.modes {
            let stage = RuntimeStage(way.settings)
            try click.begin(on: stage)
            let content = stage.frame?.content, searches = stage.windows.all.count
            stage.open(mode)
            stage.tap("D", "Delete")
            stage.release(click.key)
            #expect(stage.pointer.events.isEmpty && stage.controls.checks.isEmpty)
            #expect(stage.windows.all.count == searches && stage.frame?.mode == (click == .label ? .quick : .grid))
            #expect(click == .label || stage.frame?.content != content, "one key is taken back")
        }
    }

    @Test("So it does if the window was not known yet when all of that was typed",
          arguments: [true, false], Way.allCases)
    func deleteBeforeTheWindow(isReleased: Bool, way: Way) throws {
        for mode in Self.modes {
            let stage = RuntimeStage(way.settings)
            stage.open(.grid)
            stage.open(.grid)
            stage.tap("A", "A")
            stage.press("Space")
            stage.open(mode)
            stage.tap("D", "Delete")
            if isReleased { stage.release("Space") }
            try stage.windows.latest().find()
            stage.release("Space")
            stage.settle()
            #expect(stage.pointer.events.isEmpty && stage.frame?.content == .grid(.cellSelected), "\(mode)")
            #expect(stage.frame?.geometry.scope == .window)
        }
    }

    /// The window is still the same, so nobody has to wait.
    @Test("Right after such a Delete, a new search by name can begin, and its text counts at once")
    func searchAfterDelete() throws {
        let stage = RuntimeStage(Way.taps.settings)
        stage.open(.grid)
        stage.open(.grid)
        stage.tap("A", "A")
        stage.press("Space")
        stage.tap("D", "Delete")
        try stage.windows.latest().find()
        stage.release("Space")
        stage.open(.quick)
        try stage.windows.latest().find()
        stage.tap("Slash", "E", "X")
        #expect(stage.quickStatus.contains(" ex · ") && stage.pointer.events.isEmpty)
    }

    /// The keys before it wait until the window is known. Then they count, one after the other.
    enum Moment: CaseIterable {
        case beforeTheyCount
        /// Space has counted then, and its release has not.
        case meanwhile
        case afterwards
    }

    @Test("Once the click is certain, Delete is too late for it, and it belongs to what opens next",
          arguments: Moment.allCases)
    func deleteAfterTheRelease(moment: Moment) throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "A")
        stage.press("Space")
        stage.tap("M")
        stage.release("Space")
        if moment == .beforeTheyCount { stage.tap("Delete") }
        if moment == .meanwhile { stage.onceSpaceHasCounted { stage.typeMeanwhile("Delete") } }
        try stage.windows.latest().find()
        stage.settle()
        if moment == .afterwards { stage.tap("Delete") }
        #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
        try stage.expectOpen(.free)
    }

    /// The person let go of Space before that. So they expect a click, and the note says why there is none.
    @Test("If a shortcut of the app in front comes after the release, but before the click, a note says that",
          arguments: [Moment.beforeTheyCount, .meanwhile])
    func shortcutAfterTheRelease(moment: Moment) throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "A", "Space")
        if moment == .beforeTheyCount { #expect(stage.press("1", [.command]) == .passThrough) }
        if moment == .meanwhile {
            stage.onceSpaceHasCounted { #expect(stage.meanwhile(.down("1", [.command])) == .passThrough) }
        }
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.pointer.events.isEmpty && stage.status == .modeClosed(.clickCancelledByKey))
        #expect(stage.release("1") == .passThrough)
        stage.expectAtRest()
    }

    /// Free Mode has nothing that Delete could take back. So it belongs to the mode that opens next.
    @Test("In Free Mode, Delete does not take back the click that closes it, and the app in front does not get it",
          arguments: Way.allCases)
    func deleteInFreeMode(way: Way) throws {
        for mode in [SessionMode.grid, .quick] {
            let stage = RuntimeStage(way.settings)
            try Click.clickAndExit.begin(on: stage)
            stage.open(mode)
            #expect(stage.press("Delete") == .consume && stage.release("Delete") == .consume)
            try Click.clickAndExit.end(on: stage)
            #expect(stage.pointer.primitives.count(where: \.isRelease) == 1)
            try stage.expectOpen(mode)
        }
    }

    /// macOS does not say when a password field gets the keyboard, so the key can be a part of the password.
    @Test("Once a password field has the keyboard, an opening key closes what is open, and no click follows",
          arguments: Click.allCases, Way.allCases)
    func openingKeyBesideAPassword(click: Click, way: Way) throws {
        for mode in Self.modes {
            let stage = RuntimeStage(way.settings)
            try click.begin(on: stage)
            stage.secureTypingIsOn.value = true
            stage.open(mode)
            #expect(stage.frame == nil && stage.phase == .ready)
            stage.secureTypingIsOn.value = false
            stage.release(click.key)
            stage.expectAtRest()
            #expect(stage.pointer.events.isEmpty && stage.controls.checks.isEmpty)
        }
    }

    @Test("That also ends a drag, and the search for a window", arguments: Way.allCases)
    func openingKeyBesideAPassword(way: Way) {
        for mode in Self.modes {
            for kind in DragKind.allCases {
                let stage = kind.begin(way.settings)
                stage.secureTypingIsOn.value = true
                stage.open(mode)
                #expect(stage.pointer.heldButtons.isEmpty && stage.frame == nil, "\(kind)")
                stage.secureTypingIsOn.value = false
                stage.release(kind.key)
                stage.expectAtRest()
            }
            let stage = RuntimeStage(way.settings)
            stage.open(.quick)
            stage.secureTypingIsOn.value = true
            stage.open(mode)
            #expect(stage.windows.all.count == 1 && stage.windows.all.allSatisfy { !$0.isRunning })
            stage.secureTypingIsOn.value = false
            stage.expectAtRest()
        }
    }

    @Test("A shortcut of the app in front takes both back too, and so does a click with the mouse",
          arguments: [true, false])
    func otherInput(isMouse: Bool) throws {
        let stage = RuntimeStage()
        try Click.lastLetter.begin(on: stage)
        stage.open(.quick)
        if isMouse { stage.runtime.mouseButtonPressed() } else { #expect(stage.press("1", [.command]) == .passThrough) }
        stage.release("H")
        #expect(stage.pointer.events.isEmpty && stage.windows.all.isEmpty)
        stage.expectAtRest()
    }

    @Test("If the click fails, nothing opens after it")
    func failedClick() throws {
        let stage = RuntimeStage(Way.taps.settings)
        try Click.lastLetter.begin(on: stage)
        stage.open(.free)
        stage.pointer.decide { _ in .isRefused }
        stage.release("H")
        #expect(stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    /// Quick Mode stays open then, because the person can look for the control again. Somebody who types without
    /// looking has a click in Free Mode in mind, at a place where the pointer never went.
    @Test("If the control of a click has changed, what was typed behind the click means nothing, also in the next mode",
          arguments: Way.allCases, [true, false])
    func refusedClick(way: Way, isTypedBefore: Bool) throws {
        let stage = RuntimeStage(way.settings)
        try stage.openQuickMode()
        stage.tap("A", "Space")
        if isTypedBefore {
            stage.open(.free)
            stage.tap("Space")
        }
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        if !isTypedBefore {
            stage.open(.free)
            // Slash scrolls there. Only in Quick Mode, where it begins a search, it would count at once.
            stage.tap("Slash", "Space")
        }
        #expect(stage.frame?.mode == (isTypedBefore ? .quick : .free) && stage.pointer.events.isEmpty)
        stage.advance(by: .milliseconds(400))
        if isTypedBefore { stage.open(.free) }
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click())
    }

    @Test("After a mode that has closed by itself, the keys of the next one count only after a pause",
          arguments: Way.allCases)
    func afterAClosedMode(way: Way) throws {
        let stage = RuntimeStage(way.settings)
        try Click.lastLetter.begin(on: stage)
        stage.runtime.applicationFocusChanged()
        #expect(stage.status == .modeClosed(.clickCancelledByAppChange))
        stage.release("H")
        stage.open(.free)
        stage.tap("Space")
        #expect(stage.frame?.content == .freeMode && stage.pointer.events.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("Space")
        #expect(stage.pointer.primitives == .click())
    }
}

extension ModifierActivationGesture {
    static let oneControlTap = ModifierActivationGesture(modifier: .rightControl, tap: .singleTap)
}

private extension OverlayFrame {
    var mode: SessionMode { freeMode != nil ? .free : quickMode != nil ? .quick : .grid }
}

private extension RuntimeStage {
    /// Space has waited together with its release. Runs the action when the press has counted, but not the release.
    func onceSpaceHasCounted(_ action: @escaping @Sendable () -> Void) {
        screen.once(before: { [kernel] _ in kernel.rememberedKeys.contains("Space") }, action)
    }

    /// The same in the middle of something else.
    func openMeanwhile(_ mode: SessionMode) {
        switch environment.settings.shortcuts.of(mode) {
        case .tap(let tap): runtime.handleTap(tap)
        case .press(let chord):
            meanwhile(.down(chord.physicalKey, chord.modifiers))
            meanwhile(.up(chord.physicalKey))
        }
    }

    /// Only this mode is open, and it works.
    func expectOpen(_ mode: SessionMode, sourceLocation: SourceLocation = #_sourceLocation) throws {
        if mode == .quick {
            try windows.latest(sourceLocation: sourceLocation).find()
            try controls.latest(sourceLocation: sourceLocation).find()
            settle()
        }
        #expect(frame?.mode == mode && phase == .modeOpen, sourceLocation: sourceLocation)
        #expect(pointer.heldButtons.isEmpty, sourceLocation: sourceLocation)
        tap("Escape")
        expectAtRest(sourceLocation: sourceLocation)
    }
}
