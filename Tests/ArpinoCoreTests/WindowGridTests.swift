import Testing
@testable import ArpinoCore

/// The grid can also cover the front window alone. Then macOS must say right before each press that this window is
/// still on top at the spot. In these tests, the window is the one of `ManualWindow`: 720 by 450 points, with 8 columns
/// and 8 rows.
@Suite("The grid of the front window")
struct WindowGridTests {
    /// The spot of A, A and A in that window.
    private let spot = DesktopPoint(x: 111, y: 107)

    // MARK: Opening

    @Test("The grid opens when the front window is found, and covers that window")
    func opening() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        #expect(stage.frame == nil)
        let window = try stage.windows.latest().find()
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry == window.geometry)
        #expect(stage.frame?.clicksAreOn == true)
    }

    @Test("A smaller window has fewer rows and columns, and the letters beyond them choose nothing")
    func smallWindow() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid(in: ManualWindow(frame: DesktopRect(x: 300, y: 200, width: 400, height: 300)))
        // Four columns and five rows: H would be the sixth row, and G the fifth column.
        stage.tap("H")
        #expect(stage.frame?.stage == .fullGrid)
        stage.tap("A", "G")
        #expect(stage.frame?.stage == .rowSelected)
        stage.tap("F", "Y")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 688, y: 253)))
        stage.expectAtRest()
    }

    @Test("A very small window has a single cell, and after its two letters come the 16 points in it")
    func verySmallWindow() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid(in: ManualWindow(frame: DesktopRect(x: 300, y: 200, width: 80, height: 40)))
        for expected in [GridSelectionStage.fullGrid, .rowSelected] {
            stage.tap("S")
            #expect(stage.frame?.stage == expected)
            stage.tap("A")
        }
        #expect(stage.frame?.stage == .cellSelected)
        stage.tap("S")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 330, y: 205)))
    }

    @Test("If the front window cannot have a grid, none opens, and the menu says why",
          arguments: [RuntimeWindowFailure.unavailable, .spanningDisplays])
    func noWindow(reason: RuntimeWindowFailure) throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        try stage.windows.latest().fail(reason)
        #expect(stage.status == .modeClosed(.window(reason)))
        stage.expectAtRest()

        stage.openGrid()
        #expect(stage.frame?.geometry.scope == .display)
    }

    @Test("Where a grid has no room, for example in a menu with one entry, only Quick Mode opens", arguments: [
        DesktopRect(x: 100, y: 100, width: 200, height: 36), DesktopRect(x: 100, y: 100, width: 36, height: 200),
    ])
    func noRoom(frame: DesktopRect) throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid(in: ManualWindow(frame: frame))
        #expect(stage.status == .modeClosed(.window(.tooSmall)) && !window.isCurrent)
        stage.expectAtRest()

        let menu = ManualWindow(frame: frame)
        try stage.openQuickMode(.init(frames: [frame], window: frame), in: menu)
        #expect(stage.labels == ["A"] && stage.frame?.geometry == menu.geometry)
        stage.tap("Escape")

        // If there is nothing to label, Quick Mode offers neither a grid nor areas here, and Return does nothing.
        let count = stage.windows.all.count
        try stage.beginQuickMode(in: ManualWindow(frame: frame)).end(.empty)
        #expect(stage.quickStatus == "Quick Mode · No controls found · Escape to close")
        stage.tap("Return")
        #expect(stage.windows.all.count == count + 1 && stage.quickStatus.contains("No controls found"))
    }

    @Test("If the window has changed before its grid is open, the grid opens in the window that is in front by then")
    func changedBeforeOpening() throws {
        let stage = RuntimeStage(), window = ManualWindow()
        window.change()
        try stage.openWindowGrid(in: window)
        // Nothing was on screen yet, so these keys are meant for the grid that follows.
        stage.tap("A", "S")
        #expect(stage.frame == nil && stage.windows.all.count == 2)
        let next = try stage.windows.latest().find()
        #expect(stage.frame?.content == .grid(.cellSelected) && stage.frame?.geometry == next.geometry)
    }

    // MARK: Keys during the search

    /// For keys that count after the search, see `FastTypingTests`.
    @Test("If no window is found, the keys that wait do nothing, and the app in front never gets them")
    func keysWithoutAWindow() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        for event in [KeyEvent.down("A"), .up("A"), .down("S")] { #expect(stage.send(event) == .consume) }
        try stage.windows.latest().fail()
        #expect(stage.status == .modeClosed(.window(.unavailable)) && stage.release("S") == .consume)
        stage.expectAtRest()
        #expect(stage.press("S") == .passThrough)
    }

    @Test("Escape during the search ends it, and the keys before it do nothing")
    func escapeDuringTheSearch() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "S", "D")
        #expect(stage.press("Escape") == .consume && stage.release("Escape") == .consume)
        let search = try stage.windows.latest()
        #expect(search.isCancelled && !search.find().isCurrent && stage.pointer.events.isEmpty)
        stage.expectAtRest()
    }

    @Test("A shortcut of the app in front gets there at once, also during the search")
    func shortcutDuringTheSearch() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A")
        #expect(stage.press("1", [.command]) == .passThrough && stage.release("1") == .passThrough)
        try stage.windows.latest().find()
        #expect(stage.frame?.stage == .rowSelected)
    }

    @Test("Keys count before the shortcut that comes after them")
    func openingKeyDuringTheSearch() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "A", "A")
        stage.open(.quick)
        #expect(stage.windows.all.count == 1)
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.pointer.primitives == .click(at: spot) && stage.windows.all.count == 2)
        try stage.windows.latest().find()
        #expect(stage.controls.searches.count == 1)
    }

    @Test("If M goes down before the last letter is up, Free Mode follows the click, and the keys after M count there")
    func freeModeDuringTheSearch() throws {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.openGrid()
        stage.tap("A", "A")
        for event in [KeyEvent.down("A"), .down("M"), .up("A"), .up("M"), .down("D")] { stage.send(event) }
        try stage.windows.latest().find()
        stage.settle()
        #expect(stage.pointer.primitives == .click(at: spot) && stage.frame?.content == .freeMode)
        #expect(stage.frame?.freeMode?.keys.heldDirections == [.right])
    }

    // MARK: Other keys

    @Test("Some keys of the display's grid do nothing in the grid of a window", arguments: ["B", "RightBracket"])
    func otherKeys(key: String) throws {
        let stage = RuntimeStage(displays: .twoDisplays)
        try stage.openWindowGrid()
        stage.tap("A")
        let frame = stage.frame
        #expect(stage.press(key) == .consume)
        #expect(stage.release(key) == .consume)
        #expect(stage.frame == frame)
    }

    @Test("Once the last letter is down, its click is certain, and only Delete takes it back",
          arguments: ["PageUp", "PageDown", "V", "Z", "Space", "Return"])
    func keyDuringTheLastLetter(key: String) throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid()
        stage.tap("A", "A")
        stage.press("A")
        let frame = stage.frame
        #expect(frame?.statusText.hasPrefix("Release to click") == true)
        stage.tap(key)
        #expect(stage.frame == frame)
        stage.release("A")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()

        try stage.openWindowGrid()
        stage.tap("A", "A")
        stage.press("A")
        stage.tap("Delete")
        stage.release("A")
        #expect(stage.pointer.primitives == .click(at: spot) && stage.frame?.stage == .cellSelected)
    }

    // MARK: The click

    @Test("The button goes down only after macOS says that the window is on top at the pointer", arguments: [
        (["A", "A", "A"], DesktopPoint(x: 111, y: 107)), (["A", "Return"], DesktopPoint(x: 460, y: 128)),
        (["A", "Space"], DesktopPoint(x: 460, y: 128)),
        // The middle of this field is at 133.75. If another window begins at 134, the click must not go there.
        (["A", "A", "S"], DesktopPoint(x: 134, y: 107)),
    ])
    func click(keys: [String], point: DesktopPoint) throws {
        for (firstKeys, isMove) in [([], false), (["PageUp"], true)] where !(isMove && keys.last == "Space") {
            let stage = RuntimeStage(), window = try stage.openWindowGrid()
            window.holdAnswers()
            for key in firstKeys + keys { stage.tap(key) }
            // A mere move clicks nothing, so nobody is asked.
            #expect(window.checkedPoints == (isMove ? [] : [point]) && stage.pointer.primitives == [.move(to: point)])
            if !isMove {
                #expect(stage.frame?.markedPoint == point)
                window.confirm()
                stage.settle()
            }
            #expect(stage.pointer.primitives == (isMove ? [.move(to: point)] : .click(at: point)))
            #expect(!window.isCurrent, "the window is let go")
            stage.expectAtRest()
        }
    }

    @Test("If another window is on top there, nothing is clicked and the grid closes")
    func otherWindowOnTop() throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.holdAnswers()
        stage.tap("A", "A", "A")
        window.refuse()
        stage.settle()
        #expect(stage.pointer.primitives == [.move(to: spot)])
        #expect(stage.status == .modeClosed(.clickCancelledByWindowChange))
        stage.expectAtRest()
    }

    @Test("If the window changes before the click, the grid closes, and a late answer clicks nothing")
    func changeBeforeTheClick() throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.holdAnswers()
        stage.tap("A", "A", "A")
        window.change()
        try stage.windows.latest().reportChange()
        #expect(stage.frame == nil && stage.status == .modeClosed(.clickCancelledByWindowChange))
        window.confirm()
        stage.settle()
        #expect(stage.pointer.primitives == [.move(to: spot)])
        stage.expectAtRest()
    }

    @Test("If the window has changed and Arpino has not heard of it yet, no click begins")
    func unknownChange() throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        stage.tap("A", "A")
        stage.press("A")
        window.change()
        stage.release("A")
        #expect(window.checkedPoints.isEmpty && stage.pointer.requests.isEmpty)
        try stage.windows.latest().reportChange()
        #expect(stage.status == .modeClosed(.clickCancelledByWindowChange))
        stage.expectAtRest()
    }

    /// The first click often changes the window. The second one belongs to it all the same. The events are the move,
    /// and two times press and release.
    @Test("The window must stay as it is until the first press. Once a double click has begun, it is completed",
          arguments: [(0, 0), (1, 1), (2, 5), (3, 5), (4, 5)])
    func changedWindow(beforeEvent number: Int, arrivedEvents: Int) throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        stage.pointer.once(.preparing, ofEvent: number) { window.change() }
        stage.tap("V", "A", "A", "A")
        let click = [PointerEffectPrimitive].click(count: 2, at: spot)
        #expect(stage.pointer.primitives == Array(click.prefix(arrivedEvents)))
        // Once the button has gone down, the menu must not say that nothing happened.
        #expect(stage.status == (arrivedEvents < 2 ? .modeClosed(.clickCancelledByWindowChange) : .ready))
        #expect(!window.isCurrent)
        stage.expectAtRest()
    }

    /// What can end while macOS answers.
    enum End: CaseIterable { case window, session }

    @Test("macOS can need a while. If something ends meanwhile, the button does not go down", arguments: End.allCases)
    func endDuringTheLook(_ end: End) throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.duringLastLook.once {
            if end == .window { window.change() } else { stage.meanwhile(.down("Escape")) }
        }
        stage.tap("A", "A", "A")
        #expect(window.duringLastLook.runs == 1 && stage.pointer.primitives == [.move(to: spot)])
        #expect(stage.status == (end == .window ? .modeClosed(.clickCancelledByWindowChange) : .ready))
        stage.expectAtRest()
    }

    /// An app that hangs can hold the last look up for half a second.
    @Test("Escape closes the grid at once, also while macOS is asked, and the next mode need not wait")
    func escapeDuringTheLook() throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.holdAnswers()
        stage.tap("A", "A", "A", "Escape")
        #expect(stage.phase == .ready && !stage.releaseIsUnconfirmed && stage.status == .ready)
        stage.openGrid()
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.status == .modeOpen)
        // The late answer means nothing any more.
        window.confirm()
        stage.settle()
        #expect(stage.pointer.primitives == [.move(to: spot)] && stage.status == .modeOpen)
    }

    @Test("A shortcut of the app in front takes the click back while macOS is asked")
    func shortcutWhileMacOSIsAsked() throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.holdAnswers()
        stage.tap("A", "A", "A")
        #expect(stage.press("1", [.command]) == .passThrough)
        window.confirm()
        stage.settle()
        #expect(stage.pointer.primitives == [.move(to: spot)] && stage.status == .modeClosed(.clickCancelledByKey))
        stage.expectAtRest()
    }

    @Test("While clicks are off, the keys only show where they would click, and macOS is not asked",
          arguments: ["Space", "Return"])
    func clicksOff(key: String) throws {
        let stage = RuntimeStage(clicksAreOn: false), window = try stage.openWindowGrid()
        stage.tap("A")
        let row = stage.frame
        stage.tap(key)
        #expect(stage.frame?.stage == .resolved && stage.frame?.markedPoint == DesktopPoint(x: 460, y: 128))
        #expect(stage.frame?.reticle == row?.reticle)
        #expect(window.checkedPoints.isEmpty && stage.pointer.requests.isEmpty)
    }

    // MARK: Drags

    /// The keys that choose an item and pick it up, take it to another spot and drop it there. Each part waits for
    /// macOS.
    private static let drag: [(keys: [String], questions: Int)] = [
        // The press, and three small moves. Before that, the pointer goes to the item.
        (["U", "A", "A", "A", "U"], 4),
        // A point just beside the other spot, and that spot.
        (["S", "S", "S"], 2),
        // The release.
        (["U"], 1),
    ]

    @Test("From the press on, macOS must say anew for each step of a drag that the window is on top there")
    func drag() throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.holdAnswers()
        for (keys, questions) in Self.drag {
            for key in keys { stage.tap(key) }
            for _ in 0..<questions {
                #expect(window.isAsked && stage.pointer.events.count == window.checkedPoints.count)
                window.confirm()
                stage.settle()
            }
            #expect(!window.isAsked)
        }
        // For the press and the release, that is where the pointer is.
        var place = spot
        let places = stage.pointer.primitives.map { event in
            if case .move(let point) = event { place = point }
            return place
        }
        #expect(window.checkedPoints == Array(places.dropFirst()) && places.count == 8)
        #expect(stage.pointer.primitives.filter(\.isPress).count == 1)
        stage.expectAtRest()
    }

    /// How a window is lost during a drag.
    enum Loss: CaseIterable { case isNotOnTop, hasChanged }

    @Test("If the window is lost at any step, the item drops and the grid closes. The next drag works",
          arguments: 1..<8, Loss.allCases)
    func lostWindow(step: Int, loss: Loss) throws {
        let stage = RuntimeStage(), window = try stage.openWindowGrid()
        window.holdAnswers()
        for (keys, questions) in Self.drag where window.checkedPoints.count < step {
            for key in keys { stage.tap(key) }
            for _ in 0..<questions where window.checkedPoints.count < step {
                window.confirm()
                stage.settle()
            }
        }
        #expect(stage.pointer.events.count == step)
        switch loss {
        case .isNotOnTop: window.refuse()
        case .hasChanged:
            window.change()
            try stage.windows.latest().reportChange()
            window.confirm()
        }
        stage.settle()
        #expect(stage.pointer.events.count == step + (step < 2 ? 0 : 1), "after the press, only the release follows")
        #expect(stage.status == .modeClosed(.dragEndedByWindowChange))
        stage.expectAtRest()

        try stage.openWindowGrid()
        for (keys, _) in Self.drag.dropLast() { for key in keys { stage.tap(key) } }
        #expect(stage.pointer.heldButtons == [.primary])
        stage.tap("U")
        stage.expectAtRest()
    }

    @Test("During a drag, M does nothing, because Free Mode cannot stay in a window")
    func noFreeModeDuringADrag() throws {
        let stage = RuntimeStage()
        try stage.openWindowGrid()
        for key in Self.drag[0].keys { stage.tap(key) }
        let frame = stage.frame
        #expect(frame?.dragPhase == "Holding the item")
        #expect(frame?.dragStatus?.contains { $0.text.contains("Free Mode") } == false)
        stage.tap("M")
        #expect(stage.frame == frame && stage.pointer.heldButtons == [.primary])
    }
}
