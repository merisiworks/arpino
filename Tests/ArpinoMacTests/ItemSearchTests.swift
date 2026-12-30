import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Rows, cells, pictures, texts and groups are mostly only content. Some of them react to a click, and then a person
/// sees one item: a file, a song, a card. It gets one label, however many elements the app has for it.
///
/// Web pages have rules of their own, see `PageItemsTests`.
struct ItemSearchTests {
    private static let list = DesktopRect(x: 300, y: 300, width: 300, height: 400)

    /// The place of a row in the list.
    private func row(_ index: Int = 0) -> DesktopRect {
        DesktopRect(x: 300, y: 300 + Double(index) * 40, width: 300, height: 32)
    }

    /// A part of a row, for example a button.
    private func part(_ x: Double, row index: Int = 0) -> DesktopRect {
        DesktopRect(x: 300 + x, y: 306 + Double(index) * 40, width: 40, height: 20)
    }

    /// A link in the text of the first row, in one line.
    private func link(_ x: Double) -> DesktopRect { DesktopRect(x: 300 + x, y: 307, width: 40, height: 18) }

    // MARK: What is an item

    enum Reaction: CaseIterable {
        case press, open, select, none
        /// Almost every element of some apps has this.
        case menu

        var isItem: Bool { self != .none && self != .menu }
    }

    private func add(_ role: String, _ reaction: Reaction, to app: FakeTargetApp) -> Int {
        let item = app.add(role, row())
        switch reaction {
        case .press: app.elements[item]?.actions = [kAXPressAction]
        case .open: app.elements[item]?.actions = [kAXShowMenuAction, "AXOpen"]
        case .select: app.elements[item]?.settable = [kAXSelectedAttribute]
        case .menu: app.elements[item]?.actions = [kAXShowMenuAction]
        case .none: break
        }
        return item
    }

    @Test("A row, a cell or a picture gets a label if the app can press, open or select it",
          arguments: [kAXRowRole, kAXCellRole, kAXImageRole], Reaction.allCases)
    func reactions(role: String, reaction: Reaction) throws {
        let app = FakeTargetApp.withButtons(0), item = add(role, reaction, to: app)
        let found = try app.labels()
        #expect(found.numbers == (reaction.isItem ? [item] : []) && found.isComplete)
        #expect(found.controls.allSatisfy { $0.kind == .selectableItem })
        app.elements[item]?.isEnabled = false
        #expect(try app.labels().numbers.isEmpty)
    }

    @Test("If the app does not say whether an element reacts, the answer is not complete")
    func noAnswer() throws {
        let app = FakeTargetApp.withButtons(1), cell = app.add(kAXCellRole, row(), reactsToClick: true)
        app.onMessage = { if $1.question == .actions { $0.clock.advance(by: $1.timeout) } }
        let found = try app.labels()
        #expect(found.numbers == [2] && !found.isComplete)
        app.onMessage = nil
        #expect(try app.labels().numbers == [2, cell])
    }

    /// The row above the lists in Reminders is like that.
    @Test("If the app answers that it has nothing at the place of a row, no click reaches the row, and none is missing",
          arguments: [kAXRowRole, kAXButtonRole])
    func nothingAtItsPlace(role: String) throws {
        let app = FakeTargetApp.withButtons(0)
        app.add(role, row(), reactsToClick: true)
        app.layers = []
        let found = try app.labels()
        // A button takes clicks in any case, so there the answer must be wrong.
        #expect(found.numbers.isEmpty && found.isComplete == (role == kAXRowRole))
        #expect(!found.hasCoveredControl, "or the overlay would say that something covers it")
        // At the other points of the row, there is still nothing.
        app.addNotification(DesktopRect(x: row().center.x - 20, y: row().y, width: 40, height: row().height))
        #expect(try app.labels().hasCoveredControl == (role == kAXRowRole))
        app.failing = [.top]
        #expect(try !app.labels().isComplete)
    }

    /// In a window, a title or a heading can say that it can be pressed.
    @Test("A group or a text is an item only as an entry of a list, also if the app calls the group disabled",
          arguments: [kAXGroupRole, kAXStaticTextRole])
    func entries(role: String) throws {
        let app = FakeTargetApp.withButtons(0)
        app.add(role, row(5), reactsToClick: true)
        let entry = app.add(role, row(), in: app.add(kAXListRole, Self.list), reactsToClick: true)
        if role == kAXGroupRole { app.elements[entry]?.isEnabled = false }
        #expect(try app.labels().numbers == [entry])
    }

