import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// The last look at a control in a page of Chromium that answers late.
///
/// Whether a late answer counts depends on many times at once, and no list of cases holds the one that matters. So some
/// of these tests throw dice. The same numbers come in each run.
struct SlowPageTests {
    /// In each case, the control has another place in the page, or the page tells its hits in another way.
    enum Kind: CaseIterable {
        case button, buttonThatFillsThePage, buttonInABarOverThePage, buttonOfAVideo, buttonBetweenOthers
        /// The page finds this link also far above its frame, and this bar also at both sides of the page.
        case buttonOverALargerLink, buttonInALargerBar
        case partOfADate, optionBesideItsText, linkInALine, linkThatFillsACard, cellWithText
        /// The page names itself at the space between the picture and the word.
        case linkWithASpace
        case radioButtonInACard, checkboxInItsLabel
        /// The page with the control lies in another page. Something can open in the one or in the other.
        case buttonInAFrame, popUpButtonInAFrameUnderAMenu
        case popUpButton, popUpButtonFullOfText, popUpButtonInAMenuItem, popUpButtonOverACheckbox
        /// The next links lie outside of the frame, in the page around it. And one lies farther away in the frame.
        case popUpButtonFullOfTextInAFrame
        case menuItem, menuItemOverThePage

        /// Others touch this one on all sides. So nothing shows how long the page needs, and the look waits 100 ms.
        static let withoutAPlaceBeside = Self.buttonBetweenOthers
        static let withAPlaceBeside = allCases.filter { $0 != withoutAPlaceBeside }
        /// The page does not tell a hit on the text of these.
        static let withHiddenText = [
            Self.popUpButton, .popUpButtonFullOfText, .popUpButtonInAMenuItem, .popUpButtonOverACheckbox, .menuItem,
            .menuItemOverThePage, .radioButtonInACard, .checkboxInItsLabel, .popUpButtonInAFrameUnderAMenu,
            .popUpButtonFullOfTextInAFrame,
        ]
    }

    /// What opens over the middle of the control. The page keeps a hit on the menu item for itself, but none on the
    /// others.
    enum Cover: CaseIterable {
        case menuItem, dialog
        /// The page does not describe these. At a hit there, it names something around the control, or itself.
        case layer, layerInThePage
        /// These have been there all the time, below the control. Some pages show a menu only with their styles.
        case menuItemFromBelow, dialogFromBelow
        /// It lies in the control, for example in a row. At first, clicks go through it.
        case buttonInTheControl

        var isNew: Bool { ![.menuItemFromBelow, .dialogFromBelow, .buttonInTheControl].contains(self) }
        /// Whether only a hit can show it. The page has told its frame before, or it never tells it.
        var needsAHit: Bool { ![.menuItem, .dialog, .menuItemFromBelow].contains(self) }
    }

    /// Chromium draws these itself, so no other control can lie in them.
    static let drawnByChromium = [Kind.partOfADate, .buttonOfAVideo, .optionBesideItsText]
    static let cases = Kind.allCases.flatMap { kind in
        Cover.allCases.filter { $0 != .buttonInTheControl || !drawnByChromium.contains(kind) }.map { (kind, $0) }
    }
    static let casesWithAPlaceBeside = cases.filter { $0.0 != Kind.withoutAPlaceBeside }

    private static let millisecond = FakeTargetApp.millisecond

    private struct Page {
        let app = FakeTargetApp.withButtons(0)
        let control: Int
        /// What Chromium can know when a look begins: a hit on the control, on something around it or on something
        /// below. With nil it has to guess.
        let hits: [Int?]
        let found: FoundControls
        let cover: Int, frame: DesktopRect
        /// Without the cover.
        private let layers: [Int]
        private let isNew: Bool

