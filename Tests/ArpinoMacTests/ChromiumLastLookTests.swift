import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// The last look at a control in a page of Chromium. It must not count what Chromium only remembers.
struct ChromiumLastLookTests {
    private static let place = DesktopRect(x: 300, y: 300, width: 200, height: 20)
    private static let middle = DesktopPoint(x: 400, y: 310)
    private static let overTheMiddle = DesktopRect(x: 350, y: 300, width: 100, height: 20)
    // Both hold the middle, and each of them has one side of the control. The look begins with the smaller one.
    private static let toTheLeft = DesktopRect(x: 210, y: 300, width: 240, height: 20)
    private static let toTheRight = DesktopRect(x: 350, y: 300, width: 250, height: 20)

    private let app = FakeTargetApp.withButtons(0)
    private let page: Int

    init() {
        app.isFromChromium = true
        // As in Chrome. With a whole millisecond, it would take too long to read a page.
        app.messageCost = FakeTargetApp.millisecond / 4
        page = app.add("AXWebArea")
    }

    /// The entry of a menu that has opened over everything before it in the page. The page keeps a hit on its text for
    /// itself.
    private func openMenu(at place: DesktopRect = place, margin: Double = 0, role: String = kAXMenuItemRole) -> Int {
        let entry = app.add(role, place, in: app.add(kAXMenuRole, place, in: page))
        app.elements[entry]?.hiddenText = DesktopRect(
            x: place.x + margin, y: place.y, width: place.width - 2 * margin, height: place.height)
        return entry
    }

    private func close(_ entry: Int) {
        for part in [entry, app.elements[entry]?.parent].compactMap({ $0 }) { app.elements[part]?.frame = nil }
    }

    /// The page tells the hits on the text in it.
    private func addCell() -> Int {
        let cell = app.add(kAXCellRole, Self.place, in: app.add(kAXTableRole, Self.place, in: page))
        app.elements[cell]?.settable = [kAXFocusedAttribute]
        app.add(kAXStaticTextRole, DesktopRect(x: 380, y: 300, width: 40, height: 20), in: cell)
        return cell
    }

    private func addLink(_ y: Double = 500) -> Int {
        app.add("AXLink", DesktopRect(x: 300, y: y, width: 200, height: 20), in: page)
    }

