import ApplicationServices
import Testing

@testable import ArpinoCore
@testable import ArpinoMac

/// How the runtime gets the front window, how it loses it again, and when it may click in it.
@MainActor
struct MacFrontWindowProviderTests {
    private static let frame = DesktopRect(x: 100, y: 100, width: 800, height: 600)
    private static let middle = DesktopPoint(x: 500, y: 400)
    /// Where macOS shows the window in Mission Control.
    private static let away = DesktopRect(x: 19, y: 591, width: 337, height: 244)
    private nonisolated static let millisecond = FakeTargetApp.millisecond

    private let app = FakeTargetApp()
    private let provider: MacFrontWindowProvider
    /// How often the runtime heard that the window has changed.
    private let changes = Locked(0)
    /// How long each question about the window on top may take.
    private let waits = Collector<UInt64>()
    /// What the provider will do a quarter of a second later.
    private let later = Locked<[@Sendable () -> Void]>([])

    init() {
        app.addWindow(Self.frame)
        provider = MacFrontWindowProvider(
            reads: app, windowOnTop: { [app, waits] point, time in
                waits.append(time)
                return app.window(at: point)
            }, now: { [clock = app.clock] in clock.value },
            pause: { [clock = app.clock] in clock.advance(by: $0) },
            later: { [later] time, look in
                #expect(time == 250 * Self.millisecond)
                later.append(look)
            })
    }

    /// Asks for the front window, as the runtime does.
    private func request() -> (handle: any RuntimeCancellation, results: Collector<WindowSearchResult>) {
        let results = Collector<WindowSearchResult>()
        let handle = provider.acquire(
            in: .twoDisplays, within: 2_000 * Self.millisecond, invalidated: { [changes] in changes.increment() },
            completion: results.append)
        return (handle, results)
    }