        init(with kind: Kind, _ cover: Cover = .menuItem) throws {
            let app = app, place = DesktopRect(x: 300, y: 300, width: 200, height: 20)
            let bar = DesktopRect(x: 200, y: 290, width: 600, height: 40)
            let box = DesktopRect(x: 200, y: 200, width: 600, height: 400)
            app.isFromChromium = true
            let page = app.add("AXWebArea")
            func addFrame() -> Int {
                app.outerHitTime = 5 * SlowPageTests.millisecond
                return app.add("AXWebArea", box, in: app.add(kAXGroupRole, box, in: page))
            }
            let coveredPage = [.buttonInAFrame, .popUpButtonFullOfTextInAFrame].contains(kind) ? addFrame() : page
            func addCover() -> Int {
                let role = [.menuItem, .menuItemFromBelow].contains(cover) ? kAXMenuItemRole : kAXGroupRole
                return app.add(role, in: [.layer, .layerInThePage].contains(cover) ? nil : coveredPage)
            }
            // What comes first in the page lies below everything else.
            let below = cover.isNew || cover == .buttonInTheControl ? nil : addCover()
            func addPopUpButton(in parent: Int, text: DesktopRect? = nil) -> Int {
                let button = app.add(kAXPopUpButtonRole, place, in: parent)
                app.elements[button]?.hiddenText = text ?? DesktopRect(x: 370, y: 300, width: 60, height: 20)
                return button
            }
            func addMenuItem(in menu: Int) -> Int {
                let item = app.add(kAXMenuItemRole, place, in: menu)
                app.elements[item]?.hiddenText = DesktopRect(x: 300, y: 300, width: 120, height: 20)
                return item
            }
            app.add("AXLink", DesktopRect(x: 300, y: 700, width: 200, height: 20), in: page)
            var layer: Int?
            // An invisible part of this element takes all clicks there, and the page does not describe it.
            var larger: (part: Int, element: Int)?
            func addPart(_ frame: DesktopRect, of element: Int) {
                let part = app.add(kAXGroupRole, frame, in: nil)
                app.elements[part]?.parent = element
                app.elements[part]?.namedAs = element
                larger = (part, element)
            }
            switch kind {
            case .button: control = app.add(kAXButtonRole, place, in: app.add(kAXGroupRole, bar, in: page))
            case .buttonThatFillsThePage:
                // Only below it, there is a place in the page beside it.
                control = app.add(kAXButtonRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 900), in: page)
            case .buttonInABarOverThePage:
                let bar = app.add(kAXGroupRole, DesktopRect(x: 100, y: 280, width: 1_600, height: 60), in: page)
                control = app.add(kAXButtonRole, place, in: bar)
                layer = bar
            case .buttonOfAVideo:
                let time = DesktopRect(x: 220, y: 570, width: 560, height: 20)
                let video = app.addPlayer(box, in: page, time: time).player
                app.closedElements = [video]
                control = app.add(kAXButtonRole, place, in: app.add(in: video))
            case .buttonBetweenOthers:
                let buttons = (0..<25).map { number in
                    let x = 100 + Double(number % 5) * 320, y = 100 + Double(number / 5) * 200
                    return app.add(kAXButtonRole, DesktopRect(x: x, y: y, width: 320, height: 200), in: page)
                }
                control = buttons[12]
            case .buttonOverALargerLink:
                let link = app.add("AXLink", DesktopRect(x: 250, y: 290, width: 300, height: 40), in: page)
                addPart(DesktopRect(x: 250, y: 100, width: 300, height: 230), of: link)
                control = app.add(kAXButtonRole, place, in: app.add(kAXGroupRole, box, in: page))
            case .buttonInALargerBar:
                // Above and below the button, something else lies at the edge of the page.
                for y in [100.0, 1_060] {
                    app.add(kAXGroupRole, DesktopRect(x: 100, y: y, width: 1_600, height: 40), in: page)
                }
                let bar = app.add(kAXGroupRole, bar, in: page)
                addPart(DesktopRect(x: 100, y: 290, width: 1_600, height: 40), of: bar)
                control = app.add(kAXButtonRole, place, in: bar)
            case .partOfADate:
                let date = app.add(kAXDateFieldRole, place, in: page)
                app.closedElements = [date]
                let part = DesktopRect(x: 360, y: 302, width: 60, height: 16)
                control = app.add(kAXIncrementorRole, part, in: app.add(in: date))
            case .optionBesideItsText:
                let list = DesktopRect(x: 299, y: 279, width: 202, height: 62)
                control = app.addListBox(list, in: app.add(kAXGroupRole, bar, in: page), textWidth: 40).options[1]
            case .linkWithASpace: control = app.add("AXLink", place, in: app.add(kAXGroupRole, box, in: page))
            case .linkInALine:
                app.add(kAXStaticTextRole, DesktopRect(x: 250, y: 260, width: 300, height: 60), in: page)
                control = app.add("AXLink", DesktopRect(x: 280, y: 300, width: 60, height: 16), in: page)
                app.add(kAXStaticTextRole, DesktopRect(x: 340, y: 300, width: 200, height: 16), in: page)
            case .linkThatFillsACard:
                let heading = app.add("AXHeading", DesktopRect(x: 300, y: 300, width: 400, height: 20), in: page)
                control = app.add("AXLink", place, in: heading)
                addPart(DesktopRect(x: 280, y: 280, width: 440, height: 120), of: control)
            case .cellWithText:
                let table = app.add(kAXTableRole, box, in: page)
                let cells = [252.0, 292, 332].map { x in
                    let cell = app.add(kAXCellRole, DesktopRect(x: x, y: 290, width: 38, height: 38), in: table)
                    app.elements[cell]?.settable = [kAXFocusedAttribute]
                    app.add(kAXStaticTextRole, DesktopRect(x: x + 14, y: 300, width: 10, height: 18), in: cell)
                    return cell
                }
                control = cells[1]
            case .radioButtonInACard:
                let card = app.add(kAXGroupRole, bar, in: app.add(kAXGroupRole, box, in: page))
                control = app.add(kAXRadioButtonRole, DesktopRect(x: 390, y: 300, width: 20, height: 20), in: card)
                app.elements[card]?.namedAs = control
            case .checkboxInItsLabel:
                let form = app.add(kAXGroupRole, box, in: page)
                app.add(kAXCheckBoxRole, DesktopRect(x: 390, y: 480, width: 20, height: 20), in: form)
                let label = app.add(kAXGroupRole, bar, in: form)
                let field = app.add(kAXGroupRole, DesktopRect(x: 380, y: 292, width: 40, height: 36), in: label)
                control = app.add(kAXCheckBoxRole, DesktopRect(x: 390, y: 300, width: 20, height: 20), in: field)
                for part in [label, field] { app.elements[part]?.namedAs = control }
            case .buttonInAFrame: control = app.add(kAXButtonRole, place, in: coveredPage)
            case .popUpButtonInAFrameUnderAMenu: control = addPopUpButton(in: addFrame())
            case .popUpButton: control = addPopUpButton(in: app.add(kAXGroupRole, bar, in: page))
            case .popUpButtonFullOfText:
                control = addPopUpButton(in: app.add(kAXGroupRole, bar, in: page), text: place)
            case .popUpButtonFullOfTextInAFrame:
                for x in [100.0, 300, 500] {
                    app.add("AXLink", DesktopRect(x: x, y: 170, width: 100, height: 20), in: page)
                }
                app.add("AXLink", DesktopRect(x: 300, y: 560, width: 200, height: 20), in: coveredPage)
                control = addPopUpButton(in: coveredPage, text: place)
            case .popUpButtonInAMenuItem:
                let item = app.add(kAXMenuItemRole, bar, in: app.add(kAXMenuRole, box, in: page))
                app.elements[item]?.hiddenText = bar
                control = addPopUpButton(in: item)
            case .popUpButtonOverACheckbox:
                let checkbox = app.add(kAXCheckBoxRole, DesktopRect(x: 340, y: 290, width: 120, height: 40), in: page)
                app.elements[checkbox]?.hiddenText = DesktopRect(x: 350, y: 290, width: 100, height: 40)
                control = addPopUpButton(in: page)
            case .menuItem: control = addMenuItem(in: app.add(kAXMenuRole, box, in: page))
            case .menuItemOverThePage:
                let menu = app.add(kAXMenuRole, box, in: page)
                control = addMenuItem(in: menu)
                layer = menu
            }
            if layer != nil {
                // The rest of the page comes later in it, but lies below.
                app.add("AXLink", DesktopRect(x: 320, y: 295, width: 90, height: 20), in: app.add(in: page))
            }
            let whole = try #require(app.elements[control]?.frame), middle = whole.center
            var frame = DesktopRect(x: middle.x - 50, y: middle.y - 10, width: 100, height: 20)
            let opened = cover == .buttonInTheControl ? app.add(kAXButtonRole, in: control) : below ?? addCover()
            self.cover = opened
            isNew = cover.isNew
            if cover == .layer {
                // In a label, in a date, in a list box and in a player, such a layer would stand for the control.
                let around = Array(sequence(first: control) { [app] in app.elements[$0]?.parent }.dropFirst())
                let last = around.lastIndex { [app, control] in
                    app.closedElements.contains($0) || app.elements[$0]?.namedAs == control
                }
                let box = around[last.map { $0 + 1 } ?? 0]
                app.elements[self.cover]?.parent = box
                app.elements[self.cover]?.namedAs = box
                // At a small place, the page can also name itself because it does not know what is there.
                if app.elements[box]?.role == "AXWebArea" { frame = whole }
            } else if cover == .layerInThePage {
                // The space between a picture and a word is not so wide. And of a small control, this covers all.
                let width = min(32, whole.width)
                frame = DesktopRect(x: middle.x - width / 2, y: whole.y, width: width, height: whole.height)
                app.elements[self.cover]?.parent = coveredPage
                app.elements[self.cover]?.namedAs = coveredPage
            } else if cover == .buttonInTheControl {
                // If a button fills a control, only the button gets a label.
                let width = min(100, whole.width / 2), height = min(20, whole.height)
                frame = DesktopRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
            }
            self.frame = frame
            app.elements[self.cover]?.frame = cover.isNew ? nil : frame
            if app.elements[self.cover]?.role == kAXMenuItemRole { app.elements[self.cover]?.hiddenText = frame }
            func raise(_ element: Int) {
                app.raise(element)
                if cover == .buttonInTheControl { app.layers?.removeAll { $0 == opened } }
            }
            raise(layer ?? page)
            if let (part, element) = larger, let index = app.layers?.firstIndex(of: element) {
                app.layers?.insert(part, at: index)
            }
            found = try app.labels()
            if kind == .linkWithASpace {
                let space = app.add(kAXGroupRole, DesktopRect(x: 397, y: 300, width: 6, height: 20), in: control)
                app.elements[space]?.namedAs = page
                raise(page)
            }
            layers = app.layers ?? []
            hits = Array(sequence(first: control) { [app] in $0 == page ? nil : app.elements[$0]?.parent }) + [nil]
                + (cover.isNew ? [] : [self.cover])
        }

