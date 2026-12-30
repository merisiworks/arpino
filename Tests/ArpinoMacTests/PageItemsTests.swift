import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// What a person can choose in a web page, besides its controls: an option, a file in a tree, a day in a calendar. The
/// roles and subroles are those that Safari, Chrome and Firefox give.
struct PageItemsTests {
    /// A window with nothing but a page (2).
    private func browser(isFromChromium: Bool = false) -> FakeTargetApp {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = isFromChromium
        app.add("AXWebArea")
        return app
    }

    private func row(_ index: Int, count: Int = 1) -> DesktopRect {
        DesktopRect(x: 300, y: 300 + Double(index) * 20, width: 300, height: Double(count) * 20)
    }

    // MARK: Lists

    @Test("The options of a list box get labels, also in groups. The entries of another list get none", arguments: [
        (nil, true), (kAXUnknownSubrole, true), (kAXContentListSubrole, false), (kAXDefinitionListSubrole, false),
    ] as [(String?, Bool)], [true, false])
    func listBox(_ list: (subrole: String?, isListBox: Bool), isFromChromium: Bool) throws {
        let app = browser(isFromChromium: isFromChromium)
        let box = app.add(kAXListRole, row(0, count: 4), in: 2, subrole: list.subrole)
        let group = app.add(kAXGroupRole, row(1, count: 2), in: box)
        let options = [(0, box), (1, group), (2, group), (3, box)].map { app.add(kAXStaticTextRole, row($0), in: $1) }
        app.elements[options[3]]?.isEnabled = false
        let found = try app.labels()
        #expect(found.numbers == (list.isListBox ? Array(options[..<3]) : []) && found.isComplete)
        #expect(found.controls.allSatisfy { $0.kind == .selectableItem })
        // The browser does not say that it can press an option. The last look does not ask for it.
        #expect(app.look(at: options[1], in: found) == (list.isListBox ? .isThere : nil))
        #expect(app.asked(.actions).isEmpty)
    }

    /// Where the browser does not tell the place of something.
    enum Unplaced: CaseIterable { case option, disabledOption, group, box, treeRow, cell, plainCell }

    @Test("If the browser does not tell where an item is, the answer is not complete",
          arguments: Unplaced.allCases)
    func itemWithoutAPlace(_ unplaced: Unplaced) throws {
        let app = browser(), box = app.add(kAXListRole, row(0, count: 4), in: 2)
        let group = app.add(kAXGroupRole, row(1, count: 2), in: box)
        let options = [(0, box), (1, group)].map { app.add(kAXStaticTextRole, row($0), in: $1) }
        let other = switch unplaced {
        case .option, .disabledOption: app.add(kAXStaticTextRole, row(2), in: group)
        case .group: group
        case .box: box
        case .treeRow: app.add(kAXRowRole, row(5), in: 2, subrole: kAXOutlineRowSubrole)
        case .cell, .plainCell: app.add(kAXCellRole, row(5), in: 2)
        }
        if unplaced == .cell { app.elements[other]?.settable = [kAXFocusedAttribute] }
        if unplaced == .disabledOption { app.elements[other]?.isEnabled = false }
        app.elements[other]?.isPlaceKnown = false
        app.layers = options
        let found = try app.labels(), isMissing = [.option, .treeRow, .cell].contains(unplaced)
        #expect(found.numbers == options && found.isComplete == !isMissing)
    }

    @Test("If the browser does not say what is in a list box, the answer is not complete", arguments: [true, false])
    func noAnswer(isGroup: Bool) throws {
        let app = browser(), box = app.add(kAXListRole, row(0, count: 4), in: 2)
        let group = app.add(kAXGroupRole, row(1, count: 2), in: box), slow = isGroup ? group : box
        let option = app.add(kAXStaticTextRole, row(0), in: box)
        app.add(kAXStaticTextRole, row(1), in: group)
        app.onMessage = { if $1.question == .children, $1.element == slow { $0.clock.advance(by: $1.timeout) } }
        let found = try app.labels()
        #expect(found.numbers == (isGroup ? [option] : []) && !found.isComplete)
    }

