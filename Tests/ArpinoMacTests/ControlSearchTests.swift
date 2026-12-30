import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Which controls of a window get a label in Quick Mode, and where a click on them goes.
struct ControlSearchTests {
    // MARK: What gets a label

    @Test("Controls get their labels from top to bottom and from left to right, however deep the app keeps them")
    func order() throws {
        let app = FakeTargetApp()
        app.addWindow()
        let lower = app.add(kAXButtonRole, DesktopRect(x: 500, y: 300, width: 30, height: 30))
        let toolbar = app.add(kAXToolbarRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 50))
        let group = app.add(in: toolbar)
        let right = app.add(kAXButtonRole, DesktopRect(x: 300, y: 110, width: 30, height: 30), in: group)
        let left = app.add("AXLink", DesktopRect(x: 110, y: 110, width: 60, height: 20), in: group)
        let found = try app.labels()
        #expect(found.numbers == [left, right, lower])
        #expect(found.controls.map(\.points[0])
            == [DesktopPoint(x: 140, y: 120), DesktopPoint(x: 315, y: 125), DesktopPoint(x: 515, y: 315)])
        #expect(found.isComplete && !found.hasCoveredControl)
    }

    @Test("The role of an element says which kind of control it is. A disabled control gets no label", arguments: [
        (kAXButtonRole, .button), (kAXColorWellRole, .button), (kAXCheckBoxRole, .checkBox),
        (kAXRadioButtonRole, .radioButton), ("AXLink", .link), (kAXPopUpButtonRole, .popUpButton),
        (kAXMenuButtonRole, .menuButton), (kAXMenuItemRole, .menuItem),
        (kAXDisclosureTriangleRole, .disclosureTriangle), (kAXTextFieldRole, .textField), (kAXTextAreaRole, .textField),
        (kAXComboBoxRole, .textField), (kAXDateFieldRole, .textField), (kAXSliderRole, .slider),
        (kAXIncrementorRole, .stepper),
    ] as [(String, TargetControlRole)])
    func kinds(role: String, kind: TargetControlRole) throws {
        for (isEnabled, hasLabel) in [(true, true), (nil, true), (false, false)] {
            let app = FakeTargetApp.withButtons(0), control = app.add(role, Self.place)
            app.elements[control]?.isEnabled = isEnabled
            #expect(try app.labels().controls.map(\.kind) == (hasLabel ? [kind] : []))
        }
    }

    @Test("A password field gets a label like every other field")
    func passwordField() throws {
        let app = FakeTargetApp.withButtons(0)
        app.add(kAXTextFieldRole, Self.place, subrole: kAXSecureTextFieldSubrole)
        #expect(try app.labels().controls.map(\.kind) == [.textField])
    }

    @Test("A text, a group and the parts of a scroll bar get no label", arguments: [
        (kAXButtonRole, kAXIncrementPageSubrole), (kAXButtonRole, kAXDecrementPageSubrole),
        (kAXStaticTextRole, nil), (kAXGroupRole, nil), (kAXToolbarRole, nil),
    ] as [(String, String?)])
    func noControl(role: String, subrole: String?) throws {
        let app = FakeTargetApp.withButtons(0)
        app.add(role, Self.place, subrole: subrole)
        let scrollBar = app.add(kAXScrollBarRole, DesktopRect(x: 1_680, y: 100, width: 16, height: 1_000))
        app.add(kAXButtonRole, in: scrollBar)
        let found = try app.labels()
        #expect(found.controls.isEmpty && found.isComplete && !found.hasCoveredControl)
    }

    private static let place = DesktopRect(x: 300, y: 300, width: 60, height: 20)
    private static let belowTheButtons = DesktopRect(x: 100, y: 200, width: 1_600, height: 900)

    // MARK: Where a click goes

    @Test("Only the part of a control in the window and on this display counts")
    func partOfAControl() throws {
        let app = FakeTargetApp()
        app.addWindow(DesktopRect(x: 100, y: 100, width: 800, height: 600))
        let atTheEdge = app.add(kAXButtonRole, DesktopRect(x: 90, y: 120, width: 30, height: 30))
        // The display ends in the middle of this one.
        let onTwoDisplays = app.add(kAXButtonRole, DesktopRect(x: 480, y: 120, width: 40, height: 30))
        app.add(kAXButtonRole, DesktopRect(x: 600, y: 120, width: 30, height: 30))
        app.add(kAXButtonRole, DesktopRect(x: 300, y: 900, width: 30, height: 30))
        // A person cannot click a button without a whole point, so nobody misses it.
        app.add(kAXButtonRole, DesktopRect(x: 300.2, y: 300.2, width: 0.5, height: 0.5))
        let display = DesktopRect(x: 0, y: 0, width: 500, height: 1_000)
        let found = try app.labels(in: display, display: display)
        #expect(found.numbers == [atTheEdge, onTwoDisplays])
        #expect(found.controls.map(\.points[0]) == [DesktopPoint(x: 110, y: 135), DesktopPoint(x: 490, y: 135)])
        #expect(found.isComplete)
    }

    @Test("With an area, only the controls that get their click in it have a label")
    func area() throws {
        let app = FakeTargetApp.withButtons(200)
        // The middle of the first button lies on the left and the upper edge, which belong to the area. The next ones
        // lie on the right and the lower edge, which do not.
        #expect(try app.labels(in: DesktopRect(x: 135, y: 135, width: 45, height: 45)).numbers == [2])
        // The left end of the second button lies in the area, and a click could go there if its middle was covered.
        #expect(app.hitTests == [DesktopPoint(x: 135, y: 135), DesktopPoint(x: 180, y: 135)])
    }

    /// Quick Mode has four times four areas. Everything here is wider than three of them.
    @Test("Each label of the window is in exactly one of its areas, with the same click")
    func areas() throws {
        let app = FakeTargetApp.withButtons(64)
        func place(_ row: Int) -> DesktopRect {
            DesktopRect(x: 120, y: 400 + 60 * Double(row), width: 1_500, height: 40)
        }
        // A link over two lines of a page has nothing in its middle.
        let paragraph = app.add(kAXGroupRole, place(0)), link = app.add("AXLink", in: paragraph)
        app.add(kAXGroupRole, DesktopRect(x: 300, y: 400, width: 1_320, height: 30), in: paragraph)
        // In a text of macOS, the last line begins with the rest of the link.
        let text = app.add(kAXStaticTextRole, place(1)), linkInAText = app.add("AXLink", in: text)
        app.elements[text]?.letters = (0..<100).map {
            DesktopRect(x: 8 * Double($0 % 90), y: $0 < 90 ? 0 : 20, width: 8, height: 20)
        }
        // A row belongs to its only control.
        let row = app.add(kAXRowRole, place(2), reactsToClick: true)
        let checkbox = app.add(kAXCheckBoxRole, DesktopRect(x: 1_580, y: 530, width: 20, height: 20), in: row)
        // Something lies on the middle of this button.
        let button = app.add(kAXButtonRole, place(3))
        app.add(kAXGroupRole, DesktopRect(x: 600, y: 580, width: 700, height: 40))
        let slider = app.add(kAXSliderRole, place(4)), field = app.add(kAXTextFieldRole, place(5))
        app.elements[slider]?.position = 0

        let found = try app.labels()
        #expect(found.numbers.suffix(6) == [link, linkInAText, checkbox, button, slider, field])
        var clicks: [Int: DesktopPoint] = [:]
        for index in 0..<16 {
            let area = DesktopRect(
                x: 100 + 400 * Double(index % 4), y: 100 + 250 * Double(index / 4), width: 400, height: 250)
            let part = try app.labels(in: area)
            #expect(part.isComplete && part.controls.allSatisfy { area.contains($0.points[0]) })
            for number in part.numbers {
                #expect(clicks[number] == nil)
                clicks[number] = part.point(of: number)
            }
        }
        #expect(clicks == Dictionary(uniqueKeysWithValues: found.numbers.map { ($0, found.point(of: $0)) }))
    }

    // MARK: A large window

    @Test("256 controls get a label. If there are more, the answer says that some are missing",
          arguments: [(256, true), (257, false)])
    func numberOfLabels(count: Int, isComplete: Bool) throws {
        let found = try FakeTargetApp.withButtons(count).labels()
        #expect(found.numbers == Array(2...257) && found.isComplete == isComplete)
    }

    @Test("A window with 7,000 elements is searched to the end")
    func manyElements() throws {
        let app = FakeTargetApp.withButtons(3)
        // A real app answers about ten questions in a millisecond.
        app.messageCost = FakeTargetApp.millisecond / 10
        let list = app.add(kAXGroupRole, Self.belowTheButtons)
        for _ in 0..<7_000 { app.add(kAXStaticTextRole, in: list) }
        let last = app.add(kAXButtonRole, Self.place, in: list)
        let found = try app.labels()
        #expect(found.numbers == [2, 3, 4, last] && found.isComplete)
    }

    @Test("A table with 20,000 rows is asked only for the rows in view",
          arguments: [kAXTableRole, kAXOutlineRole])
    func table(role: String) throws {
        let app = FakeTargetApp.withButtons(0), table = app.add(role)
        let rows = (0..<20_000).map { app.add(kAXRowRole, Self.row($0 - 400), in: table) }
        let button = app.add(kAXButtonRole, DesktopRect(x: 200, y: 110, width: 20, height: 16), in: rows[400])
        app.visibleRows[table] = Array(rows[400..<420])
        let found = try app.labels()
        #expect(found.numbers == [button] && found.isComplete)
        #expect(app.messages.count < 100)
    }

    @Test("If a table does not tell which rows are in view, all its children are searched",
          arguments: [nil, []] as [[Int]?])
    func tableWithoutVisibleRows(answer: [Int]?) throws {
        let app = FakeTargetApp.withButtons(0), table = app.add(kAXTableRole)
        app.visibleRows[table] = answer
        let button = app.add(kAXButtonRole, Self.place, in: app.add(kAXRowRole, in: table))
        #expect(try app.labels().numbers == [button])
    }

    private static func row(_ index: Int) -> DesktopRect {
        DesktopRect(x: 100, y: 108 + Double(index) * 20, width: 400, height: 20)
    }

    @Test("The buttons in the title bar get one label each, whether the app also lists them in the window or not")
    func titleBar() throws {
        let app = FakeTargetApp.withButtons(1)
        let buttons = (0..<3).map {
            app.add(kAXButtonRole, DesktopRect(x: 108 + Double($0) * 20, y: 102, width: 14, height: 14))
        }
        app.titleBarButtons = buttons
        // The app draws its own title bar, and it does not list the first two.
        app.elements[1]?.children.removeAll { buttons.prefix(2).contains($0) }
        app.layers = [2] + buttons
        #expect(try app.labels().numbers == buttons + [2])
    }

    @Test("If the app does not tell the buttons in the title bar, the answer says that something is missing")
    func titleBarWithoutAnswer() throws {
        let app = FakeTargetApp.withButtons(1)
        app.failing = [.titleBarButtons]
        let found = try app.labels()
        #expect(found.numbers == [2] && !found.isComplete)
    }

    @Test("If the app does not tell where a control or an item is, the answer says that it is missing", arguments: [
        (kAXButtonRole, false, false), (kAXGroupRole, false, true), (kAXStaticTextRole, false, true),
        (kAXRowRole, false, true), (kAXRowRole, true, false), (kAXImageRole, true, false),
        // Outside of a list, these are no items.
        (kAXGroupRole, true, true), (kAXStaticTextRole, true, true),
    ])
    func controlWithoutAPlace(role: String, reactsToClick: Bool, isComplete: Bool) throws {
        let app = FakeTargetApp.withButtons(1), other = app.add(role, Self.place, reactsToClick: reactsToClick)
        app.elements[other]?.isPlaceKnown = false
        app.layers = [2, 1]
        let found = try app.labels()
        #expect(found.numbers == [2] && found.isComplete == isComplete)
        // An element without a size is nowhere. That is an answer, too.
        app.elements[other]?.isPlaceKnown = true
        app.elements[other]?.frame = nil
        #expect(try app.labels().isComplete)
    }

    @Test("What lies in such a row still gets its own label", arguments: [kAXCellRole, kAXTextFieldRole, kAXButtonRole])
    func contentOfARowWithoutAPlace(role: String) throws {
        let app = FakeTargetApp.withButtons(1), row = app.add(kAXRowRole, reactsToClick: true)
        app.elements[row]?.isPlaceKnown = false
        let content = app.add(role, Self.place, in: row, reactsToClick: true)
        app.layers = [content, 2, 1]
        let found = try app.labels()
        #expect(found.numbers == [2, content] && !found.isComplete)
    }

    /// macOS says that the links in a text of SwiftUI and the buttons in a popover of Notes are disabled.
    @Test("The same is true for a control that takes clicks although macOS calls it disabled, and only for such a one")
    func disabledControlWithoutAPlace() throws {
        for (isInText, isInCollection) in [(true, false), (false, true), (false, false)] {
            let app = FakeTargetApp.withButtons(1)
            let text = app.add(isInText ? kAXStaticTextRole : kAXGroupRole, Self.belowTheButtons)
            let section = app.add(
                kAXListRole, Self.belowTheButtons, subrole: isInCollection ? "AXSectionList" : kAXContentListSubrole)
            let other = isInText ? app.add("AXLink", Self.place, in: text) : app.add(kAXButtonRole, in: section)
            app.elements[other]?.isEnabled = false
            app.elements[other]?.isPlaceKnown = false
            app.layers = [2, 1]
            let found = try app.labels()
            #expect(found.numbers == [2] && found.isComplete == !(isInText || isInCollection))
        }
    }

    @Test("A tree that leads back to its beginning is searched once")
    func circle() throws {
        let app = FakeTargetApp.withButtons(1), group = app.add()
        app.elements[group]?.children = [1, 2, group]
        app.layers = [2]
        let found = try app.labels()
        #expect(found.numbers == [2] && found.isComplete)
        #expect(app.asked(.children) == [1, 2, group])
    }

    // MARK: A slow app

    @Test("A part of the window that never answers costs only its own controls, and the search ends after 2 seconds")
    func partWithoutAnswer() throws {
        let app = FakeTargetApp.withButtons(3), toolbar = app.add(kAXToolbarRole, Self.belowTheButtons)
        app.add(kAXButtonRole, Self.place, in: toolbar)
        app.work[toolbar] = FakeTargetApp.forever
        let time = try app.time {
            let found = try app.labels()
            #expect(found.numbers == [2, 3, 4] && !found.isComplete)
        }
        #expect(time <= ControlSearch.longestSearch)
    }

    @Test("A part that needs half a second for its first answer is asked once more at the end")
    func slowFirstAnswer() throws {
        let app = FakeTargetApp.withButtons(1), list = app.add(kAXListRole, Self.belowTheButtons)
        let inTheList = app.add(kAXButtonRole, Self.place, in: list)
        app.work[list] = 500 * FakeTargetApp.millisecond
        let found = try app.labels()
        #expect(found.numbers == [2, inTheList] && found.isComplete)
    }

    @Test("When the time is over, the controls that are certain have their labels")
    func timeIsOver() throws {
        let app = FakeTargetApp.withButtons(3), list = app.add(kAXListRole, Self.belowTheButtons)
        for _ in 0..<2_000 { app.add(kAXStaticTextRole, in: list) }
        app.add(kAXButtonRole, Self.place, in: list)
        let time = try app.time {
            let found = try app.labels()
            #expect(found.numbers == [2, 3, 4] && !found.isComplete)
        }
        #expect(time <= ControlSearch.longestSearch)

        // This app needs 200 ms for each answer.
        let slow = FakeTargetApp.withButtons(40), longest = slow.questions().longestWait
        slow.messageCost = 200 * FakeTargetApp.millisecond
        let slowTime = slow.time { _ = try? slow.labels() }
        #expect(slowTime <= ControlSearch.longestSearch)
        #expect(slow.messages.filter { $0.element > 1 }.allSatisfy { $0.timeout <= longest })
    }

    @Test("An app that is busy at the beginning or at the end of the search still gets its labels", arguments: [1, 2])
    func busyAtTheWindow(question: Int) throws {
        let app = FakeTargetApp.withButtons(3)
        app.onMessage = { app, message in
            guard message.question == .focusedApplication, app.asked(.focusedApplication).count == question
            else { return }
            app.clock.advance(by: question == 1 ? 1_000 * FakeTargetApp.millisecond : message.timeout)
        }
        #expect(try app.labels().numbers == [2, 3, 4])
    }

    // MARK: What can happen during a search

    /// A window with something of everything that the search asks for.
    private func window() -> FakeTargetApp {
        let app = FakeTargetApp.withButtons(2)
        let table = app.add(kAXTableRole, DesktopRect(x: 100, y: 400, width: 400, height: 80))
        let place = DesktopRect(x: 100, y: 400, width: 400, height: 20)
        app.visibleRows[table] = [app.add(kAXRowRole, place, in: table, reactsToClick: true)]
        let page = app.add("AXWebArea", DesktopRect(x: 100, y: 500, width: 800, height: 400))
        app.add("AXLink", DesktopRect(x: 120, y: 520, width: 60, height: 20), in: page)
        return app
    }

    @Test("When nobody waits for the search anymore, the app gets no further question")
    func searchIsCancelled() throws {
        let app = window()
        #expect(try app.labels().controls.count == 4)
        for message in 0..<app.messages.count {
            let app = window(), isWanted = Locked(message > 0)
            app.onMessage = { app, _ in if app.messages.count == message { isWanted.value = false } }
            #expect(throws: SearchFailure.cancelled) { try app.labels(isWanted: { isWanted.value }) }
            #expect(app.messages.count == message)
        }
    }

    enum WindowChange: CaseIterable { case moves, isAnother, closes }

    @Test("If the window moves or closes during the search, or if another one comes to the front, there are no labels",
          arguments: WindowChange.allCases)
    func windowChanges(_ change: WindowChange) throws {
        let app = window()
        _ = try app.labels()
        // The first three and the last three questions are about the window: the app, its window, and the frame.
        let messages = app.messages.count
        for message in change == .moves ? 4...messages : 3...(messages - 1) {
            let app = window()
            app.onMessage = { app, _ in
                guard app.messages.count == message else { return }
                switch change {
                case .moves: app.move(1, by: 1)
                case .isAnother: app.focusedWindow = 2
                case .closes: app.focusedWindow = nil
                }
            }
            #expect(throws: SearchFailure.windowChanged, "message \(message)") { try app.labels() }
        }
    }

    @Test("Without a window in front, or if the area lies beside it, nothing is searched")
    func noWindow() {
        let app = FakeTargetApp.withButtons(1)
        #expect(throws: SearchFailure.outsideWindow) {
            try app.labels(in: DesktopRect(x: 1_700, y: 100, width: 100, height: 100))
        }
        app.elements[1]?.frame = nil
        #expect(throws: SearchFailure.noWindow) { try app.labels() }
        app.focusedWindow = nil
        #expect(throws: SearchFailure.noWindow) { try app.labels() }
        app.isInFront = false
        #expect(throws: SearchFailure.noWindow) { try app.labels() }
        #expect(app.asked(.facts).isEmpty)
    }
}
