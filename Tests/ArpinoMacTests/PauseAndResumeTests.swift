@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// Arpino stops for many reasons. It listens again by itself as soon as the reason has passed, unless the person has
/// chosen Pause, and never while a button may be held.
@MainActor
@Suite("Stopping and listening again")
struct PauseAndResumeTests {
    /// What stops Arpino although nobody has asked for it.
    enum Stop: CaseIterable {
        case sleep, darkScreen, otherUser, lock, lostPermission, lostDisplays
        case tapFault, stall

        /// It is over as soon as it has happened.
        var isMoment: Bool { self == .tapFault || self == .stall }

        private var interruption: FakeLoginSession.Interruption? {
            switch self {
            case .sleep: .sleep
            case .darkScreen: .darkScreen
            case .otherUser: .otherUser
            case .lock: .lock
            case .lostPermission, .lostDisplays, .tapFault, .stall: nil
            }
        }

        @MainActor func begins(in app: ListeningApp) throws {
            switch self {
            case .sleep, .darkScreen, .otherUser, .lock: interruption.map(app.begin)
            case .lostPermission: app.setPermission(false)
            case .lostDisplays: app.connect(.noDisplay)
            case .tapFault: try app.switchTapOff()
            case .stall: app.stall()
            }
        }

        @MainActor func ends(in app: ListeningApp) {
            switch self {
            case .sleep, .darkScreen, .otherUser, .lock: interruption.map(app.end)
            case .lostPermission: app.setPermission(true)
            case .lostDisplays: app.connect(.twoDisplays)
            case .tapFault, .stall: break
            }
        }

        var detail: String {
            switch self {
            case .sleep, .darkScreen, .otherUser, .lock:
                "Your Mac slept, locked or switched users. Your keys work as usual."
            case .lostPermission: "Arpino lost its permission. Your keys work as usual."
            case .lostDisplays: "Arpino found no active display."
            case .tapFault: "macOS stopped Arpino's keyboard listener. Your keys work as usual."
            case .stall: "Arpino stopped responding for a moment. Your keys work as usual."
            }
        }
    }

    // MARK: Listening again

    @Test("Each stop lets go of the button. Half a second after the stop has ended, Arpino listens again by itself",
          arguments: Stop.allCases)
    func returnAfterAStop(stop: Stop) throws {
        let app = ListeningApp()
        #expect(app.state.isListening && app.starts == 1)
        app.beginDrag()
        try stop.begins(in: app)
        #expect(app.stage.pointer.primitives == .click() && app.stage.frame == nil)
        #expect(!app.state.isListening && app.state.pauseItem == .pause)
        #expect(app.words.headline == "Arpino can't listen yet" && app.words.detail == stop.detail)

        if !stop.isMoment {
            app.pass(60)
            #expect(app.starts == 1)
            stop.ends(in: app)
        }
        app.pass(0.4)
        #expect(!app.state.isListening && app.starts == 1)
        app.pass(0.2)
        #expect(app.state.isListening && app.starts == 2)
        #expect(app.words.headline == "Arpino ready" && app.state.pauseItem == .pause)
    }

    /// Arpino asks macOS only a few times, and nothing else happens while the Mac sleeps.
    @Test("If macOS does not let go of the button during a stop, Arpino asks again at its end, and then it listens",
          arguments: Stop.allCases.filter { !$0.isMoment })
    func refusedRelease(stop: Stop) throws {
        let app = ListeningApp()
        app.beginDrag()
        app.refuseReleases()
        try stop.begins(in: app)
        app.pass(60)
        app.stage.pointer.decide { _ in .arrives }
        app.pass(60)
        #expect(app.stage.pointer.heldButtons == [.primary])
        stop.ends(in: app)
        #expect(app.stage.pointer.heldButtons.isEmpty)
        app.pass(0.6)
        #expect(app.state.isListening && app.starts == 2)
    }

    @Test("At the first start Arpino waits for its permission, and the change in System Settings is enough")
    func firstPermission() {
        let app = ListeningApp(hasPermission: false)
        app.pass(60)
        #expect(app.starts == 0 && app.words.detail.hasPrefix("Arpino needs your permission "))
        app.setPermission(true)
        #expect(app.words.headline == "Starting Arpino…")
        app.pass(0.6)
        #expect(app.state.isListening && app.starts == 1)
    }