    @Test("Each group in a list box is asked once, also if the tree leads back to it")
    func circle() throws {
        let app = browser(), box = app.add(kAXListRole, row(0, count: 4), in: 2)
        let group = app.add(kAXGroupRole, row(0, count: 4), in: box)
        let option = app.add(kAXStaticTextRole, row(0), in: group)
        app.pageAnswers[2] = [box, group, option]
        app.elements[group]?.children += [group, group, box, option]
        app.layers = [option]
        let found = try app.labels()
        #expect(found.numbers == [option] && found.isComplete)
        #expect(app.asked(.children) == [1, box, group])
    }

    @Test("Only the options in view are asked, however many the list has")
    func longList() throws {
        let app = browser(), box = app.add(kAXListRole, row(0, count: 60), in: 2)
        let options = (0..<20_000).map { app.add(kAXStaticTextRole, row($0), in: box) }
        #expect(try app.labels().numbers == Array(options[..<40]))
        #expect(Set(app.asked(.facts)).isDisjoint(with: options[40...]))
    }

    // MARK: Trees

    /// In Chrome and Firefox, the folder holds its files. Safari puts all rows directly into the tree. The frame of the
    /// folder is the same in all of them.
    @Test("In a tree, the click on an open folder goes to its own row, and not to one of its files",
          arguments: [true, false])
    func tree(foldersHoldTheirFiles: Bool) throws {
        let app = browser(), tree = app.add(kAXOutlineRole, row(0, count: 6), in: 2)
        func add(_ place: DesktopRect, in folder: Int) -> Int {
            app.add(kAXRowRole, place, in: foldersHoldTheirFiles ? folder : tree, subrole: kAXOutlineRowSubrole)
        }
        let outer = add(row(0, count: 5), in: tree), inner = add(row(1, count: 3), in: outer)
        let files = [add(row(2), in: inner), add(row(3), in: inner), add(row(4), in: outer), add(row(5), in: tree)]
        let found = try app.labels(), clicks = (0..<6).map { DesktopPoint(x: 450, y: 310 + Double($0) * 20) }
        #expect(found.numbers == [outer, inner] + files)
        #expect(found.controls.map(\.points[0]) == clicks)
        #expect(app.look(at: outer, in: found) == .isThere)
        // Quick Mode can also search the window in parts. The first file of a folder can lie in the next part.
        for border in stride(from: 300.0, through: 420, by: 5) {
            let parts = try [(100, border), (border, 1_100)].map { top, bottom in
                try app.labels(in: DesktopRect(x: 100, y: top, width: 1_600, height: bottom - top))
            }
            #expect(parts.flatMap(\.numbers) == found.numbers, "\(border)")
            #expect(parts.flatMap(\.controls).map(\.points[0]) == clicks, "\(border)")
        }
    }

    // MARK: Tables

    @Test("A row or a cell of a table gets a label only if it can have the keyboard",
          arguments: [kAXRowRole, kAXCellRole], [kAXFocusedAttribute, kAXSelectedAttribute, nil])
    func table(role: String, settable: String?) throws {
        let app = browser(), item = app.add(role, row(0), in: app.add(kAXTableRole, row(0, count: 3), in: 2))
        app.elements[item]?.settable = Set([settable].compactMap { $0 })
        #expect(try app.labels().numbers == (settable == kAXFocusedAttribute ? [item] : []))
    }

    /// A table with a disabled checkbox in each cell, and a button below it.
    ///
    /// - Parameter box: The place of the checkbox in its cell.
    private func addTable(
        cells count: Int, box: DesktopRect, to app: FakeTargetApp
    ) -> (cells: [Int], button: Int) {
        let cells = (0..<count).map { index in
            let cell = Outer.cell.add(to: app, row(index)), place = row(index)
            app.elements[app.add(kAXCheckBoxRole, DesktopRect(
                x: place.x + box.x, y: place.y + box.y, width: box.width, height: box.height), in: cell)]?
                .isEnabled = false
            return cell
        }
        return (cells, app.add(kAXButtonRole, row(count), in: 2))
    }

