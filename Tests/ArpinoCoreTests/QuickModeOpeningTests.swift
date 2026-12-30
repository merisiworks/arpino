import Foundation
import Testing
@testable import ArpinoCore

/// Quick Mode looks for the front window, then for the controls in it, and puts a label on each of them.
@Suite("Opening Quick Mode")
struct QuickModeOpeningTests {
    // MARK: The labels

    @Test("Quick Mode opens when the front window is found, and shows the labels when its controls are found")
    func opening() throws {
        let stage = RuntimeStage()
        stage.press("Space", [.control, .shift, .command])
        stage.release("Space")
        #expect(stage.frame == nil)

        let window = try stage.windows.latest().find(), search = try stage.controls.latest()
        #expect(stage.frame?.geometry == window.geometry && stage.labels.isEmpty)
        #expect(search.scope == window.geometry.display.frame && search.area == nil)
        try search.find(.init(count: 3))
        #expect(stage.labels == ["A", "S", "D"] && stage.chosenLabel == nil)
        #expect(stage.pointer.requests.isEmpty)
    }

    @Test("Each label lies on its control, wherever the window is", arguments: [
        ManualWindow.frame,
        // On the second display, then as large as the display, then partly off its left edge.
        DesktopRect(x: 1_500, y: 100, width: 800, height: 600), DesktopRect(x: 0, y: 0, width: 1_440, height: 900),
        DesktopRect(x: -100, y: 100, width: 800, height: 600),
    ])
    func places(frame: DesktopRect) throws {
        let stage = RuntimeStage(displays: .twoDisplays)
        let window = try stage.openQuickMode(
            .init(count: 2, window: frame), in: ManualWindow(frame: frame, on: .twoDisplays))
        // `Controls` puts the middle of the second control here, and only what is on the display counts.
        let visible = window.geometry.targetFrame, offset = (x: 175.0, y: 98.0)
        let label = try #require(stage.frame?.quickMode?.hints.last)
        #expect(abs(label.position.x * visible.width - offset.x) < 0.001)
        #expect(abs(label.position.y * visible.height - offset.y) < 0.001)

        stage.tap("S", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: visible.x + offset.x, y: visible.y + offset.y)))
        stage.expectAtRest()
    }

    @Test("The status stands beside the window from the start, and nothing moves while the person types")
    func statusBesideTheWindow() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        #expect(stage.frame?.quickMode?.statusPlace == .above && stage.labels.isEmpty)
        try search.find(.init(count: 2))
        let labels = stage.frame?.quickMode?.hints
        #expect(labels?.map(\.text) == ["A", "S"])
        for key in ["S", "PageUp", "V", "Delete"] {
            stage.tap(key)
            #expect(stage.frame?.quickMode?.statusPlace == .above)
            #expect(stage.frame?.quickMode?.hints.last?.position == labels?.last?.position)
        }
        #expect(stage.frame?.quickMode?.hints == labels)
    }

    @Test("In a window that fills its display, the status of no click covers a label")
    func statusOfEveryClick() throws {
        var longerClicks = 0
        // At one of these widths, a longer click needs one more line than a plain one.
        for width in stride(from: 300.0, through: 780, by: 20) {
            let window = DesktopRect(x: 0, y: 0, width: width, height: 600)
            let displays = DisplaySnapshot(generation: 11, displays: [DisplayDescriptor(id: 1, frame: window)])
            let stage = RuntimeStage(.testing, displays: displays)
            let search = try stage.beginQuickMode(in: ManualWindow(frame: window, on: displays))
            // Buttons from the top of the window down to the bottom, also where the status stands.
            let buttons = (0..<20).map {
                quickButton(UInt32($0), .init(x: width - 100, y: 30 * Double($0), width: 60, height: 22))
            }
            search.end(.complete(quickRequest(buttons, session: search.session, scope: window)))
            let labels = try #require(stage.frame?.quickMode).hints.map { $0.frame(in: window) }
            /// The place that the status on screen takes.
            func status() throws -> DesktopRect {
                let quick = try #require(stage.frame?.quickMode)
                guard case .inside(let corner) = quick.statusPlace else { throw StatusIsElsewhere() }
                return OverlayStatusCard.area(
                    for: [quick.statusText(showingHints: true)], in: corner, of: window,
                    fontSize: stage.environment.theme.fontSize)
            }

            stage.tap("A")
            let plainClick = try status()
            for _ in PointerButton.allCases {
                for _ in PointerClickCount.allCases {
                    let status = try status()
                    #expect(labels.allSatisfy { $0.intersection(status) == nil },
                            "\(stage.quickStatus) in a window \(width) points wide")
                    if status.height > plainClick.height { longerClicks += 1 }
                    stage.tap("V")
                }
                stage.tap("PageDown")
            }
        }
        #expect(longerClicks > 0)
    }

    private struct StatusIsElsewhere: Error {}

    @Test("If a small window has room only for the status, there are no labels")
    func noRoom() throws {
        // The window fills its display.
        let window = DesktopRect(x: 0, y: 0, width: 256, height: 150)
        let displays = DisplaySnapshot(generation: 11, displays: [
            DisplayDescriptor(id: 1, frame: window),
        ])
        let stage = RuntimeStage(displays: displays)
        try stage.openQuickMode(.init(count: 2, window: window), in: ManualWindow(frame: window, on: displays))
        // There is no room for the letters of the areas either, so the status does not offer them.
        #expect(stage.labels.isEmpty && stage.quickStatus
            == "Quick Mode · Not enough room for labels · Return for the grid · Escape to close")
    }

    @Test("The label of a low list row stays small when it is chosen, and stays where it is")
    func lowRow() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        search.end(.complete(QuickModeCatalogRequest(
            sessionGeneration: search.session, requestGeneration: 1, scope: ManualWindow.frame, candidates: [
                TargetCandidate(
                    token: TargetCandidateToken(requestGeneration: 1, ordinal: 0), role: .selectableItem,
                    frame: DesktopRect(x: 180, y: 200, width: 200, height: 20)),
            ])))
        let label = try #require(stage.frame?.quickMode?.hints.first)
        #expect(label.size == .small)
        stage.tap("A")
        let chosen = try #require(stage.frame?.quickMode?.hints.first)
        #expect(chosen.selected && chosen.size == .small && chosen.position == label.position)
    }

    // MARK: Only one search

    @Test("Pressed again before the window is found, the shortcut begins a new search, and the first one opens nothing",
          arguments: [true, false])
    func secondPress(firstAnswerComesFirst: Bool) throws {
        let stage = RuntimeStage()
        for _ in 0..<2 {
            stage.press("Space", [.control, .shift, .command])
            stage.release("Space")
        }
        let searches = stage.windows.all
        try #require(searches.count == 2 && searches[0].isCancelled && searches[1].isRunning)
        if !firstAnswerComesFirst { searches[1].find() }
        let frame = stage.frame
        #expect(!searches[0].find().isCurrent && stage.frame == frame)
        if firstAnswerComesFirst { searches[1].find() }
        #expect(stage.frame?.quickMode != nil && stage.controls.searches.count == 1)
    }

    @Test("Escape ends the search for the window. The release of the shortcut still stays with Arpino")
    func escape() throws {
        let stage = RuntimeStage()
        #expect(stage.press("Space", [.control, .shift, .command]) == .consume)
        #expect(stage.press("Escape") == .consume)
        #expect(stage.release("Space") == .consume && stage.release("Escape") == .consume)
        let search = try stage.windows.latest()
        #expect(search.isCancelled && !search.find().isCurrent)
        stage.expectAtRest()
    }

    @Test("The shortcut of the grid ends the search for the window, and the grid opens")
    func gridInstead() throws {
        let stage = RuntimeStage()
        stage.press("Space", [.control, .shift, .command])
        stage.release("Space")
        let search = try stage.windows.latest()
        stage.openGrid()
        let frame = stage.frame
        #expect(search.isCancelled && frame?.geometry.scope == .display)
        #expect(!search.find().isCurrent && stage.frame == frame)
    }

    @Test("If a password begins right before that grid opens, nothing is open, and new settings count at once")
    func passwordInsteadOfTheGrid() throws {
        let stage = RuntimeStage()
        stage.press("Space", [.control, .shift, .command])
        stage.release("Space")
        let search = try stage.windows.latest()
        stage.beforePointerRead.once { [secureTypingIsOn = stage.secureTypingIsOn] in secureTypingIsOn.value = true }
        #expect(stage.press("Space", [.shift, .command]) == .consume && search.isCancelled && stage.frame == nil)
        #expect(stage.runtime.adoptEnvironmentIfIdle(stage.environment.with(\.configurationGeneration, 8)))
    }

    @Test("What the search of a closed Quick Mode finds does not touch the next one")
    func lateAnswer() throws {
        let stage = RuntimeStage(), old = try stage.beginQuickMode()
        stage.tap("Escape")
        #expect(stage.controls.endedSessions == [old.session])
        try stage.openQuickMode(.init(count: 2))
        let frame = stage.frame
        try old.find(.init(count: 5))
        #expect(stage.frame == frame)
    }

    @Test("An answer with the controls of another search gives no labels")
    func otherSearch() throws {
        let stage = RuntimeStage(), old = try stage.beginQuickMode()
        stage.tap("Escape")
        let controls = try ManualControlSearches.Controls.oneButton.request(for: old)
        try stage.beginQuickMode().end(.complete(controls))
        #expect(stage.labels.isEmpty && stage.quickStatus.contains("Couldn't label the controls"))
    }

    @Test("Only the first answer of a search counts", arguments: [false, true])
    func secondAnswer(controlIsChecked: Bool) throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        try search.find()
        stage.tap("A")
        if controlIsChecked { stage.tap("Return") }
        let frame = stage.frame
        search.end(.incomplete)
        try search.find(.init(count: 2))
        #expect(stage.frame == frame && stage.chosenLabel == "A")
    }

    // MARK: Nothing to label

    @Test("If there is nothing to label, the status says why, and the confirm key opens the window's grid", arguments: [
        (RuntimeQuickModeDiscovery.empty, "No controls found"), (.noLabelableControls, "All controls are covered"),
        (.incomplete, "Couldn't check the whole window"),
    ])
    func nothing(answer: RuntimeQuickModeDiscovery, reason: String) throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode().end(answer)
        #expect(stage.quickStatus
            == "Quick Mode · \(reason) · Return for the grid · Tab to choose an area · Escape to close")
        #expect(stage.frame?.quickMode?.statusText(showingHints: false) == "Quick Mode · \(reason)")

        #expect(stage.press("Return") == .consume)
        #expect(stage.frame == nil && stage.windows.all.count == 2)
        #expect(stage.release("Return") == .consume)
        let window = try stage.windows.latest().find()
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry == window.geometry)
        #expect(stage.controls.searches.count == 1 && stage.pointer.requests.isEmpty)
    }

    @Test("The status names the confirm key of the settings, and only that key opens the grid")
    func otherConfirmKey() throws {
        let stage = RuntimeStage(try .testing(["actions.confirm": "Quote"]))
        try stage.beginQuickMode().end(.incomplete)
        #expect(stage.quickStatus.contains(" · ' for the grid · "))
        stage.tap("Space", "Z", "X", "Return")
        #expect(stage.windows.all.count == 1)
        stage.tap("Quote")
        #expect(stage.windows.all.count == 2)
    }

    @Test("The letters right after the confirm key count in the grid")
    func lettersOfTheGrid() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode().end(.empty)
        stage.press("Return")
        stage.press("A")
        stage.release("Return")
        stage.release("A")
        try stage.windows.latest().find()
        #expect(stage.frame?.stage == .rowSelected && stage.pointer.requests.isEmpty)
    }

    @Test("If the window has changed and Arpino has not heard of it yet, the confirm key opens no grid")
    func changedWindow() throws {
        let stage = RuntimeStage(), window = ManualWindow()
        try stage.beginQuickMode(in: window).end(.incomplete)
        window.change()
        stage.tap("Return")
        #expect(stage.windows.all.count == 1)
    }

    @Test("Tab during the search for the window opens the areas as soon as it is found")
    func earlyTab() throws {
        let stage = RuntimeStage()
        stage.open(.quick)
        stage.tap("Tab")
        #expect(stage.frame == nil)
        try stage.windows.latest().find()
        #expect(stage.quickStatus.contains("area") && stage.labels.count == 16)
    }

    @Test("What comes late from Quick Mode does not touch the grid that opened instead")
    func lateAnswerAfterTheGrid() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        search.end(.incomplete)
        stage.tap("Return")
        let window = try stage.windows.latest().find(), frame = stage.frame
        try search.find()
        stage.windows.all[0].reportChange()
        #expect(window.isCurrent && stage.frame == frame)
    }
}
