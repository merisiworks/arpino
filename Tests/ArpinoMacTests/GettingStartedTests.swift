import AppKit
import SwiftUI
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// Arpino from one launch to the next Quit, with its Getting Started window. Nothing appears on the screen.
@MainActor
private final class Launch {
    var facts = GettingStartedState.example().facts
    var personIsInSettings = false
    var now: TimeInterval = 100
    private(set) var timesInFront = 0
    let defaults: MemoryDefaults
    private(set) lazy var gettingStarted = {
        let gettingStarted = GettingStartedWindow(facts: { [unowned self] in facts }, perform: { _ in })
        gettingStarted.defaults = defaults
        gettingStarted.uptime = { [unowned self] in now }
        gettingStarted.settingsIsInFront = { [unowned self] in personIsInSettings }
        gettingStarted.bringToFront = { [unowned self] _ in timesInFront += 1 }
        return gettingStarted
    }()

    init(_ defaults: MemoryDefaults = MemoryDefaults()) { self.defaults = defaults }

    var window: NSWindow? { gettingStarted.window }
    /// "✓ 2 3" if the window says that only the first row is done.
    var rows: String? { gettingStarted.shownState?.rows }
    var advice: String? { gettingStarted.shownState?.advice }

    func open(_ frame: OverlayFrame) { gettingStarted.overlayChanged(frame) }
    func closeMode() { gettingStarted.overlayChanged(nil) }
    func pressYellowButton(_ event: CGEvent?) { gettingStarted.yellowButtonPressed(by: event) }
    func pressEscape() { window?.cancelOperation(nil) }
    func turn(permission isGranted: Bool) {
        facts.permission = isGranted ? .granted : .missing
        gettingStarted.refresh()
    }
}

@MainActor
@Suite("Getting Started")
struct GettingStartedTests {
    private let grid = OverlayFrame.inRow(generation: 1)
    private let mouseClick = CGEvent.button(.leftMouseUp)
    private let arpinoClick = CGEvent.button(.leftMouseUp).fromArpino()

    // MARK: The words

    @Test("Each situation marks the rows that are done, and says what to do now or why nothing can work")
    func situations() {
        for situation in GettingStartedSituation.all {
            #expect(situation.state.rows == situation.rows, "\(situation.name)")
            #expect(situation.state.advice == situation.advice, "\(situation.name)")
        }
    }

