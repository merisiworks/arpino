import Foundation
import Testing
@testable import ArpinoCore

/// The labels of Quick Mode belong to places in the window. If the person scrolls, or if the app in front gets a key,
/// its page can move. Then the labels go, and they come back where the controls are now.
///
/// Here the test says when that happens. `PageMotionTests` in the Mac module knows which events count.
@Suite("Quick Mode in a page that moves")
struct QuickModePageTests {
    /// The first one is a checkbox.
    private static let controls = ManualControlSearches.Controls(
        count: 2, roles: [.checkBox, .button], names: ["Bold", "Save"])

    /// Quick Mode with these controls, after these keys.
    private func open(typing keys: String = "") throws -> RuntimeStage {
        let stage = RuntimeStage()
        try stage.openQuickMode(Self.controls)
        for key in keys.split(separator: " ") { stage.tap(String(key)) }
        if stage.labels.isEmpty { try stage.controls.latest().find(Self.controls) }
        return stage
    }

    // MARK: New labels

    @Test("The labels go at once. A new search in the same window brings them back, and they can be clicked",
          arguments: [true, false])
    func newLabels(searchHasEnded: Bool) throws {
        let stage = RuntimeStage(), first = try stage.beginQuickMode()
        if searchHasEnded { try first.find(Self.controls) }
        #expect(stage.labels == (searchHasEnded ? ["A", "S"] : []))

        stage.runtime.pageMayMove()
        #expect(stage.labels.isEmpty && stage.quickStatus.contains("Loading controls"))
        #expect(stage.controls.endedSessions == [first.session] && stage.windows.all.count == 1)
        try first.find(Self.controls)
        #expect(stage.labels.isEmpty, "the search before the movement no longer counts")

        try stage.controls.latest().find(.init(count: 3))
        #expect(stage.labels == ["A", "S", "D"])
        stage.advance(by: .milliseconds(400))
        stage.tap("D", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 365, y: 198)))
        stage.expectAtRest()
    }

    @Test("What was typed is forgotten. What the person has chosen for the next clicks stays", arguments: [
        ("A", ""), ("PageDown V A", "PageDown V"), ("B A", "B"), ("Tab H", "Tab H"),
        ("PageUp Tab H", "PageUp Tab H"),
    ])
    func whatStays(keys: String, expected: String) throws {
        let stage = try open(typing: keys)
        stage.runtime.pageMayMove()
        try stage.controls.latest().find(Self.controls)
        let quick = stage.frame?.quickMode
        #expect(try quick == open(typing: expected).frame?.quickMode && quick?.hints.count == 2)
    }

    @Test("The text of a name stays, and the person can type on at once. A click must be asked for again",
          arguments: [false, true])
    func whatStaysOfASearch(clickIsAskedFor: Bool) throws {
        let stage = try open(typing: "Slash S")
        let why = clickIsAskedFor ? "The control changed · Nothing was clicked · " : ""
        #expect(stage.chosenLabel == "S")
        if clickIsAskedFor { stage.press("Space") }
        for _ in 0..<2 {
            stage.runtime.pageMayMove()
            #expect(stage.labels.isEmpty && stage.quickStatus == "Quick Mode · \(why)Search s · Loading names…")
        }
        if clickIsAskedFor {
            stage.release("Space")
            // These letters were meant for what follows the click.
            stage.tap("E", "X")
            stage.advance(by: .milliseconds(400))
        }
        // Without a search, V is the key for the next number of clicks.
        stage.tap("A", "V")
        try stage.controls.latest().find(Self.controls)
        #expect(stage.chosenLabel == "S" && stage.quickStatus.contains("Search sav ·"))
        #expect(stage.controls.checks.isEmpty && stage.controls.searches.count == 3)
        stage.tap("Space")
        #expect(stage.controls.checks.count == 1)
    }

    @Test("While the controls are loading, each movement begins a new search, and the overlay stays as it is")
    func loading() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode()
        let frame = stage.frame
        for count in 2...4 {
            stage.runtime.pageMayMove()
            #expect(stage.frame == frame && stage.controls.searches.count == count)
        }
        try stage.controls.latest().find()
        // No label had been on screen before, so this key is meant for a new one.
        stage.tap("A")
        #expect(stage.chosenLabel == "A")
    }

    @Test("If there was nothing to label, or if the control has changed, the movement brings labels too")
    func afterAFailure() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode().end(.empty)
        stage.runtime.pageMayMove()
        try stage.controls.latest().find()
        stage.tap("A", "Space")
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
        #expect(stage.quickStatus.contains("The control changed"))
        stage.runtime.pageMayMove()
        try stage.controls.latest().find()
        #expect(stage.labels == ["A"] && stage.chosenLabel == nil)
    }

    @Test("In a window that fills its display, the status keeps its corner, unless it covers fewer controls elsewhere")
    func placeOfTheStatus() throws {
        let window = DesktopRect(x: 0, y: 0, width: 1_000, height: 500)
        let displays = DisplaySnapshot(generation: 11, displays: [DisplayDescriptor(id: 1, frame: window)])
        let stage = RuntimeStage(displays: displays)
        try stage.beginQuickMode(in: ManualWindow(frame: window, on: displays))
        func find(buttonAt x: Double, _ y: Double) throws {
            let search = try stage.controls.latest(), button = quickButton(0, .init(x: x, y: y, width: 80, height: 24))
            search.end(.complete(quickRequest([button], session: search.session, scope: window)))
        }
        var place: OverlayStatusCard.Place? { stage.frame?.quickMode?.statusPlace }
        #expect(place == .inside(.bottomRight))
        try find(buttonAt: 900, 460)
        #expect(place == .inside(.bottomLeft))
        stage.runtime.pageMayMove()
        #expect(place == .inside(.bottomLeft))
        try find(buttonAt: 400, 200)
        #expect(place == .inside(.bottomLeft))
        stage.runtime.pageMayMove()
        try find(buttonAt: 20, 460)
        #expect(place == .inside(.bottomRight))
    }

    // MARK: Keys and clicks

    @Test("Right after the movement, keys can still be meant for the old labels. They count again after a pause")
    func lateKeys() throws {
        let stage = try open()
        stage.runtime.pageMayMove()
        stage.tap("S")
        try stage.controls.latest().find(Self.controls)
        let frame = stage.frame
        for wait in [0, 399, 399] {
            stage.advance(by: .milliseconds(wait))
            stage.tap("S", "Space", "Tab", "PageDown")
            #expect(stage.frame == frame && stage.controls.checks.isEmpty)
        }
        stage.advance(by: .milliseconds(400))
        stage.tap("S")
        #expect(stage.chosenLabel == "S")
    }

    /// In a list that scrolls, the same place can belong to another row now.
    @Test("The movement takes back a click whose key is down", arguments: [false, true])
    func clickIsTakenBack(personScrolls: Bool) throws {
        let stage = try open(typing: "S")
        stage.press("Space")
        if personScrolls { stage.runtime.pageScrolled() } else { stage.runtime.pageMayMove() }
        #expect(stage.labels.isEmpty && stage.quickStatus.contains("Nothing was clicked · Loading controls"))
        stage.release("Space")
        try stage.controls.latest().find(Self.controls)
        stage.settle()
        #expect(stage.labels == ["A", "S"] && stage.chosenLabel == nil)
        #expect(stage.pointer.requests.isEmpty && stage.controls.checks.isEmpty)
        stage.advance(by: .milliseconds(400))
        stage.tap("S", "Space")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 275, y: 198)))
    }

    /// While the first look at the control waits, or right before the button goes down or comes up.
    enum MomentOfAClick: CaseIterable {
        case look, press, release

        func happens(on stage: RuntimeStage, _ action: @escaping @Sendable () -> Void) {
            switch self {
            case .look: action()
            case .press: stage.pointer.once(.preparing, of: { $0.primitive.isPress }, action)
            case .release: stage.pointer.once(.preparing, of: { $0.primitive.isRelease }, action)
            }
        }

        /// What macOS gets if the page moves then.
        func events(at point: DesktopPoint) -> [PointerEffectPrimitive] {
            switch self {
            case .look: []
            case .press: [.move(to: point)]
            case .release: .click(at: point)
            }
        }
    }

    /// By the last look, the page can be still again, and the app says only what is at that place now.
    @Test("A click that is on its way is taken back too, and new labels follow. Once its button is down, it goes on",
          arguments: MomentOfAClick.allCases, [false, true])
    func movementDuringAClick(moment: MomentOfAClick, personScrolls: Bool) throws {
        let stage = try open(typing: "S Space"), runtime = stage.runtime
        moment.happens(on: stage) { personScrolls ? runtime.pageScrolled() : runtime.pageMayMove() }
        #expect(stage.controls.searches.count == 1)
        try stage.confirmControl()
        #expect(stage.pointer.primitives == moment.events(at: DesktopPoint(x: 275, y: 198)))
        if moment == .release { return stage.expectAtRest() }
        #expect(stage.controls.searches.count == 2)
        try stage.controls.latest().find(Self.controls)
        #expect(stage.labels == ["A", "S"] && stage.chosenLabel == nil)
        // Somebody who types without looking has not seen that.
        stage.tap("S", "Space")
        #expect(stage.controls.checks.count == 1)
    }

    @Test("While checkboxes are picked, new labels follow in any case, whether or not it has clicked",
          arguments: MomentOfAClick.allCases)
    func newLabelsAfterAClick(moment: MomentOfAClick) throws {
        let stage = try open(typing: "B A Space"), runtime = stage.runtime
        // This is meant for the checkbox after it.
        runtime.press("S")
        moment.happens(on: stage) { runtime.pageMayMove() }
        #expect(stage.controls.searches.count == 1)
        try stage.confirmControl()
        #expect(stage.pointer.primitives == moment.events(at: DesktopPoint(x: 185, y: 198)))
        #expect(stage.controls.searches.count == 2 && stage.quickStatus.contains("Loading controls"))
        try stage.controls.latest().find(Self.controls)
        #expect(stage.labels == ["A", "S"] && stage.chosenLabel == nil)
        #expect(stage.quickStatus.contains("Picking checkboxes"))
    }

    @Test("The areas, the grid and Free Mode have no labels on controls, so nothing changes there")
    func otherOverlays() throws {
        let stage = try open(typing: "Tab"), areas = stage.frame
        stage.runtime.pageMayMove()
        #expect(areas != nil && stage.frame == areas)
        for open in [stage.openGrid, stage.openFreeMode] {
            open()
            let frame = stage.frame
            stage.runtime.pageMayMove()
            #expect(frame != nil && stage.frame == frame)
            stage.tap("Escape")
        }
        stage.runtime.pageMayMove()
        #expect(stage.controls.searches.count == 1)
        stage.expectAtRest()
    }
}