    @Test("Arpino comes back with the displays that are there then")
    func newDisplays() {
        let app = ListeningApp()
        app.connect(.noDisplay)
        app.connect(.twoDisplays)
        app.pass(0.6)
        app.stage.pointer.location = DesktopPoint(x: 1_500, y: 100)
        app.stage.openGrid()
        #expect(app.stage.frame?.geometry.display.id == 2)
    }

    /// Something else has changed meanwhile, for example a setting of macOS. Arpino then reads the displays too.
    @Test("If Arpino has found no display because they slept, it finds them when they wake")
    func sleepingDisplays() {
        let app = ListeningApp()
        app.begin(.darkScreen)
        app.connect(.noDisplay)
        app.connect(.oneDisplay, isReported: false)
        app.end(.darkScreen)
        app.pass(0.6)
        #expect(app.state.isListening && app.starts == 2)
    }

    /// While one of two displays still sleeps, the lists of AppKit and Core Graphics do not agree. Then Arpino takes
    /// none of them.
    @Test("If a display wakes later than the rest and macOS does not report it, Arpino finds it all the same",
          arguments: [0.1, 3, 60])
    func lateDisplay(seconds: Double) {
        let app = ListeningApp()
        app.begin(.darkScreen)
        app.connect(.noDisplay, isReported: false)
        app.pass(60)
        #expect(app.looksForReturn == 0, "Nobody can use a display that sleeps")
        app.end(.darkScreen)
        app.pass(seconds)
        #expect(app.words.detail == Stop.lostDisplays.detail && app.starts == 1)
        // One look in two seconds costs next to nothing.
        #expect(app.looksForReturn <= 3 + Int(seconds / 2))

        app.connect(.twoDisplays, isReported: false)
        app.pass(2)
        #expect(app.state.isListening && app.starts == 2)
        let looks = app.looksForReturn
        app.pass(60)
        #expect(app.looksForReturn == looks)
    }

    @Test("It looks after half a second, after one more second, and then every two seconds, each time anew")
    func looksForALateDisplay() {
        let app = ListeningApp()
        for _ in 1...2 {
            app.begin(.darkScreen)
            app.connect(.noDisplay, isReported: false)
            app.end(.darkScreen)
            app.pass(0.4)
            let looks = app.looksForReturn
            // Each of these times ends 0.1 seconds before the next look.
            for wait in [1.0, 2, 2, 2] {
                app.pass(0.2)
                let count = app.looksForReturn
                app.pass(wait - 0.2)
                #expect(app.looksForReturn == count && count > looks)
            }
            #expect(app.looksForReturn == looks + 4)
            app.connect(.twoDisplays, isReported: false)
            app.pass(0.2)
            #expect(app.state.isListening)
        }
    }

    /// The release and the display must not wait for each other.
    @Test("If a button may still be down when a display wakes late, Arpino finds the display and asks for the release",
          arguments: [true, false])
    func refusedReleaseBeforeALateDisplay(macOSReleasesThen: Bool) {
        let app = ListeningApp()
        app.beginDrag()
        let tries = app.refuseReleases()
        app.begin(.darkScreen)
        app.connect(.noDisplay, isReported: false)
        app.end(.darkScreen)
        app.pass(60)
        #expect(tries.value == 3 && app.words.detail == Stop.lostDisplays.detail)

        if macOSReleasesThen { app.stage.pointer.decide { _ in .arrives } }
        app.connect(.twoDisplays, isReported: false)
        app.pass(5)
        #expect(app.stage.pointer.heldButtons.isEmpty == macOSReleasesThen)
        #expect(app.state.isListening == macOSReleasesThen && tries.value == (macOSReleasesThen ? 3 : 6))
        let looks = app.looksForReturn
        app.pass(60)
        #expect(app.looksForReturn == looks && tries.value == (macOSReleasesThen ? 3 : 6))

        app.confirmReleases()
        app.pass(0.6)
        #expect(app.state.isListening && app.starts == 2 && app.stage.pointer.primitives == .click())
    }

    @Test("Each change of the permission makes Arpino ask three times for a release, however busy the main thread is",
          arguments: [true, false])
    func releasesPerPermission(mainQueueWaits: Bool) {
        let app = ListeningApp()
        app.beginDrag()
        let tries = app.refuseReleases()
        app.mainQueueWaits = mainQueueWaits
        for (isOn, total) in [(false, 3), (true, 6)] {
            app.setPermission(isOn)
            app.stage.settle()
            #expect(tries.value == total)
        }
        app.mainQueueWaits = false
        app.pass(60)
        #expect(tries.value == 6 && app.starts == 1)
        app.confirmReleases()
        app.pass(0.6)
        #expect(app.state.isListening && app.starts == 2)
    }

