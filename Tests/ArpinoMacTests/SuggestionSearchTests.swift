import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Which controls guided selection offers near a point or in a cell of the grid, and where a click on them goes.
struct SuggestionSearchTests {
    /// The small cell of the third key, and the point in its middle.
    private let cell = DesktopRect(x: 300, y: 300, width: 28, height: 18)
    private let anchor = DesktopPoint(x: 314, y: 309)

    // MARK: The third key

    @Test("After the third key, only a control with a part in the small cell counts, and the click stays in the cell",
          arguments: [
        // The middle of the control lies in the cell.
        (DesktopRect(x: 302, y: 304, width: 10, height: 10), DesktopPoint(x: 307, y: 309)),
        // It lies beside the cell. The click goes as near to it as possible.
        (DesktopRect(x: 320, y: 280, width: 100, height: 100), DesktopPoint(x: 327, y: 317)),
        (DesktopRect(x: 200, y: 310, width: 200, height: 40), DesktopPoint(x: 300, y: 317)),
        (DesktopRect(x: 327, y: 200, width: 40, height: 200), DesktopPoint(x: 327, y: 300)),
        // The control only touches the cell.
        (DesktopRect(x: 328, y: 300, width: 40, height: 18), nil),
        (DesktopRect(x: 260, y: 300, width: 40, height: 18), nil),
    ] as [(DesktopRect, DesktopPoint?)])
    func smallCell(control: DesktopRect, click: DesktopPoint?) throws {
        let app = FakeTargetApp.withButtons(3), button = app.add(kAXButtonRole, control)
        let found = try app.suggestions(at: anchor, in: cell)
        #expect(found.numbers == (click == nil ? [] : [button]) && found.point(of: button) == click)
    }

    @Test("If the point lies on a control, nothing else has to be found, however large the window is", arguments: [
        (kAXButtonRole, DesktopPoint(x: 320, y: 310)),
        // These can be as wide as the window, so the click goes to the point.
        (kAXTextFieldRole, DesktopPoint(x: 314, y: 309)), (kAXRowRole, DesktopPoint(x: 314, y: 309)),
    ])
    func controlUnderThePoint(role: String, click: DesktopPoint) throws {
        let app = FakeTargetApp.withButtons(200), place = DesktopRect(x: 290, y: 295, width: 60, height: 30)
        let control = app.add(role, place, in: app.add(in: 1), reactsToClick: true)
        app.add(kAXStaticTextRole, in: control)
        let found = try app.suggestions(at: anchor, in: cell)
        #expect(found.numbers == [control] && found.point(of: control) == click)
        #expect(!found.isComplete, "there can be others in the cell")
        #expect(app.messages.count < 20)
    }

    /// The app names only the text at both places.
    @Test("A link in the text of a row is offered after the row if it lies beside the point, or alone if it is there")
    func linkInAText() throws {
        let app = FakeTargetApp.withButtons(0)
        let row = app.add(kAXRowRole, DesktopRect(x: 200, y: 300, width: 400, height: 18), reactsToClick: true)
        let text = app.add(kAXStaticTextRole, in: row)
        app.layers = [text, row, 1]
        #expect(try app.suggestions(at: anchor, in: cell).numbers == [row])
        let link = app.add("AXLink", DesktopRect(x: 318, y: 300, width: 60, height: 18), in: text)
        #expect(try app.suggestions(at: anchor, in: cell).numbers == [row, link])
        app.elements[link]?.frame = DesktopRect(x: 290, y: 300, width: 60, height: 18)
        #expect(try app.suggestions(at: anchor, in: cell).numbers == [link])
    }

    /// An app often needs long for its first answer and is quick after it.
    @Test("If the app does not say in time what is in the text of a row, the whole cell is searched")
    func slowText() throws {
        let app = FakeTargetApp.withButtons(0), hook = Hook()
        let row = app.add(kAXRowRole, DesktopRect(x: 200, y: 300, width: 400, height: 18), reactsToClick: true)
        let text = app.add(kAXStaticTextRole, in: row)
        let link = app.add("AXLink", DesktopRect(x: 318, y: 300, width: 60, height: 18), in: text)
        app.layers = [text, row, 1]
        app.onMessage = { if $1.element == text, $1.question == .children { hook.pass() } }
        hook.once { app.clock.advance(by: 250 * FakeTargetApp.millisecond) }
        #expect(try app.suggestions(at: anchor, in: cell).numbers == [row, link])
    }

    /// The only field in a row is mostly its name.
    @Test("In a row with a field in each column, the field under the point is offered, and not the row",
          arguments: [1, 2])
    func fieldsInARow(count: Int) throws {
        let app = FakeTargetApp.withButtons(0)
        let row = app.add(kAXRowRole, DesktopRect(x: 200, y: 300, width: 400, height: 18), reactsToClick: true)
        let fields = (0..<count).map {
            let column = DesktopRect(x: 290 + Double($0) * 100, y: 300, width: 60, height: 18)
            return app.add(kAXTextFieldRole, in: app.add(kAXCellRole, column, in: row))
        }
        #expect(try app.suggestions(at: anchor, in: cell).numbers == [count == 1 ? row : fields[0]])
    }

