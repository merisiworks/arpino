import Testing
@testable import ArpinoCore

/// Tab divides the window into 16 areas, one for each key of the grid. In one of them there are fewer controls, so
/// their labels are shorter.
@Suite("Quick Mode in a part of the window")
struct QuickModeAreaTests {
    private let areaLabels = ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "Q", "W", "E", "R", "T", "Y"]
    /// The area of H: the second of four columns and the second of four rows of the window.
    private let areaOfH = DesktopRect(x: 280, y: 212.5, width: 180, height: 112.5)

    @Test("Tab shows the areas, also before the controls are found, and a letter searches in one of them",
          arguments: [false, true])
    func area(controlsAreFound: Bool) throws {
        let stage = RuntimeStage(), first = try stage.beginQuickMode()
        if controlsAreFound { try first.find() }
        stage.tap("Tab")
        #expect(stage.labels == areaLabels && stage.chosenLabel == nil)
        #expect(stage.quickStatus == "Choose an area · Type its key · Delete to go back")
        #expect(stage.frame?.quickMode?.showsAreas == true)
        #expect(stage.controls.searches.count == 1 && stage.controls.endedSessions == [first.session])

        stage.tap("H")
        let search = try stage.controls.latest()
        #expect(search.area == areaOfH && stage.labels.isEmpty)
        try search.find()
        #expect(stage.labels == ["A"] && stage.frame?.quickMode?.showsAreas == false)
        #expect(stage.quickStatus.contains("Delete for the whole window"))
        #expect(!stage.quickStatus.contains("Tab to choose an area"))
        stage.tap("A", "Space")
        try stage.confirmControl()
        // The middle of the first control that `Controls` puts into the area.
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 365, y: 311)))
    }

    @Test("Delete goes back to the whole window, but first it takes back what is typed")
    func back() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2))
        stage.tap("Tab", "H")
        try stage.controls.latest().find()
        stage.tap("A", "Delete")
        #expect(stage.controls.searches.count == 2)
        stage.tap("Delete")
        #expect(stage.controls.searches.map(\.area) == [nil, areaOfH, nil])
        try stage.controls.latest().find(.init(count: 2))
        #expect(stage.labels == ["A", "S"])
        stage.tap("Delete")
        #expect(stage.controls.searches.count == 3, "in the whole window, Delete has nowhere to go")
    }

    @Test("While the areas are shown, Tab or Delete goes back too", arguments: ["Tab", "Delete"])
    func backFromTheAreas(key: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode()
        stage.tap("Tab", key)
        #expect(stage.controls.searches.map(\.area) == [nil, nil])
    }

    @Test("The keys for labels and clicks do nothing while the areas are shown",
          arguments: ["Space", "Return", "PageUp", "B"])
    func otherKeys(key: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        stage.tap("Tab")
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame && stage.controls.searches.count == 1 && stage.controls.checks.isEmpty)
    }

    @Test("A search by name begins there too. It looks in the whole window, and no letter chooses an area")
    func search() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.init(count: 2, roles: [.checkBox, .button], names: ["Bold", "Save"]))
        stage.tap("B", "Tab", "H", "Tab", "Slash", "S")
        #expect(stage.controls.searches.map(\.area) == [nil, areaOfH, nil])
        #expect(stage.quickStatus == "Quick Mode · Search s · Loading names…")
        try stage.controls.latest().find(.init(count: 2, names: ["Bold", "Save"]))
        #expect(stage.chosenLabel == "S" && !stage.quickStatus.contains("Picking checkboxes"))
    }

    @Test("The keys for an area do not wait for the overlay", arguments: [true, false])
    func lateOverlay(isBeforeTheFirstFrame: Bool) throws {
        let stage = RuntimeStage()
        if isBeforeTheFirstFrame {
            stage.holdFrames()
            try stage.beginQuickMode()
        } else {
            try stage.openQuickMode()
            stage.holdFrames()
        }
        stage.tap("Tab")
        #expect(stage.labels == areaLabels)
        stage.tap("H")
        stage.showFrames()
        #expect(stage.controls.searches.map(\.area) == [nil, areaOfH])
    }

    @Test("What an earlier search finds changes nothing, whether it is of the window or of an area")
    func lateAnswers() throws {
        let stage = RuntimeStage(), whole = try stage.beginQuickMode()
        stage.tap("Tab", "H")
        let inArea = try stage.controls.latest(), waiting = stage.frame
        try whole.find(.init(count: 5))
        #expect(stage.frame == waiting)
        try inArea.find()
        stage.tap("Delete")
        try stage.controls.latest().find(.init(count: 3))
        stage.tap("A")
        let frame = stage.frame
        try inArea.find()
        #expect(stage.frame == frame)
    }

    @Test("If the answer has a control outside the area, there are no labels")
    func controlOutside() throws {
        let stage = RuntimeStage(), whole = try stage.beginQuickMode()
        stage.tap("Tab", "H")
        let search = try stage.controls.latest()
        // The first control of the whole window lies in its first area.
        try ManualControlSearches.Search(
            session: search.session, scope: whole.scope, area: nil, end: search.end
        ).find()
        #expect(stage.labels.isEmpty && stage.quickStatus.contains("Couldn't label the controls"))
    }

    @Test("If there is nothing to label in an area, the status says so, and Delete goes back")
    func nothing() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode()
        stage.tap("Tab", "H")
        try stage.controls.latest().end(.empty)
        #expect(stage.quickStatus
            == "Quick Mode · No controls in this area · Return for the grid · Delete for the whole window"
                + " · Escape to close")
        stage.tap("Delete")
        #expect(stage.controls.searches.map(\.area) == [nil, areaOfH, nil])
    }

    // MARK: Room

    @Test("The letter of an area stands in its middle. If the status covers the last row there, those letters move up")
    func places() throws {
        // Beside this window there is room for the status, so nothing covers an area.
        let stage = RuntimeStage()
        try stage.beginQuickMode()
        stage.tap("Tab")
        #expect(stage.frame?.quickMode?.statusPlace == .above)
        #expect(stage.frame?.quickMode?.hints.map(\.position) == middles(lastRow: 0.875))

        let (small, _) = try stageInWindowThatFillsItsDisplay(height: 400)
        let labels = try #require(small.frame?.quickMode?.hints)
        #expect(small.frame?.quickMode?.statusPlace == .inside(.bottomRight) && labels.count == 16)
        let lastRow = try #require(labels.last?.position.y)
        #expect((0.75..<0.875).contains(lastRow) && labels.map(\.position) == middles(lastRow: lastRow))
    }

    @Test("If the window is too small for that, the status says so, and the areas do not appear")
    func noRoom() throws {
        let (stage, _) = try stageInWindowThatFillsItsDisplay(height: 300)
        #expect(stage.labels.isEmpty && stage.quickStatus.contains("Not enough room for areas"))
        // With the labels, the status does not offer the areas either.
        try stage.controls.latest().find(.init(window: DesktopRect(x: 0, y: 0, width: 400, height: 300)))
        #expect(!stage.labels.isEmpty && !stage.quickStatus.contains("Tab"), "\(stage.quickStatus)")
    }

    @Test("No area is narrower than 40 points or lower than 32, because its letter would not fit", arguments: [
        (160.0, 128.0, true), (159, 128, false), (160, 127, false),
    ])
    func smallestAreas(width: Double, height: Double, hasRoom: Bool) throws {
        let stage = RuntimeStage(), frame = DesktopRect(x: 300, y: 200, width: width, height: height)
        try stage.beginQuickMode(in: ManualWindow(frame: frame))
        #expect(stage.quickStatus.contains("Tab to choose an area") == hasRoom)
        stage.tap("Tab")
        #expect(stage.labels == (hasRoom ? areaLabels : []))
    }

    // MARK: Helpers

    private func middles(lastRow: Double) -> [NormalizedGridPoint] {
        [0.125, 0.375, 0.625, lastRow].flatMap { y in
            [0.125, 0.375, 0.625, 0.875].map { NormalizedGridPoint(x: $0, y: y) }
        }
    }

    /// Tab was pressed in a window that is 400 points wide and leaves no room beside it.
    private func stageInWindowThatFillsItsDisplay(height: Double) throws -> (RuntimeStage, ManualWindow) {
        let frame = DesktopRect(x: 0, y: 0, width: 400, height: height)
        let displays = DisplaySnapshot(generation: 11, displays: [DisplayDescriptor(id: 1, frame: frame)])
        let stage = RuntimeStage(displays: displays), window = ManualWindow(frame: frame, on: displays)
        try stage.beginQuickMode(in: window)
        stage.tap("Tab")
        return (stage, window)
    }
}