    @Test("When two things are in the way, Arpino waits for the end of both",
          arguments: [Stop.lock, .lostPermission, .lostDisplays], [Stop.lock, .lostPermission, .lostDisplays])
    func twoStops(first: Stop, second: Stop) throws {
        guard first != second else { return }
        for order in [[first, second], [second, first]] {
            let app = ListeningApp()
            try first.begins(in: app)
            try second.begins(in: app)
            order[0].ends(in: app)
            app.pass(60)
            #expect(app.starts == 1, "\(order[1]) is still in the way")
            order[1].ends(in: app)
            app.pass(0.6)
            #expect(app.state.isListening && app.starts == 2)
        }
    }

    // MARK: A fault that comes again and again

    @Test("After each fault Arpino waits longer. After the fourth in a minute it stops trying, and says so",
          arguments: [Stop.tapFault, .stall], [true, false])
    func repeatedFaults(fault: Stop, personResumes: Bool) throws {
        let app = ListeningApp()
        for wait in [0.5, 2, 8] {
            try fault.begins(in: app)
            app.pass(wait - 0.1)
            #expect(!app.state.isListening && app.words.advice == "Arpino is trying to listen again.")
            app.pass(0.2)
            #expect(app.state.isListening)
        }
        try fault.begins(in: app)
        #expect(app.words.advice == "Arpino stopped trying. Choose Resume Arpino to try again.")
        app.pass(60)
        #expect(app.starts == 4)

        if personResumes {
            try app.choose("Resume Arpino")
        } else {
            // Much later, something else changes.
            app.begin(.sleep)
            app.end(.sleep)
            app.pass(0.6)
        }
        #expect(app.state.isListening && app.starts == 5)
    }

    /// The kernel comes back only when it is at rest.
    @Test("While an event of the pointer is on its way, Arpino tries again and again, and that counts as no return",
          arguments: [Stop.tapFault, .stall, .lock])
    func busyKernel(stop: Stop) throws {
        let isBusy = Locked(false)
        let app = ListeningApp(kernel: { BusyKernel(kernel: $0, isBusy: isBusy) })
        isBusy.value = true
        try stop.begins(in: app)
        stop.ends(in: app)
        app.pass(5)
        #expect(app.starts == 1 && app.words.advice == "Arpino is trying to listen again.")
        isBusy.value = false
        app.pass(0.5)
        #expect(app.state.isListening && app.starts == 2)

        // After one return from a fault, the next one waits for two seconds.
        try app.switchTapOff()
        app.pass(stop.isMoment ? 1.9 : 0.4)
        #expect(!app.state.isListening)
        app.pass(0.2)
        #expect(app.state.isListening && app.starts == 3)
    }

    @Test("A listener that macOS does not run counts as a fault")
    func listenerThatDoesNotRun() throws {
        let app = ListeningApp()
        app.macOSRunsListeners = false
        try app.switchTapOff()
        app.pass(60)
        #expect(app.starts == 4 && app.state.pauseItem == .resume)
    }

    // MARK: Pause

    /// When the person chooses Pause.
    enum Moment: CaseIterable {
        case beforeTheStop, duringTheStop
        /// The stop has ended, and Arpino is about to listen again.
        case beforeTheReturn
    }

    @Test("A Pause wins over every return. Only Resume ends it", arguments: Stop.allCases, Moment.allCases)
    func pauseWins(stop: Stop, moment: Moment) throws {
        let app = ListeningApp()
        if moment == .beforeTheStop { try app.choose("Pause Arpino") }
        try stop.begins(in: app)
        if moment == .duringTheStop { app.pressPauseKeys() }
        stop.ends(in: app)
        app.pass(0.4)
        if moment == .beforeTheReturn { try app.choose("Pause Arpino") }
        app.pass(60)
        #expect(app.starts == 1 && !app.state.isListening && app.state.pauseItem == .resume)
        #expect(app.words.headline == "Arpino paused" && app.words.advice == nil)

        app.pressPauseKeys()
        #expect(app.state.isListening && app.starts == 2)
    }