    /// There is a click on the button, but none if a menu opens over it, or something else whose hits the page tells.
    private func expectClick(
        on button: Int, in found: FoundControls, within milliseconds: UInt64,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var answer: TargetChecks.Answer?
        #expect(
            app.time { answer = app.look(at: button, in: found) } < milliseconds * FakeTargetApp.millisecond,
            sourceLocation: sourceLocation)
        #expect(answer == .isThere, sourceLocation: sourceLocation)
        let frame = try #require(app.elements[button]?.frame)
        for hidesItsText in [true, false] {
            let cover = openMenu(at: frame)
            if !hidesItsText { app.elements[cover]?.hiddenText = nil }
            #expect(app.look(at: button, in: found) == .hasChanged, sourceLocation: sourceLocation)
            close(cover)
        }
        #expect(app.look(at: button, in: found) == .isThere, sourceLocation: sourceLocation)
    }

    /// Bars that Chromium only finds with a hit test: the box that holds them is empty, so a guess goes past them. VS
    /// Code has such bars between the parts of its window.
    private func addBars(_ frames: [DesktopRect]) {
        let empty = app.add(kAXGroupRole, DesktopRect(x: 0, y: 0, width: 1, height: 1), in: page)
        for frame in frames { app.add(kAXImageRole, frame, in: empty) }
    }

    /// An invisible part of something takes the clicks there, and the page does not describe it.
    private func addPart(_ frame: DesktopRect, of element: Int) -> Int {
        let part = app.add(kAXGroupRole, frame, in: nil)
        app.elements[part]?.parent = element
        app.elements[part]?.namedAs = element
        return part
    }

    // MARK: A menu over the control

    @Test("If a menu opens over a button, there is no click, although Chromium goes on naming the button")
    func menuOverAButton() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        #expect(app.look(at: button, in: found) == .isThere)
        let entry = openMenu(), questions = app.questions()
        for _ in 0..<5 {
            questions.pause(ControlHitTest.chromiumDelay)
            #expect(questions.element(at: Self.middle).map(FakeTargetApp.number) == button)
        }
        #expect(app.look(at: button, in: found) == .hasChanged)
        close(entry)
        #expect(app.look(at: button, in: found) == .isThere)
    }

    @Test("The same is true for an entry of another menu, although the page does not tell a hit on that one either",
          arguments: [
        (0, 200, false, kAXMenuItemRole), (50, 200, false, kAXMenuItemRole), (-50, 200, false, kAXMenuItemRole),
        // Both edges of the entry are free. Then only a hit in another control can show what is between them.
        (50, 100, true, kAXMenuItemRole),
        // An option of a list calls itself a text.
        (50, 100, true, kAXStaticTextRole),
    ] as [(Double, Double, Bool, String)])
    func menuOverAMenu(x: Double, width: Double, hasNeighbor: Bool, role: String) throws {
        if hasNeighbor { _ = addLink() }
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        let other = openMenu(at: DesktopRect(x: 300 + x, y: 300, width: width, height: 20), margin: 10, role: role)
        #expect(app.look(at: entry, in: found) == .hasChanged)
        close(other)
        #expect(app.look(at: entry, in: found) == .isThere)
    }

    /// Nothing else is in the page, so no hit in another control can make Chromium guess. An option of a list calls
    /// itself a text.
    @Test("Something that opens only over the middle of a control gets no click",
          arguments: [kAXButtonRole, kAXTextFieldRole, kAXMenuItemRole, kAXPopUpButtonRole], [
              kAXMenuItemRole, kAXStaticTextRole, kAXImageRole, kAXProgressIndicatorRole, kAXLevelIndicatorRole,
          ])
    func narrowCover(role: String, coverRole: String) throws {
        let control = app.add(role, Self.place, in: page)
        if TargetControlRole(accessibilityRole: role)?.hidesItsTextInChromium == true {
            app.elements[control]?.hiddenText = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        }
        let found = try app.labels()
        #expect(app.look(at: control, in: found) == .isThere)
        let entry = openMenu(at: Self.overTheMiddle, margin: 10, role: coverRole)
        #expect(app.look(at: control, in: found) == .hasChanged)
        close(entry)
        #expect(app.look(at: control, in: found) == .isThere)
    }

    @Test("However little time a look has, it never says yes under such a menu")
    func tooLittleTime() throws {
        let entry = openMenu(margin: 10), found = try app.labels(), control = try #require(found.control(entry))
        func isReached(in time: UInt64) -> Bool {
            let questions = app.questions(for: time * FakeTargetApp.millisecond)
            return ChromiumLastLook(
                control: control, known: found.pageContent,
                hitTest: ControlHitTest(questions: questions, window: found.window)).look(at: Self.middle) != nil
        }
        #expect(!isReached(in: 20) && isReached(in: 200))
        _ = openMenu(at: Self.overTheMiddle, margin: 10)
        #expect(!(1...200).contains(where: isReached))
    }

    /// The text and the picture of an entry can change under the pointer.
    @Test("A new text in the entry itself does not cover it")
    func newText() throws {
        let entry = openMenu(margin: 10), found = try app.labels()
        let frame = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        app.elements[app.add(kAXStaticTextRole, frame, in: entry)]?.hiddenText = frame
        #expect(app.look(at: entry, in: found) == .isThere)
    }

    @Test("But a menu or a list that opens in the entry itself covers it", arguments: [true, false])
    func menuInTheEntry(isListBox: Bool) throws {
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        // An option of a list calls itself a text, and there can be groups around it.
        let list = app.add(isListBox ? kAXListRole : kAXMenuRole, Self.overTheMiddle, in: entry)
        let choice = app.add(isListBox ? kAXStaticTextRole : kAXMenuItemRole, in: app.add(in: list))
        app.elements[choice]?.hiddenText = Self.overTheMiddle
        #expect(app.look(at: entry, in: found) == .hasChanged)
        for part in [list, choice] { app.elements[part]?.frame = nil }
        #expect(app.look(at: entry, in: found) == .isThere)
    }

    // MARK: What lies below the control

    /// Such a menu has been there all the time, but the page has only made it transparent.
    @Test("An entry that lay below the control gets no click if it comes up, although its frame is the same as before",
          arguments: [kAXMenuItemRole, kAXStaticTextRole], [
              Self.place, DesktopRect(x: 350, y: 290, width: 300, height: 40),
              DesktopRect(x: 200, y: 300, width: 250, height: 20),
          ])
    func entryFromBelow(role: String, frame: DesktopRect) throws {
        _ = addLink()
        let list = app.add(role == kAXStaticTextRole ? kAXListRole : kAXMenuRole, frame, in: page)
        let other = app.add(role, frame, in: app.add(in: list)), entry = openMenu(margin: 10)
        app.elements[other]?.hiddenText = DesktopRect(
            x: frame.x + 10, y: frame.y, width: frame.width - 20, height: frame.height)
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(list)
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: entry, in: found) } < 300 * FakeTargetApp.millisecond)
        #expect(answer == .hasChanged)
    }

    /// Some pages open a menu only with their styles, as long as the pointer is over its button. A place that shows
    /// something about another entry below it must not hide that.
    @Test("The same is true for a menu that lies in the control itself", arguments: [false, true])
    func menuFromBelowInTheControl(hasAnotherEntryBelow: Bool) throws {
        _ = addLink()
        if hasAnotherEntryBelow { _ = openMenu(at: DesktopRect(x: 340, y: 290, width: 90, height: 40), margin: 10) }
        let entry = openMenu(), menu = app.add(kAXMenuRole, Self.overTheMiddle, in: entry)
        let other = app.add(kAXMenuItemRole, in: menu)
        app.elements[entry]?.hiddenText = DesktopRect(x: 310, y: 300, width: 30, height: 20)
        app.elements[other]?.hiddenText = DesktopRect(x: 360, y: 300, width: 80, height: 20)
        app.raise(1)
        app.layers?.removeAll { [menu, other].contains($0) }
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(menu)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    /// The page tells the hit on a mark. At the middle, Chromium then guesses the text of the control, because that
    /// comes after the menu in the page.
    @Test("A mark in such a menu shows that the menu is on top, whatever Chromium guesses after that")
    func markInAMenuFromBelow() throws {
        _ = addLink()
        let entry = openMenu(), menu = app.add(kAXMenuRole, Self.overTheMiddle, in: entry)
        let other = app.add(kAXMenuItemRole, in: menu)
        let marks = [350.0, 442].map {
            app.add(kAXImageRole, DesktopRect(x: $0, y: 300, width: 8, height: 20), in: other)
        }
        let words = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        app.elements[app.add(kAXStaticTextRole, words, in: entry)]?.hiddenText = words
        app.elements[entry]?.hiddenText = nil
        app.elements[other]?.hiddenText = DesktopRect(x: 360, y: 300, width: 80, height: 20)
        app.raise(1)
        app.layers?.removeAll { ([menu, other] + marks).contains($0) }
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(menu)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    @Test("If the text of the entry reaches both edges, a corner above it or below it tells what is on top",
          arguments: [300.0, 305])
    func entryFromBelowALongText(y: Double) throws {
        _ = addLink()
        let other = openMenu(margin: 10), menu = try #require(app.elements[other]?.parent), entry = openMenu()
        app.elements[entry]?.hiddenText = DesktopRect(x: 300, y: y, width: 200, height: 15)
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(menu)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    /// For example a calendar over a form. If the page tells the text of a day, nothing is on top there. But after a
    /// hit on the mark of the other entry, Chromium only guesses that text.
    @Test("A text in a cell shows that the entry from below is not on top, except if Chromium can have guessed it",
          arguments: [true, false], [true, false])
    func entryFromBelowACell(hasMark: Bool, comesLater: Bool) throws {
        let early = comesLater ? addCell() : nil
        let other = openMenu(), menu = try #require(app.elements[other]?.parent)
        if hasMark { app.add(kAXImageRole, DesktopRect(x: 300, y: 300, width: 8, height: 20), in: other) }
        let cell = early ?? addCell()
        app.raise(try #require(app.elements[cell]?.parent))
        let found = try app.labels()
        #expect(app.look(at: cell, in: found) == .isThere)
        app.raise(menu)
        #expect(app.look(at: cell, in: found) == .hasChanged)
    }

    @Test("If two entries lay below the control, a place on one of them tells nothing about the other one",
          arguments: [0, 1])
    func twoEntriesFromBelow(number: Int) throws {
        _ = addLink()
        let others = [Self.toTheLeft, Self.toTheRight].map { openMenu(at: $0, margin: 10) }
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(try #require(app.elements[others[number]]?.parent))
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    /// Its text fills it, so no place in it tells what is on top.
    @Test("An entry around the control is no other one below it")
    func controlInAnEntry() throws {
        _ = addLink()
        let button = app.add(kAXPopUpButtonRole, Self.overTheMiddle, in: openMenu())
        app.elements[button]?.hiddenText = Self.overTheMiddle
        let found = try app.labels()
        #expect(app.look(at: button, in: found) == .isThere)
    }

    /// The text of the entry hides the other one completely. So the page tells nothing about either of them. A disabled
    /// button at the side of the entry does not change that.
    @Test("If no place tells which of two entries is on top, there is no click",
          arguments: [100.0, 70], [true, false])
    func hiddenBelow(width: Double, hasDisabledButton: Bool) throws {
        _ = addLink()
        app.add(kAXCheckBoxRole, DesktopRect(x: 400 - width / 2, y: 300, width: width, height: 20), in: page)
        let entry = openMenu(margin: 10)
        if hasDisabledButton {
            let place = DesktopRect(x: 470, y: 300, width: 20, height: 20)
            app.elements[app.add(kAXButtonRole, place, in: entry)]?.isEnabled = false
        }
        let found = try app.labels()
        #expect(found.point(of: entry) == Self.middle && app.look(at: entry, in: found) == .hasChanged)
    }

    /// The page tells a hit on that button.
    @Test("If a disabled button lies below the middle of an entry, the click stays there")
    func disabledButtonBelow() throws {
        app.elements[app.add(kAXButtonRole, Self.overTheMiddle, in: page)]?.isEnabled = false
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(found.point(of: entry) == Self.middle && app.look(at: entry, in: found) == .isThere)
    }

    /// For example a checkbox in the page under a menu, or a color in a list. An option of a list calls itself a text.
    @Test("If something small lies below the middle of an entry, the click goes beside it",
          arguments: [(13, 392), (24, 386), (56, 370)] as [(Double, Double)],
          [(kAXCheckBoxRole, true), (kAXStaticTextRole, true), (kAXStaticTextRole, false)])
    func smallBelow(place: (width: Double, click: Double), kind: (role: String, isEnabled: Bool)) throws {
        _ = addLink()
        let (width, click) = place
        let list = kind.role == kAXStaticTextRole ? app.add(in: app.add(kAXListRole, in: page)) : page
        let box = app.add(kind.role, DesktopRect(x: 400 - width / 2, y: 300, width: width, height: 20), in: list)
        app.elements[box]?.isEnabled = kind.isEnabled
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(found.point(of: entry) == DesktopPoint(x: click, y: 310))
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(box)
        #expect(app.look(at: entry, in: found) == .isThere, "it does not matter which of them is on top")
    }

    @Test("In a square of the grid, the click stays in the square, also beside something small")
    func smallBelowInASquare() throws {
        app.add(kAXCheckBoxRole, DesktopRect(x: 388, y: 300, width: 24, height: 20), in: page)
        let entry = openMenu(margin: 10)
        for (left, click) in [(380, 386), (395, 414)] as [(Double, Double)] {
            let square = DesktopRect(x: left, y: 290, width: 60, height: 40)
            let found = try app.suggestions(.manual, at: DesktopPoint(x: 400, y: 310), in: square)
            #expect(found.point(of: entry) == DesktopPoint(x: click, y: 310))
        }
    }

    @Test("If small things lie side by side there, the click goes beside all of them, on the nearer side", arguments: [
        ([388, 364], 414), ([388, 412], 386), ([388, 412, 372], 370), ([388, 412, 371], nil),
        // Between two of them, 4 points are free.
        ([388, 380, 372, 396], 422), ([388, 416, 363], 414),
    ] as [([Double], Double?)])
    func severalSmallOnesBelow(places: [Double], click: Double?) throws {
        for x in places { app.add(kAXCheckBoxRole, DesktopRect(x: x, y: 300, width: 24, height: 20), in: page) }
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(found.point(of: entry) == DesktopPoint(x: click ?? 400, y: 310))
        #expect(app.look(at: entry, in: found) == (click == nil ? .hasChanged : .isThere))
    }

    @Test("When the time of the search is over, the clicks stay where they are")
    func noTimeToMoveTheClick() throws {
        let box = app.add(kAXCheckBoxRole, DesktopRect(x: 388, y: 300, width: 24, height: 20), in: page)
        let entry = openMenu(margin: 10), window = try #require(app.questions().frontWindow())
        for isOver in [false, true] {
            let isWanted = Locked(true)
            app.onMessage = { _, message in
                if isOver, message.element == entry, message.question == .facts { isWanted.value = false }
            }
            let walk = ControlWalk(
                through: window, for: .labels(display: quickScope, area: quickScope), readsStyles: false,
                app.questions(isWanted: { isWanted.value }))
            #expect(walk.controls.map { FakeTargetApp.number($0.element) } == [box, entry])
            #expect(walk.controls.last?.points.first == DesktopPoint(x: isOver ? 400 : 386, y: 310))
            #expect(walk.isComplete == !isOver)
        }
    }

    /// In a slider, each place means another value. A field for a number has two small arrows at its side.
    @Test("The click on a slider or on a field for a number stays where it is, also over something small",
          arguments: [kAXSliderRole, kAXIncrementorRole], [true, false])
    func smallBelowASlider(role: String, hasKnob: Bool) throws {
        app.add(kAXCheckBoxRole, DesktopRect(x: 376, y: 300, width: 48, height: 20), in: page)
        let control = app.add(role, Self.place, in: page)
        if hasKnob { app.add(kAXValueIndicatorRole, DesktopRect(x: 392, y: 302, width: 16, height: 16), in: control) }
        let found = try app.labels()
        #expect(found.point(of: control) == Self.middle && app.look(at: control, in: found) == .isThere)
    }

    /// A text takes no click, and the page tells a hit on a button or a link.
    @Test("If something else lies below the middle, the click stays in the middle",
          arguments: [kAXStaticTextRole, kAXButtonRole, "AXLink"])
    func otherSmallOneBelow(role: String) throws {
        _ = addLink()
        app.add(role, DesktopRect(x: 388, y: 300, width: 24, height: 20), in: page)
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(found.point(of: entry) == Self.middle && app.look(at: entry, in: found) == .isThere)
    }

    @Test("The click on a button or a link stays in the middle, because the page tells a hit on their text",
          arguments: [kAXButtonRole, "AXLink"])
    func smallBelowAButton(role: String) throws {
        app.add(kAXCheckBoxRole, DesktopRect(x: 388, y: 300, width: 24, height: 20), in: page)
        let control = app.add(role, Self.place, in: page), found = try app.labels()
        #expect(found.point(of: control) == Self.middle && app.look(at: control, in: found) == .isThere)
    }

    @Test("If an entry from below has closed or lies somewhere else now, it does not matter", arguments: [true, false])
    func entryFromBelowHasGone(isClosed: Bool) throws {
        _ = addLink()
        let other = openMenu(at: Self.overTheMiddle), menu = try #require(app.elements[other]?.parent)
        let button = app.add(kAXPopUpButtonRole, Self.place, in: page)
        app.elements[button]?.hiddenText = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        let found = try app.labels()
        if isClosed { close(other) } else { for part in [other, menu] { app.move(part, by: 0, 300) } }
        #expect(app.look(at: button, in: found) == .isThere)
    }

    /// A page can show a menu a moment after the pointer has come to its button. The proof that an entry is still below
    /// is at most 60 ms old at the end. If two entries need a place each, the first proof is about 50 ms older.
    @Test("If an entry from below comes up during the look, there is no click, except in the last moment",
          arguments: [([Self.overTheMiddle], 60), ([Self.toTheLeft, Self.toTheRight], 115)]
              as [([DesktopRect], UInt64)])
    func entryFromBelowDuringTheLook(places: [DesktopRect], limit: UInt64) throws {
        _ = addLink()
        let others = places.map { openMenu(at: $0, margin: 10) }
        let menu = try #require(app.elements[others[0]]?.parent)
        let button = app.add(kAXPopUpButtonRole, Self.place, in: page)
        app.elements[button]?.hiddenText = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        let found = try app.labels(), hook = Hook(), before = app.messages.count
        app.onMessage = { _, _ in hook.pass() }
        #expect(app.look(at: button, in: found) == .isThere)
        let messages = app.messages.count - before, comesUp = Locked<UInt64>(0)
        for message in 1...messages {
            app.layers = nil
            hook.once(atPass: message) { [app] in
                comesUp.value = app.clock.value
                app.raise(menu)
            }
            let answer = app.look(at: button, in: found)
            #expect(answer == .hasChanged || app.clock.value - comesUp.value <= limit * FakeTargetApp.millisecond,
                    "message \(message) of \(messages)")
            hook.clear()
        }
        #expect(app.look(at: button, in: found) == .hasChanged)
    }

    /// A page can do that while the pointer is over the control. Chromium goes on naming the text in it.
    @Test("If a part of a control becomes a button during the look, the click does not go, except in the last moment",
          arguments: ["AXLink", kAXCellRole])
    func partBecomesAButton(role: String) throws {
        app.hitTime = 40 * FakeTargetApp.millisecond
        let control = app.add(role, Self.place, in: app.add(kAXTableRole, Self.place, in: page))
        app.elements[control]?.settable = [kAXFocusedAttribute]
        let part = app.add(kAXGroupRole, DesktopRect(x: 380, y: 300, width: 40, height: 20), in: control)
        app.add(kAXStaticTextRole, in: part)
        let found = try app.labels(), hook = Hook(), before = app.messages.count
        app.onMessage = { _, _ in hook.pass() }
        #expect(app.look(at: control, in: found) == .isThere)
        let messages = app.messages.count - before, changed = Locked<UInt64>(0)
        for message in 1...messages {
            app.elements[part]?.role = kAXGroupRole
            hook.once(atPass: message) { [app] in
                changed.value = app.clock.value
                app.elements[part]?.role = kAXButtonRole
            }
            let answer = app.look(at: control, in: found)
            #expect(answer != .isThere || app.clock.value - changed.value <= 40 * FakeTargetApp.millisecond,
                    "message \(message) of \(messages)")
            hook.clear()
        }
        #expect(app.look(at: control, in: found) != .isThere)
    }

    /// To read a long page takes longer than Chromium needs for a hit, and a menu can come up meanwhile without a word
    /// from the page.
    @Test("Nothing that has told what is on top is older than 150 ms, however long it takes to read the page",
          arguments: [0, 400, 600], [[], [overTheMiddle], [toTheLeft, toTheRight]])
    func longPage(texts: Int, places: [DesktopRect]) throws {
        _ = addLink()
        for _ in 0..<texts { app.add(kAXStaticTextRole, DesktopRect(x: 900, y: 700, width: 50, height: 20), in: page) }
        let others = places.map { openMenu(at: $0, margin: 10) }
        let button = app.add(kAXPopUpButtonRole, Self.place, in: page)
        app.elements[button]?.hiddenText = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        let menu = openMenu(at: Self.overTheMiddle, margin: 10)
        close(menu)
        let found = try app.labels(), hook = Hook(), before = app.messages.count
        app.onMessage = { _, _ in hook.pass() }
        // Two entries need a place each, and that takes 60 ms more.
        let isInTime = texts == 0 || texts == 400 && places.count < 2
        #expect(app.look(at: button, in: found) == (isInTime ? .isThere : .unknown))
        let messages = app.messages.count - before, comesUp = Locked<UInt64>(0)
        for message in stride(from: 1, through: messages, by: 7) {
            hook.once(atPass: message) { [app] in
                comesUp.value = app.clock.value
                if let other = others.first, let list = app.elements[other]?.parent { return app.raise(list) }
                for part in [menu, app.elements[menu]?.parent].compactMap({ $0 }) {
                    app.elements[part]?.frame = Self.overTheMiddle
                }
            }
            let answer = app.look(at: button, in: found), age = app.clock.value - comesUp.value
            #expect(answer != .isThere || age <= ControlLook.lifetime, "\(message) of \(messages)")
            hook.clear()
            app.layers = nil
            close(menu)
        }
    }

    /// Each answer takes two messages: which element it is, and what it is like. After the moment, Chromium still tells
    /// what its page has found before.
    @Test("That is also so if Chromium does nothing for a moment, whatever it was asked just then",
          arguments: [kAXButtonRole, kAXPopUpButtonRole])
    func stallDuringTheLook(role: String) throws {
        let button = app.add(role, Self.place, in: page), menu = openMenu(), list = app.elements[menu]?.parent
        if role == kAXPopUpButtonRole {
            app.elements[button]?.hiddenText = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        }
        close(menu)
        let found = try app.labels(), hook = Hook(), before = app.messages.count, comesUp = Locked<UInt64>(0)
        app.onMessage = { _, _ in hook.pass() }
        #expect(app.look(at: button, in: found) == .isThere)
        let messages = app.messages.count - before
        for message in 1...messages {
            hook.once(atPass: message) { [app] in
                comesUp.value = app.clock.value
                for part in [menu, list].compactMap({ $0 }) { app.elements[part]?.frame = Self.place }
                app.clock.advance(by: 200 * FakeTargetApp.millisecond)
            }
            let answer = app.look(at: button, in: found), age = app.clock.value - comesUp.value
            #expect(answer != .isThere || age <= ControlLook.lifetime, "\(message) of \(messages)")
            hook.clear()
            close(menu)
        }
    }

    /// A script can keep the page busy right after it has found a hit. Then Chromium gets the hit only when the script
    /// has ended, and until then a menu can open.
    @Test("That is also so if the page tells its hits late, whenever the menu opens",
          arguments: [20, 60, 100, 160, 200, 250], [200.0, 720])
    func lateHit(milliseconds: UInt64, width: Double) throws {
        let place = DesktopRect(x: 400 - width / 2, y: 300, width: width, height: 20)
        let button = app.add(kAXButtonRole, place, in: page), menu = openMenu(at: Self.overTheMiddle)
        let list = app.elements[menu]?.parent
        close(menu)
        let found = try app.labels(), hook = Hook(), before = app.messages.count, comesUp = Locked<UInt64>(0)
        app.hitTime = milliseconds * FakeTargetApp.millisecond
        app.onMessage = { _, _ in hook.pass() }
        _ = app.look(at: button, in: found)
        let messages = app.messages.count - before
        for message in 1...messages {
            app.forgetHits()
            hook.once(atPass: message) { [app] in
                comesUp.value = app.clock.value
                for part in [menu, list].compactMap({ $0 }) { app.elements[part]?.frame = Self.overTheMiddle }
            }
            let answer = app.look(at: button, in: found), age = app.clock.value - comesUp.value
            #expect(answer != .isThere || age <= ControlLook.lifetime, "\(message) of \(messages)")
            hook.clear()
            close(menu)
        }
    }

    @Test("If several entries lie on each other below the control, one place on the smallest is enough for all")
    func nestedBelow() throws {
        app.messageCost = 0
        _ = addLink()
        for width in [160.0, 100, 130] {
            _ = openMenu(at: DesktopRect(x: 400 - width / 2, y: 300, width: width, height: 20))
        }
        let button = app.add(kAXPopUpButtonRole, Self.place, in: page)
        app.elements[button]?.hiddenText = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        let found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 150 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
    }

    @Test("If the page tells nothing about an entry from below at first, there is no click, whatever is on top",
          arguments: [true, false])
    func silentEntryFromBelow(isGone: Bool) throws {
        _ = addLink()
        let other = openMenu(at: Self.overTheMiddle), entry = app.elements[other]
        let button = app.add(kAXPopUpButtonRole, Self.place, in: page)
        app.elements[button]?.hiddenText = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        let found = try app.labels(), hook = Hook()
        app.onMessage = { app, message in
            app.elements[other] = entry
            if message.element == other, message.question == .facts { hook.pass() }
        }
        hook.once { [app] in
            if isGone { app.elements[other] = nil } else { app.elements[other]?.isPlaceKnown = false }
        }
        #expect(app.look(at: button, in: found) == .hasChanged)
        #expect(app.look(at: button, in: found) == .isThere)
    }

    /// An option of a list calls itself a text.
    @Test("If the page does not tell what is around a text below the control, it counts like an option of a list",
          arguments: [true, false])
    func textWithoutAParent(comesUp: Bool) throws {
        _ = addLink()
        let list = app.add(kAXListRole, Self.place, in: page), option = app.add(kAXStaticTextRole, in: list)
        app.elements[option]?.hiddenText = Self.place
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.elements[option]?.isParentKnown = false
        if comesUp { app.raise(list) }
        #expect(app.look(at: entry, in: found) == (comesUp ? .hasChanged : .isThere))
    }

    /// Most menus open over a page full of texts and pictures.
    @Test("Texts and pictures below an entry need no look of their own, and controls beside its middle neither")
    func contentBelow() throws {
        for role in [kAXStaticTextRole, kAXImageRole] { app.add(role, Self.overTheMiddle, in: page) }
        app.add(kAXCheckBoxRole, DesktopRect(x: 410, y: 300, width: 80, height: 20), in: page)
        let entry = openMenu(margin: 10), found = try app.labels()
        app.messageCost = 0
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: entry, in: found) } <= 100 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
    }

    // MARK: What the page tells about itself

    /// What can keep the page from telling everything that is in view.
    enum Gap: CaseIterable { case noAnswer, fullList, elementWithoutFacts }

    @Test("If the page does not tell everything in view, an entry gets no click", arguments: Gap.allCases)
    func incompletePage(gap: Gap) throws {
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        switch gap {
        case .noAnswer: app.pagesWithoutSearch = [page]
        case .fullList:
            app.pageAnswers[page] = Array(repeating: entry, count: LiveAccessibilityReads.visibleElementLimit)
        case .elementWithoutFacts: app.pageAnswers[page] = [entry, 1_000]
        }
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    @Test("The same is true if it does not tell where something is that keeps a hit for itself", arguments: [
        (kAXMenuItemRole, .hasChanged), (kAXStaticTextRole, .hasChanged), (kAXGroupRole, .isThere),
    ] as [(String, TargetChecks.Answer)])
    func unknownPlace(role: String, answer: TargetChecks.Answer) throws {
        let entry = openMenu(margin: 10), found = try app.labels()
        let other = app.add(role, DesktopRect(x: 900, y: 900, width: 50, height: 20), in: page)
        app.elements[other]?.isPlaceKnown = false
        #expect(app.look(at: entry, in: found) == answer)
    }

    /// For example the message of a chat that somebody else takes back.
    @Test("If something goes while the page is read, the page is read once more")
    func elementGoes() throws {
        let entry = openMenu(margin: 10), text = app.add(kAXStaticTextRole, Self.place, in: page)
        app.move(text, by: 0, 300)
        let found = try app.labels(), before = app.messages.count
        app.onMessage = { app, message in
            if message.question == .facts, message.element == text { app.elements[text] = nil }
        }
        #expect(app.look(at: entry, in: found) == .isThere)
        #expect(app.messages[before...].count { $0.question == .visibleElements } == 2)
    }

    @Test("A menu of the outer page also covers an entry that lies 200 levels deep in an inner page")
    func deepPage() throws {
        app.messageCost = 0
        var inner = app.add("AXWebArea", DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page)
        for _ in 0..<200 { inner = app.add(in: inner) }
        let entry = app.add(kAXMenuItemRole, Self.place, in: inner)
        app.elements[entry]?.hiddenText = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        _ = openMenu(at: Self.overTheMiddle, margin: 10)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    // MARK: Pages and menus that lie elsewhere in the tree

    /// The menu comes earlier in the page. So Chromium goes on naming what is in the inner one.
    @Test("A menu of the whole page also covers an entry in a page that lies in it")
    func innerPage() throws {
        let other = openMenu(at: Self.overTheMiddle), menu = try #require(app.elements[other]?.parent)
        close(other)
        let inner = app.add("AXWebArea", DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page)
        let entry = app.add(kAXMenuItemRole, Self.place, in: inner)
        app.elements[entry]?.hiddenText = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        for part in [menu, other] { app.elements[part]?.frame = Self.overTheMiddle }
        app.raise(menu)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    @Test("If something around an inner page does not answer, nobody knows the menus of the outer one")
    func outerPageIsNotFound() throws {
        let holder = app.add(kAXGroupRole, DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page)
        let entry = app.add(kAXMenuItemRole, Self.place, in: app.add("AXWebArea", in: holder))
        app.elements[entry]?.hiddenText = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        let found = try app.labels(), element = app.elements[holder]
        #expect(app.look(at: entry, in: found) == .isThere)
        app.onMessage = { $0.elements[holder] = $1.element == holder && $1.question == .facts ? nil : element }
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    @Test("The same is true if the menu lies on the next link too, or if there is an empty box around it",
          arguments: [true, false])
    func narrowMenuBesideALink(liesOnTheLink: Bool) throws {
        _ = addLink(330)
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        let frame = DesktopRect(x: 350, y: 300, width: 100, height: liesOnTheLink ? 60 : 20)
        // A guess goes past what is in such a box.
        let box = app.add(kAXGroupRole, liesOnTheLink ? frame : DesktopRect(x: 0, y: 0, width: 1, height: 1), in: page)
        app.elements[app.add(kAXMenuItemRole, frame, in: box)]?.hiddenText = frame
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    @Test("An entry of another menu that moves over the control gets no click")
    func menuThatMoves() throws {
        let entry = openMenu(margin: 10), other = openMenu(at: DesktopRect(x: 350, y: 600, width: 100, height: 20))
        let found = try app.labels(), menu = try #require(app.elements[other]?.parent)
        #expect(app.look(at: entry, in: found) == .isThere)
        for part in [menu, other] { app.elements[part]?.frame = Self.overTheMiddle }
        app.elements[other]?.hiddenText = Self.overTheMiddle
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    /// The list of a search field often comes before the rest of the page, and lies on it.
    @Test("What an open list covers already when the labels come does not cover its entries later")
    func listOverAButton() throws {
        let entry = openMenu(margin: 10), menu = try #require(app.elements[entry]?.parent)
        let button = app.add(kAXPopUpButtonRole, DesktopRect(x: 350, y: 300, width: 250, height: 20), in: page)
        app.raise(menu)
        let found = try app.labels()
        #expect(found.point(of: button) == DesktopPoint(x: 502, y: 310), "beside the list")
        for control in [entry, button] { #expect(app.look(at: control, in: found) == .isThere) }
    }

    /// The entry hides its text, so the look asks at several places.
    @Test("A button in the window of another app gets no click, whenever it appears during the look",
          arguments: [10.0, 0])
    func notificationDuringTheLook(margin: Double) throws {
        _ = addLink()
        let entry = openMenu(margin: margin), found = try app.labels(), hook = Hook(), before = app.messages.count
        app.onMessage = { _, _ in hook.pass() }
        #expect(app.look(at: entry, in: found) == .isThere)
        let messages = app.messages.count - before
        #expect(messages > 10)
        for message in 1...messages {
            hook.once(atPass: message) { [app] in
                let window = app.addNotification(DesktopRect(x: 250, y: 250, width: 300, height: 100))
                app.add(kAXButtonRole, Self.place, in: window)
            }
            #expect(app.look(at: entry, in: found) == .hasChanged, "message \(message) of \(messages)")
            app.windowsAbove = []
            #expect(hook.runs == message)
        }
    }

    @Test("The same is true for an entry of a menu that opens before the look has read the page again")
    func menuDuringTheLook() throws {
        let entry = openMenu(margin: 10), found = try app.labels(), hook = Hook(), before = app.messages.count
        app.onMessage = { _, _ in hook.pass() }
        #expect(app.look(at: entry, in: found) == .isThere)
        let last = try #require(app.messages[before...].lastIndex { $0.question == .visibleElements }) - before + 1
        #expect(last > 10)
        for message in 1...last {
            let other = Locked(0)
            hook.once(atPass: message) { [app, page] in
                other.value = app.add(kAXMenuItemRole, Self.overTheMiddle, in: page)
                app.elements[other.value]?.hiddenText = Self.overTheMiddle
            }
            #expect(app.look(at: entry, in: found) == .hasChanged, "message \(message) of \(last)")
            app.elements[other.value]?.frame = nil
        }
    }

    /// After a hit in another control, Chromium would guess the entry itself here, because it comes last in the page.
    @Test("A menu that shows at one edge of an entry covers it, also if it comes earlier in the page")
    func earlierMenu() throws {
        _ = addLink()
        let place = DesktopRect(x: 350, y: 300, width: 150, height: 20), other = openMenu(at: place, margin: 10)
        close(other)
        let entry = openMenu(margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        let menu = try #require(app.elements[other]?.parent)
        for part in [menu, other] { app.elements[part]?.frame = place }
        app.raise(menu)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    /// The page tells that nothing is on top there. But if it is busy, nobody knows that in time.
    @Test("Something new at the point can be a cover, also if clicks go through it. The next search knows it",
          arguments: [DesktopRect(x: 390, y: 300, width: 20, height: 20), nil])
    func clearBox(place: DesktopRect?) throws {
        _ = addLink()
        let entry = openMenu(margin: 10), found = try app.labels()
        app.add(kAXGroupRole, place, in: page)
        app.raise(entry)
        #expect(app.look(at: entry, in: found) == .hasChanged)
        app.forgetHits()
        #expect(app.look(at: entry, in: try app.labels()) == .isThere)
    }

    /// For example the number of new messages. A hit on it tells nothing about the entry.
    @Test("If something small lies at the first place where the entry lies over another control, the next place counts")
    func badge() throws {
        _ = addLink()
        let other = openMenu(at: Self.toTheRight, margin: 10), entry = openMenu(margin: 10)
        let badge = app.add(kAXImageRole, DesktopRect(x: 480, y: 290, width: 20, height: 16), in: page)
        let found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(try #require(app.elements[other]?.parent))
        app.layers?.insert(badge, at: 0)
        #expect(app.look(at: entry, in: found) == .hasChanged)
    }

    @Test("A menu covers a row, also if it lies on all buttons in the row")
    func buttonsUnderAMenu() throws {
        _ = addLink()
        let row = app.add(kAXRowRole, Self.place, in: page)
        app.elements[row]?.settable = [kAXFocusedAttribute]
        for x in [360.0, 380, 410] {
            app.add(kAXButtonRole, DesktopRect(x: x, y: 300, width: 10, height: 20), in: row)
        }
        let found = try app.labels()
        #expect(app.look(at: row, in: found) == .isThere)
        _ = openMenu(at: DesktopRect(x: 350, y: 300, width: 100, height: 20))
        #expect(app.look(at: row, in: found) == .hasChanged)
    }

    @Test("A tab is free although something small lies at its edge, or although the box around it shows there",
          arguments: [true, false])
    func edgeOfATab(showsTheBox: Bool) throws {
        _ = addLink()
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let box = app.add(kAXGroupRole, Self.place, in: bar)
        let tab = app.add(kAXRadioButtonRole, Self.place, in: box, subrole: "AXTabButton")
        app.elements[tab]?.hiddenText = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        let mark = app.add(kAXImageRole, DesktopRect(x: 490, y: 300, width: 10, height: 20), in: box)
        if showsTheBox { app.elements[mark]?.namedAs = box }
        let found = try app.labels()
        #expect(app.look(at: tab, in: found) == .isThere)
        _ = openMenu()
        #expect(app.look(at: tab, in: found) == .hasChanged)
    }

    @Test("An entry that is full of text is found by what comes last in the page, after a hit in another control")
    func fullOfText() throws {
        // The nearest link lies under the menu. There, the page does not tell the hit.
        _ = [addLink(330), addLink()]
        let entry = openMenu(), found = try app.labels()
        _ = openMenu(at: DesktopRect(x: 300, y: 320, width: 200, height: 40))
        #expect(app.look(at: entry, in: found) == .isThere)
        let other = openMenu()
        #expect(app.look(at: entry, in: found) == .hasChanged)
        close(other)
        #expect(app.look(at: entry, in: found) == .isThere)
    }

    /// Many pages begin with such links for the keyboard, for example "Skip to main content".
    @Test("The nearest link helps, and not one of those that the page hides at its top")
    func hiddenLinks() throws {
        for number in 0..<100 {
            let frame = DesktopRect(x: 110 + Double(number) * 10, y: 110, width: 5, height: 5)
            app.elements[app.add("AXLink", frame, in: page)]?.namedAs = page
        }
        _ = addLink()
        let entry = openMenu(), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
    }

    /// The page tells no hit on the text of the other entries. And the links under the menu are not on top.
    @Test("The nearest link beside a menu helps, and not the other entries or the links under them")
    func linkBesideAMenu() throws {
        for inset in [10.0, 20, 30] {
            let size = (width: 200 + 2 * inset, height: 20 + 2 * inset)
            app.add("AXLink", DesktopRect(
                x: 300 - inset, y: 300 - inset, width: size.width, height: size.height), in: page)
        }
        _ = addLink()
        let menu = app.add(kAXMenuRole, DesktopRect(x: 300, y: 300, width: 200, height: 80), in: page)
        let entries = [300.0, 320, 340, 360].map { y in
            let frame = DesktopRect(x: 300, y: y, width: 200, height: 20)
            let entry = app.add(kAXMenuItemRole, frame, in: menu)
            app.elements[entry]?.hiddenText = frame
            return entry
        }
        let found = try app.labels()
        #expect(app.look(at: entries[0], in: found) == .isThere)
    }

    /// The page can just be busy. Then something else could be on top.
    @Test("If nothing in the page can show an entry that is full of text, there is no click")
    func nothingHelps() throws {
        let entry = openMenu(), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .unknown)
    }

    /// The page tells a hit on the picture, and beside the text it names the tab.
    @Test("A tab with a picture at its middle gets its click, whichever hit Chromium has got last")
    func pictureInATab() throws {
        let tab = app.add(kAXRadioButtonRole, Self.place, in: page, subrole: "AXTabButton")
        app.elements[tab]?.hiddenText = DesktopRect(x: 330, y: 300, width: 60, height: 20)
        app.add(kAXImageRole, DesktopRect(x: 392, y: 302, width: 16, height: 16), in: tab)
        // To read all of this takes longer than Chromium needs for a hit.
        for _ in 0..<150 { app.add(kAXStaticTextRole, DesktopRect(x: 900, y: 700, width: 50, height: 20), in: page) }
        let found = try app.labels()
        app.findsHitsInTurn = true
        for milliseconds in UInt64(1)...20 {
            app.clock.advance(by: 1_000 * FakeTargetApp.millisecond)
            app.hitTime = milliseconds * FakeTargetApp.millisecond
            #expect(app.look(at: tab, in: found) == .isThere, "\(milliseconds) ms")
        }
    }

    /// The text of this button begins at its left edge. And the part of the page that holds it is too small, so
    /// Chromium cannot guess it.
    @Test("If the text reaches one edge, the corner above that edge tells whether the button is free")
    func textAtOneEdge() throws {
        _ = addLink()
        let holder = app.add(kAXGroupRole, DesktopRect(x: 300, y: 300, width: 3, height: 40), in: page)
        let button = app.add(kAXPopUpButtonRole, DesktopRect(x: 300, y: 300, width: 70, height: 40), in: holder)
        app.elements[button]?.hiddenText = DesktopRect(x: 300, y: 308, width: 58, height: 24)
        let found = try app.labels()
        #expect(app.look(at: button, in: found) == .isThere)
        // It covers only the text.
        let entry = openMenu(at: DesktopRect(x: 300, y: 308, width: 58, height: 24))
        #expect(app.look(at: button, in: found) == .hasChanged)
        close(entry)
        #expect(app.look(at: button, in: found) == .isThere)
    }

    /// There is no other button and no link in the page. A hit in the corner of a round tab goes to what is around it.
    @Test("A tab is free if its text leaves only the corners, or if it is round and has only its edges",
          arguments: [true, false])
    func shapeOfATab(isRound: Bool) throws {
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 60), in: page)
        let frame = DesktopRect(x: 300, y: 300, width: 200, height: 40)
        let tab = app.add(kAXRadioButtonRole, frame, in: bar, subrole: "AXTabButton")
        app.elements[tab]?.hiddenText = isRound
            ? DesktopRect(x: 310, y: 300, width: 180, height: 40) : DesktopRect(x: 300, y: 308, width: 200, height: 24)
        for x in isRound ? [300.0, 490] : [] {
            let corner = app.add(kAXGroupRole, DesktopRect(x: x, y: 300, width: 10, height: 10), in: bar)
            app.elements[corner]?.namedAs = bar
        }
        let found = try app.labels()
        #expect(app.look(at: tab, in: found) == .isThere)
        _ = openMenu(at: frame)
        #expect(app.look(at: tab, in: found) == .hasChanged)
    }

    /// Pages show such a layer while they work. It holds nothing, and Chromium names it everywhere.
    @Test("Under an empty layer over the whole page there is no click, whatever the control is",
          arguments: [kAXButtonRole, kAXMenuItemRole])
    func emptyLayer(role: String) throws {
        _ = addLink()
        let control = app.add(role, Self.place, in: page), found = try app.labels()
        #expect(app.look(at: control, in: found) == .isThere)
        let empty = app.add(in: page, subrole: "AXEmptyGroup")
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: control, in: found) } < 50 * FakeTargetApp.millisecond)
        #expect(answer == .hasChanged)
        // What Chromium names at first can also be an old answer. So the look goes on until its time is over.
        app.forgetHits(but: empty)
        #expect(app.look(at: control, in: found) == .unknown)
    }

    @Test("A window of another app over the control ends the look at once")
    func notificationBeforeTheLook() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        let window = app.addNotification(DesktopRect(x: 250, y: 250, width: 300, height: 100))
        app.add(kAXButtonRole, Self.place, in: window)
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 10 * FakeTargetApp.millisecond)
        #expect(answer == .hasChanged)
    }

    // MARK: How the page answers

    /// The page tells the hits on the text in a cell.
    @Test("The look ends as soon as the page has answered",
          arguments: [kAXButtonRole, kAXCellRole], [(20, 50), (1, 34)])
    func time(role: String, limits: (pageNeeds: UInt64, lookTakes: UInt64)) throws {
        app.messageCost = 0
        app.hitTime = limits.pageNeeds * FakeTargetApp.millisecond
        let control = role == kAXCellRole ? addCell() : app.add(role, Self.place, in: page), found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: control, in: found) } < limits.lookTakes * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
    }

    /// For example in a drawing app: its buttons lie on the canvas, and the canvas fills the page.
    @Test("If Chromium names the same at all places beside a button, the edges of the button help",
          arguments: [(false, 150), (true, 350)] as [(Bool, UInt64)])
    func buttonOnACanvas(hasHandle: Bool, milliseconds: UInt64) throws {
        let canvas = app.add(kAXImageRole, in: page), button = app.add(kAXButtonRole, Self.place, in: page)
        if hasHandle {
            // The canvas draws it over one edge of the button.
            let handle = app.add(kAXGroupRole, DesktopRect(x: 490, y: 300, width: 10, height: 20), in: page)
            app.elements[handle]?.namedAs = canvas
        }
        let found = try app.labels()
        app.forgetHits(but: canvas)
        try expectClick(on: button, in: found, within: milliseconds)
    }

    /// Most texts begin at the left edge.
    @Test("On the text of a menu entry it takes 100 ms, and twice as long if the text reaches both edges",
          arguments: [(310, 180, 100), (300, 150, 100), (300, 200, 210)] as [(Double, Double, UInt64)])
    func timeOnText(x: Double, width: Double, milliseconds: UInt64) throws {
        app.messageCost = 0
        _ = addLink()
        let entry = openMenu()
        app.elements[entry]?.hiddenText = DesktopRect(x: x, y: 300, width: width, height: 20)
        let found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: entry, in: found) } <= milliseconds * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
    }

    @Test("A slow page gets its time, also if Chromium already knows what lies beside the button")
    func placeBesideIsKnown() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        app.hitTime = 0
        let questions = app.questions()
        for _ in 0..<2 { _ = questions.element(at: DesktopPoint(x: 1_000, y: 1_000)) }
        app.hitTime = 100 * FakeTargetApp.millisecond
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 200 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
    }

    @Test("A page that has much to do gets more time. But if each answer comes too late to count, there is no click",
          arguments: [(20, true), (40, true), (80, true), (160, false), (1_000, false)])
    func slowPage(milliseconds: UInt64, isInTime: Bool) throws {
        // Only below it, there is a place in the page beside it.
        let button = app.add(kAXButtonRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 900), in: page)
        let found = try app.labels()
        app.hitTime = milliseconds * FakeTargetApp.millisecond
        #expect(app.look(at: button, in: found) == (isInTime ? .isThere : .unknown))
    }

    @Test("A late answer about the place beside a button is no answer about the button")
    func lateAnswer() throws {
        let row = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let button = app.add(kAXButtonRole, Self.place, in: row), found = try app.labels()
        for isCovered in [false, true] {
            if isCovered { _ = openMenu() }
            // Chromium knows the page itself then, and not the row.
            app.hitTime = 0
            let questions = app.questions()
            for _ in 0..<2 { _ = questions.element(at: DesktopPoint(x: 1_000, y: 1_000)) }
            app.hitTime = 40 * FakeTargetApp.millisecond
            #expect(app.look(at: button, in: found) == (isCovered ? .hasChanged : .isThere))
        }
    }

    @Test("If a late answer comes between, the look goes on until the page names the button again")
    func timeOfTheHit() throws {
        let row = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let button = app.add(kAXButtonRole, Self.place, in: row), found = try app.labels()
        let control = try #require(found.control(button)), askedAt = Collector<UInt64>()
        let hitTest = ControlHitTest(questions: app.questions(), window: found.window)
        app.onMessage = { app, message in if message.question == .top { askedAt.append(app.clock.value) } }
        var before = 0
        let time = hitTest.timeOfHit(on: control, at: Self.middle, known: [:]) {
            // The last question of all has named the button.
            app.clock.advance(by: app.hitTime)
            app.hitTime = 0
            for _ in 0..<2 { _ = hitTest.questions.element(at: DesktopPoint(x: 250, y: 310)) }
            app.hitTime = 20 * FakeTargetApp.millisecond
            before = askedAt.values.count
            return true
        }
        // The first question was at the button, and the second one beside it. What the page told then counts from the
        // third one.
        #expect(time == askedAt.values[2] && askedAt.values.count > before + 2)
    }

    /// Some banners ask how much to give. Each sum is a radio button in a card, and a click on the card means it.
    @Test("If everything close to a radio button stands for it, a place further away tells whether it is free")
    func cardOfARadioButton() throws {
        let banner = app.add(kAXGroupRole, DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page)
        let card = app.add(kAXGroupRole, DesktopRect(x: 300, y: 300, width: 400, height: 100), in: banner)
        let choice = app.add(kAXRadioButtonRole, DesktopRect(x: 320, y: 340, width: 20, height: 20), in: card)
        app.elements[card]?.namedAs = choice
        let found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: choice, in: found) } < 90 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
        _ = openMenu(at: DesktopRect(x: 310, y: 330, width: 100, height: 40))
        #expect(app.look(at: choice, in: found) == .hasChanged)
    }

    @Test("If something else lies at all edges of the page, a place closer to a button helps")
    func edgesOfThePage() throws {
        for (x, y, width, height) in [
            (100, 100, 1_600, 40), (100, 1_060, 1_600, 40), (100, 100, 40, 1_000), (1_660, 100, 40, 1_000),
        ] as [(Double, Double, Double, Double)] {
            app.add(kAXGroupRole, DesktopRect(x: x, y: y, width: width, height: height), in: page)
        }
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        try expectClick(on: button, in: found, within: 80)
    }

    /// Close to a button, the page can have found an invisible part of it. A text has no such parts, and a control that
    /// hides its text is asked at its edges too.
    @Test("One place close to a control is enough, if the page names a text in it or if the control hides its text",
          arguments: [("AXLink", 60), (kAXPopUpButtonRole, 90)] as [(String, UInt64)])
    func onePlaceIsEnough(role: String, milliseconds: UInt64) throws {
        let box = app.add(kAXGroupRole, DesktopRect(x: 270, y: 290, width: 260, height: 40), in: page)
        let control = app.add(role, Self.place, in: box), text = DesktopRect(x: 380, y: 300, width: 40, height: 20)
        if role == kAXPopUpButtonRole {
            app.elements[control]?.hiddenText = text
        } else {
            app.add(kAXStaticTextRole, text, in: control)
        }
        let found = try app.labels()
        // So the places at the edges of the page tell nothing at first.
        app.forgetHits(but: page)
        try expectClick(on: control, in: found, within: milliseconds)
    }

    @Test("If there are such bars at all places beside a button, the frames tell what is on top")
    func barsAroundAButton() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page)
        _ = addLink()
        for (outer, inset) in [(Self.place, -7.0), (DesktopRect(x: 100, y: 100, width: 1_600, height: 1_000), 0)] {
            let width = outer.width - 2 * inset, height = outer.height - 2 * inset
            let x = outer.x + inset, y = outer.y + inset
            addBars([
                DesktopRect(x: x, y: y, width: 4, height: height),
                DesktopRect(x: x + width - 4, y: y, width: 4, height: height),
                DesktopRect(x: x, y: y, width: width, height: 4),
                DesktopRect(x: x, y: y + height - 4, width: width, height: 4),
            ])
        }
        let found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 150 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
        _ = openMenu()
        #expect(app.look(at: button, in: found) == .hasChanged)
    }

    /// At the top of GitHub, the links take all clicks up to the edge of the page, and a dialog lies over some of them.
    @Test("If something below a button is larger than its frame, another place beside the button helps")
    func largerThingBelow() throws {
        let link = app.add("AXLink", DesktopRect(x: 250, y: 290, width: 300, height: 40), in: page)
        let box = app.add(kAXGroupRole, DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page)
        let button = app.add(kAXButtonRole, Self.place, in: box)
        let part = addPart(DesktopRect(x: 250, y: 100, width: 300, height: 230), of: link)
        app.layers = [button, box, part, link, page]
        let found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 140 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
        app.layers = [part, link, button, box, page]
        #expect(app.look(at: button, in: found) == .hasChanged)
    }

    /// The list under the search field of DuckDuckGo lies over such a bar. And the bars of that page and of GitHub have
    /// buttons of their own.
    @Test("If a bar takes all clicks at both sides of the page, a place closer to a button in it or over it helps",
          arguments: [false, true], [1, 20])
    func largerBar(isBelow: Bool, milliseconds: UInt64) throws {
        app.hitTime = milliseconds * FakeTargetApp.millisecond
        let menu = openMenu(at: Self.overTheMiddle)
        // Above and below the button, something else lies at the edge of the page.
        let edges = [100.0, 1_060].map { y in
            app.add(kAXGroupRole, DesktopRect(x: 100, y: y, width: 1_600, height: 40), in: page)
        }
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 280, width: 1_400, height: 60), in: page)
        let box = app.add(kAXGroupRole, DesktopRect(x: 270, y: 290, width: 260, height: 40), in: isBelow ? page : bar)
        let button = app.add(kAXPopUpButtonRole, Self.place, in: box)
        app.elements[button]?.hiddenText = DesktopRect(x: 370, y: 300, width: 60, height: 20)
        let part = addPart(DesktopRect(x: 100, y: 280, width: 1_600, height: 60), of: bar)
        let layers = [button, box, part, bar] + edges + [page]
        app.layers = layers
        let found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 300 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
        app.layers = [menu] + layers
        #expect(app.look(at: button, in: found) != .isThere)
    }

    @Test("A button can become larger under the pointer during the look, up to the place beside it",
          arguments: [false, true])
    func largerButton(isCovered: Bool) throws {
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels(), hook = Hook()
        if isCovered { _ = openMenu(at: Self.overTheMiddle) }
        app.onMessage = { if $1.question == .top { hook.pass() } }
        for question in 1...4 {
            app.elements[button]?.frame = Self.place
            hook.once(atPass: question) { [app] in
                app.elements[button]?.frame = DesktopRect(x: 290, y: 290, width: 220, height: 40)
            }
            #expect(app.look(at: button, in: found) == (isCovered ? .hasChanged : .isThere), "question \(question)")
            #expect(hook.runs == question)
        }
    }

    @Test("However much is in view, a button needs no look at all of it")
    func buttonInALongPage() throws {
        for _ in 0..<800 { app.add(kAXStaticTextRole, DesktopRect(x: 900, y: 700, width: 50, height: 20), in: page) }
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 80 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
    }

    @Test("If a window of another app lies beside a button, it does not matter, although that app hangs")
    func notificationBesideAButton() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        // It covers the first of these places.
        let window = app.addNotification(DesktopRect(x: 300, y: 50, width: 200, height: 100))
        app.work[app.add(kAXButtonRole, in: window)] = FakeTargetApp.forever
        try expectClick(on: button, in: found, within: 80)
    }

    /// For example at a bar that shows how much of the page has loaded. It has come up since the labels came.
    @Test("If the page tells nothing at the first place beside a button, the next ones help")
    func silentBar() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        let frame = DesktopRect(x: 100, y: 100, width: 1_600, height: 4)
        app.elements[app.add(kAXProgressIndicatorRole, frame, in: page)]?.hiddenText = frame
        var answer: TargetChecks.Answer?
        #expect(app.time { answer = app.look(at: button, in: found) } < 240 * FakeTargetApp.millisecond)
        #expect(answer == .isThere)
        _ = openMenu()
        #expect(app.look(at: button, in: found) != .isThere)
    }

    // MARK: A page in the page

    /// The page around it answers at once, and the inner one is busy. So its answer comes from before the dialog.
    @Test("If a dialog of the outer page has come up, a late answer of the inner page does not count")
    func lateAnswerOfAnInnerPage() throws {
        let frame = DesktopRect(x: 200, y: 200, width: 600, height: 400)
        let dialog = app.add(kAXGroupRole, frame, in: page), box = app.add(kAXGroupRole, frame, in: page)
        let button = app.add(kAXButtonRole, Self.place, in: app.add("AXWebArea", frame, in: box))
        app.outerHitTime = FakeTargetApp.millisecond
        let found = try app.labels()
        #expect(app.look(at: button, in: found) == .isThere)
        let start = app.clock.value
        app.busyTimes = [(start, start + 300 * FakeTargetApp.millisecond)]
        _ = app.questions().element(at: Self.middle)
        app.raise(dialog)
        app.clock.advance(by: 200 * FakeTargetApp.millisecond)
        #expect(app.look(at: button, in: found) != .isThere)
    }

    // MARK: Controls without a place of their own

    /// Chromium names the video at each of its buttons, and also in the bar around them.
    @Test("The buttons of a video get their clicks, but not under a menu")
    func video() throws {
        let video = app.addPlayer(
            DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page,
            time: DesktopRect(x: 220, y: 570, width: 560, height: 20)).player
        app.closedElements = [video]
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: video)
        let button = app.add(kAXButtonRole, Self.place, in: bar), found = try app.labels()
        app.forgetHits(but: video)
        try expectClick(on: button, in: found, within: 110)
    }

    @Test("Chromium names a date as a whole. Its day, its month and its year still get their clicks",
          arguments: [kAXDateFieldRole, kAXTimeFieldRole])
    func partsOfADate(role: String) throws {
        let field = app.add(role, Self.place, in: page), group = app.add(in: field)
        app.closedElements = [field]
        let parts = [300.0, 325, 350].map {
            app.add(kAXIncrementorRole, DesktopRect(x: $0, y: 302, width: 20, height: 16), in: group)
        }
        let found = try app.labels()
        #expect(parts.allSatisfy { app.look(at: $0, in: found) == .isThere })
        _ = openMenu()
        #expect(parts.allSatisfy { app.look(at: $0, in: found) != .isThere })
    }

    /// Chromium names an option of `<select size="3">` only at its text.
    @Test("Each option of a list box gets its click, also beside its text, but not under a menu", arguments: [40, 160])
    func listBox(textWidth: Double) throws {
        let options = app.addListBox(
            DesktopRect(x: 299, y: 279, width: 202, height: 62), in: app.add(in: page), textWidth: textWidth).options
        let found = try app.labels()
        #expect(found.numbers == options)
        for option in options { #expect(app.look(at: option, in: found) == .isThere) }
        _ = openMenu()
        #expect(app.look(at: options[1], in: found) != .isThere)
    }

    /// The sort order of Amazon is an example. The page keeps its own button out of its tree until that button has the
    /// keyboard, for example after a click.
    @Test("A pop-up button gets its click also under a button that the page draws, but not under a layer",
          arguments: [true, false], [true, false])
    func drawnPopUpButton(hidesItsText: Bool, isDescribed: Bool) throws {
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let place = DesktopRect(x: 300, y: 300, width: 200, height: 24), group = app.add(kAXGroupRole, place, in: bar)
        let list = app.add(kAXPopUpButtonRole, Self.place, in: group)
        if hidesItsText { app.elements[list]?.hiddenText = DesktopRect(x: 370, y: 300, width: 60, height: 20) }
        _ = addLink()
        let drawn = isDescribed ? app.add(kAXGroupRole, place, in: group) : addPart(place, of: group)
        app.raise(1)
        app.layers = [drawn] + (app.layers ?? [])
        let found = try app.labels()
        #expect(found.numbers.contains(list))
        #expect(app.look(at: list, in: found) == .isThere)
        app.layers = [addPart(place, of: bar)] + (app.layers ?? [])
        #expect(app.look(at: list, in: found) != .isThere)
    }

    /// Chromium draws the button in it itself. At a hit there, it names only the page.
    @Test("A field for a file gets its click, although its button is no part of the page")
    func fileField() throws {
        _ = addLink()
        let field = app.add(kAXButtonRole, Self.place, in: page), found = try app.labels()
        let button = app.add(kAXGroupRole, DesktopRect(x: 300, y: 300, width: 87, height: 20), in: field)
        app.elements[button]?.namedAs = page
        try expectClick(on: field, in: found, within: 100)
        // If the button lies at the middle too, nothing tells it from a layer over the page.
        app.elements[button]?.frame = DesktopRect(x: 300, y: 300, width: 120, height: 20)
        #expect(app.look(at: field, in: found) != .isThere)
    }

    /// In `<a><svg></svg> <span>All</span></a>`, Chromium names the page at the space between the picture and the word.
    @Test("A link gets its click also if the page does not know what lies at its middle", arguments: [1, 5, 20, 40])
    func spaceInALink(milliseconds: UInt64) throws {
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let link = app.add("AXLink", Self.place, in: bar), found = try app.labels()
        app.hitTime = milliseconds * FakeTargetApp.millisecond
        let space = app.add(kAXGroupRole, in: nil)
        app.elements[space]?.parent = link
        app.elements[space]?.namedAs = page
        app.layers = [space, link, bar, page]
        // A space is narrow. Something larger there is a layer over the page.
        for (x, width, isSpace) in [
            (398, 4, true), (390, 20, true), (300, 200, false), (350, 100, false), (300, 102, false), (398, 102, false),
        ] as [(Double, Double, Bool)] {
            app.elements[space]?.frame = DesktopRect(x: x, y: 300, width: width, height: 20)
            #expect((app.look(at: link, in: found) == .isThere) == isSpace, "\(x), \(width)")
        }
        // The page keeps a hit on the menu for itself. But it does not name itself at the link again.
        app.elements[space]?.frame = nil
        app.layers = nil
        _ = openMenu(at: Self.overTheMiddle)
        app.forgetHits(but: page)
        #expect(app.look(at: link, in: found) != .isThere)
    }

    /// Such a layer lies in something around the control, and Chromium names that instead.
    private func expectNoClick(
        on control: Int, underALayerIn around: Int, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        _ = addLink()
        let found = try app.labels()
        #expect(app.look(at: control, in: found) == .isThere, sourceLocation: sourceLocation)
        app.raise(1)
        app.layers = [addPart(Self.place, of: around)] + (app.layers ?? [])
        #expect(app.look(at: control, in: found) != .isThere, sourceLocation: sourceLocation)
        #expect(!(try app.labels().numbers.contains(control)), sourceLocation: sourceLocation)
    }

    /// For example the shadow behind a dialog, or a button that lets the clicks through to what lies below.
    @Test("If a layer that the page does not describe covers a control, there is no click", arguments: [
        (kAXButtonRole, false), ("AXLink", false), (kAXPopUpButtonRole, true), (kAXMenuItemRole, true),
        (kAXCheckBoxRole, true),
    ], [true, false])
    func layerThatThePageDoesNotDescribe(kind: (role: String, hidesItsText: Bool), isInTheBar: Bool) throws {
        let bar = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let control = app.add(kind.role, Self.place, in: app.add(kAXGroupRole, Self.place, in: bar))
        if kind.hidesItsText {
            app.elements[control]?.hiddenText = DesktopRect(x: 370, y: 300, width: 60, height: 20)
        }
        try expectNoClick(on: control, underALayerIn: isInTheBar ? bar : page)
    }

    /// What is right around a checkbox or a radio button is mostly its label, and a click on that means the control.
    @Test("If a layer lies in something that is no label, it covers a checkbox, a radio button and a tab", arguments: [
        (kAXRadioButtonRole, "AXTabButton", nil, nil), (kAXRadioButtonRole, "AXTabButton", kAXTabGroupRole, nil),
        (kAXRadioButtonRole, nil, kAXRadioGroupRole, nil), (kAXRadioButtonRole, nil, kAXGroupRole, "AXFieldset"),
        (kAXCheckBoxRole, nil, kAXToolbarRole, nil), (kAXCheckBoxRole, "AXToggleButton", kAXGroupRole, nil),
    ] as [(String, String?, String?, String?)])
    func layerInNoLabel(role: String, subrole: String?, roleAround: String?, subroleAround: String?) throws {
        let bar = DesktopRect(x: 200, y: 290, width: 600, height: 40)
        let around = roleAround.map { app.add($0, bar, in: page, subrole: subroleAround) } ?? page
        let control = app.add(role, Self.place, in: around, subrole: subrole)
        app.elements[control]?.hiddenText = DesktopRect(x: 370, y: 300, width: 60, height: 20)
        try expectNoClick(on: control, underALayerIn: around)
    }

    /// For example in a form with a slider, or in a list with a checkbox in each row.
    @Test("If a layer lies in a group with several controls, it covers each of them", arguments: [
        (kAXButtonRole, kAXSliderRole), (kAXCheckBoxRole, kAXCheckBoxRole), (kAXRadioButtonRole, kAXRadioButtonRole),
    ])
    func layerInAGroupOfControls(role: String, other: String) throws {
        let group = app.add(kAXGroupRole, DesktopRect(x: 200, y: 290, width: 600, height: 40), in: page)
        let control = app.add(role, Self.place, in: group)
        app.add(other, DesktopRect(x: 600, y: 300, width: 100, height: 20), in: group)
        try expectNoClick(on: control, underALayerIn: group)
    }

    /// For example the buttons for the side bars of VS Code. One can move the window at the free places of its title
    /// bar, so beside these buttons, the page only tells their toolbar.
    @Test("A button that stays down gets a click also if the page tells only the toolbar around it",
          arguments: [true, false])
    func buttonInAToolbar(hidesItsText: Bool) throws {
        let toolbar = app.add(kAXToolbarRole, DesktopRect(x: 260, y: 290, width: 280, height: 40), in: page)
        let button = app.add(kAXCheckBoxRole, Self.place, in: toolbar, subrole: "AXToggleButton")
        let text = DesktopRect(x: 390, y: 300, width: 20, height: 20)
        if hidesItsText {
            app.elements[button]?.hiddenText = text
        } else {
            app.add(kAXStaticTextRole, text, in: button)
        }
        let found = try app.labels()
        for (x, y, width, height) in [
            (100, 100, 160, 1_000), (540, 100, 1_160, 1_000), (260, 100, 280, 190), (260, 330, 280, 770),
        ] as [(Double, Double, Double, Double)] {
            app.add(kAXGroupRole, DesktopRect(x: x, y: y, width: width, height: height))
        }
        try expectClick(on: button, in: found, within: 180)
    }

    /// In its label, the page finds a radio button on both sides of the layer.
    @Test("A layer that covers only a small radio button is no space in it")
    func layerOverASmallControl() throws {
        let small = DesktopRect(x: 390, y: 300, width: 20, height: 20)
        let label = app.add(kAXGroupRole, Self.place, in: page), choice = app.add(kAXRadioButtonRole, small, in: label)
        app.elements[label]?.namedAs = choice
        let found = try app.labels()
        #expect(app.look(at: choice, in: found) == .isThere)
        app.raise(1)
        app.layers = [addPart(small, of: page)] + (app.layers ?? [])
        #expect(app.look(at: choice, in: found) != .isThere)
    }

    /// For example the title bar of VS Code: one can move the window at its free places. To read everything in view
    /// takes 50 ms there.
    @Test("If the browser itself lies at all places beside a button, the look does not wait for the page there")
    func titleBar() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page)
        for _ in 0..<200 { app.add(kAXStaticTextRole, DesktopRect(x: 900, y: 700, width: 50, height: 20), in: page) }
        let found = try app.labels()
        for (x, y, width, height) in [
            (100, 100, 200, 1_000), (500, 100, 1_200, 1_000), (300, 100, 200, 200), (300, 320, 200, 780),
        ] as [(Double, Double, Double, Double)] {
            app.add(kAXGroupRole, DesktopRect(x: x, y: y, width: width, height: height))
        }
        try expectClick(on: button, in: found, within: 180)
    }

    /// The page is busy for a moment. After that, the first place turns out to be useless. To begin everything again
    /// would take 50 ms, because the look then reads everything in view.
    @Test("The browser itself can also lie at a place where the look asks after a silent page")
    func browserInTheSecondRound() throws {
        let button = app.add(kAXButtonRole, Self.place, in: page)
        for _ in 0..<200 { app.add(kAXStaticTextRole, DesktopRect(x: 900, y: 700, width: 50, height: 20), in: page) }
        let found = try app.labels()
        app.add(kAXGroupRole, DesktopRect(x: 300, y: 100, width: 200, height: 10))
        let start = app.clock.value
        // Chromium names the page at all places. So only news about the button can help, and these come late.
        app.forgetHits(but: page)
        app.busyTimes = [(start, start + 150 * FakeTargetApp.millisecond)]
        #expect(app.look(at: button, in: found) == .isThere)
        #expect(app.clock.value < start + 220 * FakeTargetApp.millisecond)
    }

    /// The first place beside the button lies on the video, and Chromium names the video at the button too. So only a
    /// place outside of the video can help.
    @Test("If the browser itself lies at one place beside a video, the look goes on with the next place")
    func browserBesideAVideo() throws {
        let video = app.addPlayer(
            DesktopRect(x: 200, y: 200, width: 600, height: 400), in: page,
            time: DesktopRect(x: 220, y: 570, width: 560, height: 20)).player
        app.closedElements = [video]
        let button = app.add(kAXButtonRole, Self.place, in: video), found = try app.labels()
        app.add(kAXGroupRole, DesktopRect(x: 100, y: 100, width: 100, height: 1_000))
        try expectClick(on: button, in: found, within: 150)
    }

    /// For example the days in a calendar.
    @Test("If no place beside a button helps, because others lie close to it, the look waits a moment too")
    func buttonBetweenOthers() throws {
        let buttons = (0..<25).map { number in
            let x = 100 + Double(number % 5) * 320, y = 100 + Double(number / 5) * 200
            return app.add(kAXButtonRole, DesktopRect(x: x, y: y, width: 320, height: 200), in: page)
        }
        let found = try app.labels()
        try expectClick(on: buttons[12], in: found, within: 130)
    }

    @Test("A field that fills the page has no place beside it. Then the look waits a moment for something else there",
          arguments: [100.0, 140])
    func fieldThatFillsThePage(pageBegins y: Double) throws {
        // Above the page, there is only the window.
        app.elements[page]?.frame = DesktopRect(x: 100, y: y, width: 1_600, height: 1_100 - y)
        let field = app.add(kAXTextAreaRole, in: page), found = try app.labels()
        #expect(app.look(at: field, in: found) == .isThere)
        app.add(in: page)
        #expect(app.look(at: field, in: found) == .hasChanged)
    }

    /// Its frame is the same as before, and the page tells the hits on it, up to the last moment that counts.
    @Test("If a layer that lay below an entry that fills the page has come up, there is no click",
          arguments: [true, false])
    func layerFromBelow(isNamedAtFirst: Bool) throws {
        let layer = app.add(in: page), page = try #require(app.elements[page]?.frame)
        let entry = openMenu(at: page, margin: 10), found = try app.labels()
        #expect(app.look(at: entry, in: found) == .isThere)
        app.raise(layer)
        for milliseconds in UInt64(1)...125 {
            app.hitTime = milliseconds * FakeTargetApp.millisecond
            app.forgetHits(but: isNamedAtFirst ? layer : entry)
            #expect(app.look(at: entry, in: found) != .isThere, "\(milliseconds) ms")
        }
    }

    /// The page tells a hit on this one, but not at once.
    @Test("A button that comes up over the middle of such a field covers it, if the page tells it within 0.1 seconds",
          arguments: [20, 90])
    func buttonOverTheField(milliseconds: UInt64) throws {
        let field = app.add(kAXTextAreaRole, in: page), found = try app.labels()
        app.hitTime = milliseconds * FakeTargetApp.millisecond
        #expect(app.look(at: field, in: found) == .isThere)
        app.add(kAXButtonRole, DesktopRect(x: 800, y: 580, width: 200, height: 40), in: page)
        #expect(app.look(at: field, in: found) == .hasChanged)
    }

    /// Chromium goes on naming the field, because it does not tell a hit on the text of the menu.
    @Test("A menu that opens over the middle of such a field gets no click, with a link on the field and without",
          arguments: [true, false])
    func menuOverTheField(hasLink: Bool) throws {
        let field = app.add(kAXTextAreaRole, in: page)
        if hasLink { _ = addLink() }
        let found = try app.labels()
        #expect(app.look(at: field, in: found) == .isThere)
        _ = openMenu(at: DesktopRect(x: 800, y: 580, width: 200, height: 40))
        #expect(app.look(at: field, in: found) == .hasChanged)
    }
}