    @Test("A disabled control under the point is not offered, but another one in the cell is",
          arguments: [kAXButtonRole, kAXRowRole])
    func disabledControlUnderThePoint(role: String) throws {
        let app = FakeTargetApp.withButtons(0)
        let disabled = app.add(role, DesktopRect(x: 306, y: 300, width: 20, height: 18), reactsToClick: true)
        app.elements[disabled]?.isEnabled = false
        let other = app.add(kAXButtonRole, DesktopRect(x: 280, y: 300, width: 24, height: 18))
        let found = try app.suggestions(at: anchor, in: cell)
        #expect(found.numbers == [other] && found.isComplete)
    }

    @Test("A button in another window over the front window is not offered, and nothing under it either",
          arguments: [true, false])
    func buttonInAnotherWindow(isOfAnotherApp: Bool) throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, cell)
        #expect(try app.suggestions(at: anchor, in: cell).numbers == [button])
        app.add(kAXButtonRole, in: isOfAnotherApp ? app.addNotification(cell) : app.addPanel(cell))
        let found = try app.suggestions(at: anchor, in: cell)
        #expect(found.numbers.isEmpty && found.hasCoveredControl)
        #expect(app.look(at: button, in: found) == nil)
    }

    @Test("In Chrome the whole page is asked, because one more hit test would take longer")
    func chrome() throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), link = app.add("AXLink", cell, in: page)
        let found = try app.suggestions(at: anchor, in: cell)
        #expect(found.numbers == [link] && found.isComplete)
    }

    // MARK: The key C

    @Test("The key C offers all controls in the wide area, the nearest first, and the smallest one under the point")
    func nearestFirst() throws {
        let app = FakeTargetApp.withButtons(0)
        let far = app.add(kAXButtonRole, DesktopRect(x: 340, y: 300, width: 200, height: 20))
        let around = app.add(kAXButtonRole, DesktopRect(x: 200, y: 290, width: 130, height: 40))
        let under = app.add(kAXButtonRole, DesktopRect(x: 305, y: 300, width: 20, height: 20))
        let near = app.add(kAXButtonRole, DesktopRect(x: 300, y: 331, width: 20, height: 20))
        app.add(kAXButtonRole, DesktopRect(x: 300, y: 500, width: 20, height: 20))
        let wide = DesktopRect(x: 214, y: 209, width: 200, height: 200)
        let found = try app.suggestions(.manual, at: anchor, in: wide)
        #expect(found.numbers == [under, around, near, far] && found.isComplete)
        // The middle of this one lies outside of the area.
        #expect(found.point(of: far) == DesktopPoint(x: 413, y: 310))
    }

    // MARK: A cell of the first two keys

    @Test("The controls of a cell come from top to bottom, and only their part in the cell can be clicked")
    func wholeCell() throws {
        let app = FakeTargetApp.withButtons(0), cell = DesktopRect(x: 300, y: 300, width: 100, height: 100)
        let lower = app.add(kAXButtonRole, DesktopRect(x: 320, y: 380, width: 20, height: 60))
        let upper = app.add(kAXButtonRole, DesktopRect(x: 380, y: 310, width: 100, height: 20))
        app.add(kAXButtonRole, DesktopRect(x: 410, y: 310, width: 100, height: 20))
        let found = try app.suggestions(.wholeCell, at: DesktopPoint(x: 350, y: 350), in: cell)
        #expect(found.numbers == [upper, lower] && found.isComplete)
        #expect(found.point(of: upper) == DesktopPoint(x: 399, y: 320))
        #expect(found.point(of: lower) == DesktopPoint(x: 330, y: 399))
    }

    @Test("A control counts only if at least 8 points of it lie in the cell, or all of a smaller one", arguments: [
        (DesktopRect(x: 392, y: 340, width: 60, height: 20), true),
        (DesktopRect(x: 393, y: 340, width: 60, height: 20), false),
        (DesktopRect(x: 340, y: 280, width: 60, height: 28), true),
        (DesktopRect(x: 340, y: 280, width: 60, height: 27), false),
        (DesktopRect(x: 340, y: 396, width: 60, height: 4), true),
        (DesktopRect(x: 340, y: 397, width: 60, height: 4), false),
    ])
    func edgeOfTheCell(control: DesktopRect, counts: Bool) throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, control)
        let found = try app.suggestions(
            .wholeCell, at: DesktopPoint(x: 350, y: 350), in: DesktopRect(x: 300, y: 300, width: 100, height: 100))
        #expect(found.numbers == (counts ? [button] : []) && found.isComplete)
    }

    /// Such a control can be as wide as the window. Its middle can be far away from the cell.
    @Test("In a field, a row or a slider, the click goes near the point", arguments: [
        kAXTextFieldRole, kAXRowRole, kAXSliderRole, kAXIncrementorRole,
    ])
    func wideControl(role: String) throws {
        let app = FakeTargetApp.withButtons(0)
        let control = app.add(role, DesktopRect(x: 200, y: 300, width: 1_000, height: 20), reactsToClick: true)
        let cell = DesktopRect(x: 300, y: 250, width: 500, height: 100), point = DesktopPoint(x: 550, y: 300)
        #expect(try app.suggestions(.wholeCell, at: point, in: cell).point(of: control) == point)
        // A click on a button goes to its middle.
        app.elements[control]?.role = kAXButtonRole
        #expect(try app.suggestions(.wholeCell, at: point, in: cell).point(of: control)
            == DesktopPoint(x: 700, y: 310))
    }
}