    /// Somebody who presses the keys again because they see nothing happen must not end the Pause.
    @Test("The Pause keys stop everything at once, however busy the main thread is, and more presses do not end that",
          arguments: [1, 2, 3])
    func busyMainThread(presses: Int) {
        let app = ListeningApp()
        app.beginDrag()
        app.mainQueueWaits = true
        for _ in 0..<presses { app.pressPauseKeys() }
        app.stage.settle()
        #expect(app.stage.pointer.primitives == .click() && app.stage.phase == .paused && app.stage.frame == nil)
        app.mainQueueWaits = false
        app.pass(60)
        #expect(app.starts == 1 && app.pauseKeyActions == 1 && app.words.headline == "Arpino paused")
        app.pressPauseKeys()
        #expect(app.state.isListening && app.starts == 2)
        app.pressPauseKeys()
        #expect(app.words.headline == "Arpino paused")
    }

    /// While the tap is off, the same keys are a hot key, and only the main thread hears of that.
    @Test("That is also true if macOS switches the tap off before one of the presses", arguments: 1...3)
    func busyMainThreadWithoutATap(presses: Int) throws {
        for pressesBefore in 0..<presses {
            let app = ListeningApp()
            app.beginDrag()
            let earlier = app.stage.statuses.count
            app.mainQueueWaits = true
            for press in 0..<presses {
                if press == pressesBefore { try app.switchTapOff() }
                app.pressPauseKeys()
                app.pass(0.3)
            }
            app.mainQueueWaits = false
            app.pass(60)
            #expect(app.starts == 1 && app.pauseKeyActions == 1 && app.words.headline == "Arpino paused")
            #expect(!app.stage.statuses.dropFirst(earlier).contains(.ready), "not even for a moment")
            app.pressPauseKeys()
            #expect(app.state.isListening && app.starts == 2)
        }
    }

    @Test("If something starts Arpino again before the main thread has followed, the Pause stops it once more")
    func startBeforeThePauseHasFollowed() {
        let app = ListeningApp()
        app.mainQueueWaits = true
        app.pressPauseKeys()
        app.stage.runtime.setPaused(false)
        #expect(app.stage.phase == .ready)
        app.mainQueueWaits = false
        app.pass(60)
        #expect(app.starts == 1 && app.words.headline == "Arpino paused" && app.stage.phase == .paused)
    }

    /// The listener stops the runtime, and the main thread follows. That is one Pause, also if the person presses the
    /// keys again before that.
    @Test("If macOS refuses the release of a button, each Pause asks for it three times, also one with the keys")
    func releasesPerPause() throws {
        let app = ListeningApp()
        app.beginDrag()
        let tries = app.refuseReleases()
        app.stage.release("Space")
        app.settle()
        #expect(tries.value == 4 && app.state.tapRuns, "the release of the key itself, and three more")
        app.mainQueueWaits = true
        for _ in 1...2 {
            app.pressPauseKeys()
            app.stage.settle()
            #expect(tries.value == 7 && app.stage.phase == .paused)
        }
        app.mainQueueWaits = false
        app.pass(60)
        #expect(tries.value == 7 && !app.state.tapRuns)
        for total in [10, 13] {
            try app.choose("Release Mouse Button & Pause")
            #expect(tries.value == total)
        }
        app.pressPauseKeys()
        #expect(tries.value == 16)
    }

    @Test("If something else stops Arpino before the main thread has followed, that is still one Pause",
          arguments: [Stop.lostPermission, .lostDisplays, .tapFault, .sleep, .lock])
    func releasesPerInterruptedPause(stop: Stop) throws {
        let app = ListeningApp()
        app.beginDrag()
        let tries = app.refuseReleases()
        app.mainQueueWaits = true
        app.pressPauseKeys()
        app.stage.settle()
        #expect(tries.value == 3)
        try stop.begins(in: app)
        app.mainQueueWaits = false
        app.pass(60)
        #expect(tries.value == 3 && app.state.pauseItem == .releaseAndPause)

        stop.ends(in: app)
        app.confirmReleases()
        app.pass(60)
        #expect(app.stage.pointer.primitives == .click())
        #expect(app.starts == 1 && app.words.headline == "Arpino paused" && app.state.pauseItem == .resume)
    }

    @Test("A Pause chosen from a menu that has not heard of a fault yet stays a Pause")
    func pauseFromAnOldMenu() throws {
        let app = ListeningApp()
        app.mainQueueWaits = true
        try app.switchTapOff()
        try app.choose("Pause Arpino")
        app.mainQueueWaits = false
        app.pass(60)
        #expect(app.starts == 1 && app.words.headline == "Arpino paused")
    }

