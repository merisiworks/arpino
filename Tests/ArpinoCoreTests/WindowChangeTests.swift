import Foundation
import Testing
@testable import ArpinoCore

/// Quick Mode and the grid of the front window belong to one window. If that window moves, or if another one comes to
/// the front, the mode goes along and opens there.
@Suite("Going along with the front window")
struct WindowChangeTests {
    /// The two modes that belong to the front window.
    enum Mode: CaseIterable {
        case quickMode, grid

        func open(on stage: RuntimeStage, in window: ManualWindow = ManualWindow()) throws {
            switch self {
            case .quickMode: try stage.openQuickMode(.window(window), in: window)
            case .grid: try stage.openWindowGrid(in: window)
            }
        }

        /// Asks for the mode. The front window is still searched.
        func begin(on stage: RuntimeStage) {
            if self == .quickMode { return stage.open(.quick) }
            stage.openGrid()
            stage.openGrid()
        }

        /// The key S was the first one that counted.
        func hasChosenS(on stage: RuntimeStage) -> Bool {
            self == .grid ? stage.frame?.stage == .rowSelected : stage.chosenLabel == "S"
        }

        /// The search for the window that is in front now ends with this one, and in Quick Mode also the search for its
        /// controls.
        func find(_ window: ManualWindow, on stage: RuntimeStage) throws {
            try stage.windows.latest().find(window)
            if self == .quickMode { try stage.controls.latest().find(.window(window)) }
            stage.settle()
        }

        /// What the overlay shows if the person opens the mode in such a window and does nothing else.
        func opening(in window: ManualWindow) throws -> Contents {
            let stage = RuntimeStage()
            try open(on: stage, in: ManualWindow(frame: window.geometry.targetFrame))
            return try #require(Contents(stage.frame))
        }
    }

    /// Everything that a frame shows, without the numbers that differ from one opening to the next.
    struct Contents: Equatable {
        let geometry: OverlayGeometry
        let content: OverlayFrame.Content
        let hints: [OverlayQuickHint]?
        let status: String

        init?(_ frame: OverlayFrame?) {
            guard let frame else { return nil }
            geometry = frame.geometry
            content = frame.content
            hints = frame.quickMode?.hints
            status = frame.quickMode?.statusText ?? frame.statusText
        }
    }

    private let next = ManualWindow(frame: DesktopRect(x: 400, y: 200, width: 900, height: 600))

    // MARK: Another window

    /// How the runtime learns that the window in front is not the one that it has found.
    enum Change: CaseIterable {
        case beforeTheSearch, duringTheSearch, noticedByTheSearch, controlsOfAnotherWindow, afterTheLabels
        case withoutLabels
    }

