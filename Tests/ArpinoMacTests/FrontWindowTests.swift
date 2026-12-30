import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Which window gets the keys and the clicks: a window, or a menu, a popover or a sheet over it.
struct FrontWindowTests {
    /// Larger than the front window.
    private static let display = DesktopRect(x: 0, y: 0, width: 2_000, height: 1_200)
    private static let small = DesktopRect(x: 500, y: 500, width: 200, height: 120)
    private let app = FakeTargetApp.withButtons(1)

    /// The number of the front window.
    private func front() -> Int? { app.questions().frontWindow().map { FakeTargetApp.number($0.element) } }

    @Test("The app that gets the keys names its window, whatever it is", arguments: [
        kAXWindowRole, kAXSheetRole,
        // The desktop of the Finder is no window.
        kAXScrollAreaRole,
    ])
    func window(role: String) {
        app.elements[1]?.role = role
        #expect(app.questions().frontWindow()
            == FrontWindow(element: FakeTargetApp.token(1), process: FakeTargetApp.process, frame: quickScope))
        #expect(app.messages.map(\.question) == [.focusedApplication, .focus, .window])
    }

    @Test("Nothing is in front if no app gets the keys, or if its window has no frame")
    func nothingInFront() {
        app.elements[1]?.frame = nil
        #expect(front() == nil)
        app.focusedWindow = nil
        #expect(front() == nil)
        app.isInFront = false
        #expect(front() == nil)
    }

    @Test("In full screen, the bar that Chrome shows above its window belongs to it. A normal window ends at its frame",
          arguments: [true, false])
    func fullScreen(isInFullScreen: Bool) throws {
        app.isInFullScreen = isInFullScreen
        app.elements[1]?.frame = DesktopRect(x: 100, y: 188, width: 1_600, height: 912)
        app.elements[2]?.frame = DesktopRect(x: 120, y: 300, width: 30, height: 30)
        // Each of these is not the bar: it is too narrow, it lies beside the window, above it or in it.
        for frame in [
            DesktopRect(x: 100, y: 150, width: 200, height: 100), DesktopRect(x: 50, y: 150, width: 1_600, height: 100),
            DesktopRect(x: 100, y: 0, width: 1_600, height: 90), DesktopRect(x: 100, y: 224, width: 1_600, height: 876),
        ] { app.add(kAXGroupRole, frame) }
        let bar = app.add(kAXGroupRole, DesktopRect(x: 100, y: 100, width: 1_600, height: 124))
        let tab = app.add(kAXRadioButtonRole, DesktopRect(x: 200, y: 110, width: 200, height: 40), in: bar)
        let window = try #require(app.questions().frontWindow())
        #expect(window.frame == (isInFullScreen ? quickScope : app.elements[1]?.frame))
        #expect(app.windowsOnScreen().filter(window.canBe).map(\.number) == [1], "macOS has the window without the bar")
        #expect(app.messages.count == (isInFullScreen ? 10 : 3))
        app.raise(2)
        #expect(try app.labels().numbers == (isInFullScreen ? [tab, 2] : [2]))
    }

    // MARK: Menus

    @Test("An open menu is in front, although its app names the window behind it or none", arguments: [true, false])
    func menu(appNamesWindow: Bool) {
        let menu = app.addMenu(Self.small)
        app.add(kAXStaticTextRole, in: app.add(kAXMenuItemRole, in: menu))
        if !appNamesWindow { app.focusedWindow = nil }
        #expect(front() == menu)
        #expect(app.hitTests == [DesktopPoint(x: 600, y: 560)])
        #expect(app.asked(.focusedApplication).isEmpty)
    }

    /// In the menu behind its button with the three dots, "Settings" and "Help" stand below the list.
    @Test("A menu that Chrome draws itself is in front with everything in its window")
    func menuOfChrome() {
        app.isFromChromium = true
        let window = app.add(kAXWindowRole, Self.small, in: nil)
        app.add(kAXMenuItemRole, in: app.add(kAXMenuRole, in: app.add(in: window)))
        app.menuLevelWindow = window
        #expect(front() == window)
    }

    /// Control Center lies on the same level as menus.
    @Test("A window on the level of menus that holds no menu does not count, so the app with the keys names its window")
    func noMenuOnTheLevelOfMenus() {
        app.menuLevelWindow = app.add(kAXWindowRole, Self.small, in: nil)
        #expect(front() == 1)
    }

    /// AppKit answers questions about such a menu in the program itself, and that works only on the main thread.
    @Test("For the menu of Arpino itself, the question says so")
    func ownMenu() {
        let menu = app.addMenu(Self.small)
        app.elements[menu]?.process = getpid()
        #expect(front() == menu)
        #expect(app.ownHitTests.count == 1)
    }

    // MARK: Popovers

    @Test("If the keys go to a popover or to a field in it, the popover is in front", arguments: [true, false])
    func popover(fieldHasTheKeys: Bool) {
        let popover = app.add(kAXPopoverRole, Self.small)
        let field = app.add(kAXTextFieldRole, in: app.add(in: popover))
        app.focusedElement = fieldHasTheKeys ? field : popover
        #expect(front() == popover)
    }

    @Test("If the keys go to a window with an open popover, the window stays in front")
    func popoverWithoutTheKeys() {
        app.add(kAXPopoverRole, Self.small)
        app.focusedElement = 2
        #expect(front() == 1)
    }

    /// Notes has such a popover for the format of a text.
    @Test("A popover with nothing but buttons does not get the keys. Its buttons still get labels and clicks",
          arguments: [true, false])
    func buttonsInAPopover(isNamedByTheApp: Bool) throws {
        // Another app draws a border around the window. Clicks go through it.
        let border = app.addNotification(quickScope)
        app.elements[border]?.frameForMacOS = quickScope
        app.elements[border]?.frame = nil
        let popover = app.addAttached(kAXPopoverRole, Self.small, to: 2)
        let entry = app.add(kAXButtonRole, DesktopRect(x: 520, y: 520, width: 100, height: 20), in: popover)
        if !isNamedByTheApp { app.elements[2]?.children = [] }
        let beside = app.add(kAXButtonRole, DesktopRect(x: 900, y: 520, width: 100, height: 20))
        app.add(kAXButtonRole, DesktopRect(x: 520, y: 560, width: 100, height: 20), title: "Under the popover")
        let found = try app.labels()
        #expect(found.numbers == [2, entry, beside] && found.isComplete)
        #expect(try app.suggestions(at: DesktopPoint(x: 600, y: 600), in: Self.small).numbers == [entry])
        #expect(app.look(at: entry, in: found) == .isThere)
        app.windowsAbove = []
        app.elements[2]?.children = []
        #expect(app.look(at: entry, in: found) == .hasChanged, "the popover has closed")
    }

    enum Another: CaseIterable { case panel, popoverOfAnotherApp, popoverBehindTheWindow }

    @Test("Nothing in another window of its own gets a label, except in a popover over the window",
          arguments: Another.allCases)
    func anotherWindow(_ another: Another) throws {
        let window = switch another {
        case .panel: app.addPanel(Self.small)
        case .popoverOfAnotherApp: app.addNotification(Self.small)
        case .popoverBehindTheWindow: app.add(kAXWindowRole, Self.small, in: nil)
        }
        if another != .panel { app.elements[window]?.role = kAXPopoverRole }
        app.add(kAXButtonRole, DesktopRect(x: 520, y: 520, width: 100, height: 20), in: window)
        #expect(try app.labels().numbers == [2])
    }

    /// macOS says where the panel is. But at its middle, something else can be on top.
    @Test("A popover of another app gets no label either if it covers a panel of this app")
    func popoverOverAPanel() throws {
        let popover = app.addNotification(Self.small), panel = app.addPanel(Self.small)
        app.elements[popover]?.role = kAXPopoverRole
        app.add(kAXButtonRole, DesktopRect(x: 520, y: 520, width: 100, height: 20), in: popover, title: "Save")
        #expect(app.windowsAbove == [popover, panel])
        #expect(try app.labels().numbers == [2])
        #expect(app.hitTests.contains(Self.small.center) && !app.asked(.name).contains { $0 != 2 })
        app.elements[popover]?.process = FakeTargetApp.process
        #expect(try app.labels().numbers.count == 2, "a popover of this app does")
    }

    @Test("While a menu of a popover is open, only the menu gets labels")
    func menuOfAPopover() throws {
        let popover = app.addAttached(kAXPopoverRole, Self.small, to: 2)
        let button = app.add(kAXPopUpButtonRole, DesktopRect(x: 520, y: 520, width: 100, height: 20), in: popover)
        let menu = app.addMenu(DesktopRect(x: 520, y: 560, width: 100, height: 60))
        app.elements[menu]?.parent = button
        let item = app.add(kAXMenuItemRole, in: menu)
        #expect(try app.labels().numbers == [item])
        #expect(!app.messages.contains { $0.element == popover }, "nobody asks about the popover")
        #expect(app.asked(.titleBarButtons).isEmpty, "a menu has no title bar")
    }

    /// What can lie over the front window.
    enum Over: CaseIterable {
        case panel, popover, popoverBelowPanels, partOfTheApp, windowBeside, anotherApp, anotherAppOverTheBorder
        case border, borderOverAPanel, borderOverAPartOfTheApp, borderOverAnotherApp, borderBelowOthers
        case popoverBelowTheBorderOfTheWindow, windowBehindThatReachesOut
        case panelWithoutAnswer, popoverUnderAnotherApp, popoverUnderAPanel, borderUnderAnotherApp
        case popoverThatReachesOut, popoverBeside, popoverBesideUnderAnotherApp

        var isKnown: Bool {
            switch self {
            case .panelWithoutAnswer, .popoverUnderAnotherApp, .popoverUnderAPanel, .borderUnderAnotherApp,
                 .popoverThatReachesOut, .popoverBeside, .popoverBesideUnderAnotherApp: false
            default: true
            }
        }
        var hasPopover: Bool {
            [.popover, .popoverBelowPanels, .popoverBelowTheBorderOfTheWindow, .popoverThatReachesOut].contains(self)
        }
        /// The other windows matter to nobody.
        var isAsked: Bool { ![.anotherApp, .anotherAppOverTheBorder].contains(self) }
    }

    private func add(_ over: Over) {
        /// Clicks go through it.
        func addBorder(_ frame: DesktopRect = Self.small) {
            let border = app.addPanel(frame)
            app.elements[border]?.frameForMacOS = frame
            app.elements[border]?.frame = nil
        }
        /// It covers the middle of the small windows, but it is no small one.
        let large = DesktopRect(x: 480, y: 480, width: 300, height: 200)
        let beside = DesktopRect(x: 1_700, y: 100, width: 200, height: 200)
        switch over {
        case .panel: app.addPanel(Self.small)
        case .popover: app.addAttached(kAXPopoverRole, Self.small, to: 2)
        case .popoverBelowPanels:
            for x in [800.0, 1_000, 1_200, 1_400] { app.addPanel(DesktopRect(x: x, y: 500, width: 100, height: 100)) }
            app.addAttached(kAXPopoverRole, Self.small, to: 2)
        case .partOfTheApp: app.windowsAbove = [app.add(kAXApplicationRole, Self.small, in: nil)]
        case .border: addBorder()
        case .borderOverAPanel:
            addBorder()
            app.addPanel(Self.small)
        case .borderOverAPartOfTheApp:
            addBorder()
            let part = app.add(kAXApplicationRole, large, in: nil)
            app.elements[part]?.frameForMacOS = Self.small
            app.windowsAbove.append(part)
        case .borderOverAnotherApp:
            addBorder()
            app.addNotification(large)
        case .borderBelowOthers:
            // One of the other app that lies beside it, and a clear one of a third app.
            app.addNotification(DesktopRect(x: 900, y: 500, width: 100, height: 100))
            let clear = app.addNotification(quickScope)
            app.elements[clear]?.process = FakeTargetApp.otherProcess + 1
            app.elements[clear]?.frameForMacOS = quickScope
            app.elements[clear]?.frame = nil
            addBorder()
            app.addNotification(large)
        case .popoverBelowTheBorderOfTheWindow:
            addBorder(quickScope)
            app.addAttached(kAXPopoverRole, Self.small, to: 2)
        case .windowBehindThatReachesOut:
            // Another window with the frame of the one in front comes after it.
            for frame in [DesktopRect(x: 1_600, y: 500, width: 400, height: 100), quickScope] {
                app.add(kAXWindowRole, frame, in: nil)
            }
        case .windowBeside: app.addPanel(beside)
        case .anotherApp: app.addNotification(Self.small)
        case .anotherAppOverTheBorder:
            app.addNotification(DesktopRect(
                x: quickScope.center.x - 50, y: quickScope.center.y - 50, width: 100, height: 100))
            addBorder(quickScope)
        case .panelWithoutAnswer:
            app.addPanel(Self.small)
            app.failing = [.top]
        case .popoverUnderAnotherApp:
            app.addNotification(large)
            app.addAttached(kAXPopoverRole, Self.small, to: 2)
        case .popoverUnderAPanel:
            app.addPanel(large)
            app.addAttached(kAXPopoverRole, Self.small, to: 2)
        case .borderUnderAnotherApp:
            app.addNotification(large)
            addBorder()
        case .popoverThatReachesOut:
            app.addAttached(kAXPopoverRole, DesktopRect(x: 1_600, y: 100, width: 101, height: 200), to: 2)
        case .popoverBeside: app.addAttached(kAXPopoverRole, beside, to: 2)
        case .popoverBesideUnderAnotherApp:
            app.addNotification(beside)
            app.addAttached(kAXPopoverRole, beside, to: 2)
        }
    }

    /// There can be a second button with the same name in such a window.
    @Test("If a popover reaches out of the window, or if nobody can tell what is a popover, something can be missing",
          arguments: Over.allCases)
    func windowsOver(_ over: Over) throws {
        add(over)
        let window = try #require(app.questions().frontWindow())
        let popovers = app.questions().popovers(over: window, in: Self.display)
        #expect(popovers.found.count == (over.hasPopover ? 1 : 0) && popovers.isComplete == over.isKnown)
        #expect(app.hitTests.isEmpty == (over.isAsked ? over == .panelWithoutAnswer : true))
        app.failing = []
        #expect(try over == .panelWithoutAnswer
            || app.labels(in: Self.display, display: Self.display).isComplete == over.isKnown)
    }

    /// For example far from the chosen square of the grid.
    @Test("What lies over the window beside the searched area does not matter", arguments: Over.allCases)
    func windowsBesideTheArea(_ over: Over) throws {
        add(over)
        let window = try #require(app.questions().frontWindow())
        let area = DesktopRect(x: 120, y: 900, width: 90, height: 56)
        let popovers = app.questions().popovers(over: window, in: area)
        #expect(popovers.found.isEmpty && popovers.isComplete && app.hitTests.isEmpty)
    }

    @Test("If a popover reaches out of the window, something can be missing only in an area there",
          arguments: [true, false])
    func areaOfAPopover(isAtTheBorder: Bool) throws {
        let area = DesktopRect(x: isAtTheBorder ? 1_650 : 1_550, y: 150, width: 90, height: 56)
        let popover = app.addAttached(kAXPopoverRole, DesktopRect(x: 1_500, y: 100, width: 300, height: 200), to: 2)
        let buttons = [1_555.0, 1_655].map {
            app.add(kAXButtonRole, DesktopRect(x: $0, y: 160, width: 40, height: 20), in: popover)
        }
        for found in [
            try app.suggestions(.wholeCell, at: area.center, in: area),
            try app.labels(in: area, display: Self.display),
        ] {
            #expect(found.numbers == [buttons[isAtTheBorder ? 1 : 0]] && found.isComplete == !isAtTheBorder)
        }
    }

    /// For example in Mission Control.
    @Test("If macOS has the window in another place, all windows of the app are asked for a popover")
    func manyWindows() throws {
        app.elements[1]?.frameForMacOS = DesktopRect(x: 0, y: 0, width: 1_800, height: 1_100)
        for _ in 0..<10 { app.add(kAXWindowRole, Self.small, in: nil) }
        let window = try #require(app.questions().frontWindow())
        let popovers = app.questions().popovers(over: window, in: Self.display)
        #expect(popovers.found.isEmpty && popovers.isComplete && app.hitTests.count == 11)
    }

    /// A page in Chromium can have dozens of elements around a field, and it has no popovers of this kind.
    @Test("In Chromium, only the focused element is asked, and not everything around it")
    func deepElementInChromium() {
        app.isFromChromium = true
        var inner = app.add("AXWebArea")
        for _ in 0..<30 { inner = app.add(in: inner) }
        app.focusedElement = inner
        #expect(front() == 1)
        #expect(app.asked(.facts) == [inner])
    }

    // MARK: Time

    @Test("An app can take all the time that is left to name its window")
    func slowApp() {
        app.onMessage = { app, message in
            if message.question != .top { app.clock.advance(by: 600 * FakeTargetApp.millisecond) }
        }
        #expect(front() == 1)
        // Three of these answers no longer fit into two seconds.
        app.onMessage = { app, _ in app.clock.advance(by: 700 * FakeTargetApp.millisecond) }
        #expect(front() == nil)
        #expect(app.messages.suffix(3).map(\.question) == [.focusedApplication, .focus, .window])
    }
}
