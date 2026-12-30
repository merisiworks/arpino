import ApplicationServices
import Dispatch
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Which controls of a page in Chrome lie under something else.
///
/// One hit test takes 25 ms there. So the frames must tell most of it, and only a few controls get a hit test.
struct ChromiumCoverTests {
    /// A page with 80 links in 20 rows, all in one group. Before them comes the bar at the top of the page, which is
    /// empty. Between the window and the page, Chrome has groups too.
    private struct Page {
        let app = FakeTargetApp()
        let page: Int, bar: Int, main: Int, links: [Int]

        init(links count: Int = 80) {
            let app = app
            app.isFromChromium = true
            app.addWindow()
            page = app.add("AXWebArea", in: app.add())
            bar = app.add(kAXGroupRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 15), in: page)
            let main = app.add(in: page)
            self.main = main
            links = (0..<count).map {
                app.add("AXLink", DesktopRect(
                    x: 120 + Double($0 % 4) * 200, y: 120 + Double($0 / 4) * 45, width: 100, height: 20), in: main)
            }
        }

        /// Something over the page, with a button in it.
        func addBox(_ frame: DesktopRect?, subrole: String? = nil) -> (box: Int, button: Int) {
            let box = app.add(kAXGroupRole, frame, in: page, subrole: subrole)
            let button = app.add(kAXButtonRole, DesktopRect(x: 1_000, y: 150, width: 60, height: 24), in: box)
            return (box, button)
        }

        /// An open list with options of the full width. Chrome does not tell a hit on their texts.
        func addList(_ frame: DesktopRect, in parent: Int, options count: Int, height: Double = 40) -> [Int] {
            let list = app.add(kAXListRole, frame, in: parent)
            return (0..<count).map {
                let row = DesktopRect(x: frame.x, y: frame.y + Double($0) * height, width: frame.width, height: height)
                let option = app.add(kAXStaticTextRole, row, in: list)
                app.elements[option]?.hiddenText = DesktopRect(
                    x: row.x + 10, y: row.y, width: row.width - 20, height: height)
                return option
            }
        }

        /// All links but the third and the fourth of these rows.
        func links(beside rows: Range<Int>) -> [Int] {
            links.enumerated().filter { !rows.contains($0.offset / 4) || $0.offset % 4 < 2 }.map(\.element)
        }