    @Test("The row for the permission describes the page that the person finds in System Settings")
    func aboutThePage() {
        func words(_ permission: MacPermission, _ page: PermissionPage) -> String {
            GettingStartedState.example { ($0.facts.permission, $0.facts.page) = (permission, page) }.aboutThePage
        }
        #expect(words(.missing, .withSwitches) == "The switch is on the page Device Control and Data Access.")
        #expect(words(.missing, .withButtons) == "The page is System & App Protection Override. macOS warns there "
            + "about everything that an app could do with this permission. A small window beside the page shows you "
            + "the steps. The install guide has them too.")
        #expect(words(.onlySomeApps, .withButtons)
            == "A small window beside the page shows you the steps. The install guide has them too.")
    }

    @Test("The words follow the keys of the settings, and the list has only what works")
    func ownShortcuts() throws {
        #expect(list(.example()) == [
            "Grid on the display with the pointer: Tap Right Command",
            "Grid on the front window: Tap Right Command again",
            "Quick Mode: labels on the controls: Tap Right Option",
            "Pause or resume: Press ⌃⌥⌘P",
        ])
        let settings = try ArpinoSettings.with([
            "shortcuts.grid": "control+option+G", "shortcuts.quickMode": .null,
            "shortcuts.freeMode": "control+option+M", "actions.click": "Return", "actions.confirm": "Space",
        ])
        let state = GettingStartedState.example(settings: settings) {
            $0.hasOpenedGrid = true
            $0.facts.pointerActionsAreOn = true
            $0.facts.pauseKeys = nil
        }
        #expect(state.title(of: .grid) == "Press ⌃⌥G" && state.line(of: .grid).text
            == "A grid covers the display with the pointer. Press Escape to close it.")
        #expect(state.advice == "Press ⌃⌥G, type a pair of grid keys over the yellow button, then press Return.")
        #expect(list(state) == [
            "Grid on the display with the pointer: Press ⌃⌥G",
            "Grid on the front window: Press ⌃⌥G again",
            "Free Mode: steer the pointer: Press ⌃⌥M",
            "Pause or resume: Use Arpino's menu",
        ])
    }

    private func list(_ state: GettingStartedState) -> [String] { state.shortcuts.map { "\($0.result): \($0.keys)" } }

    @Test("An app that macOS runs from a hidden place counts as a temporary copy", arguments: [
        ("/private/var/folders/ab/T/AppTranslocation/0F-1/d/Arpino.app", true),
        ("/Applications/Arpino.app", false), ("/Users/me/Downloads/Arpino.app", false),
    ])
    func temporaryCopy(path: String, isTemporary: Bool) {
        #expect(GettingStartedState.example { $0.facts.appPath = path }.facts.isTemporaryCopy == isTemporary)
    }

    // MARK: What the person does

    @Test("Only a click of Arpino ticks the last row. The mouse, the space bar and VoiceOver do not")
    func onlyArpinosClickCounts() {
        let launch = Launch()
        launch.gettingStarted.show()
        defer { launch.window?.close() }
        launch.open(grid)
        launch.closeMode()
        launch.pressYellowButton(mouseClick)
        #expect(launch.rows == "✓ ✓ 3")
        #expect(launch.advice?.hasPrefix("That was the mouse. ") == true)
        launch.pressYellowButton(nil)
        #expect(launch.rows == "✓ ✓ 3")
        #expect(launch.advice?.hasPrefix("That wasn't Arpino. ") == true)
        launch.pressYellowButton(arpinoClick)
        #expect(launch.rows == "✓ ✓ ✓")
        launch.pressYellowButton(mouseClick)
        #expect(launch.rows == "✓ ✓ ✓")
    }

    @Test("A grid ticks its row, but Quick Mode and Free Mode do not")
    func onlyTheGridCounts() {
        let launch = Launch()
        launch.gettingStarted.show()
        defer { launch.window?.close() }
        let quickMode = grid.with(\.quickMode, OverlayQuickModeAnnotation(statusFragments: [], hints: []))
        let freeMode = grid.with(\.freeMode, OverlayFreeMode(FreeModeHeldKeys()))
        for (frame, rows) in [(quickMode, "✓ 2 3"), (freeMode, "✓ 2 3"), (grid, "✓ ✓ 3")] {
            launch.open(frame)
            launch.closeMode()
            #expect(launch.rows == rows)
        }
    }

    @Test("While a mode is open, the window keeps its words and its size")
    func nothingMovesUnderTheGrid() throws {
        let launch = Launch()
        launch.gettingStarted.show()
        let window = try #require(launch.window)
        defer { window.close() }
        let frame = window.frame
        launch.open(grid)
        launch.pressYellowButton(arpinoClick)
        launch.facts.pointerActionsAreOn = true
        launch.gettingStarted.refresh()
        #expect(launch.rows == "✓ 2 3" && window.frame == frame)
        launch.closeMode()
        #expect(launch.rows == "✓ ✓ ✓")
        #expect(window.frame.height != frame.height)
        #expect(window.frame.minX == frame.minX && window.frame.maxY == frame.maxY, "The title bar stays where it is")
    }

    @Test("An Escape for the grid does not close the window, also when the person presses it twice")
    func escape() {
        let launch = Launch()
        launch.gettingStarted.show()
        launch.open(grid)
        launch.pressEscape()
        #expect(launch.gettingStarted.isShowing)
        launch.closeMode()
        launch.now += 0.4
        launch.pressEscape()
        #expect(launch.gettingStarted.isShowing)
        launch.now += 2
        launch.pressEscape()
        #expect(!launch.gettingStarted.isShowing)
    }

    // MARK: The permission

    @Test("The first row shows whether the permission is there now, and the other rows stay done")
    func permissionIsTakenAway() {
        let launch = Launch()
        launch.gettingStarted.show()
        defer { launch.window?.close() }
        launch.open(grid)
        launch.pressYellowButton(arpinoClick)
        launch.closeMode()
        launch.turn(permission: false)
        #expect(launch.rows == "1 ✓ ✓")
        launch.turn(permission: true)
        #expect(launch.rows == "✓ ✓ ✓")
    }

    @Test("After the permission is given, the window comes to the front only if the person is still in System Settings",
          arguments: [true, false])
    func comesBackAfterTheGrant(personIsInSettings: Bool) {
        let launch = Launch()
        launch.facts.permission = .missing
        launch.gettingStarted.show()
        defer { launch.window?.close() }
        #expect(launch.timesInFront == 1)
        launch.personIsInSettings = personIsInSettings
        launch.gettingStarted.refresh()
        #expect(launch.timesInFront == 1)
        launch.turn(permission: true)
        #expect(launch.timesInFront == (personIsInSettings ? 2 : 1))
        #expect(launch.rows == "✓ 2 3")
        launch.gettingStarted.refresh()
        #expect(launch.timesInFront == (personIsInSettings ? 2 : 1), "Only once")
    }

    @Test("A window that is closed stays closed when the permission is given")
    func closedDuringTheHelp() {
        let launch = Launch()
        launch.facts.permission = .missing
        launch.gettingStarted.show()
        launch.window?.close()
        launch.personIsInSettings = true
        launch.turn(permission: true)
        #expect(!launch.gettingStarted.isShowing && launch.timesInFront == 1)
    }

    // MARK: From launch to launch

    @Test("The window opens by itself at the first launch, and later only if the permission is missing")
    func opensByItself() {
        let first = Launch()
        first.gettingStarted.showAtLaunch()
        #expect(first.gettingStarted.isShowing)
        first.window?.close()
        #expect(!first.gettingStarted.isShowing)

        for (permission, opens) in [(.granted, false), (.missing, true), (.onlySomeApps, true)]
            as [(MacPermission, Bool)] {
            let later = Launch(first.defaults)
            later.facts.permission = permission
            later.gettingStarted.showAtLaunch()
            #expect(later.gettingStarted.isShowing == opens, "\(permission)")
            later.window?.close()
        }

        let second = Launch(first.defaults)
        second.gettingStarted.show()
        #expect(second.gettingStarted.isShowing)
        second.window?.close()
    }

    @Test("After the person has moved a temporary copy to Applications, the window opens by itself once more")
    func movedToApplications() {
        let temporary = Launch()
        temporary.facts.appPath = "/private/var/folders/ab/T/AppTranslocation/0F-1/d/Arpino.app"
        temporary.gettingStarted.showAtLaunch()
        #expect(temporary.gettingStarted.isShowing)
        temporary.window?.close()

        let moved = Launch(temporary.defaults)
        moved.gettingStarted.showAtLaunch()
        #expect(moved.gettingStarted.isShowing)
        moved.window?.close()
    }

    @Test("What the person did stays done in this launch. After every row was done once, it stays done for good")
    func whatStaysDone() {
        let first = Launch()
        first.open(grid)
        first.closeMode()
        first.gettingStarted.show()
        first.pressYellowButton(mouseClick)
        first.window?.close()
        first.gettingStarted.show()
        #expect(first.rows == "✓ ✓ 3")
        #expect(first.advice?.contains("mouse") == false, "The remark on the old click is gone")
        first.window?.close()

        let second = Launch(first.defaults)
        second.gettingStarted.show()
        #expect(second.rows == "✓ 2 3")
        second.pressYellowButton(arpinoClick)
        #expect(second.rows == "✓ 2 ✓")
        second.open(grid)
        second.closeMode()
        #expect(second.rows == "✓ ✓ ✓")
        second.window?.close()

        let third = Launch(first.defaults)
        third.gettingStarted.show()
        #expect(third.rows == "✓ ✓ ✓")
        third.window?.close()
    }

    // MARK: The window

    @Test("The window opens in the upper middle, grows at its lower edge, and never leaves the screen", arguments: [
        (nil, CGSize(width: 500, height: 400), CGRect(x: 250, y: 400, width: 500, height: 400)),
        (CGPoint(x: 100, y: 900), CGSize(width: 500, height: 300), CGRect(x: 100, y: 600, width: 500, height: 300)),
        (CGPoint(x: 100, y: 350), CGSize(width: 500, height: 400), CGRect(x: 100, y: 0, width: 500, height: 400)),
        (CGPoint(x: 700, y: 900), CGSize(width: 500, height: 400), CGRect(x: 500, y: 500, width: 500, height: 400)),
    ] as [(CGPoint?, CGSize, CGRect)])
    func placeOfTheWindow(topLeft: CGPoint?, size: CGSize, frame: CGRect) {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        #expect(GettingStartedWindow.frame(of: size, topLeft: topLeft, on: screen) == frame)
    }

    @Test("VoiceOver reads which rows are done, and names every control")
    func voiceOver() throws {
        let state = GettingStartedState.example { $0.facts.pointerActionsAreOn = true }
        let hosted = try HostedAccessibility(
            GettingStartedView(state: state, perform: { _ in }, pressYellowButton: {}),
            size: CGSize(width: 520, height: 400))
        defer { hosted.close() }
        let elements = hosted.elements()
        #expect(elements.filter { $0.role?.rawValue == "AXHeading" }.map { [$0.label, $0.textValue] } == [
            ["Allow Arpino in System Settings", "Done"], ["Tap Right Command", "Not done yet"],
            ["Click the yellow button", "Not done yet"],
        ])
        #expect(elements.filter { $0.role == .button }.map(\.label) == ["Click me"])
        let pointerActions = elements.filter { $0.role == .checkBox }
        #expect(pointerActions.map(\.label) == ["Pointer Actions"] && pointerActions.first?.isOn == true)
    }

    @Test("The Tab key reaches every control, and the space bar presses it")
    func tabKey() throws {
        var pressed: [String] = []
        let window = hosted { pressed.append($0) }
        defer { window.close() }
        window.makeFirstResponder(nil)
        for _ in 1...3 {
            window.selectNextKeyView(nil)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
        }
        #expect(pressed == ["checkPermissions", "turnOnPointerActions", "yellow"])
    }

    @Test("A click presses the yellow button, also while another app is active")
    func click() throws {
        let yellowButton = CGPoint(x: 160, y: 54)
        var pressed: [String] = []
        let window = hosted { pressed.append($0) }
        defer { window.close() }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: yellowButton, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        #expect(pressed == ["yellow"])

        let launch = Launch()
        launch.facts.permission = .missing
        launch.gettingStarted.show()
        defer { launch.window?.close() }
        let target = launch.window?.contentView?.hitTest(yellowButton)
        #expect(target?.acceptsFirstMouse(for: nil) == true, "Else the first click would only activate the window")
    }

    /// The first launch in a window outside every display. It counts as the key window, but the person at this Mac
    /// keeps the keyboard.
    private func hosted(press: @escaping (String) -> Void) -> NSWindow {
        let content = NSHostingView(rootView: GettingStartedView(
            state: .example { $0.facts.permission = .missing },
            perform: { press("\($0)") }, pressYellowButton: { press("yellow") }))
        let window = KeyWindow(
            contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: content.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.orderFrontRegardless()
        return window
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }
}