    @Test("However Arpino learns of another front window, Quick Mode opens there, and a click goes there",
          arguments: Change.allCases)
    func quickMode(change: Change) throws {
        let stage = RuntimeStage(), window = ManualWindow()
        if change == .beforeTheSearch { window.change() }
        stage.open(.quick)
        let search = try stage.windows.latest()
        search.find(window)
        let controls = stage.controls.searches.last
        switch change {
        case .beforeTheSearch: #expect(controls == nil)
        case .duringTheSearch: search.reportChange()
        case .noticedByTheSearch: controls?.end(.windowChanged)
        case .controlsOfAnotherWindow: try controls?.find(.window(next))
        case .afterTheLabels:
            try controls?.find()
            search.reportChange()
        case .withoutLabels:
            controls?.end(.empty)
            search.reportChange()
        }
        #expect(stage.windows.all.count == 2 && search.isCancelled && !window.isCurrent)
        #expect(stage.controls.endedSessions == [controls?.session].compactMap(\.self))

        try Mode.quickMode.find(next, on: stage)
        let frame = stage.frame
        #expect(try Contents(frame) == Mode.quickMode.opening(in: next))
        // What comes late from the first window changes nothing.
        try controls?.find(.init(count: 3))
        search.reportChange()
        #expect(stage.frame == frame)
        stage.advance(by: .milliseconds(400))
        stage.tap("S", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 575, y: 298)))
        stage.expectAtRest()
    }

    @Test("The mode opens there as if the person had just asked for it. What was typed or chosen before is gone",
          arguments: [
              (Mode.quickMode, "A"), (.quickMode, "PageDown"), (.quickMode, "B"), (.quickMode, "Tab"),
              (.quickMode, "Tab A"),
              (.grid, ""), (.grid, "A"), (.grid, "A A"), (.grid, "PageDown V"),
          ])
    func forgotten(mode: Mode, keys: String) throws {
        let stage = RuntimeStage()
        try mode.open(on: stage)
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        try stage.windows.latest().reportChange()
        try mode.find(next, on: stage)
        #expect(try Contents(stage.frame) == mode.opening(in: next))
    }

    @Test("A key that comes before Arpino has heard of the change waits, and does nothing", arguments: [
        (Mode.quickMode, "A"), (.quickMode, "PageDown"), (.grid, "A"), (.grid, "PageDown"),
    ])
    func keyBeforeTheReport(mode: Mode, key: String) throws {
        let stage = RuntimeStage(), window = ManualWindow()
        try mode.open(on: stage, in: window)
        let frame = stage.frame
        window.change()
        stage.tap(key)
        #expect(stage.windows.all.count == 1 && stage.frame == frame)
        try stage.windows.latest().reportChange()
        #expect(stage.windows.all.count == 2 && stage.frame == nil)
        try mode.find(next, on: stage)
        #expect(try Contents(stage.frame) == mode.opening(in: next) && stage.pointer.requests.isEmpty)
    }

    /// No key asks for this frame. It would show that W, A, S and D nudge from now on.
    @Test("If Arpino has not heard of the change yet, the next frame finds it")
    func frameBeforeTheReport() throws {
        let stage = RuntimeStage(try .testing(["nudge.wasd": true])), window = ManualWindow()
        try stage.openWindowGrid(in: window)
        stage.tap("A")
        stage.press("Space")
        window.change()
        stage.advance(by: .milliseconds(180) - .nanoseconds(1))
        #expect(stage.frame != nil)
        stage.advance(by: .nanoseconds(1))
        #expect(stage.frame == nil && stage.status == .modeClosed(.clickCancelledByWindowChange))
    }

    @Test("If the window only moves or grows, the mode follows it in the same way", arguments: Mode.allCases)
    func sameWindow(mode: Mode) throws {
        let stage = RuntimeStage()
        try mode.open(on: stage)
        for step in 1...50 {
            let window = ManualWindow(frame: DesktopRect(x: 100 + Double(step), y: 100, width: 720, height: 450))
            stage.advance(by: .milliseconds(100))
            try stage.windows.latest().reportChange()
            try mode.find(window, on: stage)
            #expect(try Contents(stage.frame) == mode.opening(in: window))
        }
    }

    // MARK: Until it is found

    @Test("Until the next window is found, the overlay is gone, the keys stay with Arpino, and Escape ends it all",
          arguments: Mode.allCases)
    func untilTheNextWindow(mode: Mode) throws {
        let stage = RuntimeStage()
        try mode.open(on: stage)
        try stage.windows.latest().reportChange()
        #expect(stage.frame == nil)
        for key in ["S", "Escape"] { #expect(stage.press(key) == .consume && stage.release(key) == .consume) }
        #expect(try stage.windows.latest().isCancelled)
        stage.expectAtRest()
    }

    @Test("If the controls are still loading, the overlay goes on saying so", arguments: [true, false], [true, false])
    func loading(usesTheApp: Bool, nextIsGoneToo: Bool) throws {
        let stage = RuntimeStage(), gone = ManualWindow()
        try stage.beginQuickMode()
        let frame = stage.frame
        // A shortcut of the app is not meant for the mode.
        if usesTheApp { #expect(stage.press("P", [.command]) == .passThrough && stage.release("P") == .passThrough) }
        try stage.windows.latest().reportChange()
        #expect(frame != nil && stage.frame == frame)
        if nextIsGoneToo {
            gone.change()
            try stage.windows.latest().find(gone)
            #expect(stage.frame == frame)
        }
        try Mode.quickMode.find(next, on: stage)
        #expect(try Contents(stage.frame) == Mode.quickMode.opening(in: next))
        // No label had been on screen before, so this key is meant for a new one.
        stage.tap("S")
        #expect(stage.chosenLabel == "S")
    }

    @Test("If no other window can have the mode, it closes, and the menu says why", arguments: Mode.allCases, [
        RuntimeWindowFailure.unavailable, .spanningDisplays,
    ])
    func noOtherWindow(mode: Mode, reason: RuntimeWindowFailure) throws {
        let stage = RuntimeStage()
        try mode.open(on: stage)
        try stage.windows.latest().reportChange()
        try stage.windows.latest().fail(reason)
        #expect(stage.status == .modeClosed(.window(reason)))
        stage.expectAtRest()
    }

    @Test("If the window goes on changing for two seconds, and nothing could be typed in the mode, it gives up",
          arguments: [nil, [], ["Tab", "A"], ["Tab", "A", "Delete"]])
    func endlessChange(after keys: [String]?) throws {
        let stage = RuntimeStage()
        if let keys {
            // The person has used the mode for a while. The time begins with the first change.
            try stage.openQuickMode()
            stage.advance(by: .seconds(10))
            for key in keys { stage.tap(key) }
            try stage.windows.latest().reportChange()
        } else {
            stage.open(.quick)
        }
        let before = stage.windows.all.count
        for _ in 0..<20 {
            #expect(stage.status != .modeClosed(.window(.unavailable)))
            try stage.windows.latest().find()
            stage.advance(by: .milliseconds(100))
            try stage.windows.latest().reportChange()
        }
        #expect(stage.windows.all.count - before == 19 && stage.status == .modeClosed(.window(.unavailable)))
        stage.expectAtRest()
    }

    @Test("The app in front has two seconds in all to name a window that stays")
    func noAnswer() throws {
        let stage = RuntimeStage()
        stage.open(.quick)
        stage.advance(by: .milliseconds(700))
        try stage.windows.latest().find()
        try stage.windows.latest().reportChange()
        #expect(stage.windows.all.map(\.time) == [.seconds(2), .milliseconds(1_300)])
        stage.advance(by: .milliseconds(1_299))
        #expect(try stage.windows.latest().isRunning)
        stage.advance(by: .milliseconds(1))
        #expect(stage.status == .modeClosed(.window(.unavailable)))
        stage.expectAtRest()
    }

    // MARK: Keys that come too late

    @Test("Right after the change, keys can still be meant for the old window. They count again after a pause",
          arguments: Mode.allCases)
    func lateKeys(mode: Mode) throws {
        let stage = RuntimeStage()
        try mode.open(on: stage)
        stage.tap("A")
        try stage.windows.latest().reportChange()
        // Before the next window is found, after that, and in the middle of fast typing.
        stage.tap("S", "D")
        try mode.find(next, on: stage)
        let opening = try mode.opening(in: next)
        for wait in [0, 399, 200, 399] {
            stage.advance(by: .milliseconds(wait))
            #expect(stage.press("S") == .consume && stage.send(.repeated("S")) == .consume)
            #expect(stage.release("S") == .consume)
            stage.tap("Space", "Tab", "M", "U", "ArrowRight")
            #expect(Contents(stage.frame) == opening, "after \(wait) ms")
        }
        stage.advance(by: .milliseconds(400))
        stage.tap("S")
        #expect(mode.hasChosenS(on: stage) && stage.pointer.requests.isEmpty)
    }

    @Test("A key after the pause waits for the next window like any other")
    func keyDuringTheSearch() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid()
        try stage.windows.latest().reportChange()
        stage.tap("D")
        stage.advance(by: .milliseconds(400))
        stage.tap("A", "S")
        try stage.windows.latest().find(next)
        #expect(stage.frame?.stage == .cellSelected)
        let expected = RuntimeStage()
        try expected.openWindowGrid(in: ManualWindow(frame: next.geometry.targetFrame))
        expected.tap("A", "S")
        #expect(Contents(stage.frame) == Contents(expected.frame))
    }

    @Test("Escape, the keys that open a mode and the shortcuts of the app in front count at once",
          arguments: Mode.allCases)
    func otherKeys(mode: Mode) throws {
        let stage = RuntimeStage()
        for _ in 0..<2 {
            try mode.open(on: stage)
            try stage.windows.latest().reportChange()
            try mode.find(next, on: stage)
            #expect(stage.press("P", [.command]) == .passThrough && stage.release("P") == .passThrough)
            #expect(stage.status == .modeOpen)
            stage.tap("Escape")
            stage.expectAtRest()
        }
        try mode.open(on: stage)
        try stage.windows.latest().reportChange()
        try mode.find(next, on: stage)
        // The grid of the front window changes to the one of the display. A letter can still be meant for the window.
        stage.openGrid()
        let grid = stage.frame
        #expect(grid?.geometry.scope == .display)
        stage.tap("A", "Y")
        #expect(stage.frame == grid)
        stage.advance(by: .milliseconds(400))
        stage.tap("A", "Y")
        #expect(stage.frame?.stage == .cellSelected)
    }

    @Test("Keys that were typed before any window was found are forgotten too if the found one is gone again")
    func keysForAWindowThatIsGone() throws {
        let stage = RuntimeStage(), first = ManualWindow()
        stage.openGrid()
        stage.openGrid()
        // Where these keys would click is somewhere else in each window.
        stage.tap("A", "Space")
        first.change()
        try stage.windows.latest().find(first)
        stage.tap("S", "Space")
        try Mode.grid.find(next, on: stage)
        #expect(try Contents(stage.frame) == Mode.grid.opening(in: next) && stage.pointer.requests.isEmpty)
    }

    /// The keys count as soon as the window is found, and that is a moment before the overlay shows anything.
    @Test("What was typed ahead is also forgotten if the window changes right after it was found", arguments: [
        (Mode.grid, "A S"), (.grid, "A S Tab M"), (.grid, "PageDown"), (.quickMode, "Tab A"), (.quickMode, "B"),
    ])
    func changeBeforeTheFirstPicture(mode: Mode, keys: String) throws {
        let stage = RuntimeStage()
        mode.begin(on: stage)
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        stage.holdFrames()
        try stage.windows.latest().find()
        try stage.windows.latest().reportChange()
        stage.tap("S", "Space")
        stage.showFrames()
        try mode.find(next, on: stage)
        #expect(try Contents(stage.frame) == mode.opening(in: next) && stage.pointer.requests.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("S")
        #expect(mode.hasChosenS(on: stage))
    }

    /// How another window can come to the front while the window is still searched.
    enum Replacement: CaseIterable {
        /// The search has seen a first window before the one that it has found.
        case seenByTheSearch
        /// macOS says that another app is in front.
        case otherApp
    }

    @Test("What was typed before another window came to the front does not count there. Without that, each key counts",
          arguments: Mode.allCases, Replacement.allCases)
    func replacedDuringTheSearch(mode: Mode, replacement: Replacement) throws {
        for isTyped in [true, false] {
            let stage = RuntimeStage()
            mode.begin(on: stage)
            if isTyped { stage.tap("A") }
            if replacement == .otherApp { stage.runtime.applicationFocusChanged() }
            if isTyped { stage.tap("Space") }
            try mode.find(
                ManualWindow(frame: next.geometry.targetFrame, isReplacement: replacement == .seenByTheSearch),
                on: stage)
            #expect(try Contents(stage.frame) == mode.opening(in: next) && stage.pointer.requests.isEmpty)
            // Somebody who types without looking has not seen that.
            stage.tap("S")
            #expect(mode.hasChosenS(on: stage) != isTyped)
            guard isTyped else { continue }
            stage.advance(by: .milliseconds(400))
            stage.tap("S")
            #expect(mode.hasChosenS(on: stage))
        }
    }

    @Test("If the window changes while a name is typed, the search goes on in the next one, but without text",
          arguments: [true, false])
    func searchInAWindowThatIsGone(labelsAreThere: Bool) throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        if labelsAreThere { try search.find(.named) }
        stage.tap("Slash", "Slash", "E")
        // The next window can also be gone before it is found.
        for _ in 0..<2 { try stage.windows.latest().reportChange() }
        try Mode.quickMode.find(next, on: stage)
        stage.tap("X", "Space")
        #expect(stage.quickStatus.contains("Type the whole name") && stage.controls.checks.isEmpty)
        // No letter of the name is a label, also not after a pause. A would be one.
        stage.advance(by: .milliseconds(400))
        stage.tap("A")
        #expect(stage.chosenLabel == nil && stage.quickStatus.contains("Exact name a ·"))
    }

    /// Without the search, M would open Free Mode, and the app in front would get the I.
    @Test("After a pause, the person can type the name again although the next window is not found yet")
    func nameBeforeTheNextWindow() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E")
        try stage.windows.latest().reportChange()
        stage.advance(by: .milliseconds(400))
        for key in ["M", "I"] { #expect(stage.press(key) == .consume && stage.release(key) == .consume) }
        try Mode.quickMode.find(next, on: stage)
        #expect(stage.quickStatus.contains("Search mi ·"))
    }

    /// The time can pass while Arpino looks for the reason of the change.
    @Test("If the two seconds are over just when the window changes, the mode closes")
    func endOfTheTime() throws {
        let stage = RuntimeStage()
        stage.open(.quick)
        try stage.windows.latest().find()
        stage.clock.update { $0 += WindowSearch.longestWait }
        try stage.windows.latest().reportChange()
        #expect(stage.windows.all.count == 1 && stage.status == .modeClosed(.window(.unavailable)))
        stage.expectAtRest()
    }

    // MARK: Clicks

    @Test("If the window changes because of a click, the click is completed, and nothing says that it was canceled",
          arguments: Mode.allCases, [FakePointer.Moment.checked, .posted, .submitted])
    func changeByTheClick(mode: Mode, moment: FakePointer.Moment) throws {
        let stage = RuntimeStage(), window = ManualWindow()
        try mode.open(on: stage, in: window)
        let search = try stage.windows.latest()
        stage.pointer.once(moment, of: \.primitive.isPress) {
            window.change()
            search.reportChange()
        }
        try click(mode, on: stage)
        #expect(stage.pointer.primitives == .click(at: mode.spot))
        #expect(stage.statuses.last == .ready && !stage.statuses.contains(.modeClosed(.clickCancelledByWindowChange)))
        stage.expectAtRest()
    }

    @Test("If it changes right before the button goes down, nothing is clicked, and the menu says why",
          arguments: Mode.allCases, [true, false])
    func changeBeforeTheClick(mode: Mode, isReported: Bool) throws {
        let stage = RuntimeStage(), window = ManualWindow()
        try mode.open(on: stage, in: window)
        let search = try stage.windows.latest()
        stage.pointer.once(.preparing, of: \.primitive.isPress) {
            window.change()
            if isReported { search.reportChange() }
        }
        try click(mode, on: stage)
        #expect(stage.pointer.primitives == [.move(to: mode.spot)])
        #expect(stage.status == .modeClosed(.clickCancelledByWindowChange))
        stage.expectAtRest()
    }

    @Test("A click key that is still down has asked for a click too. The mode closes, and its release does nothing",
          arguments: Mode.allCases)
    func clickKeyIsDown(mode: Mode) throws {
        let stage = RuntimeStage()
        try mode.open(on: stage)
        stage.tap("A")
        stage.press("Space")
        try stage.windows.latest().reportChange()
        #expect(stage.frame == nil && stage.status == .modeClosed(.clickCancelledByWindowChange))
        #expect(stage.release("Space") == .consume && stage.pointer.requests.isEmpty)
        stage.expectAtRest()
    }

    @Test("If the click on a checkbox changes the window while more shall follow, new labels appear",
          arguments: [FakePointer.Moment.posted, .submitted])
    func changeByACheckbox(moment: FakePointer.Moment) throws {
        let stage = RuntimeStage(), window = ManualWindow()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .checkBox]), in: window)
        stage.tap("B", "A")
        let search = try stage.windows.latest()
        stage.pointer.once(moment, of: \.primitive.isRelease) {
            window.change()
            search.reportChange()
        }
        stage.tap("Space")
        // These keys were typed ahead: one click on the next checkbox, and one in Free Mode.
        stage.tap("S", "Space", "M")
        stage.press("Space")
        try stage.confirmControl()
        stage.release("Space")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 198)) && stage.windows.all.count == 2)
        try Mode.quickMode.find(next, on: stage)
        #expect(try Contents(stage.frame) == Mode.quickMode.opening(in: next))
        stage.advance(by: .seconds(1))
        #expect(stage.pointer.requests.count == 1)
    }

    // MARK: Guided

    /// The grid of a window. Guided has found the only control in the cell of A and A, and its app has confirmed it.
    private func goingToTheOnlyControl(in window: ManualWindow) throws -> RuntimeStage {
        let stage = RuntimeStage(isGuided: true)
        stage.guided.holdCellSearches()
        try stage.openWindowGrid(in: window)
        stage.tap("A", "A")
        try stage.guided.latest().find(DesktopRect(x: 110, y: 104, width: 20, height: 20), at: button)
        stage.settle()
        return stage
    }

    private let button = DesktopPoint(x: 120, y: 114)

    /// The key goes to the app in front.
    @Test("If the window changes while the pointer goes to the only control by itself, the grid goes along at once",
          arguments: [true, false], [true, false])
    func changeDuringTheMove(hasMoved: Bool, aKeyFollows: Bool) throws {
        let window = ManualWindow(), stage = try goingToTheOnlyControl(in: window), search = try stage.windows.latest()
        let change = { @Sendable in
            window.change()
            search.reportChange()
            // The end of the move is still to come.
            #expect(stage.windows.all.count == 2 && stage.frame == nil)
            if aKeyFollows { stage.meanwhile(.down("F5")) }
        }
        // Before the move, the app is asked whether the control is still there.
        if hasMoved { stage.pointer.once(.posted, change) } else { change() }
        try stage.confirmSuggestion()
        #expect(stage.pointer.primitives == (hasMoved ? [.move(to: button)] : []) && stage.frame == nil)
        try Mode.grid.find(next, on: stage)
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry == next.geometry)
        stage.advance(by: .milliseconds(400))
        stage.tap("A")
        #expect(stage.frame?.stage == .rowSelected)
    }

    @Test("If this move is refused, no click is lost. The small grid goes on, or the grid goes along",
          arguments: [true, false])
    func refusedMove(windowHasChanged: Bool) throws {
        let window = ManualWindow(), stage = try goingToTheOnlyControl(in: window)
        if windowHasChanged {
            window.change()
            try stage.confirmSuggestion()
        } else {
            stage.guided.checks.last?.end(.hasChanged)
            stage.settle()
        }
        if windowHasChanged { try Mode.grid.find(next, on: stage) }
        #expect(stage.frame?.content == .grid(windowHasChanged ? .fullGrid : .cellSelected))
        #expect(stage.frame?.guidance == nil && stage.status == .modeOpen && stage.pointer.requests.isEmpty)
    }

    // MARK: Helpers

    /// Chooses the first control or the spot of A, A and A, and clicks it.
    private func click(_ mode: Mode, on stage: RuntimeStage) throws {
        switch mode {
        case .quickMode:
            stage.tap("A", "Space")
            try stage.confirmControl()
        case .grid:
            stage.tap("A", "A", "A")
        }
    }
}

private extension WindowChangeTests.Mode {
    /// Where `click` clicks in the first window.
    var spot: DesktopPoint {
        self == .quickMode ? DesktopPoint(x: 185, y: 198) : DesktopPoint(x: 111, y: 107)
    }
}

private extension ManualControlSearches.Controls {
    /// Two controls with names. The first one is a checkbox.
    static func window(_ window: ManualWindow) -> Self {
        Self(count: 2, roles: [.checkBox, .button], names: ["Bold", "Save"], window: window.geometry.targetFrame)
    }
}