        /// How many controls got a hit test. Chromium is then asked again and again at the same point. A single
        /// question about a point is only about windows over the page.
        var looks: Int {
            var last: DesktopPoint?, isRepeated = false, looks = 0
            for point in app.hitTests {
                if point == last, !isRepeated { looks += 1 }
                (isRepeated, last) = (point == last, point)
            }
            return looks
        }
    }

    @Test("The links under the bar at the top of the page get no label, and a few hit tests tell it")
    func bar() throws {
        let page = Page(), bar = page.addBox(DesktopRect(x: 100, y: 100, width: 1_600, height: 210))
        let found = try page.app.labels()
        #expect(found.numbers == [bar.button] + page.links[16...])
        #expect(found.isComplete && found.hasCoveredControl)
        #expect(page.looks <= 6)
    }

    @Test("A link that shows through the bar at the top of the page tells nothing about the other links there")
    func holeInTheBar() throws {
        let page = Page(), bar = page.addBox(DesktopRect(x: 100, y: 100, width: 1_600, height: 210))
        page.app.layers = [page.links[15], bar.button, bar.box] + page.links
        #expect(Set(try page.app.labels().numbers) == Set([bar.button] + page.links[15...]))
    }

    @Test("Nothing behind a dialog gets a label, and nothing beside it if a dark layer lies on the page",
          arguments: ["AXApplicationDialog", nil], [true, false])
    func dialog(subrole: String?, hasLayer: Bool) throws {
        let page = Page()
        // The layer has no control in it, so no frame of a control or of something around a control tells about it.
        if hasLayer { page.app.add(kAXGroupRole, in: page.page, subrole: "AXEmptyGroup") }
        let dialog = page.addBox(DesktopRect(x: 500, y: 140, width: 600, height: 500), subrole: subrole)
        let found = try page.app.labels()
        #expect(Set(found.numbers) == Set([dialog.button] + (hasLayer ? [] : page.links(beside: 1..<12))))
        #expect(found.hasCoveredControl)
        #expect(page.looks <= 5)
    }

    /// The menus at the top of GitHub are like that: a list, and one more link below it. Many pages have such a box at
    /// their end, but some have it at the button that opens it, long before the things that it covers.
    @Test("An open list covers what is behind it, but nothing in the same box", arguments: [true, false])
    func openList(comesFirst: Bool) throws {
        let page = Page(), app = page.app, frame = DesktopRect(x: 500, y: 140, width: 600, height: 500)
        let box = app.add(kAXGroupRole, frame, in: comesFirst ? page.bar : page.page)
        let options = page.addList(frame, in: box, options: 10)
        let link = app.add("AXLink", DesktopRect(x: 510, y: 600, width: 50, height: 20), in: box)
        if comesFirst { app.raise(box) }
        let found = try app.labels()
        #expect(Set(found.numbers) == Set(page.links(beside: 1..<12) + options + [link]))
        #expect(found.isComplete && found.hasCoveredControl)
        #expect(page.looks <= 3)
        // As in Chrome. With a whole millisecond, it would take too long to read this page during a look.
        app.messageCost = FakeTargetApp.millisecond / 4
        for control in options + [link] { #expect(app.look(at: control, in: found) == .isThere) }
    }

    /// No option lies on a link here, but on the cards of the links.
    @Test("One hit test tells that an open list lies over everything behind it", arguments: [true, false])
    func listOverCards(comesFirst: Bool) throws {
        let page = Page(links: 0), app = page.app, frame = DesktopRect(x: 500, y: 140, width: 600, height: 400)
        let box = comesFirst ? app.add(kAXGroupRole, frame, in: page.bar) : 0
        let links = (0..<20).map { index in
            let row = DesktopRect(x: 120, y: 120 + Double(index) * 40, width: 1_500, height: 40)
            let card = app.add(kAXGroupRole, row, in: page.main)
            return app.add("AXLink", DesktopRect(x: 1_500, y: row.y, width: 100, height: 20), in: card)
        }
        let parent = comesFirst ? box : app.add(kAXGroupRole, frame, in: page.page)
        let options = page.addList(frame, in: parent, options: 10)
        if comesFirst { app.raise(box) }
        #expect(Set(try app.labels().numbers) == Set(links + options))
        #expect(page.looks <= 3)
    }

    @Test("In a small page too, nothing under an open menu gets a label")
    func smallPage() throws {
        let page = Page(links: 4), app = page.app
        let menu = page.addList(DesktopRect(x: 500, y: 110, width: 600, height: 40), in: page.bar, options: 1)
        app.raise(page.bar)
        #expect(Set(try app.labels().numbers) == Set(page.links(beside: 0..<1) + menu))
    }

    /// npm puts a clear button over the whole page while its suggestions are open, and its messages lie over that.
    @Test("What lies above a cover gets a label, although the cover is as large as the page")
    func messageOverTheCover() throws {
        let page = Page(), app = page.app, cover = app.add(kAXButtonRole, in: page.page)
        let message = app.add(kAXButtonRole, DesktopRect(x: 1_000, y: 100, width: 60, height: 15), in: page.bar)
        app.raise(page.bar)
        #expect(Set(try app.labels().numbers) == [cover, message])
        #expect(page.looks <= 5)
    }

    /// Many pages have such a box for their messages.
    @Test("A message in a clear box over the page covers only what lies under the message")
    func messageInAClearBox() throws {
        let page = Page(), app = page.app
        app.elements[page.main]?.frame = DesktopRect(x: 100, y: 100, width: 1_600, height: 950)
        let message = app.add(
            kAXGroupRole, DesktopRect(x: 500, y: 140, width: 600, height: 100), in: app.add(in: page.page))
        // It lies on a link.
        let button = app.add(kAXButtonRole, DesktopRect(x: 715, y: 160, width: 110, height: 30), in: message)
        app.layers = [button, message] + page.links + [page.main]
        #expect(Set(try app.labels().numbers) == Set(page.links(beside: 1..<3) + [button]))
        #expect(page.looks <= 8)
    }

    @Test("The button in such a message gets a label, and a wide link under the message does not")
    func messageOverAWideLink() throws {
        let page = Page(), app = page.app
        let link = app.add("AXLink", DesktopRect(x: 400, y: 1_030, width: 900, height: 20), in: page.main)
        let message = app.add(
            kAXGroupRole, DesktopRect(x: 500, y: 1_010, width: 600, height: 60), in: app.add(in: page.page))
        let button = app.add(kAXButtonRole, DesktopRect(x: 715, y: 1_025, width: 110, height: 30), in: message)
        app.layers = [button, message, link] + page.links
        #expect(Set(try app.labels().numbers) == Set(page.links + [button]))
    }

    /// Chrome does not describe every box. Then it names the clear box around the message.
    @Test("If a clear box covers one link, a few hit tests tell that it covers no other")
    func messageWithoutADescription() throws {
        let page = Page(), app = page.app, box = page.addBox(nil)
        app.layers = page.links.dropLast() + [box.button, box.box]
        #expect(Set(try app.labels().numbers) == Set(page.links.dropLast() + [box.button]))
        #expect(page.looks <= 6)
    }

    @Test("A small button on a wide field or on a tab covers only its own place", arguments: [
        (kAXTextFieldRole, false), (kAXRadioButtonRole, true),
    ])
    func buttonOnAField(role: String, hidesItsText: Bool) throws {
        let page = Page(), app = page.app, frame = DesktopRect(x: 1_000, y: 120, width: 300, height: 30)
        let field = app.add(role, frame, in: page.main)
        if hidesItsText { app.elements[field]?.hiddenText = DesktopRect(x: 1_010, y: 120, width: 250, height: 30) }
        let button = app.add(kAXButtonRole, DesktopRect(x: 1_270, y: 120, width: 30, height: 30), in: page.main)
        #expect(Set(try app.labels().numbers) == Set(page.links + [field, button]))
    }

    /// For example the field that comes when a person looks for a word in the page, or the question whether to save a
    /// password. Most of them are windows of their own.
    @Test("The links under a bubble of the browser get no label, but the button in it does", arguments: [true, false])
    func bubble(isWindow: Bool) throws {
        let page = Page(), app = page.app, frame = DesktopRect(x: 500, y: 140, width: 600, height: 140)
        let bubble = isWindow ? app.add(in: app.addBubble(frame)) : app.add(kAXGroupRole, frame)
        let button = app.add(kAXButtonRole, DesktopRect(x: 1_000, y: 150, width: 60, height: 24), in: bubble)
        let found = try app.labels()
        #expect(Set(found.numbers) == Set(page.links(beside: 1..<4) + [button]))
        #expect(found.isComplete && found.hasCoveredControl)
        #expect(page.looks == 0)
    }

    @Test("The links under another page get no label, also beside its controls, and a few hit tests tell it",
          arguments: [true, false])
    func pageOverThePage(isWindow: Bool) throws {
        let page = Page(), app = page.app, frame = DesktopRect(x: 500, y: 140, width: 600, height: 500)
        let list = isWindow ? app.addAddressList(frame) : app.add("AXWebArea", frame)
        // On each of the upper links lies another option.
        let options = (0..<10).map {
            app.add("AXLink", DesktopRect(x: 500, y: 140 + Double($0) * 25, width: 600, height: 25), in: list)
        }
        let found = try app.labels()
        #expect(Set(found.numbers) == Set(page.links(beside: 1..<12) + options))
        #expect(found.isComplete && found.hasCoveredControl)
        #expect(page.looks <= 3)
    }

    /// The frame of a link over two lines also holds the words before it.
    @Test("In a text, a link beside a longer one gets its label without a hit test")
    func linksInAText() throws {
        let page = Page(links: 0), app = page.app
        let links = (0..<20).flatMap { index in
            let y = 120 + Double(index) * 45
            return [
                app.add("AXLink", DesktopRect(x: 120, y: y, width: 300, height: 20), in: page.main),
                app.add("AXLink", DesktopRect(x: 120, y: y, width: 600, height: 40), in: page.main),
            ]
        }
        #expect(try app.labels().numbers == links)
        #expect(page.looks == 0)
    }

    @Test("If a cell lies in the middle of a row, only the cell gets a label")
    func cellInARow() throws {
        let page = Page(), app = page.app
        let row = app.add(kAXRowRole, DesktopRect(x: 1_000, y: 120, width: 300, height: 20), in: page.main)
        let cell = app.add(kAXCellRole, DesktopRect(x: 1_100, y: 120, width: 100, height: 20), in: row)
        for item in [row, cell] { app.elements[item]?.settable = [kAXFocusedAttribute] }
        #expect(Set(try app.labels().numbers) == Set(page.links + [cell]))
    }

    /// A row that can have the keyboard, for example a message in a list. It has a checkbox at its side and another
    /// control in its middle.
    private func addRow(
        _ role: String = kAXRowRole, _ inner: String = "AXLink", y: Double, height: Double = 20, in parent: Int,
        of page: Page
    ) -> (row: Int, inner: Int) {
        let app = page.app
        let row = app.add(role, DesktopRect(x: 1_000, y: y, width: 400, height: height), in: parent)
        app.elements[row]?.settable = [kAXFocusedAttribute]
        app.add(kAXCheckBoxRole, DesktopRect(x: 1_004, y: y + 2, width: 16, height: 16), in: row)
        return (row, app.add(inner, DesktopRect(x: 1_150, y: y, width: 100, height: height), in: row))
    }

    @Test("If a link lies in the middle of each row, only the links get labels, and three hit tests tell it")
    func linksInRows() throws {
        let page = Page(links: 0), app = page.app
        let rows = (0..<45).map { addRow(y: 150 + Double($0) * 20, in: page.main, of: page) }
        let found = try app.labels()
        #expect(found.numbers.filter { app.elements[$0]?.role != kAXCheckBoxRole } == rows.map(\.inner))
        #expect(found.isComplete && page.looks == 3)
    }

    /// Six buttons as large as cards, with another button in the middle of each one. The turn of the first card comes
    /// last.
    private func addCards(in page: Page) -> [(card: Int, button: Int)] {
        let app = page.app
        return (0..<6).map { index in
            let y = 150 + Double(index) * 60
            let card = app.add(
                kAXButtonRole, DesktopRect(x: 300, y: y, width: 400, height: 50), in: page.main, title: "Card \(index)")
            let button = DesktopRect(x: 450, y: y + 10, width: 100, height: 30)
            return (card, app.add(kAXButtonRole, button, in: card, title: "Button \(index)"))
        }
    }

    @Test("If no hit test has looked at a card, its name goes along with the button in it")
    func namesOfCards() throws {
        let page = Page(links: 0), cards = addCards(in: page), found = try page.app.labels()
        #expect(found.numbers == cards.map(\.button) && page.looks == 3)
        #expect(found.controls.map(\.name) == (0..<6).map { "Button \($0)" })
        #expect(found.controls.map { $0.outer.map(\.name) } == [["Card 0"], ["Card 1"], ["Card 2"], [], [], []])
    }

    @Test("If the app does not tell the name of such a card in time, a name is missing")
    func missingNameOfACard() throws {
        let page = Page(links: 0), cards = addCards(in: page)
        page.app.onMessage = { app, message in
            if message.question == .name, message.element == cards[1].card { app.clock.advance(by: message.timeout) }
        }
        #expect(try !page.app.labels().hasAllNames)
    }

    @Test("A row with a link at its end keeps its label, also if other rows lose theirs")
    func linkAtTheEndOfARow() throws {
        let page = Page(links: 0), app = page.app
        // Its turn comes last.
        let other = addRow(y: 150, in: page.main, of: page)
        app.move(other.inner, by: 140)
        let rows = (0..<8).map { addRow(y: 200 + Double($0) * 20, in: page.main, of: page) }
        let found = try app.labels()
        #expect(found.numbers.filter { app.elements[$0]?.role != kAXCheckBoxRole }
                == [other.row, other.inner] + rows.map(\.inner))
    }

    /// The turn of this row comes last.
    @Test("But if clicks go past the control in its middle, a row keeps its label, also if other rows lose theirs",
          arguments: [(kAXRowRole, kAXCheckBoxRole, 20), (kAXCellRole, "AXLink", 20), (kAXRowRole, "AXLink", 40)])
    func anotherKindOfRow(role: String, inner: String, height: Double) throws {
        let page = Page(links: 0), app = page.app
        let other = addRow(role, inner, y: 150, height: height, in: page.main, of: page)
        let rows = (0..<8).map { addRow(y: 200 + Double($0) * 20, in: page.main, of: page) }
        app.layers = rows.flatMap { [$0.inner, $0.row] } + [other.row]
        let found = try app.labels()
        #expect(found.numbers.filter { app.elements[$0]?.role != kAXCheckBoxRole && $0 != other.inner }
                == [other.row] + rows.map(\.inner))
    }

    @Test("If clicks go through the links in all rows, all rows get labels")
    func clicksThroughLinksInRows() throws {
        let page = Page(links: 0)
        let rows = (0..<45).map { addRow(y: 150 + Double($0) * 20, in: page.main, of: page).row }
        page.app.layers = rows
        #expect(Set(try page.app.labels().numbers).isSuperset(of: rows))
    }

    @Test("Something transparent over the page covers nothing, and a few hit tests tell it")
    func transparentBox() throws {
        let page = Page(), app = page.app, box = page.addBox(nil)
        app.layers = page.links + [box.button]
        let found = try app.labels()
        #expect(Set(found.numbers) == Set(page.links + [box.button]))
        #expect(found.isComplete && !found.hasCoveredControl)
        #expect(page.looks <= 5)
    }

    /// Chrome gives only the part of a frame that is in view. Of a row outside the view of its list, one point is left.
    @Test("In Chrome, a strip of a control that is lower or narrower than 5 points gets no label",
          arguments: [(100, 4), (100, 5), (4, 20), (5, 20)], [true, false])
    func strip(_ size: (width: Double, height: Double), isFromChromium: Bool) throws {
        let page = Page(links: 0), app = page.app
        app.isFromChromium = isFromChromium
        let strip = app.add(
            "AXLink", DesktopRect(x: 200, y: 200, width: size.width, height: size.height), in: page.main)
        #expect(try app.labels().numbers == (isFromChromium && min(size.width, size.height) < 5 ? [] : [strip]))
    }

    @Test("The choices of a closed pop-up button get no label, although the page lists them")
    func choices() throws {
        let page = Page(), app = page.app
        let button = app.add(kAXPopUpButtonRole, DesktopRect(x: 1_200, y: 120, width: 100, height: 20), in: page.page)
        let list = app.add(kAXListRole, DesktopRect(x: 1_200, y: 140, width: 100, height: 60), in: button)
        app.add(kAXMenuItemRole, DesktopRect(x: 1_200, y: 140, width: 100, height: 20), in: list)
        #expect(Set(try app.labels().numbers) == Set(page.links + [button]))
        // Only the end of the button and of its choice is in this part of the window, and nothing covers them.
        let end = try app.labels(in: DesktopRect(x: 1_280, y: 100, width: 100, height: 100))
        #expect(end.controls.isEmpty && end.isComplete && !end.hasCoveredControl)
    }

    /// Chromium before version 126 gives each choice the frame of the button.
    @Test("A closed pop-up button gets its label also if it has only one choice", arguments: [1, 2])
    func closedButton(choices count: Int) throws {
        let page = Page(), app = page.app, frame = DesktopRect(x: 1_200, y: 120, width: 100, height: 20)
        let button = app.add(kAXPopUpButtonRole, frame, in: page.page), list = app.add(kAXMenuRole, frame, in: button)
        for _ in 0..<count { app.elements[app.add(kAXMenuItemRole, frame, in: list)]?.namedAs = button }
        #expect(Set(try app.labels().numbers) == Set(page.links + [button]))
    }

    /// With `appearance: base-select`, a page draws the open list itself. At a hit in it, the page names the button.
    /// That one lies elsewhere, and so Chromium names what comes last in the page there. Another page can have an
    /// invisible menu in a button.
    @Test("What lies under the open list of a pop-up button gets no label, and its choices get none either",
          arguments: [true, false], [0, 80])
    func openChoices(isOpen: Bool, links count: Int) throws {
        let page = Page(links: 0), app = page.app
        let button = app.add(kAXPopUpButtonRole, DesktopRect(x: 1_200, y: 120, width: 100, height: 20), in: page.page)
        let list = app.add(kAXMenuRole, DesktopRect(x: 1_200, y: 140, width: 200, height: 60), in: button)
        for y in [140.0, 160, 180] {
            let row = DesktopRect(x: 1_200, y: y, width: 200, height: 20)
            app.elements[app.add(kAXMenuItemRole, row, in: list)]?.namedAs = button
        }
        app.elements[button]?.isExpanded = isOpen
        // The choices of a closed one lie in it, so nobody has to ask whether it is open.
        let place = DesktopRect(x: 1_000, y: 120, width: 100, height: 20)
        let closed = app.add(kAXPopUpButtonRole, place, in: page.page)
        app.elements[app.add(kAXMenuItemRole, place, in: app.add(kAXMenuRole, place, in: closed))]?.namedAs = closed
        let below = [145.0, 165, 185, 205].map {
            app.add("AXLink", DesktopRect(x: 1_210, y: $0, width: 60, height: 10), in: page.page)
        }
        let others = (0..<count).map {
            app.add("AXLink", DesktopRect(
                x: 120 + Double($0 % 4) * 200, y: 120 + Double($0 / 4) * 45, width: 100, height: 20), in: page.page)
        }
        let expected = [button, closed] + others + (isOpen ? Array(below.suffix(1)) : below)
        #expect(Set(try app.labels().numbers) == Set(expected))
        #expect(app.asked(.isExpanded) == [button])
    }

    @Test("Up to 8 controls get a hit test each, and more than that only if there is a doubt",
          arguments: [(8, 8), (9, 0)])
    func fewControls(count: Int, looks: Int) throws {
        let page = Page(links: count)
        #expect(try page.app.labels().numbers == page.links)
        #expect(page.looks == looks)
    }

    /// The frame of a link with two lines of text is around both, and its middle often lies beside the text.
    @Test("In a high link, a click goes to its middle only if something is certain to be there", arguments: [
        ([], true),        // a picture without a description
        ([(kAXImageRole, nil, 0, 40)], true), ([(kAXGroupRole, nil, 0, 40)], true),
        ([(kAXStaticTextRole, nil, 10, 20)], true),
        ([(kAXStaticTextRole, nil, 2, 16)], true),        // a box around one line, which lies above the middle
        ([(kAXStaticTextRole, nil, 0, 40)], false),       // two lines
        ([(kAXStaticTextRole, nil, 0, 18), (kAXStaticTextRole, nil, 22, 18)], false),
        (Array(repeating: (kAXStaticTextRole, nil, 0, 18), count: 4) + [(kAXStaticTextRole, nil, 22, 18)], false),
        ([(kAXGroupRole, "AXStrongStyleGroup", 0, 40)], false),
        ([(kAXStaticTextRole, nil, 0, 8), (kAXImageRole, nil, 8, 32)], true),
    ] as [([(role: String, subrole: String?, y: Double, height: Double)], Bool)])
    func highLink(
        content: [(role: String, subrole: String?, y: Double, height: Double)], isInTheMiddle: Bool
    ) throws {
        let page = Page(), app = page.app
        let link = app.add("AXLink", DesktopRect(x: 250, y: 1_030, width: 300, height: 40), in: page.main)
        for part in content {
            app.add(part.role, DesktopRect(x: 250, y: 1_030 + part.y, width: 300, height: part.height), in: link,
                    subrole: part.subrole)
        }
        let begin = DesktopPoint(x: 258, y: 1_060), middle = DesktopPoint(x: 400, y: 1_050)
        #expect(try app.labels().point(of: link) == (isInTheMiddle ? middle : begin))
        // The area with this place has the label.
        let area = DesktopRect(x: 300, y: 100, width: 1_400, height: 1_000)
        #expect(try app.labels(in: area).point(of: link) == (isInTheMiddle ? middle : nil))
        #expect(page.looks == 0)
        // In a square without the beginning of its last line, no place is certain, and the link needs a hit test.
        #expect(try app.suggestions(.wholeCell, at: middle, in: area).point(of: link) == middle)
        #expect(page.looks == (isInTheMiddle ? 0 : 1))
    }

    /// In the other tests, no time passes while Arpino itself works.
    @Test("1,200 buttons that lie on each other do not hold up the search, and some of them get a label")
    func workOfItsOwn() throws {
        let page = Page(links: 0), app = page.app
        for index in 0..<1_200 {
            let x = 200 + Double(index % 40), y = 200 + Double(index / 40)
            app.add(kAXButtonRole, DesktopRect(x: x, y: y, width: 400, height: 300), in: page.main)
        }
        app.messageCost = 0
        let now: @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }, start = now()
        let questions = AppQuestions(reads: app, now: now, pause: { _ in }, isWanted: { true }, end: .max)
        let search = ControlSearch(
            for: .labels(display: quickScope, area: quickScope), questions, asksChromiumApps: true)
        #expect(try !search.run(waitsForPage: { _ in false }).found.controls.isEmpty)
        #expect(now() - start < ControlSearch.longestSearch)
    }

    /// Something over the page with many parts, of which each one covers two links. That needs a hit test for each
    /// link, and there is time for about fifteen.
    private func coverRows(_ rows: Range<Int>, of page: Page, in box: Int) {
        for row in rows {
            for x in [100.0, 500] {
                page.app.add(
                    kAXGroupRole, DesktopRect(x: x, y: 110 + Double(row) * 45, width: 400, height: 40), in: box)
            }
        }
    }

    /// The memory for the ways up from all elements grows with the square of the depth. The fake app needs the main
    /// thread for this page, because only its stack is large enough.
    @MainActor
    @Test("In a page with very many elements around a button, only a part of the way up is read")
    func deepPage() throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        app.messageCost = 0
        var inner = app.add("AXWebArea")
        for _ in 0..<600 { inner = app.add(in: inner) }
        let button = app.add(kAXButtonRole, DesktopRect(x: 300, y: 300, width: 60, height: 24), in: inner)
        let found = try app.labels()
        #expect(found.numbers == [button] && found.isComplete)
        // The search reads all of them once, and for the way up at most a hundred again.
        #expect(app.asked(.facts).count < 800)
    }

    /// The button in the box comes first or last in the page. In the first case, its turn is after the end of the time.
    ///
    /// A window over the page still counts then, because that check has a time of its own.
    @Test("When the time for hit tests is over, a box that has covered every link so far covers the others too",
          arguments: [true, false])
    func boxWithManyParts(comesFirst: Bool) throws {
        let page = Page(), app = page.app
        let box = app.add(
            kAXGroupRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 600), in: comesFirst ? page.bar : page.page)
        let button = app.add(kAXButtonRole, DesktopRect(x: 1_000, y: 150, width: 60, height: 24), in: box)
        coverRows(0..<13, of: page, in: box)
        if comesFirst { app.raise(box) }
        app.addNotification(DesktopRect(x: 100, y: 740, width: 1_600, height: 40))
        let found = try app.labels()
        #expect(Set(found.numbers) == Set([button] + page.links[52..<56] + page.links[60...]))
        #expect(found.isComplete && page.looks < 20)
    }

    /// These come first in the page, so their turn is after the end of the time.
    @Test("Then the frames also tell that the click on a row goes to the control in it, but not to a hidden choice")
    func rowsAfterTheEndOfTheTime() throws {
        let page = Page(), app = page.app
        let rows = (0..<5).map { addRow(y: 900 + Double($0) * 20, in: page.bar, of: page) }
        let place = DesktopRect(x: 1_500, y: 900, width: 100, height: 20)
        let button = app.add(kAXPopUpButtonRole, place, in: page.bar), list = app.add(kAXListRole, place, in: button)
        for _ in 0..<2 { app.add(kAXMenuItemRole, place, in: list) }
        coverRows(0..<13, of: page, in: page.addBox(DesktopRect(x: 100, y: 100, width: 1_600, height: 600)).box)
        app.raise(page.bar)
        let found = try app.labels().numbers
        #expect(Set(found).isSuperset(of: rows.map(\.inner) + [button]))
        #expect(Set(found).isDisjoint(with: rows.map(\.row)))
    }

    @Test("But that is not certain if a link shows through the box, or if the box is around the whole page",
          arguments: [true, false])
    func boxWithHoles(isAroundThePage: Bool) throws {
        let page = Page(), app = page.app
        let bar = page.addBox(isAroundThePage ? nil : DesktopRect(x: 100, y: 100, width: 1_600, height: 1_000))
        coverRows(10..<20, of: page, in: bar.box)
        if !isAroundThePage {
            app.elements[bar.box]?.frame = DesktopRect(x: 100, y: 100, width: 1_600, height: 990)
            app.raise(bar.box)
            app.layers = [page.links[79]] + (app.layers ?? [])
        }
        let found = try app.labels()
        #expect(page.links[..<40].allSatisfy(found.numbers.contains))
    }

    /// The hit tests for the frames can take 0.4 seconds, and those for windows over the page too.
    @Test("In a slow browser a link under a bar can keep its label, but the last look allows no click on it")
    func slowBrowser() throws {
        let page = Page(), app = page.app
        _ = page.addBox(DesktopRect(x: 100, y: 100, width: 1_600, height: 600))
        app.onMessage = { if $1.question == .top { $0.clock.advance(by: 60 * FakeTargetApp.millisecond) } }
        let start = app.clock.value, found = try app.labels()
        #expect(app.clock.value - start < 1_100 * FakeTargetApp.millisecond)
        #expect(found.isComplete && found.hasCoveredControl)
        let link = try #require(page.links.prefix(52).first(where: found.numbers.contains))
        app.onMessage = nil
        #expect(app.look(at: link, in: found) == .hasChanged)
    }
}