    /// Chromium needs 50 ms to tell that a click reaches a cell beside its middle. So the frames must tell it.
    @Test("If a disabled control lies in the middle of a cell, the click on the cell goes beside it",
          arguments: [(true, 1), (true, 39), (false, 39)], [
        (DesktopRect(x: 142, y: 2, width: 16, height: 16), DesktopPoint(x: 440, y: 310)),
        (DesktopRect(x: 80, y: 0, width: 120, height: 20), DesktopPoint(x: 502, y: 310)),
        // Only below this one there is a free place.
        (DesktopRect(x: 0, y: 0, width: 300, height: 12), DesktopPoint(x: 308, y: 315)),
    ])
    func disabledControlInACell(
        table: (isFromChromium: Bool, count: Int), disabled: (box: DesktopRect, click: DesktopPoint)
    ) throws {
        let app = browser(isFromChromium: table.isFromChromium), start = app.clock.value
        let (cells, button) = addTable(cells: table.count, box: disabled.box, to: app)
        let found = try app.labels()
        #expect(found.numbers == cells + [button] && found.isComplete)
        #expect(app.clock.value - start < 600 * FakeTargetApp.millisecond)
        #expect(found.point(of: cells[0]) == disabled.click)
        #expect(app.look(at: cells[0], in: found) == .isThere)
    }

    @Test("If a disabled control fills a cell, the cell gets a label only if clicks go through that control",
          arguments: [true, false], [true, false])
    func disabledControlFillsACell(isFromChromium: Bool, clicksGoThrough: Bool) throws {
        let app = browser(isFromChromium: isFromChromium)
        let (cells, button) = addTable(cells: 39, box: DesktopRect(x: 0, y: 0, width: 300, height: 20), to: app)
        if clicksGoThrough { app.layers = cells + [button] }
        let found = try app.labels()
        #expect(found.numbers == (clicksGoThrough ? cells : []) + [button] && found.isComplete)
    }

    /// Its page can call it disabled, for example to dim it. That stops no click.
    @Test("A disabled group in a control changes nothing about its click", arguments: [true, false], [
        DesktopRect(x: 300, y: 300, width: 300, height: 20), DesktopRect(x: 400, y: 302, width: 100, height: 16),
    ])
    func disabledGroup(isFromChromium: Bool, frame: DesktopRect) throws {
        let app = browser(isFromChromium: isFromChromium), link = app.add("AXLink", row(0), in: 2)
        app.elements[app.add(kAXGroupRole, frame, in: link)]?.isEnabled = false
        let found = try app.labels()
        #expect(found.numbers == [link] && found.point(of: link) == row(0).center)
    }

    @Test("A search in one part of the window asks only about the cells there")
    func cellsBesideTheArea() throws {
        let app = browser(), cells = (0..<3).map { app.add(kAXCellRole, row($0), in: 2) }
        for cell in cells { app.elements[cell]?.settable = [kAXFocusedAttribute] }
        #expect(try app.labels(in: row(1)).numbers == [cells[1]])
        #expect(app.asked(.canSet) == [cells[1]])
    }

    @Test("If the browser does not say whether a cell can have the keyboard, the answer is not complete")
    func noAnswer() throws {
        let app = browser()
        app.add(kAXCellRole, row(0), in: 2)
        app.onMessage = { if $1.question == .canSet { $0.clock.advance(by: $1.timeout) } }
        let found = try app.labels()
        #expect(found.numbers.isEmpty && !found.isComplete)
    }

    // MARK: Controls in an item

    /// The kinds of items in which a link does what the item is for, and others.
    enum Outer: CaseIterable {
        case option, menuItem, tab, treeRow, cell, checkbox, button

        var isItem: Bool { ![.checkbox, .button].contains(self) }

        func add(to app: FakeTargetApp, _ frame: DesktopRect) -> Int {
            switch self {
            case .option: return app.add(kAXStaticTextRole, frame, in: app.add(kAXListRole, frame, in: 2))
            case .menuItem: return app.add(kAXMenuItemRole, frame, in: 2)
            case .tab: return app.add(kAXRadioButtonRole, frame, in: 2, subrole: "AXTabButton")
            case .treeRow: return app.add(kAXRowRole, frame, in: 2, subrole: kAXOutlineRowSubrole)
            case .cell:
                let cell = app.add(kAXCellRole, frame, in: 2)
                app.elements[cell]?.settable = [kAXFocusedAttribute]
                return cell
            case .checkbox: return app.add(kAXCheckBoxRole, frame, in: 2)
            case .button: return app.add(kAXButtonRole, frame, in: 2)
            }
        }
    }