    private func window() async throws -> any RuntimeWindow { try #require(await request().results.only()).get() }

    private func quarterOfASecond() {
        for look in later.update({ looks in defer { looks = [] }; return looks }) { look() }
    }

    /// Why there is no window.
    private func failure() async -> RuntimeWindowFailure? {
        if case .failure(let reason) = await request().results.only() { reason } else { nil }
    }

    // MARK: Finding it

    @Test("The runtime gets the window in front, and its app reports the changes until the mode closes")
    func found() async throws {
        let window = try await window()
        #expect(window.geometry.targetFrame == Self.frame && window.isCurrent && !window.isReplacement)
        #expect(app.listenerCount == 1)
        window.cancel()
        #expect(!window.isCurrent && app.listenerCount == 0 && changes.value == 0)
    }

    @Test("A mode can open only in a window that lies on one display", arguments: [
        (100, 2_000, .unavailable), (1_000, 100, .spanningDisplays),
    ] as [(Double, Double, RuntimeWindowFailure)])
    func displays(x: Double, y: Double, reason: RuntimeWindowFailure) async {
        app.elements[1]?.frame = DesktopRect(x: x, y: y, width: 800, height: 600)
        #expect(await failure() == reason)
        #expect(await eventually { app.listenerCount == 0 })
    }

    /// The first answer of an app that has slept can take a while.
    @Test("If the app in front names no window for half a second, there is none", arguments: [0, 1_200])
    func notFound(firstAnswer: UInt64) async {
        app.focusedWindow = nil
        app.delayFirstAnswer(by: firstAnswer * Self.millisecond)
        let start = app.clock.value
        #expect(await failure() == .unavailable)
        let time = (app.clock.value - start) / Self.millisecond
        #expect(time >= firstAnswer + 500 && time < firstAnswer + 540)
        #expect(app.listenerCount == 0)
    }

    /// For example right after a change of the app.
    @Test("A window that comes to the front a little later is found", arguments: [0, 1_200])
    func late(firstAnswer: UInt64) async throws {
        app.isInFront = false
        app.delayFirstAnswer(by: firstAnswer * Self.millisecond)
        let end = app.clock.value + (firstAnswer + 400) * Self.millisecond, delay = app.onMessage
        app.onMessage = { app, message in
            delay?(app, message)
            app.isInFront = app.clock.value > end
        }
        let window = try await window()
        #expect(window.geometry.targetFrame == Self.frame && !window.isReplacement)
    }

    /// What the person has typed until then was for the window that they saw first.
    @Test("The window says so if another one was in front during the search, also if the first one comes back",
          arguments: [true, false])
    func replacement(firstComesBack: Bool) async throws {
        let other = DesktopRect(x: 200, y: 200, width: 400, height: 300), hook = Hook()
        app.onMessage = { _, message in if message.question == .focus { hook.pass() } }
        // The provider looks at each window twice before it takes it.
        hook.once(atPass: 2) { [app] in
            app.addWindow(other)
            if firstComesBack { hook.once { app.focusedWindow = 1 } }
        }
        let window = try await window()
        #expect(window.geometry.targetFrame == (firstComesBack ? Self.frame : other) && window.isReplacement)
    }

    @Test("An app that has not answered yet has all the time that there is", arguments: [(1_990, true), (2_000, false)])
    func slowToWakeUp(milliseconds: UInt64, isFound: Bool) async {
        app.delayFirstAnswer(by: milliseconds * Self.millisecond)
        #expect(await failure() == (isFound ? nil : .unavailable))
    }

    @Test("A window that still moves is found when it has come to rest, and it says that it was elsewhere before")
    func moving() async throws {
        let end = app.clock.value + 1_500 * Self.millisecond
        app.onMessage = { app, message in
            if message.question == .window, app.clock.value < end { app.move(1, by: 1) }
        }
        let window = try await window()
        #expect(window.geometry.targetFrame == app.elements[1]?.frame && window.geometry.targetFrame.x > 105)
        #expect(app.listenerCount == 1 && window.isReplacement)
    }

    /// A popover grows for a moment, and a window takes longer to come out of full screen.
    @Test("A window on its way is found when macOS shows it in the place that its app tells",
          arguments: [0, 100, 400, 700, 960])
    func onItsWay(milliseconds: UInt64) async throws {
        let start = app.clock.value, end = start + milliseconds * Self.millisecond
        app.onMessage = { app, _ in
            app.elements[1]?.frameForMacOS = app.clock.value < end
                ? DesktopRect(x: 480, y: 380, width: 40, height: 40) : nil
        }
        app.elements[1]?.frameForMacOS = Self.away
        let window = try await window(), time = (app.clock.value - start) / Self.millisecond
        #expect(window.geometry.targetFrame == Self.frame && !window.isReplacement)
        #expect(time >= milliseconds && time < milliseconds + 50)
        quarterOfASecond()
        #expect(window.isCurrent && changes.value == 0, "it has been in its place")
        #expect(window.isOnTop(at: Self.middle) && app.hitTests.isEmpty, "macOS has told its number")
    }

    /// An app can tell other numbers than macOS all the time. Its windows open at once all the same.
    @Test("If macOS does not show the window in its place, only the first search in it waits for that, for one second")
    func elsewhere() async throws {
        func time() async throws -> UInt64 {
            let start = app.clock.value
            _ = try await window()
            return (app.clock.value - start) / Self.millisecond
        }
        for _ in 1...2 {
            app.elements[1]?.frameForMacOS = Self.away
            let first = try await time()
            #expect(first >= 1_000 && first < 1_050)
            for _ in 1...2 { #expect(try await time() < 50) }
            // Then it is there once.
            app.elements[1]?.frameForMacOS = nil
            #expect(try await time() < 50)
        }
        app.elements[1]?.frameForMacOS = Self.away
        _ = try await time()
        app.elements[app.addWindow(Self.frame)]?.frameForMacOS = Self.away
        #expect(try await time() >= 1_000, "this is another window")
    }

    /// One window closes, the next one opens and grows. The search does not count the times together.
    @Test("Each window has the whole second for its way, and the time without a window counts for itself")
    func severalWindows() async throws {
        let start = app.clock.value, other = DesktopRect(x: 200, y: 200, width: 400, height: 300)
        let closing = Hook(), opening = Hook()
        app.elements[1]?.frameForMacOS = Self.away
        closing.once { [app] in app.focusedWindow = nil }
        opening.once { [app, away = Self.away] in app.elements[app.addWindow(other)]?.frameForMacOS = away }
        app.onMessage = { app, _ in
            let time = (app.clock.value - start) / Self.millisecond
            if time >= 300 { closing.pass() }
            if time >= 700 { opening.pass() }
            if time >= 1_500 { app.elements[2]?.frameForMacOS = nil }
        }
        let window = try await window(), time = (app.clock.value - start) / Self.millisecond
        #expect(window.geometry.targetFrame == other && window.isReplacement && time >= 1_500 && time < 1_550)
    }

    /// The second look can be a moment too early to show the change.
    @Test("If the app reports a change during the search, the provider looks once more")
    func changeDuringTheSearch() async throws {
        let hook = Hook()
        app.onMessage = { app, _ in if app.listenerCount == 1 { hook.pass() } }
        hook.once { [app] in app.reportChange() }
        let window = try await window()
        #expect(app.asked(.window).count == 4)
        #expect(window.isCurrent && changes.value == 0)
    }

    @Test("A request that is canceled gives nothing")
    func canceled() async throws {
        let point = PausePoint(), hook = Hook()
        app.onMessage = { _, _ in hook.pass() }
        hook.once { point.stop() }
        let request = request()
        #expect(point.waitUntilReached())
        request.handle.cancel()
        point.resume()
        // The requests come one after the other.
        _ = try await window()
        #expect(request.results.values.isEmpty)
        #expect(app.asked(.window).count == 2, "both are for the second request")
    }

    @Test("Each window has a number of its own")
    func numbers() async throws {
        let first = try await window(), second = try await window()
        #expect(first.geometry.windowNumber != second.geometry.windowNumber)
    }

    // MARK: Losing it

    @Test("A change ends the window, and the runtime hears of it once")
    func change() async throws {
        let window = try await window()
        app.reportChange()
        app.reportChange()
        #expect(!window.isCurrent && changes.value == 1 && app.listenerCount == 0)
        let questions = app.messages.count
        #expect(!window.isOnTop(at: Self.middle))
        #expect(app.messages.count == questions, "the app is not even asked")
    }

    @Test("When nobody has the window anymore, its app is no longer observed")
    func forgotten() async throws {
        var window: (any RuntimeWindow)? = try await window()
        #expect(app.listenerCount == 1 && window != nil)
        window = nil
        #expect(await eventually { app.listenerCount == 0 })
    }

    /// No app reports that its windows have moved aside for Mission Control or for the desktop.
    @Test("If macOS shows the window in another place than its app says, that is a change, and so is the way back",
          arguments: [true, false])
    func otherPlace(isAwayAtFirst: Bool) async throws {
        app.elements[1]?.frameForMacOS = isAwayAtFirst ? Self.away : nil
        let window = try await window()
        for _ in 1...4 { quarterOfASecond() }
        #expect(window.isCurrent && changes.value == 0)
        app.elements[1]?.frameForMacOS = isAwayAtFirst ? nil : Self.away
        quarterOfASecond()
        #expect(!window.isCurrent && changes.value == 1 && app.listenerCount == 0)
        #expect(later.value.isEmpty, "nobody looks anymore")
    }

    @Test("It is a change too if another window of the app lies exactly in its place then")
    func otherWindowInItsPlace() async throws {
        let window = try await window()
        app.elements[1]?.frameForMacOS = Self.away
        app.addPanel(Self.frame)
        quarterOfASecond()
        #expect(!window.isCurrent && changes.value == 1)
    }

    @Test("Once the mode has closed, nobody looks at the place of its window anymore", arguments: [true, false])
    func placeAfterTheEnd(isElsewhere: Bool) async throws {
        let window = try await window()
        window.cancel()
        if isElsewhere { app.elements[1]?.frameForMacOS = Self.away }
        quarterOfASecond()
        #expect(changes.value == 0 && later.value.isEmpty && !window.isCurrent)
    }

    @Test("The provider looks by itself, on its own queue")
    func ownQueue() async throws {
        let places = Locked([WindowOnTop(number: 1, process: FakeTargetApp.process, frame: Self.frame)])
        app.windows = { places.value }
        let provider = MacFrontWindowProvider(reads: app), results = Collector<WindowSearchResult>()
        let handle = provider.acquire(
            in: .twoDisplays, within: 2_000 * Self.millisecond, invalidated: { [changes] in changes.increment() },
            completion: results.append)
        let window = try #require(await results.only()).get()
        places.value = []
        #expect(await eventually { changes.value == 1 } && !window.isCurrent)
        handle.cancel()
    }

    // MARK: The last look before a click

    /// What can stand in the way of a click without a report of the app.
    enum Obstacle: CaseIterable {
        case movedWindow, otherWindow, otherAppInFront, openMenu, windowOfAnotherApp, panelOfThisApp, sheet, popover
        /// These windows are as large as the one in front.
        case sameFrameOfAnotherApp, sameFrameOfThisApp

        @MainActor
        func add(to app: FakeTargetApp) {
            let small = DesktopRect(x: 400, y: 300, width: 200, height: 200)
            switch self {
            case .movedWindow: app.move(1, by: 1)
            case .otherWindow: app.addWindow(app.elements[1]?.frame ?? small)
            case .otherAppInFront: app.isInFront = false
            case .openMenu: app.addMenu(small)
            case .windowOfAnotherApp: app.addNotification(small)
            case .panelOfThisApp: app.add(kAXButtonRole, in: app.addPanel(small))
            case .sheet: app.add(kAXButtonRole, in: app.addAttached(kAXSheetRole, small, to: 1))
            case .popover:
                let button = app.add(kAXButtonRole, DesktopRect(x: 450, y: 260, width: 30, height: 30))
                app.add(kAXButtonRole, in: app.addAttached(kAXPopoverRole, small, to: button))
            case .sameFrameOfAnotherApp: app.addNotification(app.elements[1]?.frame ?? small)
            case .sameFrameOfThisApp: app.addPanel(app.elements[1]?.frame ?? small)
            }
        }

        /// Whether a click beside it still goes to the window.
        var coversOnlyAPart: Bool { [.windowOfAnotherApp, .panelOfThisApp, .sheet, .popover].contains(self) }
    }

    @Test("A click may go to the window only if the window is still in front and nothing lies over the point",
          arguments: Obstacle.allCases)
    func obstacle(_ obstacle: Obstacle) async throws {
        let window = try await window()
        #expect(window.isOnTop(at: Self.middle))
        #expect(!window.isOnTop(at: DesktopPoint(x: 1_200, y: 400)), "this is beside the window")
        obstacle.add(to: app)
        #expect(!window.isOnTop(at: Self.middle))
        #expect(window.isOnTop(at: DesktopPoint(x: 200, y: 600)) == obstacle.coversOnlyAPart)
        #expect(window.isCurrent, "the app has reported nothing")
    }

    /// That app can hang, and then the pointer would wait for it.
    @Test("If macOS names a window of another app, nobody asks that app")
    func otherAppIsNotAsked() async throws {
        app.addNotification(Self.frame)
        #expect(try await !window().isOnTop(at: Self.middle) && app.hitTests.isEmpty)
    }

    /// In full screen, the toolbar of Safari lies in a window of its own.
    @Test("If the place lies in another window of the app, the app says whether it belongs to the front window")
    func otherFrame() async throws {
        let toolbar = app.add(kAXToolbarRole, DesktopRect(x: 100, y: 100, width: 800, height: 50))
        app.elements[toolbar]?.frameForMacOS = DesktopRect(x: 100, y: 0, width: 800, height: 150)
        let window = try await window(), button = app.add(kAXButtonRole, in: toolbar)
        #expect(window.isOnTop(at: Self.middle) && app.hitTests.isEmpty, "nobody has to ask the app")
        #expect(window.isOnTop(at: DesktopPoint(x: 500, y: 120)) && app.hitTests.count == 1)
        #expect(app.hitTests.count == 1 && button > toolbar)
        app.elements[toolbar]?.parent = nil
        #expect(!window.isOnTop(at: DesktopPoint(x: 500, y: 120)) && app.hitTests.count == 2)
    }

    @Test("A click reaches an open menu, although macOS has a larger window around it")
    func openMenu() async throws {
        let place = DesktopRect(x: 400, y: 300, width: 200, height: 200), menu = app.addMenu(place)
        app.add(kAXMenuItemRole, in: menu)
        let window = try await window()
        #expect(window.geometry.targetFrame == place && window.isOnTop(at: Self.middle))
    }

    /// The person sees such a popover through the grid.
    @Test("A popover that was there when the mode opened gets the click. One that opens after that gets none")
    func openPopover() async throws {
        let button = app.add(kAXButtonRole, DesktopRect(x: 450, y: 260, width: 30, height: 30))
        let first = DesktopRect(x: 400, y: 300, width: 200, height: 100)
        app.addAttached(kAXPopoverRole, first, to: button)
        let window = try await window()
        #expect(window.isOnTop(at: DesktopPoint(x: 500, y: 350)))
        app.addAttached(kAXPopoverRole, DesktopRect(x: 400, y: 500, width: 200, height: 100), to: button)
        #expect(!window.isOnTop(at: DesktopPoint(x: 500, y: 550)))
        #expect(window.isOnTop(at: DesktopPoint(x: 500, y: 350)))
    }

    @Test("A popover that opens while the provider looks for the window gets no click either", arguments: 1...6)
    func popoverDuringTheSearch(message: Int) async throws {
        let hook = Hook()
        app.onMessage = { _, _ in hook.pass() }
        hook.once(atPass: message) { [app] in
            app.addAttached(kAXPopoverRole, DesktopRect(x: 400, y: 300, width: 200, height: 200), to: 1)
        }
        let window = try await window()
        #expect(!window.isOnTop(at: Self.middle))
        #expect(window.isOnTop(at: DesktopPoint(x: 200, y: 600)))
    }

    /// Somebody has pressed Command-N in a busy app, and then the shortcut at once.
    @Test("A window that opens during the first question gets its clicks", arguments: [1, 2])
    func newWindow(message: Int) async throws {
        let hook = Hook(), place = DesktopRect(x: 300, y: 200, width: 700, height: 500)
        app.onMessage = { _, _ in hook.pass() }
        hook.once(atPass: message) { [app] in app.addWindow(place) }
        let window = try await window()
        #expect(window.geometry.targetFrame == place && !window.isReplacement)
        #expect(window.isOnTop(at: Self.middle) && app.hitTests.isEmpty)
    }

    /// macOS has a larger window around such a sheet than its app tells. Then only the panel has exactly the frame that
    /// the app tells for the sheet.
    @Test("A panel that lies exactly over a sheet gets no click, before the mode opens or after that",
          arguments: [true, false])
    func panelOverASheet(isThereAtFirst: Bool) async throws {
        let place = DesktopRect(x: 400, y: 300, width: 200, height: 200)
        let panel = app.addPanel(DesktopRect(x: 1_000, y: 300, width: 200, height: 200))
        let sheet = app.addAttached(kAXSheetRole, place, to: 1)
        app.elements[sheet]?.frameForMacOS = DesktopRect(x: 325, y: 225, width: 350, height: 350)
        app.focusedWindow = sheet
        if isThereAtFirst { app.elements[panel]?.frame = place }
        let window = try await window()
        #expect(window.geometry.targetFrame == place && window.isOnTop(at: Self.middle) != isThereAtFirst)
        #expect(app.hitTests.count == (isThereAtFirst ? 1 : 0), "a sheet that nothing covers needs no question")
        app.elements[panel]?.frame = place
        #expect(!window.isOnTop(at: Self.middle))
    }

    @Test("A smaller window over the middle of the front window is not taken for it")
    func windowInTheMiddle() async throws {
        app.addPanel(DesktopRect(x: 300, y: 300, width: 400, height: 200))
        let window = try await window()
        #expect(window.isOnTop(at: DesktopPoint(x: 200, y: 600)) && app.hitTests.isEmpty)
        #expect(!window.isOnTop(at: Self.middle))
    }

    /// Two windows can lie exactly over each other, or a clear panel over all of its window.
    @Test("If the app has two windows with the same frame, it says which of them gets the click",
          arguments: [true, false])
    func sameFrame(otherIsOnTop: Bool) async throws {
        if otherIsOnTop { app.addPanel(Self.frame) } else { app.addWindow(Self.frame) }
        let window = try await window()
        #expect(window.isOnTop(at: Self.middle) != otherIsOnTop && app.hitTests.count == 1)
    }

    @Test("macOS lists an open menu of Arpino itself with another number. Such a menu gets the click all the same",
          arguments: [true, false])
    func ownMenu(isOwn: Bool) async throws {
        if isOwn { app.elements[1]?.process = getpid() }
        app.unlisted = [1]
        #expect(try await window().isOnTop(at: Self.middle) == isOwn)
    }

    /// The numbers of an app can have a fraction of a point.
    @Test("The frame of macOS can differ from the one of the app by a point", arguments: [(1, 0), (1.5, 1)])
    func roundedFrame(difference: Double, questions: Int) async throws {
        app.elements[1]?.frameForMacOS = DesktopRect(x: 100, y: 100 - difference, width: 800, height: 600)
        let window = try await window()
        #expect(window.isOnTop(at: Self.middle) && app.hitTests.count == questions)
        // Then a panel that opens later has exactly the frame that the app tells for its window.
        app.addPanel(Self.frame)
        #expect(!window.isOnTop(at: Self.middle))
    }

    @Test("If the window changes while the app is asked, or if its mode ends then, it does not count as on top",
          arguments: [true, false], 1...3)
    func changeDuringTheLook(isReported: Bool, message: Int) async throws {
        let window = try await window(), hook = Hook()
        app.onMessage = { _, _ in hook.pass() }
        hook.once(atPass: message) { [app] in if isReported { app.reportChange() } else { window.cancel() } }
        #expect(!window.isOnTop(at: Self.middle) && waits.values.isEmpty)
    }

    /// The app has to answer three questions, and each answer takes a millisecond more. macOS gets the rest.
    @Test("The look may take half a second, and not more", arguments: [(160, 17), (170, nil)] as [(UInt64, UInt64?)])
    func slowApp(milliseconds: UInt64, rest: UInt64?) async throws {
        let window = try await window()
        app.onMessage = { app, _ in app.clock.advance(by: milliseconds * Self.millisecond) }
        #expect(window.isOnTop(at: Self.middle) == (rest != nil))
        #expect(waits.values == [rest].compactMap { $0.map { $0 * Self.millisecond } })
    }

    @Test("The main thread does not wait for the app when a mode opens")
    func queue() async throws {
        let isOnTheMainThread = Collector<Bool>()
        app.onMessage = { _, _ in isOnTheMainThread.append(Thread.isMainThread) }
        _ = try await window()
        #expect(isOnTheMainThread.values.count == app.messages.count)
        #expect(!isOnTheMainThread.values.contains(true))
    }
}

private extension FakeTargetApp {
    /// The app has just woken up. It answers the first question after this time, and all others at once.
    func delayFirstAnswer(by nanoseconds: UInt64) {
        let isAwake = Locked(false)
        onMessage = { app, _ in
            if !isAwake.value { app.clock.advance(by: nanoseconds) }
            isAwake.value = true
        }
    }
}