        var opens: @Sendable () -> Void {
            { [app, cover, frame, layers] in
                app.elements[cover]?.frame = frame
                app.layers = [cover] + layers
            }
        }

        func close() {
            if isNew { app.elements[cover]?.frame = nil }
            app.layers = layers
        }
    }

    @Test("Whatever opens over a control, and however late the page answers, there is no click after 150 ms",
          arguments: cases)
    func cover(over kind: Kind, cover: Cover) throws {
        let page = try Page(with: kind, cover), app = page.app, opens = page.opens, opensAt = Locked(UInt64.max)
        app.onMessage = { app, _ in if app.clock.value >= opensAt.value { opens() } }
        var dice = Dice(seed: 1), clicks = 0
        func time(_ milliseconds: ClosedRange<UInt64>) -> UInt64 {
            .random(in: milliseconds.lowerBound * Self.millisecond...milliseconds.upperBound * Self.millisecond,
                    using: &dice)
        }
        for attempt in 0..<150 {
            page.close()
            app.clock.advance(by: 1_000 * Self.millisecond)
            let start = app.clock.value
            app.forgetHits(but: page.hits.randomElement(using: &dice) ?? nil)
            app.messageCost = .random(in: Self.millisecond / 20...Self.millisecond, using: &dice)
            // A fast page, a slow one, and one that is busy from time to time.
            let canBeTooSlow = kind != .withoutAPlaceBeside
            app.hitTime = time(attempt % 3 == 1 ? 30...(canBeTooSlow ? 250 : 90) : 1...30)
            app.busyTimes = []
            var busy = start
            while canBeTooSlow, attempt % 3 == 2, busy < start + ControlLook.longestLook {
                let begin = busy + time(0...150)
                busy = begin + time(40...300)
                app.busyTimes.append((begin, busy))
            }
            opensAt.value = start - 100 * Self.millisecond + time(0...450)
            guard app.look(at: page.control, in: page.found) == .isThere else { continue }
            clicks += 1
            let end = app.clock.value
            #expect(end < opensAt.value || end - opensAt.value <= ControlLook.lifetime, "attempt \(attempt)")
        }
        // The look at a space takes longer, so more often something opens before its end.
        #expect(clicks > (kind == .linkWithASpace ? 5 : 10) || Self.isHidden(cover, below: kind))
    }

    /// This page looks at one point after the other. So if the second stall begins before it has told all of its hits,
    /// Chromium goes on with one that lies beside the cover.
    @Test("If a page stalls twice in a row, nothing that has opened before that gets a click",
          arguments: casesWithAPlaceBeside)
    func twoStalls(with kind: Kind, cover: Cover) throws {
        // The hit on the cover can be the first one after the second stall. Nothing else would show that it is on top.
        if cover.needsAHit, Kind.withHiddenText.contains(kind) { return }
        // The edge of a cell shows it too.
        if cover == .layerInThePage, kind == .cellWithText { return }
        let page = try Page(with: kind, cover), app = page.app
        page.opens()
        app.findsHitsInTurn = true
        var dice = Dice(seed: 2), clicks = 0
        func time(_ milliseconds: ClosedRange<UInt64>) -> UInt64 {
            .random(in: milliseconds.lowerBound * Self.millisecond...milliseconds.upperBound * Self.millisecond,
                    using: &dice)
        }
        for _ in 0..<150 {
            app.clock.advance(by: 1_000 * Self.millisecond)
            app.forgetHits(but: page.hits.randomElement(using: &dice) ?? nil)
            app.messageCost = .random(in: Self.millisecond / 20...Self.millisecond / 2, using: &dice)
            app.hitTime = time(1...25)
            let begin = app.clock.value + time(0...60), end = begin + time(60...260), next = end + time(1...20)
            app.busyTimes = [(begin, end), (next, next + time(60...260))]
            if app.look(at: page.control, in: page.found) == .isThere { clicks += 1 }
        }
        #expect(clicks == 0)
    }

    /// So what it finds at the text of the button comes last. From 19 ms for each hit on, that is too late for a click.
    @Test("If the page looks at one point after the other, a button gets its click, but not if a dialog is on top",
          arguments: [1, 5, 10, 15, 18])
    func hitsInTurn(milliseconds: UInt64) throws {
        let page = try Page(with: .popUpButton, .dialogFromBelow), app = page.app
        app.messageCost = Self.millisecond / 4
        app.findsHitsInTurn = true
        app.hitTime = milliseconds * Self.millisecond
        #expect(app.look(at: page.control, in: page.found) == .isThere)
        page.opens()
        app.forgetHits(but: page.control)
        #expect(app.look(at: page.control, in: page.found) != .isThere)
    }

    @Test("If the page is not busy, there is a click, whatever Chromium names at first", arguments: cases)
    func calmPage(with kind: Kind, cover: Cover) throws {
        let isKnown = !Self.isHidden(cover, below: kind)
        // Beside this link, there is only the page itself. And this bar reaches all places at the sides of the page. If
        // Chromium names it at first, the look needs two rounds.
        let needsTwoRounds = [.linkThatFillsACard, .buttonInALargerBar].contains(kind)
        let times: [UInt64] = [1, 5, 10, 20, 30] + (needsTwoRounds ? [] : [50, 70])
        try look(at: kind, cover, whenThePageNeeds: times) { ($0 == .isThere) == isKnown }
    }

    @Test("If something has been open over a control for a while, there is no click, whatever Chromium names at first",
          arguments: cases)
    func calmPageWithACover(on kind: Kind, cover: Cover) throws {
        let times: [UInt64] = [1, 5, 10, 13, 16, 20, 25, 30, 40, 50, 70]
        for findsHitsInTurn in [false, true] {
            // After the hit that shows the control, the look waits 25 ms for the next one.
            let canMiss = findsHitsInTurn && cover.needsAHit && Kind.withHiddenText.contains(kind)
            try look(at: kind, cover, isOpen: true, findsHitsInTurn,
                     whenThePageNeeds: times.filter { !canMiss || $0 <= 25 }) { $0 != .isThere }
        }
    }

    /// For example, many pages begin to work when the pointer comes to something.
    @Test("If the page is busy for a moment, the look waits for its answer, and there is a click",
          arguments: Kind.allCases)
    func busyMoment(with kind: Kind) throws {
        // Here, one answer tells less. So the look needs more of them, and then its time can be over.
        let needsMoreAnswers = [
            .linkWithASpace, .menuItemOverThePage, .popUpButtonFullOfText, .popUpButtonFullOfTextInAFrame,
        ].contains(kind)
        let page = try Page(with: kind), app = page.app
        var clicks = 0, others: [String] = []
        app.messageCost = Self.millisecond / 4
        app.findsHitsInTurn = true
        app.hitTime = Self.millisecond
        for hit in page.hits {
            for start in stride(from: UInt64(0), through: 50, by: 10) {
                for length in stride(from: UInt64(20), through: 180, by: 20) {
                    app.clock.advance(by: 1_000 * Self.millisecond)
                    app.forgetHits(but: hit)
                    let begin = app.clock.value + start * Self.millisecond
                    app.busyTimes = [(begin, begin + length * Self.millisecond)]
                    if app.look(at: page.control, in: page.found) == .isThere {
                        clicks += 1
                    } else {
                        others.append("\(length) ms from \(start) ms, hit on \(hit ?? 0)")
                    }
                }
            }
        }
        #expect(others.count <= (needsMoreAnswers ? clicks / 2 : 0), "\(others)")
    }

    /// The last hit was on the page around the link, so Chromium names the page at the space from the beginning.
    @Test("If the page is busy when the look asks beside a space, the look goes on, and there is a click",
          arguments: [40, 60, 80, 100, 120])
    func busyAtASpace(milliseconds: UInt64) throws {
        let page = try Page(with: .linkWithASpace), app = page.app
        app.messageCost = Self.millisecond / 4
        app.findsHitsInTurn = true
        app.hitTime = Self.millisecond
        app.forgetHits(but: page.hits[2])
        let begin = app.clock.value + 40 * Self.millisecond
        app.busyTimes = [(begin, begin + milliseconds * Self.millisecond)]
        #expect(app.look(at: page.control, in: page.found) == .isThere)
    }

    /// Some pages do that while they load.
    @Test("If the page keeps each answer until the next question, a control gets its click, but not under a cover",
          arguments: cases)
    func keptAnswers(of kind: Kind, cover: Cover) throws {
        for isOpen in [false, true] {
            let isRight = isOpen || Self.isHidden(cover, below: kind)
            try look(at: kind, cover, isOpen: isOpen, whenThePageNeeds: [1, 3, 6], keepsAnswers: true) {
                ($0 != .isThere) == isRight
            }
        }
    }

    /// Whether no place in the page can show that this is still below the control. Then there is never a click.
    private static func isHidden(_ cover: Cover, below kind: Kind) -> Bool {
        switch cover {
        case .menuItemFromBelow:
            [.buttonBetweenOthers, .popUpButtonFullOfText, .popUpButtonFullOfTextInAFrame].contains(kind)
        // Chromium names the button in the control, because it comes later in the page. The page never says that the
        // text is on top. So only the button gets a label. In this menu, something else comes last. And the labels of
        // the others tell that a click reaches them.
        case .buttonInTheControl:
            Kind.withHiddenText.contains(kind)
                && ![.menuItemOverThePage, .radioButtonInACard, .checkboxInItsLabel].contains(kind)
        default: false
        }
    }

    @Test("If the page always answers later than a click may wait, there is none", arguments: casesWithAPlaceBeside)
    func pageThatIsTooSlow(with kind: Kind, cover: Cover) throws {
        try look(at: kind, cover, whenThePageNeeds: [150, 180, 220, 300, 1_000]) { $0 != .isThere }
    }

    private func look(
        at kind: Kind, _ cover: Cover, isOpen: Bool = false, _ findsHitsInTurn: Bool = false,
        whenThePageNeeds times: [UInt64], keepsAnswers: Bool = false, isRight: (TargetChecks.Answer?) -> Bool
    ) throws {
        let page = try Page(with: kind, cover), app = page.app
        app.messageCost = Self.millisecond / 4
        app.findsHitsInTurn = findsHitsInTurn
        app.keepsAnswers = keepsAnswers
        if isOpen { page.opens() }
        for hit in page.hits {
            for time in times {
                app.clock.advance(by: 1_000 * Self.millisecond)
                app.forgetHits(but: hit)
                app.hitTime = time * Self.millisecond
                let answer = app.look(at: page.control, in: page.found)
                #expect(isRight(answer), "\(time) ms, hit on \(hit ?? 0): \(String(describing: answer))")
            }
        }
    }

    /// The stand-in for Chromium itself: here, the page around the other one is the slower one.
    @Test("An answer that the page has kept does not hold back another one that is ready earlier")
    func orderOfKeptAnswers() {
        let app = FakeTargetApp.withButtons(0), frame = DesktopRect(x: 300, y: 300, width: 400, height: 400)
        app.isFromChromium = true
        app.keepsAnswers = true
        let outer = app.add("AXWebArea")
        let inner = app.add("AXWebArea", frame, in: app.add(kAXGroupRole, frame, in: outer))
        let bar = app.add(kAXGroupRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 100), in: outer)
        // Clicks go through this one, but Chromium guesses that it is on top.
        app.add(kAXGroupRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 100), in: outer)
        app.layers = [bar, inner, outer]
        app.messageCost = Self.millisecond / 4
        (app.hitTime, app.outerHitTime) = (Self.millisecond, 5 * Self.millisecond)
        func isBar(at point: DesktopPoint) -> Bool {
            guard case .element(let element) = app.hit(at: point, isOwn: false, waiting: 1) else { return false }
            return FakeTargetApp.number(element) == bar
        }
        for point in [frame.center, DesktopPoint(x: 900, y: 150), frame.center] { #expect(!isBar(at: point)) }
        app.clock.advance(by: 2 * Self.millisecond)
        #expect(isBar(at: DesktopPoint(x: 900, y: 150)))
    }

    /// The text after the link does not hold the point. When the page tells a hit on it, Chromium guesses at the point
    /// again, and the link comes last there.
    @Test("A late answer about another place beside a link is none about the link")
    func otherPlaceBesideALink() throws {
        let app = FakeTargetApp.withButtons(0), linkFrame = DesktopRect(x: 275, y: 300, width: 49, height: 16)
        app.isFromChromium = true
        let page = app.add("AXWebArea"), menuItem = app.add(kAXMenuItemRole, linkFrame, in: page)
        let text = app.add(kAXStaticTextRole, DesktopRect(x: 251, y: 264, width: 167, height: 52), in: page)
        // Clicks go through this one.
        app.add(in: page)
        let link = app.add("AXLink", linkFrame, in: page)
        let next = app.add(kAXStaticTextRole, DesktopRect(x: 324, y: 300, width: 94, height: 16), in: page)
        app.elements[menuItem]?.hiddenText = linkFrame
        app.elements[menuItem]?.frame = nil
        app.layers = [menuItem, next, link, text, page]
        let found = try app.labels()
        func clicks() -> Int {
            var clicks = 0
            for milliseconds in UInt64(40)...50 {
                for part in UInt64(1)...16 {
                    app.clock.advance(by: 1_000 * Self.millisecond)
                    app.forgetHits()
                    app.hitTime = milliseconds * Self.millisecond
                    app.messageCost = part * Self.millisecond / 20
                    if app.look(at: link, in: found) == .isThere { clicks += 1 }
                }
            }
            return clicks
        }
        #expect(clicks() > 100)
        app.elements[menuItem]?.frame = linkFrame
        #expect(clicks() == 0)
    }
}

/// Random numbers that are the same in each run (SplitMix64).
private struct Dice: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var number = state
        number = (number ^ (number >> 30)) &* 0xBF58_476D_1CE4_E5B9
        number = (number ^ (number >> 27)) &* 0x94D0_49BB_1331_11EB
        return number ^ (number >> 31)
    }
}
