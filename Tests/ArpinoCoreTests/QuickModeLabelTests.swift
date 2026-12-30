import Foundation
import Testing
@testable import ArpinoCore

/// The person types the label of a control. That only chooses the control. `LabelClickTests` clicks it.
@Suite("Typing a label in Quick Mode")
struct QuickModeLabelTests {
    // MARK: Letters

    @Test("Each letter leaves only the labels that begin with it, and those stay where they are")
    func typing() throws {
        let stage = RuntimeStage()
        // Sixteen keys are too few for 17 controls, so the last two labels have two letters.
        try stage.openQuickMode(.init(count: 17))
        let all = try #require(stage.frame?.quickMode?.hints)
        #expect(all.suffix(3).map(\.text) == ["T", "YA", "YS"])
        stage.tap("Y")
        #expect(stage.frame?.quickMode?.hints == Array(all.suffix(2)) && stage.chosenLabel == nil)
        stage.tap("S")
        #expect(stage.labels == ["YS"] && stage.chosenLabel == "YS")
        #expect(stage.frame?.quickMode?.hints.first?.position == all.last?.position)
        stage.tap("Delete", "Delete")
        #expect(stage.frame?.quickMode?.hints == all)
    }

    @Test("The labels use the keys that the settings give to the grid")
    func gridKeys() throws {
        let stage = RuntimeStage(.testing.with(\.gridKeys, GridKeyMatrixTests.own))
        try stage.openQuickMode(.init(count: 3))
        #expect(stage.labels == ["G", "O", "N"])
        stage.tap("O")
        #expect(stage.chosenLabel == "O")
        // A is no key of this grid.
        stage.tap("A")
        #expect(stage.chosenLabel == "O")
    }

    @Test("Without a chosen label, no key clicks", arguments: ["", "Y", "A S"])
    func nothingChosen(typed: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 17))
        for key in typed.split(separator: " ") { stage.tap(String(key)) }
        let frame = stage.frame
        #expect(stage.chosenLabel == nil)
        stage.tap("Space", "Return", "Z", "X")
        #expect(stage.frame == frame && stage.controls.checks.isEmpty)
    }

    // MARK: Keys that are faster than the overlay

    /// When a letter comes too early.
    enum EarlyMoment: CaseIterable { case whileTheControlsLoad, beforeTheOverlay, afterAScroll }

    /// With 17 controls, S and YS are both labels.
    @Test("A letter that comes before the labels are on screen chooses none, and neither do the ones right after it",
          arguments: EarlyMoment.allCases)
    func beforeTheLabels(moment: EarlyMoment) throws {
        let stage = RuntimeStage(), controls = ManualControlSearches.Controls(count: 17)
        try stage.beginQuickMode()
        switch moment {
        case .whileTheControlsLoad:
            stage.tap("Y")
            try stage.controls.latest().find(controls)
        case .beforeTheOverlay:
            stage.holdFrames()
            try stage.controls.latest().find(controls)
            stage.tap("Y")
            stage.showFrames()
        case .afterAScroll:
            try stage.controls.latest().find(controls)
            stage.runtime.pageScrolled()
            // What was typed for the labels before the scroll is over by now.
            stage.advance(by: .milliseconds(420))
            stage.tap("Y")
            try stage.controls.latest().find(controls)
        }
        #expect(stage.labels.count == 17)
        for wait in [0, 399] {
            stage.advance(by: .milliseconds(wait))
            stage.tap("S", "Space")
            #expect(stage.labels.count == 17 && stage.chosenLabel == nil && stage.controls.checks.isEmpty)
        }
        stage.advance(by: .milliseconds(400))
        stage.tap("Y", "S", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 318)))
        stage.expectAtRest()
    }

    @Test("After that, every key counts before the overlay follows. Only the click itself waits for it", arguments: [
        (["Space"], .click()), (["PageDown", "V", "Return"], .click(.secondary, count: 2)), (["Z"], .click(count: 2)),
        // A move has no button and no count, so these two keys change nothing until the click is back.
        (["PageUp", "PageDown", "V", "PageUp", "Return"], .click()),
    ] as [([String], [PointerEffectPrimitive])])
    func fastTyping(keys: [String], click: [PointerEffectPrimitive]) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 17))
        stage.holdFrames()
        stage.tap("Y", "A", "Delete", "S")
        #expect(stage.chosenLabel == "YS")
        for key in keys { stage.tap(key) }
        #expect(stage.controls.checks.isEmpty)
        // Now it is too late for another label.
        stage.tap("Delete", "A")
        #expect(stage.chosenLabel == "YS")
        stage.showFrames()
        #expect(stage.controls.checks.map(\.control.labelText) == ["YS"])
        try stage.confirmControl()
        #expect(Array(stage.pointer.primitives.dropFirst()) == click)
        stage.expectAtRest()
    }

    // MARK: Without a place for a label

    /// The labels that the colors would have with enough room.
    private static let allHints = try! quickCatalog(quickColors).hints

    private func showColors(on stage: RuntimeStage) throws {
        let search = try stage.beginQuickMode()
        search.end(.complete(quickRequest(quickColors, session: search.session, scope: ManualWindow.frame)))
    }

    @Test("A control without a clear place for its label has none. The status says so, and the other labels work")
    func missingPlaces() throws {
        let stage = RuntimeStage()
        try showColors(on: stage)
        #expect(stage.labels.count > 32 && stage.labels.count < 64)
        #expect(stage.quickStatus.contains("Some controls have no label"))

        let label = try #require(stage.frame?.quickMode?.hints.last)
        let color = try #require(Self.allHints.first { $0.labelText == label.text })
        for key in color.labelTokens { stage.tap(key) }
        #expect(stage.frame?.quickMode?.hints.map(\.position) == [label.position] && stage.chosenLabel == label.text)
        stage.tap("Space")
        #expect(stage.controls.checks.map(\.control.candidate) == [color.candidate])
        try stage.confirmControl()
        stage.expectAtRest()
    }

    @Test("The keys of a missing label choose nothing")
    func keysOfAMissingLabel() throws {
        let stage = RuntimeStage()
        try showColors(on: stage)
        let labels = stage.labels
        let missing = try #require(Self.allHints.first { !labels.contains($0.labelText) })
        for key in missing.labelTokens { stage.tap(key) }
        #expect(stage.labels.isEmpty && stage.quickStatus.contains("No matches · Delete to correct"))
        stage.tap("Space")
        #expect(stage.controls.checks.isEmpty)
    }
}
