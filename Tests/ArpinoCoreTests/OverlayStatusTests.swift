@testable import ArpinoCore
import Foundation
import Testing

/// The words of the overlay with the default keys. `screen` is the text in the overlay's corner, and `spoken` is the
/// text that VoiceOver reads.
@Suite("Overlay words")
struct OverlayStatusTests {
    @Test("The grid shows the next step, and VoiceOver also hears what each key does")
    func gridSteps() throws {
        expect(
            try frame(),
            screen: "Type a row key",
            spoken: "Display grid · Type a row key · Space to click · Return: Click"
                + " · Tap Right Command again for the front window")
        expect(
            try frame("A"),
            screen: "Type a column key",
            spoken: "Display grid · Row selected · Type a column key · Space to click · Return: Click"
                + " · Delete to undo")
        expect(
            try frame("A", "S"),
            screen: "Choose a small cell",
            spoken: "Display grid · Square selected · Choose a small cell · Space to click · Return: Click"
                + " · Delete to undo")
    }

    @Test("A held key says that its release clicks. If none is held, the overlay names the keys that click there")
    func gridTarget() throws {
        let held = try frame("A", "S", "D")
        expect(
            held,
            screen: "Release to click",
            spoken: "Display grid · Release to click · Click · Delete to undo · Escape to close")
        // A click key has its own click, whatever the confirm key does.
        expect(
            try frame("A", "S", "D", first: [.cycleAction]).with(\.action, .click(.primary, .two)),
            screen: "Release to click · Double-click",
            spoken: "Display grid · Release to click · Double-click · Delete to undo · Escape to close")
        expect(
            held.with(\.releaseActs, false),
            screen: "Target selected · Space to click",
            spoken: "Display grid · Target selected · Space to click · Return: Click"
                + " · Delete to undo · Escape to close")
        expect(
            try frame("A", "S", "D", first: [.cycleAction]).with(\.releaseActs, false),
            screen: "Target selected · Space to click · Return: Move",
            spoken: "Display grid · Target selected · Space to click · Return: Move"
                + " · Delete to undo · Escape to close")
    }

    @Test("A changed action shows on screen, with the key that does it")
    func changedAction() throws {
        let secondary: [GridEvent] = [.cycleButton]
        expect(
            try frame(first: secondary),
            screen: "Type a row key · Return: Right-click",
            spoken: "Display grid · Type a row key · Space to click · Return: Right-click"
                + " · Tap Right Command again for the front window")
        expect(
            try frame("A", "S", "D", first: secondary),
            screen: "Release to click · Right-click",
            spoken: "Display grid · Release to click · Right-click · Delete to undo · Escape to close")
        expect(
            try frame("A", "S", "D", first: [.cycleAction]),
            screen: "Release to move",
            spoken: "Display grid · Release to move · Delete to undo · Escape to close")
        #expect(try frame(first: [.cycleAction]).visibleStatusText == "Type a row key · Return: Move")
    }