    @Test("A Resume that comes too early says what is missing. After that, Arpino comes back by itself",
          arguments: [Stop.lostPermission, .lostDisplays])
    func earlyResume(stop: Stop) throws {
        let app = ListeningApp()
        try app.choose("Pause Arpino")
        try stop.begins(in: app)
        #expect(app.words.headline == "Arpino paused")
        try app.choose("Resume Arpino")
        #expect(app.starts == 1 && app.words.headline == "Arpino can't listen yet")
        stop.ends(in: app)
        app.pass(0.6)
        #expect(app.state.isListening && app.starts == 2)
    }

    @Test("A Resume does nothing unless the menu offers it")
    func resumeOutOfPlace() throws {
        let app = ListeningApp()
        app.perform(.resume)
        #expect(app.state.isListening && app.starts == 1)
        try app.switchTapOff()
        app.perform(.resume)
        #expect(app.starts == 1, "Arpino comes back by itself")
        app.pass(0.6)

        app.beginDrag()
        app.refuseReleases()
        app.pressPauseKeys()
        app.perform(.resume)
        app.pressPauseKeys()
        #expect(app.starts == 2 && app.state.pauseItem == .releaseAndPause, "The keys pause, too")
    }

    // MARK: What waits for more than the end of a stop

    @Test("While a button may still be held, nothing starts. After the release, only a Pause keeps Arpino stopped",
          arguments: Stop.allCases, [false, true])
    func unconfirmedRelease(stop: Stop, personPauses: Bool) throws {
        let app = ListeningApp()
        app.beginDrag()
        app.refuseReleases()
        try stop.begins(in: app)
        stop.ends(in: app)
        if personPauses { try app.choose("Release Mouse Button & Pause") }
        app.pass(60)
        #expect(app.starts == 1 && app.state.pauseItem == .releaseAndPause)
        #expect(app.words.advice?.hasPrefix("A mouse button may still be held.") == true)

        app.confirmReleases()
        #expect(app.stage.pointer.primitives == .click())
        app.pass(0.6)
        #expect(app.state.isListening == !personPauses && app.starts == (personPauses ? 1 : 2))
        if personPauses {
            try app.choose("Resume Arpino")
            #expect(app.state.isListening)
        }
    }

    @Test("When a mode closes and its button may still be held, the listener goes on: the opening keys try again")
    func releaseWarning() {
        let app = ListeningApp()
        app.beginDrag()
        app.refuseReleases()
        app.stage.tap("Escape")
        app.pass(60)
        #expect(app.state.tapRuns && !app.state.isListening && app.state.pauseItem == .releaseAndPause)
        app.confirmReleases()
        #expect(app.state.isListening && app.starts == 1)
    }

    /// A fault would go into the log of macOS.
    @Test("A Quit is no fault of the listener", arguments: [false, true])
    func quitIsNoFault(modeIsOpen: Bool) {
        let app = ListeningApp()
        if modeIsOpen { app.stage.openGrid() }
        app.quit()
        #expect(app.stage.statuses == [.ready] + (modeIsOpen ? [.modeOpen] : []) + [.quitting])
    }

    @Test("After Quit nothing starts, whatever happened before and happens then",
          arguments: Stop.allCases, Moment.allCases)
    func quit(stop: Stop, moment: Moment) throws {
        let app = ListeningApp()
        if moment == .beforeTheStop { app.quit() }
        try stop.begins(in: app)
        if moment == .duringTheStop { app.quit() }
        stop.ends(in: app)
        app.pass(0.4)
        if moment == .beforeTheReturn { app.quit() }
        app.pressPauseKeys()
        app.perform(.resume)
        app.pass(60)
        #expect(app.starts == 1 && app.stage.phase == .quitting && app.state.pauseItem == .unavailable)
    }
}

/// Its last step does not end while it is busy.
private final class BusyKernel: WrappedSafetyKernel {
    let kernel: SafetyKernel
    private let isBusy: Locked<Bool>

    init(kernel: SafetyKernel, isBusy: Locked<Bool>) {
        self.kernel = kernel
        self.isBusy = isBusy
    }

    func recoverRuntimeHeartbeatAfterExplicitRestart() -> Bool {
        !isBusy.value && kernel.recoverRuntimeHeartbeatAfterExplicitRestart()
    }
}
