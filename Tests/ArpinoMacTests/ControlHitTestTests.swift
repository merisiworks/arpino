import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Whether a click at a point reaches a control. Only the app knows what is on top in its window.
struct ControlHitTestTests {
    private static let place = DesktopRect(x: 300, y: 300, width: 200, height: 20)

    // MARK: What covers a control

    @Test("A control under a dialog gets no label, and the answer says that something covers it")
    func dialog() throws {
        let app = FakeTargetApp.withButtons(2)
        app.add(kAXGroupRole, DesktopRect(x: 110, y: 110, width: 50, height: 50))
        let found = try app.labels()
        #expect(found.numbers == [3])
        #expect(found.isComplete && found.hasCoveredControl)
    }

    @Test("The texts and pictures in a button belong to it, up to sixteen levels deep",
          arguments: [(1, true), (16, true), (17, false)])
    func partsOfAButton(depth: Int, isReached: Bool) throws {
        let app = FakeTargetApp.withButtons(1)
        var inner = 2
        for _ in 1..<depth { inner = app.add(in: inner) }
        app.add(kAXStaticTextRole, in: inner)
        #expect(try app.labels().numbers == (isReached ? [2] : []))
    }

    @Test("If something lies on the middle of a control, the click goes to the free part of its lower edge")
    func coveredMiddle() throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, Self.place)
        let mark = app.add(kAXGroupRole, DesktopRect(x: 390, y: 300, width: 20, height: 20))
        #expect(try app.labels().point(of: button) == DesktopPoint(x: 308, y: 315))
        app.elements[mark]?.frame = DesktopRect(x: 300, y: 300, width: 110, height: 20)
        #expect(try app.labels().point(of: button) == DesktopPoint(x: 492, y: 315))
    }

    @Test("If another control in it takes the click, only that one gets a label", arguments: [true, false])
    func controlInAControl(isListed: Bool) throws {
        let app = FakeTargetApp.withButtons(0), outer = app.add(kAXButtonRole, Self.place)
        let inner = app.add(kAXButtonRole, DesktopRect(x: 390, y: 302, width: 20, height: 16), in: outer)
        app.add(kAXStaticTextRole, in: inner)
        if !isListed {
            // Weather does not name the inner button among the elements in the outer one. Only the hit test shows it.
            app.elements[outer]?.children = []
            app.layers = [inner, outer]
        }
        let found = try app.labels()
        #expect(found.numbers == [inner] && found.point(of: inner) == DesktopPoint(x: 400, y: 310))
        #expect(found.isComplete && !found.hasCoveredControl)
    }

    @Test("The buttons on a map get their own labels, and so does the map")
    func buttonsOnAPicture() throws {
        let app = FakeTargetApp.withButtons(0), map = app.add(kAXImageRole, reactsToClick: true)
        let zoomIn = app.add(kAXButtonRole, Self.place)
        let zoomOut = app.add(kAXButtonRole, DesktopRect(x: 300, y: 330, width: 200, height: 20))
        #expect(try app.labels().numbers == [map, zoomIn, zoomOut])
    }

    /// The frame of a link over two lines is around both, and its middle often lies beside the text.
    @Test("If a link has no text in its middle, the click goes to the beginning of its last line")
    func linkOverTwoLines() throws {
        let app = FakeTargetApp.withButtons(0), paragraph = app.add()
        let link = app.add("AXLink", DesktopRect(x: 300, y: 300, width: 400, height: 40), in: paragraph)
        #expect(try app.labels().point(of: link) == DesktopPoint(x: 500, y: 320))
        // Between the end of the first line and the beginning of the second, only the paragraph is there.
        app.add(kAXGroupRole, DesktopRect(x: 450, y: 300, width: 250, height: 30), in: paragraph)
        #expect(try app.labels().point(of: link) == DesktopPoint(x: 308, y: 330))
        #expect(app.asked(.letter).isEmpty, "only a text can tell where its letters are")
    }

    /// SwiftUI calls such a link disabled, and AppKit says nothing about it. Both name only the text at its place.
    @Test("The links in a text get labels and clicks, and one over two lines gets its click where the last line begins",
          arguments: [nil, false])
    func linksInAText(isEnabled: Bool?) throws {
        let app = FakeTargetApp.withButtons(0), place = DesktopRect(x: 300, y: 300, width: 400, height: 40)
        let text = app.add(kAXStaticTextRole, place), long = app.add("AXLink", in: text)
        app.elements[text]?.letters = letters(inLines: [(0, 40), (2, 20)])
        let short = app.add("AXLink", DesktopRect(x: 420, y: 322, width: 80, height: 16), in: text)
        let other = app.add("AXLink", DesktopRect(x: 300, y: 400, width: 80, height: 20))
        for link in [long, short, other] { app.elements[link]?.isEnabled = isEnabled }
        app.layers = [text, other, 1]
        let found = try app.labels()
        #expect(found.numbers == [long, short] + (isEnabled == nil ? [other] : []))
        #expect(found.point(of: long) == DesktopPoint(x: 306, y: 330))
        #expect(found.point(of: short) == DesktopPoint(x: 460, y: 330))
        for link in [long, short] {
            #expect(app.look(at: link, in: found, .beforeTheMove) == .isThere)
            #expect(app.look(at: link, in: found, .beforeThePress) == .isThere)
        }
        // The lower edge of the window cuts off a part of the last line, then its middle, and then all of it.
        let others = isEnabled == nil ? [other] : []
        for part in [text, long, short] { app.move(part, by: 0, 765) }
        #expect(try app.labels().numbers == others + [long, short])
        for part in [text, long, short] { app.move(part, by: 0, 5) }
        #expect(try app.labels().numbers == others + [short])
        for part in [text, long, short] { app.move(part, by: 0, 12) }
        #expect(try app.labels().numbers == others)
    }

    /// The letters of a text with lines of 20 points, each with its beginning and the number of its letters.
    private func letters(inLines lines: [(x: Double, count: Int)], step: Double = 8) -> [DesktopRect] {
        lines.enumerated().flatMap { line, letters in
            (0..<letters.count).map {
                DesktopRect(x: letters.x + Double($0) * step, y: 20 * Double(line), width: 8, height: 20)
            }
        }
    }

    /// The last line can begin anywhere: the text can be centered, or its script can go from right to left.
    @Test("A link over two lines of a text gets its click on the first letter of the second one",
          arguments: [(0, 8), (60, 8), (392, -8)] as [(Double, Double)], 1...4)
    func linkOverTwoLinesOfAText(beginning: (x: Double, step: Double), count: Int) throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 300, width: 400, height: 100))
        app.elements[text]?.letters = letters(
            inLines: [(beginning.x, 30), (beginning.x, 1), (beginning.x, 40), (beginning.x, count), (beginning.x, 9)],
            step: beginning.step)
        let link = app.add("AXLink", DesktopRect(x: 300, y: 340, width: 400, height: 40), in: text)
        app.layers = [text, 1]
        #expect(try app.labels().point(of: link) == DesktopPoint(x: 304 + beginning.x, y: 370))
        #expect(app.asked(.letter).count < 18, "the hit test asks again")
    }

    /// SwiftUI tells such places for an Arabic text. The boxes differ in height, and they reach far out of the text.
    @Test("In an Arabic text, the click on a link over two lines goes to the part of the letter that is in the text")
    func linkInAnArabicText() throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 170, y: 533, width: 243, height: 32))
        app.elements[text]?.letters = [
            (232, -0.5, 19), (213, 0, 16.6), (191, -2.4, 19.4), (170, 0, 20), (-8, 0, 16.6), (237, 15.5, 19.4),
            (229, 16, 20), (204, 16, 16.6), (184, 15.5, 19.4), (166, 16, 20),
        ].map { DesktopRect(x: $0.0, y: $0.1, width: 23, height: $0.2) }
        let link = app.add("AXLink", DesktopRect(x: 162, y: 530.6, width: 268.7, height: 38), in: text)
        app.layers = [text, 1]
        #expect(try app.labels().point(of: link) == DesktopPoint(x: 410, y: 557))
    }

    /// Two lines of a text of 10 points are 24 points high.
    @Test("In a text, a link in one line gets its click in the middle, and a low one needs no question about letters",
          arguments: [(16, false), (18, false), (20, true), (28, true)])
    func oneLineInAText(height: Double, isAsked: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 300, width: 400, height: height))
        // The frame of a link can begin a little above its letters.
        app.elements[text]?.letters = [DesktopRect(x: 0, y: 1, width: 8, height: height - 1)]
        let link = app.add("AXLink", DesktopRect(x: 400, y: 300, width: 100, height: height), in: text)
        app.layers = [text, 1]
        #expect(try app.labels().point(of: link) == DesktopPoint(x: 450, y: 300 + height / 2))
        #expect(app.asked(.letter).isEmpty == !isAsked)
    }

    @Test("The letters of a text say nothing about a button in it")
    func buttonInAText() throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 300, width: 400, height: 40))
        app.elements[text]?.letters = letters(inLines: [(0, 20), (0, 20)])
        let button = app.add(kAXButtonRole, in: text)
        #expect(try app.labels().point(of: button) == DesktopPoint(x: 500, y: 320))
    }

    @Test("In a chosen part of the window, a link over two lines of a text counts if its last line begins there")
    func linkAtTheEdgeOfAnArea() throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 300, width: 400, height: 40))
        app.elements[text]?.letters = letters(inLines: [(0, 40), (100, 20)])
        let link = app.add("AXLink", in: text)
        app.layers = [text, 1]
        // The last line begins at 400, and the middle of the link is at 500.
        for (left, width, isFound) in [(390, 60, true), (420, 160, false)] as [(Double, Double, Bool)] {
            let part = DesktopRect(x: left, y: 100, width: width, height: 900)
            #expect(try app.labels(in: part).numbers == (isFound ? [link] : []))
            let offered = try app.suggestions(.manual, at: DesktopPoint(x: left + 20, y: 320), in: part)
            #expect(offered.numbers == (isFound ? [link] : []))
        }
    }

    /// Each question takes time, and a text can have a hundred links.
    @Test("If a square of the grid only touches a link in a text, nobody asks for its letters, and it does not count")
    func linkThatASquareTouches() throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 300, width: 400, height: 40))
        app.elements[text]?.letters = letters(inLines: [(0, 40), (0, 20)])
        let link = app.add("AXLink", in: text)
        app.layers = [text, 1]
        for (width, isFound) in [(107, false), (108, true)] as [(Double, Bool)] {
            let square = DesktopRect(x: 200, y: 250, width: width, height: 100)
            let offered = try app.suggestions(.wholeCell, at: DesktopPoint(x: 250, y: 300), in: square)
            #expect(offered.numbers == (isFound ? [link] : []) && app.asked(.letter).isEmpty == !isFound)
        }
    }

    /// The frame of a link over two lines also holds other words, and nobody can tell which part is the link.
    @Test("If the app does not tell where the letters of a text are, only a link in one line gets a label",
          arguments: [(18, true), (20, false), (40, false)] as [(Double, Bool)], [true, false])
    func textWithoutLetters(link: (height: Double, hasLabel: Bool), isInChromium: Bool) throws {
        // Of so many controls in Chromium, only the ones in doubt get a hit test.
        let app = FakeTargetApp.withButtons(isInChromium ? 9 : 0)
        app.isFromChromium = isInChromium
        if isInChromium {
            let frame = DesktopRect(x: 300, y: 800, width: 400, height: 40)
            app.add(kAXStaticTextRole, frame, in: app.add("AXWebArea", frame))
        }
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 700, width: 400, height: 40))
        app.add("AXLink", DesktopRect(x: 300, y: 700, width: 200, height: link.height), in: text)
        app.layers = [text] + Array(2..<text) + [1]
        let found = try app.labels()
        #expect(found.numbers.count == (isInChromium ? 9 : 0) + (link.hasLabel ? 1 : 0))
        #expect(found.isComplete == link.hasLabel)
    }

    @Test("A link that lies in the frame of a longer one gets its own click, and the longer one never gets it",
          arguments: [true, false])
    func linkInTheFrameOfAnother(hasLetters: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 300, y: 300, width: 400, height: 40))
        if hasLetters { app.elements[text]?.letters = letters(inLines: [(0, 40), (0, 40)]) }
        let long = app.add("AXLink", in: text)
        // The middle of the longer one lies in it.
        let short = app.add("AXLink", DesktopRect(x: 420, y: 320, width: 160, height: 18), in: text)
        app.layers = [text, 1]
        let found = try app.labels()
        #expect(found.point(of: long) == (hasLetters ? DesktopPoint(x: 304, y: 330) : nil))
        #expect(found.point(of: short) == DesktopPoint(x: 500, y: 329) && found.isComplete == hasLetters)
        for link in found.numbers { #expect(app.look(at: link, in: found) == .isThere) }
    }

    /// The text can change at any time, for example in a chat.
    @Test("If a link runs over two lines now, and a shorter one lies at the point, there is no click")
    func otherLinkAtThePoint() throws {
        let app = FakeTargetApp.withButtons(0), place = DesktopRect(x: 300, y: 300, width: 400, height: 40)
        let text = app.add(kAXStaticTextRole, place)
        let link = app.add("AXLink", DesktopRect(x: 300, y: 300, width: 100, height: 18), in: text)
        app.layers = [text, 1]
        let found = try app.labels()
        #expect(app.look(at: link, in: found) == .isThere)
        app.elements[link]?.frame = place
        app.add("AXLink", DesktopRect(x: 340, y: 300, width: 60, height: 18), in: text)
        #expect(app.look(at: link, in: found) == .hasChanged)
    }

    @Test("If the words of a text have moved, a link gets its click only where its own letters are",
          arguments: [18.0, 20, 24, 40], [true, false])
    func movedWords(height: Double, hadOneLine: Bool) throws {
        let app = FakeTargetApp.withButtons(0), place = DesktopRect(x: 300, y: 300, width: 400, height: 40)
        let text = app.add(kAXStaticTextRole, place)
        app.elements[text]?.letters = letters(inLines: [(0, 40), (160, 20)])
        let line = DesktopRect(x: 440, y: 321, width: 100, height: 18)
        let link = app.add("AXLink", hadOneLine ? line : place, in: text)
        app.layers = [text, 1]
        let found = try app.labels()
        #expect(found.point(of: link) == DesktopPoint(x: hadOneLine ? 490 : 464, y: 330))
        #expect(app.look(at: link, in: found) == .isThere)
        // Its last line begins at the left side now, and the next link lies where the click would go.
        app.elements[text]?.letters = letters(inLines: [(0, 40), (0, 40)])
        app.elements[link]?.frame = place
        app.add("AXLink", DesktopRect(x: 440, y: 320, width: 100, height: height), in: text)
        #expect(app.look(at: link, in: found) == .hasChanged)
        #expect(app.look(at: link, in: found, place: DesktopPoint(x: 304, y: 330)) == .isThere)
    }

    /// An app that has much to do can take long for its next answer, and a chat goes on meanwhile.
    @Test("If the words of a text move right after the app has told where they are, there is no click",
          arguments: [true, false])
    func wordsThatMoveDuringTheLook(isLink: Bool) throws {
        let app = FakeTargetApp.withButtons(0), place = DesktopRect(x: 300, y: 300, width: 400, height: 40)
        let around = app.add(isLink ? kAXGroupRole : kAXButtonRole, place)
        let text = app.add(kAXStaticTextRole, in: around)
        app.elements[text]?.letters = letters(inLines: [(0, 40), (160, 20)])
        let control = isLink ? app.add("AXLink", in: text) : around
        let other = app.add("AXLink", DesktopRect(x: 300, y: 321, width: 100, height: 18), in: text)
        app.layers = [text, 1]
        let found = try app.labels()
        #expect(app.look(at: control, in: found) == .isThere)
        let before = app.messages.count, moved = letters(inLines: [(0, 40), (0, 40)])
        app.onMessage = { app, message in
            guard message.question == .facts, message.element == control,
                  app.messages[before...].contains(where: { $0.question == (isLink ? .letter : .children) })
            else { return }
            app.elements[text]?.letters = moved
            app.elements[other]?.frame = DesktopRect(x: 440, y: 320, width: 100, height: 18)
        }
        #expect(app.look(at: control, in: found) == .hasChanged)
    }

    /// The app names only the text there, for the link and for the button.
    @Test("If the text of a button holds a link, the click on the button goes beside the link")
    func linkInTheTextOfAButton() throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, Self.place)
        let text = app.add(kAXStaticTextRole, in: button)
        let link = app.add("AXLink", DesktopRect(x: 380, y: 301, width: 40, height: 18), in: text)
        app.layers = [text, 1]
        let found = try app.labels()
        #expect(found.point(of: button) == DesktopPoint(x: 308, y: 315))
        #expect(app.look(at: button, in: found) == .isThere)
        // At the place of the link, guided selection offers the link first.
        let offered = try app.suggestions(at: Self.place.center, in: Self.place)
        #expect(offered.numbers == [link, button] && offered.point(of: button) == DesktopPoint(x: 308, y: 315))
        // If the text is another one now, the click would open its link.
        app.elements[link]?.frame = DesktopRect(x: 300, y: 301, width: 40, height: 18)
        #expect(app.look(at: button, in: found) == .hasChanged)
        app.elements[link]?.isPlaceKnown = false
        #expect(app.look(at: button, in: found) == .hasChanged)
    }

    @Test("In a text, only a link takes clicks although macOS calls it disabled", arguments: ["AXLink", kAXButtonRole])
    func disabledControlInAText(role: String) throws {
        let app = FakeTargetApp.withButtons(0), text = app.add(kAXStaticTextRole, Self.place)
        let control = app.add(role, in: text)
        app.elements[control]?.isEnabled = false
        #expect(try app.labels().numbers == (role == "AXLink" ? [control] : []))
    }

    @Test("If the app does not say what is on top, the control gets no label, and the answer is not complete")
    func noAnswer() throws {
        let app = FakeTargetApp.withButtons(1)
        app.onMessage = { if $1.question == .top { $0.clock.advance(by: 250 * FakeTargetApp.millisecond) } }
        let found = try app.labels()
        #expect(found.numbers.isEmpty && !found.isComplete)
    }

    // MARK: Apps that answer with something else

    enum OnTop {
        case around(String), beside(String)
        /// Something in another part of the window lies on the control.
        case apart(String)
    }

    @Test("Some apps answer with another element at the point of a control, although a click there reaches it",
          arguments: [
        // AppKit answers with the element around a search field, but not with the one around another field.
        (kAXTextFieldRole, kAXSearchFieldSubrole, .around(kAXGroupRole), true),
        (kAXTextFieldRole, nil, .around(kAXGroupRole), false),
        // Spotlight answers with the editor of the text, which lies over the field.
        (kAXTextFieldRole, kAXSearchFieldSubrole, .beside(kAXTextAreaRole), true),
        (kAXTextFieldRole, kAXSearchFieldSubrole, .beside(kAXGroupRole), false),
        (kAXTextFieldRole, nil, .beside(kAXTextAreaRole), false),
        // Safari shows the address as a text over its field.
        (kAXTextFieldRole, nil, .beside(kAXStaticTextRole), true),
        // A text of SwiftUI and a label of AppKit do not name their links.
        ("AXLink", nil, .around(kAXStaticTextRole), true), ("AXLink", nil, .around(kAXGroupRole), false),
        ("AXLink", nil, .beside(kAXStaticTextRole), false), (kAXButtonRole, nil, .around(kAXStaticTextRole), false),
        // Chrome answers with the whole field at a part of a date.
        (kAXIncrementorRole, nil, .around(kAXDateFieldRole), true),
        (kAXPopUpButtonRole, nil, .around(kAXTimeFieldRole), true),
        (kAXIncrementorRole, nil, .beside(kAXTimeFieldRole), false),
        (kAXIncrementorRole, nil, .apart(kAXTimeFieldRole), false),
        // The box of a checkbox can be a picture. Then its label or the text in the label gets the click.
        (kAXCheckBoxRole, nil, .around(kAXGroupRole), true), (kAXRadioButtonRole, nil, .around(kAXGroupRole), true),
        (kAXCheckBoxRole, kAXToggleSubrole, .around(kAXGroupRole), true),
        // A row of tabs is no label.
        (kAXRadioButtonRole, "AXTabButton", .around(kAXTabGroupRole), false),
        (kAXCheckBoxRole, nil, .beside(kAXStaticTextRole), true), (kAXCheckBoxRole, nil, .beside(kAXGroupRole), false),
        (kAXCheckBoxRole, nil, .apart(kAXStaticTextRole), false),
        (kAXButtonRole, nil, .around(kAXGroupRole), false), (kAXButtonRole, nil, .beside(kAXStaticTextRole), false),
    ] as [(String, String?, OnTop, Bool)])
    func otherAnswer(role: String, subrole: String?, onTop: OnTop, isReached: Bool) throws {
        let app = FakeTargetApp.withButtons(0), place = DesktopRect(x: 300, y: 300, width: 200, height: 18)
        let control: Int, top: Int
        switch onTop {
        case let .around(other):
            top = app.add(other, place)
            control = app.add(role, in: top, subrole: subrole)
        case let .beside(other):
            control = app.add(role, place, subrole: subrole)
            top = app.add(other, place)
        case let .apart(other):
            control = app.add(role, place, subrole: subrole)
            top = app.add(other, place, in: app.add())
        }
        app.layers = [top]
        #expect(try app.labels().numbers.contains(control) == isReached)
    }

    /// The box of a checkbox can be a picture in its label.
    @Test("In a page, only a plain group can be a label, and a tab or a button that stays down has none", arguments: [
        (kAXCheckBoxRole, nil, kAXGroupRole, nil, true), (kAXCheckBoxRole, kAXSwitchSubrole, kAXGroupRole, nil, true),
        // Firefox gives a plain group this subrole.
        (kAXRadioButtonRole, nil, kAXGroupRole, kAXUnknownSubrole, true),
        (kAXRadioButtonRole, nil, kAXGroupRole, "AXFieldset", false),
        (kAXRadioButtonRole, nil, kAXRadioGroupRole, nil, false),
        (kAXCheckBoxRole, nil, kAXToolbarRole, nil, false), (kAXCheckBoxRole, nil, "AXWebArea", nil, false),
        (kAXRadioButtonRole, "AXTabButton", kAXGroupRole, nil, false),
        // The button of Chrome, and the one of Safari and Firefox.
        (kAXCheckBoxRole, "AXToggleButton", kAXGroupRole, nil, false),
        (kAXCheckBoxRole, kAXToggleSubrole, kAXGroupRole, nil, false),
    ] as [(String, String?, String, String?, Bool)], [true, false])
    func labelInAPage(
        _ kind: (role: String, subrole: String?, around: String, subroleAround: String?, isLabel: Bool),
        isInChromium: Bool
    ) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = isInChromium
        let around = app.add(kind.around, Self.place, in: app.add("AXWebArea"), subrole: kind.subroleAround)
        let control = app.add(kind.role, in: around, subrole: kind.subrole)
        #expect(try app.labels().numbers.contains(control))
        app.layers = [around]
        #expect(try app.labels().numbers.contains(control) == kind.isLabel)
    }

    /// A form often has all of its boxes in one group. The page also names that group for a layer that it does not
    /// describe.
    @Test("A label has no other checkbox or radio button in it, and only a few parts", arguments: [
        (kAXStaticTextRole, 39, true), (kAXStaticTextRole, 40, false), ("AXLink", 1, true), (kAXButtonRole, 1, true),
        (kAXCheckBoxRole, 1, false), (kAXRadioButtonRole, 1, false),
    ], [true, false])
    func partsOfALabel(others: (role: String, count: Int, isLabel: Bool), isInChromium: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = isInChromium
        let around = app.add(kAXGroupRole, Self.place, in: app.add("AXWebArea"))
        let control = app.add(kAXCheckBoxRole, in: around)
        for index in 0..<others.count {
            let place = DesktopRect(x: 300 + Double(index) * 20, y: 400, width: 18, height: 18)
            app.add(others.role, place, in: around)
        }
        app.layers = [around]
        #expect(try app.labels().numbers.contains(control) == others.isLabel)
    }

    @Test("If the app does not say what a part of a group is, the group counts as no label")
    func silentPartOfALabel() throws {
        let app = FakeTargetApp.withButtons(0)
        let around = app.add(kAXGroupRole, Self.place, in: app.add("AXWebArea"))
        let control = app.add(kAXCheckBoxRole, in: around)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 330, y: 300, width: 80, height: 20), in: around)
        app.layers = [around]
        let found = try app.labels()
        #expect(app.look(at: control, in: found) == .isThere)
        app.elements[text] = nil
        #expect(app.look(at: control, in: found) == .hasChanged)
    }

    /// The group around a pop-up button and around the button that the page draws over it.
    enum DrawnButton: CaseIterable {
        case hardlyLarger, form, overAComboBox
        case largerLeft, largerAbove, largerRight, largerBelow, smaller
        case withAnotherPart, smallPage, overAButton, overAField, outsideAPage

        var frame: DesktopRect {
            if self == .smaller { return DesktopRect(x: 300, y: 303, width: 200, height: 14) }
            let x = self == .largerLeft ? 291.0 : 292, y = self == .largerAbove ? 291.0 : 292
            let right = self == .largerRight ? 509.0 : 508, bottom = self == .largerBelow ? 329.0 : 328
            return DesktopRect(x: x, y: y, width: right - x, height: bottom - y)
        }
        var role: String {
            switch self {
            case .overAButton: kAXButtonRole
            case .overAField: kAXTextFieldRole
            case .overAComboBox: kAXComboBoxRole
            default: kAXPopUpButtonRole
            }
        }
        var isReached: Bool { [.hardlyLarger, .form, .overAComboBox].contains(self) }
    }

    /// The page keeps its own button out of its tree, so the browser names the group around both. A layer over the page
    /// has the same effect, but then a larger group is named.
    @Test("A pop-up button gets its label also if the page draws a button of its own over it",
          arguments: DrawnButton.allCases, [true, false])
    func drawnButton(kind: DrawnButton, isInChromium: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = isInChromium
        let around = app.add(
            kind == .smallPage ? "AXWebArea" : kAXGroupRole, kind.frame,
            in: app.add(kind == .outsideAPage ? kAXGroupRole : "AXWebArea"),
            subrole: kind == .form ? "AXLandmarkForm" : isInChromium ? nil : kAXUnknownSubrole)
        let control = app.add(kind.role, Self.place, in: around)
        if kind == .withAnotherPart {
            app.add(kAXStaticTextRole, DesktopRect(x: 494, y: 300, width: 6, height: 20), in: around)
        }
        app.layers = [around]
        // Around its pages, Chromium has empty layers that do not matter.
        let isEmptyLayer = kind == .outsideAPage && isInChromium
        #expect(try app.labels().numbers.contains(control) == (kind.isReached || isEmptyLayer))
    }

    /// The button that the page has drawn, or something else over the pop-up button.
    enum DescribedButton: CaseIterable {
        case hardlyLarger, inAWiderGroup, larger, smaller, text, withAnotherPart, rightInThePage, inAnotherGroup

        var frame: DesktopRect {
            switch self {
            case .larger: DesktopRect(x: 300, y: 300, width: 200, height: 29)
            case .smaller: DesktopRect(x: 370, y: 300, width: 60, height: 20)
            default: DesktopRect(x: 300, y: 300, width: 200, height: 24)
            }
        }
        var isReached: Bool { [.hardlyLarger, .inAWiderGroup].contains(self) }
    }

    /// After a click, the button of the page has the keyboard. Then Safari and Chrome have it in the tree.
    @Test("A pop-up button keeps its label while the button that the page draws over it has the keyboard",
          arguments: DescribedButton.allCases, [true, false])
    func describedButton(kind: DescribedButton, isInChromium: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = isInChromium
        let page = app.add("AXWebArea"), width = kind == .inAWiderGroup ? 900.0 : 200
        let place = DesktopRect(x: 300, y: 300, width: width, height: 24)
        let around = kind == .rightInThePage ? page : app.add(kAXGroupRole, place, in: page)
        let control = app.add(kAXPopUpButtonRole, Self.place, in: around)
        let drawn = app.add(
            kind == .text ? kAXStaticTextRole : kAXGroupRole, kind.frame,
            in: kind == .inAnotherGroup ? app.add(kAXGroupRole, place, in: page) : around)
        if kind == .withAnotherPart {
            app.add(kAXStaticTextRole, DesktopRect(x: 494, y: 300, width: 6, height: 20), in: around)
        }
        app.layers = [drawn]
        #expect(try app.labels().numbers.contains(control) == kind.isReached)
    }

    /// Two elements without a parent have nothing in common.
    @Test("A part of another app never stands for a control, also if both apps leave open what is around it",
          arguments: [
        (kAXTextFieldRole, kAXSearchFieldSubrole, kAXTextAreaRole), (kAXTextFieldRole, nil, kAXStaticTextRole),
        (kAXCheckBoxRole, nil, kAXStaticTextRole),
    ] as [(String, String?, String)])
    func missingParents(role: String, subrole: String?, coverRole: String) throws {
        let app = FakeTargetApp.withButtons(0), control = app.add(role, Self.place, subrole: subrole)
        app.elements[control]?.parent = nil
        let found = try app.labels()
        #expect(app.look(at: control, in: found) == .isThere)
        app.elements[app.addNotification(Self.place)]?.role = coverRole
        #expect(app.look(at: control, in: found) == .hasChanged)
    }

    /// The app says that the popover hangs at the button, so this looks like a part of the button.
    @Test("What lies in a popover is no part of the control that has opened it", arguments: [
        kAXButtonRole, kAXTextAreaRole, kAXPopUpButtonRole, kAXRowRole,
    ])
    func popover(role: String) throws {
        let app = FakeTargetApp.withButtons(0), control = app.add(role, Self.place, reactsToClick: true)
        let found = try app.labels()
        #expect(found.numbers == [control] && app.look(at: control, in: found) == .isThere)
        let popover = app.addAttached(kAXPopoverRole, DesktopRect(x: 380, y: 300, width: 200, height: 100), to: control)
        #expect(app.look(at: control, in: found) == .hasChanged)
        app.add(kAXStaticTextRole, in: popover)
        #expect(app.look(at: control, in: found) == .hasChanged)
        let button = app.add(kAXButtonRole, DesktopRect(x: 400, y: 340, width: 40, height: 20), in: popover)
        let other = try app.labels()
        #expect(app.look(at: button, in: other) == .isThere)
        #expect(!other.numbers.contains(control) || app.look(at: control, in: other) == .isThere)
    }

    /// Safari does this after a step of the mouse wheel, until somebody reads its tabs.
    @Test("If Safari names its first tab at every point of its tab bar, each tab still gets its label")
    func wrongTab() throws {
        let app = FakeTargetApp.withButtons(0)
        let bar = app.add("AXOpaqueProviderGroup", DesktopRect(x: 300, y: 300, width: 400, height: 30))
        let tabs = (0..<4).map {
            let place = DesktopRect(x: 300 + 100 * Double($0), y: 300, width: 100, height: 30)
            return app.add(kAXRadioButtonRole, place, in: bar, subrole: "AXTabButton")
        }
        app.alwaysNamed = tabs[0]
        let found = try app.labels()
        #expect(found.numbers == tabs && found.controls.allSatisfy { $0.labelEnd != nil })
        #expect(tabs.allSatisfy { app.look(at: $0, in: found) == .isThere })
        let cell = DesktopRect(x: 390, y: 305, width: 20, height: 20)
        #expect(try app.suggestions(at: DesktopPoint(x: 405, y: 315), in: cell).numbers.contains(tabs[1]))
        // The page has the frame of the whole window, and comes before the tab bar.
        app.listFirst(app.add(kAXSplitGroupRole))
        #expect(try app.labels().numbers == tabs)
        app.add(kAXGroupRole, DesktopRect(x: 300, y: 300, width: 200, height: 30))
        #expect(try app.labels().numbers == Array(tabs[2...]))
    }

    /// The first window of Freeform does this at its button "Continue".
    @Test("If the app names something that lies elsewhere, the control at the point still gets its label", arguments: [
        (kAXGroupRole, 90, DesktopPoint(x: 400, y: 310)), (kAXGroupRole, 107, DesktopPoint(x: 400, y: 310)),
        // Up to 2 points beside its frame, the area can be there. So the click goes to the lower edge of the button.
        (kAXGroupRole, 108, DesktopPoint(x: 308, y: 315)),
        // This area ends there too.
        (kAXGroupRole, 115, nil),
        // In a page, an element can have parts far outside of its frame.
        ("AXWebArea", 90, nil),
    ])
    func answerFromElsewhere(around: String, height: Double, click: DesktopPoint?) throws {
        let app = FakeTargetApp.withButtons(0), content = app.add(around)
        let area = DesktopRect(x: 300, y: 200, width: 200, height: height)
        let list = app.add(kAXScrollAreaRole, area, in: content)
        let button = app.add(kAXButtonRole, Self.place, in: content)
        #expect(try app.labels().point(of: button) == DesktopPoint(x: 400, y: 310))
        app.alwaysNamed = list
        #expect(try app.labels().point(of: button) == click)
    }

    enum Cover: CaseIterable {
        case inTheSameGroup, inTheGroupAround
        /// An app can list its parts in any order.
        case earlierInTheSameGroup, earlierInTheGroupAround
        /// The app does not say where this part of the window lies.
        case perhaps, withoutFrame
    }

    @Test("Then the frames must say that nothing lies on the control", arguments: Cover.allCases)
    func coverAndWrongAnswer(_ cover: Cover) throws {
        let app = FakeTargetApp.withButtons(0), content = app.add(), group = app.add(in: content)
        let button = app.add(kAXButtonRole, Self.place, in: group)
        app.alwaysNamed = app.add(
            kAXScrollAreaRole, DesktopRect(x: 300, y: 200, width: 200, height: 90), in: content)
        #expect(try app.labels().numbers == [button])
        let place = DesktopRect(x: 300, y: cover == .perhaps ? 400 : 300, width: 200, height: 20)
        let around = [.inTheSameGroup, .earlierInTheSameGroup].contains(cover) ? group : content
        let other = app.add(kAXGroupRole, place, in: around)
        if [.earlierInTheSameGroup, .earlierInTheGroupAround].contains(cover) { app.listFirst(other) }
        if cover == .withoutFrame { app.elements[other]?.frame = nil }
        if cover == .perhaps {
            app.onMessage = { app, message in
                let questions = app.messages.count { $0.element == other && $0.question == .facts }
                if message.element == other, questions > 1 { app.clock.advance(by: message.timeout) }
            }
        }
        #expect(try app.labels().numbers.isEmpty)
    }

    /// Some apps draw their own title bar and do not list its buttons in the window.
    @Test("And the window must list the control, because only then its frames tell what lies on it")
    func notListedAndWrongAnswer() throws {
        let app = FakeTargetApp.withButtons(0), button = app.add(kAXButtonRole, Self.place)
        app.titleBarButtons = [button]
        app.alwaysNamed = app.add(kAXScrollAreaRole, DesktopRect(x: 300, y: 200, width: 200, height: 90))
        app.layers = [button]
        #expect(try app.labels().numbers == [button])
        app.elements[1]?.children.removeAll { $0 == button }
        #expect(try app.labels().numbers.isEmpty)
    }

    // MARK: Windows of other apps

    @Test("A control under a notification gets no label, in Chrome too", arguments: [
        (1, false), (1, true), (20, true),
    ])
    func notification(buttons: Int, isFromChromium: Bool) throws {
        let app = FakeTargetApp.withButtons(buttons)
        app.isFromChromium = isFromChromium
        app.add(kAXStaticTextRole, in: app.add("AXWebArea", DesktopRect(x: 100, y: 500, width: 1_600, height: 600)))
        let control = app.add(kAXButtonRole, Self.place)
        #expect(try app.labels().numbers.last == control)
        app.addNotification(DesktopRect(x: 380, y: 290, width: 40, height: 40))
        let found = try app.labels()
        // Some of the button is free, but in Chrome only its middle counts.
        #expect(found.point(of: control) == (buttons > 1 ? nil : DesktopPoint(x: 308, y: 315)))
        let notification = app.addNotification(Self.place)
        #expect(try app.labels().control(control) == nil)
        #expect(try app.labels().hasCoveredControl)
        // It does not matter which part of the other app macOS names, and where that part lies.
        app.alwaysNamed = app.add(
            kAXStaticTextRole, DesktopRect(x: 900, y: 900, width: 40, height: 40), in: notification)
        #expect(try app.labels().control(control) == nil)
    }

    /// Chromium needs a moment for its true answer. But a click never reaches the control if another app lies on it.
    @Test("Nothing waits for the true answer of Chromium if the window over a control belongs to another app")
    func otherAppInChrome() throws {
        let app = FakeTargetApp.withButtons(1)
        app.isFromChromium = true
        app.messageCost = 0
        app.add(in: app.add("AXWebArea", DesktopRect(x: 100, y: 500, width: 1_600, height: 600)))
        var found = [Int](), time: UInt64 = 0
        time = try app.time { found = try app.labels().numbers }
        #expect(found == [2] && time > 0)
        app.addNotification(DesktopRect(x: 100, y: 100, width: 1_600, height: 1_000))
        time = try app.time { found = try app.labels().numbers }
        #expect(found.isEmpty && time == 0)
    }

    /// AppKit answers questions about such a window in the program itself, and that works only on the main thread.
    @Test("At a point in a window of Arpino, the question says so")
    func ownWindow() throws {
        let app = FakeTargetApp.withButtons(2), settings = DesktopRect(x: 160, y: 100, width: 40, height: 60)
        let search = ControlSearch(
            for: .labels(display: quickScope, area: quickScope), app.questions(ownWindows: [settings]),
            asksChromiumApps: true)
        #expect(try search.run(waitsForPage: { _ in true }).found.numbers == [2, 3])
        #expect(app.hitTests == [DesktopPoint(x: 135, y: 135), DesktopPoint(x: 180, y: 135)])
        #expect(app.ownHitTests == [DesktopPoint(x: 180, y: 135)])
    }

    // MARK: Chromium

    /// Chromium answers a hit test at once with a guess. The same question gets the true answer a moment later.
    @Test("In Chrome, only the second answer about a point counts", arguments: [true, false])
    func secondAnswer(isCovered: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), roles = isCovered ? [kAXGroupRole, "AXLink"] : ["AXLink", kAXGroupRole]
        let parts = roles.map { app.add($0, Self.place, in: page) }
        // The guess is what comes last in the page. So it is wrong in both cases.
        app.raise(parts[0])
        app.hitTime = 5 * FakeTargetApp.millisecond
        #expect(try app.labels().numbers == (isCovered ? [] : [parts[0]]))
        #expect(app.hitTests.prefix { $0 == Self.place.center }.count == 2)
    }

    enum Text { case inTheMiddle, everywhere }

    /// Chromium drops a hit on the text of such a control and stays with its last answer or its guess.
    @Test("In Chrome, a control that does not tell a hit on its text is found beside the text", arguments: [
        kAXMenuItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXSliderRole, kAXStaticTextRole,
    ], [
        (.inTheMiddle, true, true), (.inTheMiddle, false, false), (.everywhere, true, false),
    ] as [(Text, isOnTop: Bool, isFound: Bool)])
    func hiddenText(role: String, _ example: (text: Text, isOnTop: Bool, isFound: Bool)) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), list = app.add(kAXListRole, Self.place, in: page)
        let control = app.add(role, in: list)
        app.elements[control]?.hiddenText = example.text == .everywhere
            ? Self.place : DesktopRect(x: 310, y: 300, width: 180, height: 20)
        // Something else comes later in the page, so it is what Chromium guesses.
        app.add(in: page)
        if example.isOnTop { app.raise(list) }
        let found = try app.labels()
        #expect(found.numbers == (example.isFound ? [control] : []))
        // If its edges do not show it either, nobody asks at the same place again.
        #expect(example.isFound || app.hitTests.last?.y == Self.place.center.y)
        #expect(app.look(at: control, in: found) == (example.isFound ? .isThere : nil))
    }

    @Test("In Chrome, a click on a menu item does not go to something small on its middle")
    func badge() throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), item = app.add(kAXMenuItemRole, Self.place, in: page)
        app.elements[item]?.hiddenText = DesktopRect(x: 310, y: 300, width: 180, height: 20)
        #expect(try app.labels().point(of: item) == DesktopPoint(x: 400, y: 310))
        app.add(kAXImageRole, DesktopRect(x: 390, y: 300, width: 20, height: 20), in: page)
        #expect(try app.labels().point(of: item) == DesktopPoint(x: 308, y: 315))
    }

    /// Chrome has empty layers over its tabs, and a click goes through them.
    @Test("Around the page in Chrome, only another control, another page or another window covers a control",
          arguments: [
        (kAXGroupRole, true), (kAXStaticTextRole, true), (kAXButtonRole, false), ("AXWebArea", false),
        (kAXSheetRole, false), (kAXPopoverRole, false), (kAXWindowRole, false),
    ])
    func tabsOfChrome(onTop: String, isReached: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        app.add(kAXStaticTextRole, in: app.add("AXWebArea", DesktopRect(x: 100, y: 500, width: 1_600, height: 600)))
        let tab = app.add(kAXRadioButtonRole, Self.place), before = try app.labels()
        #expect(before.numbers == [tab] && app.look(at: tab, in: before) == .isThere)
        let layer = app.add(onTop, Self.place)
        #expect(app.look(at: tab, in: before) == (isReached ? .isThere : .hasChanged))
        #expect(try app.labels().numbers == (isReached ? [tab] : onTop == kAXButtonRole ? [layer] : []))
        // A text in such a window covers it as well.
        app.add(kAXStaticTextRole, in: layer)
        #expect(app.look(at: tab, in: before) == (isReached ? .isThere : .hasChanged))
    }

    @Test("The buttons of Chrome under the list of its address field get no label and no click", arguments: [0, 20])
    func listOfTheAddressField(otherButtons: Int) throws {
        let app = FakeTargetApp.withButtons(otherButtons), button = app.add(kAXButtonRole, Self.place)
        app.isFromChromium = true
        let before = try app.labels()
        #expect(before.numbers.last == button && app.look(at: button, in: before) == .isThere)
        let list = app.addAddressList(DesktopRect(x: 280, y: 290, width: 400, height: 100))
        let link = app.add("AXLink", DesktopRect(x: 300, y: 350, width: 200, height: 20), in: list)
        #expect(app.look(at: button, in: before) == .hasChanged)
        let found = try app.labels()
        #expect(found.numbers.last == link && found.control(button) == nil && found.hasCoveredControl)
        #expect(app.look(at: link, in: found) == .isThere)
    }

    /// Obsidian has its buttons as groups, and only the names of their styles tell what they are.
    @Test("If a button appears in a row of a page, the row gets no click there", arguments: [
        (["clickable-icon"], .hasChanged), (["label"], .isThere), (nil, .unknown),
    ] as [([String]?, TargetChecks.Answer)])
    func buttonInARow(styles: [String]?, answer: TargetChecks.Answer) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        app.pageDescription = .ofElectron
        let row = app.add(kAXRowRole, Self.place, in: app.add("AXWebArea"), subrole: kAXOutlineRowSubrole)
        let found = try app.labels()
        #expect(app.look(at: row, in: found) == .isThere)
        let group = app.add(kAXGroupRole, DesktopRect(x: 390, y: 300, width: 20, height: 20), in: row)
        if let styles {
            app.elements[group]?.styles = styles
        } else {
            app.onMessage = { if $1.question == .styles { $0.clock.advance(by: $1.timeout) } }
        }
        #expect(app.look(at: row, in: found) == answer)
        #expect(try app.labels().numbers == (answer == .isThere ? [row] : answer == .hasChanged ? [group] : []))
    }

    /// In other windows, such a field is the name of its row, and the first click on it selects the row.
    @Test("If a field lies in the middle of a row of a page, only the field gets a label")
    func fieldInARow() throws {
        let app = FakeTargetApp.withButtons(0)
        let row = app.add(kAXRowRole, Self.place, in: app.add("AXWebArea"), subrole: kAXOutlineRowSubrole)
        let field = app.add(kAXTextFieldRole, DesktopRect(x: 390, y: 300, width: 20, height: 20), in: row)
        #expect(try app.labels().numbers == [field])
    }

    enum Group: CaseIterable {
        case player, playerWithItsButtonsFirst
        /// The page has made these itself.
        case withoutTheKeyboard, withAStyledSlider, withASliderFartherIn, fieldset, list
    }

    /// Chrome does not look into what it draws itself. So at each button of a video, it names the video.
    @Test("If Chrome names what is around a control, only a player lets the clicks through",
          arguments: [kAXButtonRole, kAXCheckBoxRole, kAXSliderRole, "AXLink"], Group.allCases)
    func groupAroundAControl(role: String, kind: Group) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), time = DesktopRect(x: 300, y: 600, width: 400, height: 20)
        let (group, slider) = app.addPlayer(in: page, time: time), bar = app.add(in: group)
        switch kind {
        case .player: break
        case .playerWithItsButtonsFirst: app.elements[group]?.children = [bar, slider]
        case .withoutTheKeyboard: app.elements[group]?.settable = []
        case .withAStyledSlider: app.elements[slider]?.styles = ["volume"]
        case .withASliderFartherIn:
            app.elements[group]?.children = [bar]
            app.elements[bar]?.children = [slider]
            app.elements[slider]?.parent = bar
        case .fieldset: app.elements[group]?.subrole = "AXFieldset"
        case .list: app.elements[group]?.role = kAXListRole
        }
        let control = app.add(role, Self.place, in: bar)
        let isPlayer = kind == .player || kind == .playerWithItsButtonsFirst
        app.layers = [group]
        #expect(Set(try app.labels().numbers) == (isPlayer ? [slider, control] : []))
    }

    /// An example is the space between the picture and the word in `<a><svg></svg> <span>All</span></a>`. A layer that
    /// the page does not describe can lie there too.
    @Test("If Chrome names the page itself at the middle of a control, the click goes beside that",
          arguments: [kAXButtonRole, "AXLink", kAXRadioButtonRole, kAXMenuItemRole],
          [(398, 402), (350, 450), (398, 500), (300, 402), (300, 500)] as [(from: Double, to: Double)])
    func pageAtAControl(role: String, layer: (from: Double, to: Double)) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), control = app.add(role, Self.place, in: app.add(kAXListRole, in: page))
        let frame = DesktopRect(x: layer.from, y: 300, width: layer.to - layer.from, height: 20)
        let part = app.add(kAXGroupRole, frame, in: nil)
        app.elements[part]?.parent = page
        app.elements[part]?.namedAs = page
        app.layers = [part, control, page]
        let places = try app.labels().controls.map(\.points[0])
        #expect(places.count == (frame == Self.place ? 0 : 1) && !places.contains(where: frame.contains))
    }

    @Test("If Chrome names a player around a control, that must be no button itself", arguments: [
        ([], true), (["clickable"], false), (nil, false),
    ] as [([String]?, Bool)])
    func playerAroundAButton(styles: [String]?, isReached: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        app.pageDescription = .ofElectron
        let group = app.addPlayer(
            DesktopRect(x: 300, y: 300, width: 400, height: 200), in: app.add("AXWebArea"),
            time: DesktopRect(x: 300, y: 600, width: 400, height: 20)).player
        let button = app.add(kAXButtonRole, Self.place, in: group)
        app.layers = [group]
        if let styles {
            app.elements[group]?.styles = styles
        } else {
            app.onMessage = { app, message in
                if message.element == group, message.question == .styles { app.clock.advance(by: message.timeout) }
            }
        }
        #expect(try app.labels().numbers.contains(button) == isReached)
    }

    /// What an app says about a list with an option.
    enum List: CaseIterable {
        case box, withoutFocus, withoutFocusForOptions, withoutClicks, withButtons, boxBesideTheOption
    }

    /// A page can also describe a list of its own. If Chrome names that one, something in it lies on the option.
    @Test("If Chrome names a list box around an option, a click still reaches the option", arguments: List.allCases)
    func listBox(kind: List) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let page = app.add("AXWebArea")
        let (list, options) = app.addListBox(
            DesktopRect(x: 299, y: 279, width: 202, height: 62), in: app.add(in: page), textWidth: 40)
        app.optionTexts = [:]
        switch kind {
        case .box: break
        case .withoutFocus: app.elements[list]?.settable = []
        case .withoutFocusForOptions: for option in options { app.elements[option]?.settable = [] }
        case .withoutClicks: app.elements[list]?.reactsToClick = false
        case .withButtons: for option in options { app.elements[option]?.role = kAXButtonRole }
        // This one lies over the option.
        case .boxBesideTheOption: _ = app.addListBox(Self.place, in: page, textWidth: 40)
        }
        #expect(try app.labels().numbers.contains(options[1]) == (kind == .box))
    }

    /// Chromium names the player, and only more questions tell that a click still reaches the slider in it.
    @Test("If the time is over before the app has said what is on top, nothing counts as covered")
    func timeIsOver() throws {
        func search(untilMessage last: Int) throws -> (found: FoundControls, app: FakeTargetApp) {
            let app = FakeTargetApp.withButtons(0)
            app.isFromChromium = true
            app.layers = [app.addPlayer(in: app.add("AXWebArea"), time: Self.place).player]
            app.onMessage = { app, _ in
                if app.messages.count == last { app.clock.advance(by: ControlSearch.longestLook) }
            }
            return (try app.labels(), app)
        }
        let all = try search(untilMessage: 0), messages = all.app.messages
        #expect(all.found.numbers.count == 1 && all.found.isComplete)
        let first = try #require(messages.firstIndex { $0.question == .top }) + 1
        // The questions after that are about the place of the label and about the window.
        let last = try #require(messages.lastIndex { $0.question == .facts }) + 1
        for message in first...last {
            let found = try search(untilMessage: message).found
            #expect(found.numbers.isEmpty && !found.isComplete && !found.hasCoveredControl, "message \(message)")
        }
    }

    @Test("In VS Code, a click on the text of an editor reaches the field that takes the keys, but no button there",
          arguments: [
              (kAXTextAreaRole, "AXCodeStyleGroup", true), (kAXTextAreaRole, nil, false),
              (kAXButtonRole, "AXCodeStyleGroup", false),
          ] as [(String, String?, Bool)])
    func codeEditor(role: String, subrole: String?, isReached: Bool) throws {
        let app = FakeTargetApp.withButtons(0)
        app.isFromChromium = true
        let editor = app.add(in: app.add("AXWebArea"), subrole: subrole)
        let control = app.add(role, Self.place, in: editor)
        app.add(kAXStaticTextRole, in: app.add(in: editor))
        #expect(try app.labels().numbers == (isReached ? [control] : []))
    }
}