    @Test("Every action has a name")
    func actionNames() {
        let names = PointerButton.allCases.flatMap { button in
            PointerClickCount.allCases.map { PointerAction.click(button, $0).name }
        }
        #expect(names == [
            "Click", "Double-click", "Triple-click",
            "Right-click", "Right double-click", "Right triple-click",
            "Middle-click", "Middle double-click", "Middle triple-click",
            "Back button", "Back double-click", "Back triple-click",
            "Forward button", "Forward double-click", "Forward triple-click",
        ])
        #expect(PointerAction.move.name == "Move")
    }

    @Test("While clicks are off, the grid says so and how to turn them on")
    func clicksOff() throws {
        let off = "Clicks off · Turn on Pointer Actions in the menu"
        expect(
            try frame(clicks: false),
            screen: "Clicks off",
            spoken: "Display grid · Type a row key · \(off) · Tap Right Command again for the front window")
        expect(
            try frame("A", clicks: false),
            screen: "Clicks off",
            spoken: "Display grid · Row selected · Type a column key · \(off) · Delete to undo")
        expect(
            try frame("A", "S", "D", clicks: false),
            screen: "Clicks off",
            spoken: "Display grid · Target selected · \(off) · Delete to undo · Escape to close")
        expect(
            try frame(first: [.cycleButton], clicks: false),
            screen: "Clicks off · Right-click",
            spoken: "Display grid · Type a row key · \(off) · Right-click"
                + " · Tap Right Command again for the front window")
    }

    @Test("Guided says what it has found, what a key does there, and how to go on")
    func guided() throws {
        let exact = "Space to click the exact spot", close = "Escape to close", undo = "Delete to undo · \(close)"
        for (state, screen, more) in [
            (.awaitingRelease, "Release to find nearby target", close),
            (.searching, "Finding nearby target…", close),
            (.nothingInCell, "No target here · C to look around · \(exact)", close),
            (.noCandidate, "No nearby target · \(exact)", undo),
            (.outsideFrontWindow, "Outside the front window · \(exact)", undo),
            (.incomplete, "Couldn't check the whole window · C to retry · \(exact)", close),
            (.unavailable, "Couldn't search this window · \(exact)", close),
            (.changed, "Target changed or covered · C to search again · \(exact)", close),
            (.expired, "The app answered too slowly · C to search again · \(exact)", close),
        ] as [(OverlayGuidanceState, String, String)] {
            expect(try guided(state), screen: screen, spoken: "Display grid · \(screen) · \(more)")
        }
        expect(
            try guided(.proposed),
            screen: "Target found · Space to click",
            spoken: "Display grid · Target found · Space to click · \(undo)")
        expect(
            try guided(.proposed, choices: 3),
            screen: "1 of 3 · Tab for next",
            spoken: "Display grid · Target 1 of 3 · Tab or Shift-Tab to choose · Space to click · \(close)")
    }

    @Test("Guided also names a changed action, with the key that does it")
    func guidedWithAnotherAction() throws {
        let secondary: [GridEvent] = [.cycleButton]
        for state in [
            OverlayGuidanceState.awaitingRelease, .searching, .nothingInCell, .noCandidate, .unavailable, .changed,
        ] {
            #expect(try guided(state, first: secondary).visibleStatusText
                == "\(try guided(state).visibleStatusText) · Return: Right-click")
        }
        expect(
            try guided(.proposed, first: secondary),
            screen: "Target found · Space to click · Return: Right-click",
            spoken: "Display grid · Target found · Space to click · Return: Right-click"
                + " · Delete to undo · Escape to close")
        #expect(try guided(.proposed, choices: 3, first: secondary).visibleStatusText
            == "1 of 3 · Tab for next · Return: Right-click")
        expect(
            try guided(.proposed, first: secondary, clicks: false),
            screen: "Target found · Clicks off · Right-click",
            spoken: "Display grid · Target found · Clicks off · Turn on Pointer Actions in the menu"
                + " · Right-click · Delete to undo · Escape to close")
    }

    @Test("Once a control is accepted, Guided names only the click that comes")
    func acceptedControl() throws {
        let accepted = try frame("A", "S", "D", first: [.cycleButton])
            .with(\.guidance, .init(state: .proposed, isAccepted: true, clicksAreOn: true))
        expect(
            accepted.with(\.action, .click(.primary, .two)),
            screen: "Target selected · Double-click",
            spoken: "Display grid · Target selected · Double-click · Escape to close")
        expect(
            accepted.with(\.action, .primaryClick),
            screen: "Target selected", spoken: "Display grid · Target selected · Click · Escape to close")
    }

    @Test("The window grid names itself and the way back")
    func windowGrid() throws {
        expect(
            try frame(inWindow: true),
            screen: "Type a row key",
            spoken: "Window grid · Type a row key · Space to click · Return: Click"
                + " · Tap Right Command again for the whole display")
        #expect(try frame("A", inWindow: true).spokenText.hasPrefix("Window grid · Row selected · "))
    }

    @Test("VoiceOver hears which display it is, if there is more than one")
    func displayPosition() throws {
        #expect(try frame(displays: 1).displayPosition == nil)
        let second = try frame(displays: 3, shown: 1)
        #expect(second.spokenText.hasSuffix(" · Display 2 of 3"))
        #expect(second.visibleStatusText == "Type a row key")
    }

    @Test("Continuous Grid says what each click does, how to repeat it and how to stop")
    func continuousGrid() throws {
        let on: [GridEvent] = [.cycleButton, .cycleClickCount, .toggleContinuousGrid]
        func words(_ step: String) -> String {
            "Continuous Grid · Right double-click · \(step) · B to stop · Escape to close"
        }
        expect(try frame(first: on), both: words("Choose the next target"))
        expect(try frame("A", first: on), both: words("Type a column key"))
        expect(try frame("A", "S", first: on), both: words("Choose a small cell"))
        expect(try frame("A", "S", "D", first: on), both: words("Release to click"))
        expect(
            try frame(first: on).with(\.gridRepeatKeyName, "Tab"),
            both: words("Choose the next target · Tab to repeat the last click"))
        expect(
            try frame(first: on, clicks: false),
            screen: words("Choose the next target · Clicks off"),
            spoken: words("Choose the next target · Clicks off · Turn on Pointer Actions in the menu"))
        #expect(try frame("A", "S", "D", first: on, clicks: false).visibleStatusText
            == words("Target selected · Clicks off"))
        #expect(try frame("A", "S", "D", first: [.cycleAction, .toggleContinuousGrid]).visibleStatusText
            == "Continuous Grid · Move · Release to move · B to stop · Escape to close")
        expect(
            try frame(first: on).with(\.gridRepeat, .init(
                target: .init(x: 0.5, y: 0.5), action: .click(.secondary, .two), keyName: "Tab")),
            both: "Repeat: Right double-click · Release Tab to click · Escape to close")
    }

    @Test("The repeat key shows only before a target is chosen")
    func repeatKey() throws {
        let hint = "Tab to repeat the last click"
        let on: [GridEvent] = [.toggleContinuousGrid]
        #expect(try frame(first: on).with(\.gridRepeatKeyName, "Tab").visibleStatusText.contains(hint))
        #expect(try !frame("A", first: on).with(\.gridRepeatKeyName, "Tab").visibleStatusText.contains(hint))
    }

    @Test("A nudge says how far the target has moved and what clicks there")
    func nudge() throws {
        func nudged(
            _ steps: (Direction, Double)..., after letters: String = "ASD", isHeld: Bool = false,
            first: [GridEvent] = [], clicks: Bool = true
        ) throws -> OverlayFrame {
            var engine = GridEngine()
            for event in first { _ = engine.handle(event) }
            engine.choose(letters)
            engine.beginNudge()
            for (direction, points) in steps {
                engine.nudge(
                    direction, by: points, in: OverlayGeometry(display: DisplaySnapshot.oneDisplay.displays[0]))
            }
            return try frame(showing: engine.snapshot, clicks: clicks).with(\.releaseActs, isHeld)
        }
        let undo = "Delete to undo · Escape to close"
        for letters in ["", "A", "AS", "ASD"] {
            let free = try nudged((.up, 4), (.right, 12), after: letters)
            expect(free, screen: "Nudge · 12 points right, 4 points up · Space to click",
                   spoken: "Nudge · 12 points right, 4 points up · Space to click · Return: Click · \(undo)")
            #expect(free.nudgeAnnouncement == "Nudge. Space to click.")
        }
        #expect(try nudged((.up, 1), first: [.cycleButton]).visibleStatusText
            == "Nudge · 1 point up · Space to click · Return: Right-click")
        #expect(try nudged((.left, 0.25)).visibleStatusText.hasPrefix("Nudge · 0.25 points left · "))
        // Only where the spot is counts, and not the way to it.
        #expect(try nudged((.left, 3), (.down, 2), (.right, 3)).visibleStatusText.hasPrefix("Nudge · 2 points down · "))
        #expect(try nudged((.left, 3), (.right, 3)).visibleStatusText == "Nudge · Space to click")
        #expect(try nudged((.up, 1)).badge == "TARGET" && nudged((.up, 1), after: "AS").badge == nil)

        let held = try nudged(isHeld: true)
        expect(held, screen: "Nudge · Release to click", spoken: "Nudge · Release to click · Click · \(undo)")
        #expect(held.nudgeAnnouncement == "Nudge. Release to click." && held.badge == "RELEASE TO ACT")
        // The held key's own click counts, not the chosen action.
        #expect(try nudged((.down, 2), isHeld: true, first: [.cycleAction]).with(\.action, .click(.primary, .two))
            .visibleStatusText == "Nudge · 2 points down · Release to click · Double-click")
        let move = try nudged((.down, 1), isHeld: true, first: [.cycleAction])
        #expect(move.visibleStatusText == "Nudge · 1 point down · Release to move")
        #expect(move.nudgeAnnouncement == "Nudge. Release to move.")

        let off = try nudged((.down, 1), clicks: false)
        #expect(off.visibleStatusText == "Nudge · 1 point down · Clicks off" && off.nudgeAnnouncement == "Nudge.")
        #expect(try frame("A", "S", "D").nudgeAnnouncement == nil)
    }

    @Test("Free Mode shows its keys, and VoiceOver also hears what is happening")
    func freeMode() throws {
        let hint = "WASD to move"
        func free(
            clicks: Bool = true, clicksOnRelease: Bool = false, _ change: (inout FreeModeHeldKeys) -> Void = { _ in }
        ) throws -> OverlayFrame {
            var keys = FreeModeHeldKeys()
            change(&keys)
            return try frame(showing: .fullGrid, clicks: clicks, freeMode: OverlayFreeMode(
                keys, clicksOnRelease: clicksOnRelease, keyHint: hint, closesAfterSeconds: 10))
        }
        func spoken(_ activity: String) -> String {
            "Free Mode · \(activity) · \(hint) · Escape to close · Closes after 10 seconds without a key"
        }
        let screen = "FREE · \(hint) · Escape to close"
        expect(try free(), screen: screen, spoken: spoken("Ready"))
        expect(try free { $0.heldDirections = [.up] }, screen: screen, spoken: spoken("Move up"))
        expect(try free { $0.heldDirections = [.up, .left]; $0.heldSpeedModifiers = [.slow] },
               screen: screen, spoken: spoken("Move up-left · Slow"))
        expect(try free { $0.heldDirections = [.right]; $0.heldSpeedModifiers = [.fast2, .fast8] },
               screen: screen, spoken: spoken("Move right · 8× speed"))
        expect(try free { $0.heldDirections = [.up, .down] }, screen: screen, spoken: spoken("Ready"))
        expect(try free { $0.heldSpeedModifiers = [.fast4] }, screen: screen, spoken: spoken("Ready"))
        expect(try free { $0.heldScrollDirections = [.down] }, screen: screen, spoken: spoken("Scroll down"))
        expect(try free { $0.heldDirections = [.left]; $0.heldScrollDirections = [.up] },
               screen: screen, spoken: spoken("Move left · Scroll up"))
        expect(try free { $0.heldButton = .secondary }, screen: screen, spoken: spoken("Right button"))
        expect(try free { $0.heldButton = .primary; $0.heldDirections = [.down] },
               screen: screen, spoken: spoken("Left button · Move down"))
        expect(try free(clicksOnRelease: true), screen: screen, spoken: spoken("Release to click"))
        expect(try free(clicksOnRelease: true) { $0.heldDirections = [.down] },
               screen: screen, spoken: spoken("Move down · Release to click"))
        expect(
            try free(clicks: false),
            screen: "\(screen) · Clicks off",
            spoken: "Free Mode · Ready · \(hint) · Escape to close"
                + " · Clicks off · Turn on Pointer Actions in the menu"
                + " · Closes after 10 seconds without a key")

        let open = try frame(showing: .fullGrid, freeMode: OverlayFreeMode(FreeModeHeldKeys()))
        expect(open, screen: "FREE · Escape to close", spoken: "Free Mode · Ready · Escape to close")
        let short = try frame(showing: .fullGrid, freeMode: OverlayFreeMode(FreeModeHeldKeys(), closesAfterSeconds: 1))
        #expect(short.spokenText.hasSuffix(" · Closes after 1 second without a key"))
    }

    @Test("A drag with the drag key says what holds now and what the key does")
    func dragKey() {
        func words(
            _ phase: KeyDrag.Phase, _ gesture: DragControl.Gesture = .toggle,
            offersFreeMode: Bool = true, isSteering: Bool = false, hasChoice: Bool = false, isTaken: Bool = false,
            dropsNext: Bool = false
        ) -> String {
            let drag = KeyDrag(
                control: DragControl(key: "U", gesture: gesture), offersFreeMode: offersFreeMode)
            drag.phase = phase
            drag.choiceIsTaken = isTaken
            drag.dropsNext = dropsNext
            return drag.status(isSteering: isSteering, hasChoice: hasChoice).statusText()
        }
        #expect(words(.choosingItem) == "Drag · Choose the item · Escape to close")
        #expect(words(.itemChosen) == "Item selected · Tap U to pick it up · Escape to close")
        #expect(words(.itemChosen, .hold) == "Item selected · Hold U to pick it up · Escape to close")
        #expect(words(.movingToItem) == "Moving to the item · Escape to close")
        #expect(words(.pickingUp) == "Picking up the item · Escape releases it here")
        #expect(words(.holding) == "Holding the item · Tap U to drop it here"
            + " · Choose the destination, or M for Free Mode · Escape releases it here")
        #expect(words(.holding, .hold) == "Holding the item · Release U to drop it here"
            + " · Choose the destination, or M for Free Mode · Escape releases it here")
        #expect(words(.holding, hasChoice: true) == "Holding the item · Tap U to drop it at the mark"
            + " · Choose the destination, or M for Free Mode · Escape releases it here")
        // The grid still shows what the person has chosen as the item.
        #expect(words(.goingBack, hasChoice: true, isTaken: true) == words(.holding))
        #expect(words(.holding, offersFreeMode: false) == "Holding the item · Tap U to drop it here"
            + " · Choose the destination · Escape releases it here")
        #expect(words(.holding, isSteering: true) == "Holding the item · Tap U to drop it here"
            + " · G for the grid · Escape releases it here")
        #expect(words(.movingItem) == "Moving the item · Escape releases it here")
        #expect(words(.movingItem, dropsNext: true) == "Dropping the item")
        #expect(words(.dropping) == "Dropping the item")
    }

    @Test("A drag's words replace the others")
    func drag() throws {
        let words: [OverlayStatusFragment] = [.state("Holding the item"), .state("Escape releases it here")]
        let free = OverlayFreeMode(FreeModeHeldKeys(), keyHint: "WASD to move", closesAfterSeconds: 10)
        expect(
            try frame("A").with(\.dragStatus, words),
            screen: "Holding the item · Escape releases it here",
            spoken: "Display grid · Row selected · Holding the item · Escape releases it here")
        expect(
            try frame(showing: .fullGrid, freeMode: free).with(\.dragStatus, words),
            screen: "Holding the item · Escape releases it here",
            spoken: "Free Mode · Holding the item · Escape releases it here")
    }

    @Test("The corner badge names the state that a glance must not miss")
    func badges() throws {
        func free(
            clicksOnRelease: Bool = false, _ change: (inout FreeModeHeldKeys) -> Void
        ) throws -> OverlayFrame {
            var keys = FreeModeHeldKeys()
            change(&keys)
            return try frame(showing: .fullGrid, freeMode: OverlayFreeMode(keys, clicksOnRelease: clicksOnRelease))
        }
        #expect(try frame().badge == nil)
        #expect(try frame("A").badge == nil)
        #expect(try frame("A", "S").badge == nil)
        #expect(try frame("A", "S", "D").badge == "TARGET")
        #expect(try frame("A", "S", "D", first: [.toggleContinuousGrid]).badge == nil)
        #expect(try free { _ in }.badge == nil)
        #expect(try free { $0.heldDirections = [.up] }.badge == nil)
        #expect(try free { $0.heldButton = .primary }.badge == "HOLDING")
        #expect(try free { $0.heldButton = .primary; $0.heldDirections = [.up] }.badge == "DRAGGING")
        #expect(try free(clicksOnRelease: true) { $0.heldDirections = [.up] }.badge == "RELEASE TO ACT")
        #expect(try free { _ in }.with(\.dragStatus, [.state("Holding the item")]).badge == "FREE")
    }

    @Test("Without on-screen hints only the state stays on screen, and VoiceOver still hears everything")
    func withoutHints() throws {
        func compare(_ make: (Bool) throws -> OverlayFrame, screen: String) throws {
            let hidden = try make(false)
            #expect(hidden.visibleStatusText == screen)
            #expect(hidden.spokenText == (try make(true)).spokenText)
        }
        try compare({ try frame(hints: $0) }, screen: "")
        try compare({ try frame(first: [.cycleButton], hints: $0) }, screen: "Right-click")
        try compare({ try frame(clicks: false, hints: $0) }, screen: "Clicks off")
        try compare({ try frame("A", "S", "D", hints: $0) }, screen: "Release to click")
        try compare({ try frame(first: [.toggleContinuousGrid], hints: $0) },
                    screen: "Continuous Grid · Click")
        try compare({ hints in
            try frame(showing: .fullGrid, hints: hints, freeMode: OverlayFreeMode(
                FreeModeHeldKeys(), keyHint: "WASD to move", closesAfterSeconds: 10))
        }, screen: "FREE")

        try compare({ try guided(.noCandidate, clicks: false, hints: $0) }, screen: "No nearby target · Clicks off")
        try compare({ try guided(.proposed, first: [.cycleButton], hints: $0) }, screen: "Target found · Right-click")

        let quick = OverlayQuickModeAnnotation(
            statusFragments: [
                .state("Quick Mode"), .state("Typed A"), .instruction("Space to click"),
                .state("Click", instructionPrefix: "Return: "), .instruction("Escape to close"),
            ],
            hints: [.init(text: "A", position: .init(x: 0.5, y: 0.5), selected: true)])
        try compare({ try frame(hints: $0, inWindow: true).with(\.quickMode, quick) },
                    screen: "Quick Mode · Typed A · Click")
        expect(
            try frame(inWindow: true).with(\.quickMode, quick),
            screen: "Quick Mode · Typed A · Space to click · Return: Click · Escape to close",
            spoken: "Quick Mode · Typed A · Space to click · Return: Click · Escape to close · Labels: A")
    }

    @Test("The tutorial shows the app's own words under its pictures")
    func tutorial() throws {
        let drag = KeyDrag(control: .defaults, offersFreeMode: true)
        drag.phase = .holding
        let own = try [
            frame(), frame("A"), frame("A", "S"),
            guided(.proposed), guided(.proposed, choices: 4),
            frame().with(\.dragStatus, drag.status(isSteering: false, hasChoice: false)),
            frame().with(\.dragStatus, drag.status(isSteering: false, hasChoice: true)),
        ].map(\.visibleStatusText)
        // The words of Quick Mode are in the next test.
        var shown = try TutorialPage.statuses().filter { !$0.hasPrefix("Quick Mode") && !$0.hasPrefix("/ to") }

        // The page leaves out some of the keys of Free Mode.
        let free = try #require(shown.first { $0.hasPrefix("FREE") })
        shown.remove(free)
        let all = try frame(showing: .fullGrid, freeMode: OverlayFreeMode(
            FreeModeHeldKeys(), keyHint: OverlayFreeMode.keyHint(for: .defaults)))
        #expect(Set(all.visibleStatusText.components(separatedBy: " · "))
            .isSuperset(of: free.components(separatedBy: " · ")))

        #expect(shown == Set(own))
    }

    @Test("The tutorial shows the app's own words for Quick Mode")
    func tutorialOfQuickMode() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 3, names: ["Documents", "Downloads", "Pictures"]))
        let opening = try #require(stage.frame).visibleStatusText
        stage.tap("A")
        let typed = try #require(stage.frame).visibleStatusText
        // The page has more controls, so it types another label.
        let shown = try TutorialPage.statuses().filter { $0.hasPrefix("Quick Mode") || $0.hasPrefix("/ to") }
            .map { $0.replacing(/Typed \S+/, with: "Typed A") }
        #expect(Set(shown) == [opening, typed])
    }

    // MARK: Frames

    private func expect(
        _ frame: OverlayFrame, screen: String, spoken: String, at location: SourceLocation = #_sourceLocation
    ) {
        #expect(frame.visibleStatusText == screen, sourceLocation: location)
        #expect(frame.spokenText == spoken, sourceLocation: location)
    }

    private func expect(_ frame: OverlayFrame, both words: String, at location: SourceLocation = #_sourceLocation) {
        expect(frame, screen: words, spoken: words, at: location)
    }

    private func grid(_ letters: [String], first: [GridEvent]) -> GridSnapshot {
        var engine = GridEngine()
        for event in first + letters.map(GridEvent.selectionKey) { _ = engine.handle(event) }
        return engine.snapshot
    }

    /// The frame after `first` and then `letters`, with the last letter still held.
    private func frame(
        _ letters: String..., first: [GridEvent] = [], clicks: Bool = true, hints: Bool = true,
        inWindow: Bool = false, displays: Int = 1, shown: Int = 0
    ) throws -> OverlayFrame {
        try frame(showing: grid(letters, first: first), clicks: clicks, hints: hints,
                  inWindow: inWindow, displays: displays, shown: shown)
            .with(\.releaseActs, clicks && letters.count == 3)
    }

    /// Guided's frame at a chosen spot. `choices` says how many controls there are, and the first one is chosen.
    private func guided(
        _ state: OverlayGuidanceState, choices: Int? = nil, first: [GridEvent] = [], clicks: Bool = true,
        hints: Bool = true
    ) throws -> OverlayFrame {
        try frame("A", "S", "D", first: first, clicks: clicks, hints: hints).with(\.guidance, .init(
            state: state, clicksAreOn: clicks, choiceNumber: choices.map { _ in 1 }, choiceCount: choices))
    }

    private func frame(
        showing grid: GridSnapshot, clicks: Bool = true, hints: Bool = true,
        inWindow: Bool = false, displays: Int = 1, shown: Int = 0, freeMode: OverlayFreeMode? = nil
    ) throws -> OverlayFrame {
        let snapshot = DisplaySnapshot(
            generation: 1,
            displays: (0..<displays).map {
                DisplayDescriptor(
                    id: UInt32($0 + 1), frame: .init(x: Double($0) * 1_000, y: 0, width: 1_000, height: 800))
            })
        let window = DesktopRect(x: 100, y: 100, width: 600, height: 500)
        var environment = RuntimeEnvironment(
            configurationGeneration: 1,
            displaySnapshot: snapshot,
            capability: Capability(generation: 1, hasPermission: true, clicksAreOn: clicks),
            theme: try .with(["appearance.hints": .boolean(hints)]))
        environment.settings = environment.settings.withTaps(grid: .oneCommandTap, quick: .oneOptionTap)
        return OverlayFrame(
            presentationGeneration: 1, environment: environment,
            geometry: inWindow ? try OverlayGeometry(window: 7, frame: window, on: snapshot)
                : OverlayGeometry(display: snapshot.displays[shown]),
            grid: grid, freeMode: freeMode)
    }
}