    /// The results in Spotlight and the apps in the Apps view are like that. macOS says that they are disabled.
    @Test("A row or a cell of a collection gets a label and a click, also if nothing tells that it reacts")
    func entriesOfACollection() throws {
        let app = FakeTargetApp.withButtons(0)
        let collection = app.add(kAXListRole, Self.list, subrole: "AXCollectionList")
        let section = app.add(kAXListRole, Self.list, in: collection, subrole: "AXSectionList")
        let entries = [kAXCellRole, kAXRowRole, kAXGroupRole, kAXStaticTextRole].enumerated().map { index, role in
            app.add(role, row(index), in: section)
        }
        for entry in entries { app.elements[entry]?.isEnabled = false }
        app.add(kAXImageRole, part(4), in: entries[0])
        // The list under the address field of Safari has a group around each row.
        let inGroup = app.add(kAXRowRole, row(5), in: app.add(kAXGroupRole, row(5), in: section))
        app.add(kAXRowRole, row(6), in: app.add(kAXScrollAreaRole, row(6), in: section))
        // Every other element must say that it reacts, also at the last look.
        let group = app.add(kAXGroupRole, row(7), in: section, reactsToClick: true)
        let found = try app.labels()
        #expect(found.numbers == [entries[0], entries[1], inGroup, group])
        for entry in found.numbers { #expect(app.look(at: entry, in: found) == .isThere) }
        app.elements[group]?.reactsToClick = false
        #expect(app.look(at: group, in: found) == .hasChanged)
    }

    /// The buttons in the popover for the format of Notes are like that.
    @Test("A control that is itself an entry of a collection gets its click, although macOS calls it disabled")
    func controlsInACollection() throws {
        let app = FakeTargetApp.withButtons(0)
        let section = app.add(kAXListRole, Self.list, subrole: "AXSectionList")
        let roles = [kAXButtonRole, kAXCheckBoxRole, kAXMenuButtonRole]
        let entries = roles.enumerated().map { app.add($1, row($0), in: section) }
        // A view in an entry tells the truth.
        let inEntry = app.add(kAXButtonRole, row(5), in: app.add(kAXGroupRole, row(5), in: section))
        for button in entries + [inEntry] { app.elements[button]?.isEnabled = false }
        let found = try app.labels()
        #expect(found.numbers == entries && found.controls.map(\.kind) == [.button, .checkBox, .menuButton])
        for entry in entries { #expect(app.look(at: entry, in: found) == .isThere) }
        #expect(try app.suggestions(at: DesktopPoint(x: 310, y: 320), in: row()).numbers == [entries[0]])
        app.elements[section]?.subrole = nil
        #expect(try app.labels().numbers.isEmpty)
    }

    @Test("An element without a kind can be an item anywhere, for example an article in News. A place on a map is none")
    func elementWithoutAKind() throws {
        let app = FakeTargetApp.withButtons(0)
        let article = app.add("AXGenericElement", row(), reactsToClick: true)
        app.add("AXGenericElement", row(1), subrole: "AXMapItem", reactsToClick: true)
        #expect(try app.labels().numbers == [article])
    }

    /// Such an app says of every text and every picture that it can be pressed.
    @Test("In an app that was made for the iPad, only the entries of its lists are items")
    func appForTheIPad() throws {
        let app = FakeTargetApp.withButtons(0), content = app.add(subrole: "iOSContentGroup")
        app.add(kAXStaticTextRole, row(5), in: content, reactsToClick: true)
        app.add(kAXImageRole, row(6), in: content, reactsToClick: true)
        // A list there is a group in which others can change the selection.
        let list = app.add(kAXGroupRole, Self.list, in: content)
        app.elements[list]?.settable = [kAXSelectedChildrenAttribute]
        let text = app.add(kAXStaticTextRole, row(), in: list, reactsToClick: true)
        let picture = app.add(kAXImageRole, row(1), in: list, reactsToClick: true)
        let found = try app.labels()
        #expect(found.numbers == [text, picture] && found.isComplete)
        app.failing = [.canSet]
        let unknown = try app.labels()
        #expect(unknown.numbers.isEmpty && !unknown.isComplete, "nobody knows whether this is a list")
    }

    // MARK: What belongs to an item

    @Test("A row gets one label, also if the app can press or open the parts in it")
    func oneLabel() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let cell = app.add(kAXCellRole, in: row, reactsToClick: true)
        app.add(kAXImageRole, part(4), in: cell, reactsToClick: true)
        // The name of a file, which a person can change.
        app.add(kAXTextFieldRole, part(130), in: cell)
        let found = try app.labels()
        #expect(found.numbers == [row] && found.isComplete && !found.hasCoveredControl)
        #expect(found.point(of: row) == DesktopPoint(x: 450, y: 316))
    }

    @Test("In a table with a field in each column, the fields get the labels, and the row gets none")
    func severalFields() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let fields = [0.0, 100, 200].map { x in
            let cell = app.add(kAXCellRole, DesktopRect(x: 300 + x, y: 300, width: 100, height: 32), in: row)
            return app.add(kAXTextFieldRole, part(x + 10), in: cell)
        }
        #expect(try app.labels().numbers == fields)
    }