    /// In the suggestions of Wikipedia, each option holds a link. The click goes to that link.
    @Test("An item and the only link in it get one label, which has the whole item as its place",
          arguments: Outer.allCases, [true, false])
    func linkInAnItem(outer: Outer, isFromChromium: Bool) throws {
        let app = browser(isFromChromium: isFromChromium), item = outer.add(to: app, row(0))
        // Between them there can be groups.
        let link = app.add("AXLink", DesktopRect(x: 300, y: 300, width: 80, height: 20), in: app.add(in: item))
        let found = try app.labels()
        #expect(Set(found.numbers) == (outer.isItem ? [link] : [item, link]))
        #expect(found.control(link)?.visibleFrame == (outer.isItem ? row(0) : app.elements[link]?.frame))
        #expect(found.point(of: link) == DesktopPoint(x: 340, y: 310))
    }

    @Test("An item with two links or with a small button in it keeps its own label, and they get theirs",
          arguments: [["AXLink", "AXLink"], [kAXButtonRole], ["AXLink", kAXButtonRole]])
    func partsOfAnItem(roles: [String]) throws {
        let app = browser(), item = Outer.option.add(to: app, row(0))
        let parts = roles.enumerated().map {
            app.add($1, DesktopRect(x: 300 + Double($0) * 200, y: 300, width: 60, height: 20), in: item)
        }
        #expect(Set(try app.labels().numbers) == Set(parts + [item]))
    }

    @Test("A checkbox in the middle of a cell gets the only label, because a click on the cell goes there",
          arguments: [true, false])
    func checkboxInACell(isFromChromium: Bool) throws {
        let app = browser(isFromChromium: isFromChromium), cell = Outer.cell.add(to: app, row(0))
        let box = app.add(kAXCheckBoxRole, DesktopRect(x: 442, y: 302, width: 16, height: 16), in: app.add(in: cell))
        #expect(try app.labels().numbers == [box])
    }

    @Test("A control that fills more than four fifths of another one stands for both",
          arguments: [(239, false), (241, true)], [kAXTextFieldRole, kAXMenuItemRole])
    func sameSize(size: (width: Double, standsForBoth: Bool), role: String) throws {
        let app = browser(isFromChromium: true), cell = Outer.cell.add(to: app, row(0))
        let inner = app.add(role, DesktopRect(x: 300, y: 300, width: size.width, height: 20), in: cell)
        let expected = app.elements[size.standsForBoth ? cell : inner]?.frame
        #expect(try app.labels().control(inner)?.visibleFrame == expected)
    }

    @Test("A button or a link that fills a pop-up button gets the only label",
          arguments: [kAXButtonRole, "AXLink"], [true, false])
    func controlInAPopUpButton(role: String, isFromChromium: Bool) throws {
        let app = browser(isFromChromium: isFromChromium), outer = app.add(kAXPopUpButtonRole, row(0), in: 2)
        let inner = app.add(role, DesktopRect(x: 300, y: 300, width: 241, height: 20), in: outer)
        let found = try app.labels()
        #expect(found.numbers == [inner] && found.controls[0].visibleFrame == row(0))
    }

    @Test("Of three controls in each other, the innermost stands for all")
    func threeLevels() throws {
        let app = browser(), folder = Outer.treeRow.add(to: app, row(0)), cell = app.add(kAXCellRole, in: folder)
        app.elements[cell]?.settable = [kAXFocusedAttribute]
        let link = app.add("AXLink", DesktopRect(x: 300, y: 300, width: 80, height: 20), in: cell)
        let found = try app.labels()
        #expect(found.numbers == [link] && found.controls[0].visibleFrame == row(0))
    }

    // MARK: Everything else

    /// In Firefox, all pictures and texts say so if a script listens to the clicks on the whole page.
    @Test("A picture, a text or a group gets no label, also if it says that it can be pressed",
          arguments: [true, false])
    func contentWithAScript(knowsSearch: Bool) throws {
        let app = browser()
        if !knowsSearch { app.pagesWithoutSearch = [2] }
        let list = app.add(kAXListRole, row(0, count: 5), in: 2, subrole: kAXContentListSubrole)
        for (index, role) in [kAXImageRole, kAXStaticTextRole, kAXGroupRole, "AXGenericElement"].enumerated() {
            app.add(role, row(index), in: list, reactsToClick: true)
        }
        let link = app.add("AXLink", row(4), in: list)
        app.add(kAXImageRole, in: link, reactsToClick: true)
        #expect(try app.labels().numbers == [link])
    }
}