    /// Activity Monitor has such a table. Its rows would have ten labels each.
    @Test("An old table has no cells and calls every text a field. There, the row gets the label")
    func rowOfAnOldTable() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        for x in [10.0, 110, 210] { app.add(kAXTextFieldRole, part(x), in: row) }
        let checkbox = app.add(kAXCheckBoxRole, part(255), in: row)
        let found = try app.labels()
        #expect(found.numbers == [row, checkbox] && found.point(of: row) == DesktopPoint(x: 450, y: 316))
        #expect(app.look(at: row, in: found) == .isThere)
    }

    @Test("Buttons and checkboxes in a row get their own labels")
    func controlsInARow() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let checkbox = app.add(kAXCheckBoxRole, part(4), in: row)
        app.add(kAXStaticTextRole, part(130), in: row)
        let button = app.add(kAXButtonRole, part(250), in: row)
        #expect(try app.labels().numbers == [row, checkbox, button])
    }

    /// System Settings has a small button with the name in each row of its sidebar.
    @Test("A control that is alone in a row stands for the row. Its label can lie anywhere in the row")
    func onlyControl() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let button = app.add(kAXButtonRole, part(4), in: app.add(kAXCellRole, in: row), title: "Wi-Fi")
        app.add(kAXStaticTextRole, in: button)
        let found = try app.labels(), control = try #require(found.control(button))
        #expect(found.numbers == [button])
        #expect(control.kind == .button && control.visibleFrame == self.row())
        #expect(control.points == [DesktopPoint(x: 324, y: 316)], "the click goes to the button")
        #expect(app.look(at: button, in: found) == .isThere)
    }

    @Test("A link in the text of a row does not stand for the row, because there are other words too")
    func linkInARow() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let text = app.add(kAXStaticTextRole, in: app.add(kAXCellRole, in: row))
        let link = app.add("AXLink", link(200), in: text)
        #expect(try app.labels().numbers == [row, link])
    }

    /// The app names only the text there.
    @Test("If a link in the text of a row lies in its middle, the click on the row goes to another place")
    func linkInTheMiddleOfARow() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let text = app.add(kAXStaticTextRole, in: row), link = app.add("AXLink", link(130), in: text)
        app.layers = [text, 1]
        let found = try app.labels()
        #expect(found.numbers == [row, link] && found.point(of: row) == DesktopPoint(x: 308, y: 324))
        #expect(app.look(at: row, in: found) == .isThere)
        // If the text is another one now, the click would open its link.
        app.elements[link]?.frame = self.link(4)
        #expect(app.look(at: row, in: found) == .hasChanged)
    }

    @Test("If the app does not say in time what is in the text of a row, nothing there gets a label",
          arguments: [FakeTargetApp.Question.children, .facts])
    func unknownTextInARow(question: FakeTargetApp.Question) throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let text = app.add(kAXStaticTextRole, in: row), link = app.add("AXLink", link(130), in: text)
        app.layers = [text, 1]
        let asked = Locked(0), element = question == .children ? text : link
        app.onMessage = {
            guard $1.element == element, $1.question == question else { return }
            asked.increment()
            // The app has answered when it was asked for everything in the window.
            if asked.value > 1 { $0.clock.advance(by: $1.timeout) }
        }
        let found = try app.labels()
        #expect(found.numbers.isEmpty && !found.isComplete)
    }

    @Test("If the only control in a row is disabled, the row has the label, and its click goes beside that control",
          arguments: [
        (4, DesktopPoint(x: 450, y: 316)), (130, DesktopPoint(x: 308, y: 324)),
    ] as [(Double, DesktopPoint)])
    func onlyControlIsDisabled(_ button: (x: Double, click: DesktopPoint)) throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        app.elements[app.add(kAXButtonRole, part(button.x), in: row)]?.isEnabled = false
        let found = try app.labels()
        #expect(found.numbers == [row] && found.isComplete && found.point(of: row) == button.click)
        #expect(app.look(at: row, in: found) == .isThere)
    }

    /// It has no name either, so the search by name misses nothing.
    @Test("If a disabled control fills a row, no click reaches the row. So it has no label, and nothing is missing")
    func disabledControlFillsARow() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        app.elements[app.add(kAXButtonRole, self.row(), in: row)]?.isEnabled = false
        let found = try app.labels()
        #expect(found.numbers.isEmpty && found.isComplete && !found.hasCoveredControl)
    }

    @Test("The entries of a list in an item are items of their own")
    func listInAnItem() throws {
        let app = FakeTargetApp.withButtons(0), outer = app.add(kAXListRole, Self.list)
        let shelf = app.add(kAXGroupRole, DesktopRect(x: 300, y: 300, width: 300, height: 120), in: outer,
                            reactsToClick: true)
        app.add(kAXStaticTextRole, part(4), in: shelf, reactsToClick: true)
        let inner = app.add(kAXListRole, DesktopRect(x: 300, y: 380, width: 300, height: 32), in: shelf)
        let cards = [4.0, 60].map { app.add(kAXGroupRole, part($0, row: 2), in: inner, reactsToClick: true) }
        #expect(try app.labels().numbers == [shelf] + cards)
    }

    @Test("A text field gets a label, and so does a picture in its text")
    func pictureInAText() throws {
        let app = FakeTargetApp.withButtons(0), text = app.add(kAXTextAreaRole, Self.list)
        let picture = app.add(kAXImageRole, part(4), in: text, reactsToClick: true)
        #expect(try app.labels().numbers == [text, picture])
    }

    /// In the menu of Chrome, "New tab", "New window" and "New Incognito window" share one row.
    @Test("A row of items in a menu gets no label of its own")
    func rowInAMenu() throws {
        let app = FakeTargetApp.withButtons(0), menu = app.addMenu(Self.list)
        app.isFromChromium = true
        let items = (0..<10).map { app.add(kAXMenuItemRole, row($0), in: menu) }
        let inner = app.add(kAXMenuRole, row(4), in: items[4])
        let shared = [4.0, 60].map { app.add(kAXMenuItemRole, part($0, row: 4), in: inner) }
        #expect(Set(try app.labels().numbers) == Set(items[..<4] + shared + items[5...]))
    }

    // MARK: The magnifier

    /// Without a menu, a click on it does the same as a click in the field.
    @Test("The magnifier in a search field gets a label only if it opens a menu", arguments: [true, false])
    func magnifier(hasMenu: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        let field = app.add(kAXTextFieldRole, row(), subrole: kAXSearchFieldSubrole)
        let magnifier = app.add(kAXButtonRole, DesktopRect(x: 304, y: 306, width: 20, height: 20), in: field)
        let clear = app.add(kAXButtonRole, DesktopRect(x: 574, y: 306, width: 20, height: 20), in: field)
        app.elements[field]?.searchButton = magnifier
        app.elements[magnifier]?.actions = [kAXPressAction] + (hasMenu ? [kAXShowMenuAction] : [])
        #expect(try app.labels().numbers == [field] + (hasMenu ? [magnifier] : []) + [clear])
    }

    // MARK: The place of the label

    enum AtTheEnd: CaseIterable { case nothing, partOfTheItem, notification, otherElement }

    @Test("The label of a row goes to its right end, if nothing covers the row there", arguments: AtTheEnd.allCases)
    func labelEnd(_ atTheEnd: AtTheEnd) throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let end = part(256)
        switch atTheEnd {
        case .nothing: break
        case .partOfTheItem: app.add(kAXStaticTextRole, end, in: row)
        case .notification: app.addNotification(end)
        case .otherElement: app.add(kAXGroupRole, end)
        }
        let isFree = atTheEnd == .nothing || atTheEnd == .partOfTheItem
        #expect(try app.labels().control(row)?.labelEnd == (isFree ? 588 : nil))
    }

    @Test("The label of a control that stands for its row goes to the end of the row")
    func labelEndOfTheRow() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let button = app.add(kAXButtonRole, part(4), in: row)
        #expect(try app.labels().control(button)?.labelEnd == 588)
    }

    /// What the app names at the end of a link.
    enum AtTheEndOfALink: CaseIterable { case itsText, anotherText, theGroupAroundIt }

    /// At a link in a text, the app names only the text.
    @Test("The label of a link in a text goes to the end of its words, if nothing covers them there",
          arguments: AtTheEndOfALink.allCases)
    func labelEndOfALink(_ atTheEnd: AtTheEndOfALink) throws {
        let app = FakeTargetApp.withButtons(0), end = DesktopRect(x: 500, y: 300, width: 30, height: 18)
        let around = app.add(
            atTheEnd == .theGroupAroundIt ? kAXGroupRole : kAXStaticTextRole,
            DesktopRect(x: 300, y: 300, width: 400, height: 18))
        let link = app.add("AXLink", DesktopRect(x: 320, y: 300, width: 200, height: 18), in: around)
        switch atTheEnd {
        case .itsText: app.layers = [around, 1]
        case .anotherText: app.layers = [app.add(kAXStaticTextRole, end), around, 1]
        case .theGroupAroundIt: app.elements[app.add(kAXImageRole, end, in: around)]?.namedAs = around
        }
        let control = try #require(app.labels().control(link))
        #expect(control.labelEnd == (atTheEnd == .itsText ? 520 : nil))
    }

    enum InChrome: CaseIterable { case partOfThePage, bubbleOfTheBrowser, notification }

    /// A hit test about the page would take 25 ms for each label.
    @Test("In Chrome, only a window over the end of a control keeps its label from there", arguments: InChrome.allCases)
    func labelEndInChrome(_ atTheEnd: InChrome) throws {
        let app = FakeTargetApp.withButtons(20), page = app.add("AXWebArea", Self.list)
        app.isFromChromium = true
        let field = app.add(kAXTextFieldRole, row(), in: page)
        switch atTheEnd {
        case .partOfThePage: app.add(kAXGroupRole, part(256), in: page)
        case .bubbleOfTheBrowser: app.add(kAXGroupRole, part(256))
        case .notification: app.addNotification(part(256))
        }
        let control = try #require(app.labels().control(field))
        #expect(control.labelEnd == (atTheEnd == .partOfThePage ? 588 : nil))
    }

    @Test("A suggestion has no label, so nothing asks for its place")
    func suggestion() throws {
        let app = FakeTargetApp.withButtons(0), row = app.add(kAXRowRole, row(), reactsToClick: true)
        let found = try app.suggestions(.wholeCell, at: DesktopPoint(x: 450, y: 316), in: Self.list)
        #expect(found.numbers == [row] && found.control(row)?.labelEnd == nil)
        #expect(app.hitTests.count == 1)
    }

    // MARK: The edge of the window

    @Test("Less than 8 points of a row at the edge of the window are too little for a label", arguments: [
        (7.9, false), (8, true),
    ])
    func cutOff(height: Double, hasLabel: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        let row = app.add(
            kAXRowRole, DesktopRect(x: 300, y: 1_100 - height, width: 300, height: 32), reactsToClick: true)
        // This one is not cut off. It is low.
        let low = app.add(kAXButtonRole, DesktopRect(x: 700, y: 1_096, width: 40, height: 4))
        #expect(Set(try app.labels().numbers) == (hasLabel ? [row, low] : [low]))
    }
}
