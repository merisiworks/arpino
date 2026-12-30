import CoreGraphics
import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// Sleep, a dark or locked screen and a change of user: how Arpino notices them, and what it does then.

/// A runtime with its monitor, and what the monitor did.
private final class MonitoredApp: Sendable {
    enum Step: Equatable { case stopInput(RuntimePhase), sessionIsBack, recover }

    /// The input stops after the runtime has let go of everything.
    static let interruption: [Step] = [.stopInput(.unavailable)]

    let session = FakeLoginSession()
    let app = ReadyRuntime(kernel: SafetyKernel.withoutOutput())
    let steps = Locked<[Step]>([])
    /// The input is about to stop.
    let duringInterruption = Hook()
    let duringRecovery = Hook()
    let monitor: MacRuntimeLifecycleSafetyMonitor

    init(pace: MacSafetyPace = .idle) {
        monitor = session.monitor(
            of: app.runtime, pace: pace,
            stopInput: { [app, duringInterruption, steps] in
                duringInterruption.pass()
                steps.append(.stopInput(app.phase))
            },
            sessionIsBack: { [steps] in steps.append(.sessionIsBack) })
        monitor.start()
    }

    /// Whether something may start now.
    var isSafe: Bool { monitor.performIfSessionSafe {} }

    @discardableResult
    func recover(byPerson: Bool = true) -> Bool {
        monitor.recover(byPerson: byPerson) {
            app.resume()
            duringRecovery.pass()
            steps.append(.recover)
        }
    }
}

@Test("Sleep, a dark or locked screen and a change of user stop Arpino once, and only a recovery ends that",
      arguments: FakeLoginSession.Interruption.allCases)
private func interruptionAndReturn(interruption: FakeLoginSession.Interruption) {
    let app = MonitoredApp()
    app.session.begin(interruption)
    app.session.begin(interruption)
    app.monitor.look()
    #expect(app.steps.value == MonitoredApp.interruption && app.app.phase == .unavailable)
    #expect(!app.recover(), "The session is away")

    // The return is reported once, and starts nothing.
    app.session.end(interruption)
    app.session.end(interruption)
    app.monitor.look()
    #expect(app.steps.value == MonitoredApp.interruption + [.sessionIsBack])
    #expect(!app.isSafe && app.app.phase == .unavailable)

    #expect(app.recover() && app.isSafe && app.app.phase == .ready)
    app.steps.value = []
    app.session.begin(interruption)
    #expect(app.steps.value == MonitoredApp.interruption)
    app.monitor.stop()
}

/// A person who resumes uses the session, so it is there.
@Test("Between the announcement of sleep and the sleep, the session still looks usable, but only a person can recover",
      arguments: [true, false])
func sleepThatHasNotBegun(personRecovers: Bool) {
    let app = MonitoredApp()
    app.session.announce(FakeLoginSession.Interruption.sleep.beginning, of: .sleep)
    app.monitor.look()
    #expect(app.steps.value == MonitoredApp.interruption && !app.recover(byPerson: false))
    if personRecovers {
        #expect(app.recover() && app.isSafe)
    } else {
        app.session.end(.sleep)
        #expect(app.steps.value.last == .sessionIsBack && app.recover(byPerson: false) && app.isSafe)
    }
    app.monitor.stop()
}

@Test("A lock and its end are noticed although both announcements are lost")
func lostAnnouncements() {
    let app = MonitoredApp()
    app.monitor.look()
    #expect(app.steps.value.isEmpty)
    app.session.isUsable.value = false
    app.monitor.look()
    // The announcement comes after all. It is the same interruption.
    app.session.begin(.lock)
    app.monitor.look()
    #expect(app.steps.value == MonitoredApp.interruption)

    app.session.isUsable.value = true
    app.monitor.look()
    app.monitor.look()
    #expect(app.steps.value == MonitoredApp.interruption + [.sessionIsBack])
    app.monitor.stop()
}

@Test("When a session of Arpino opens, the monitor looks at once")
func monitorFollowsThePace() {
    let pace = MacSafetyPace.idle, app = MonitoredApp(pace: pace)
    let handled = PausePoint()
    app.duringInterruption.once { handled.stop() }
    app.session.isUsable.value = false
    pace.set(true)
    #expect(handled.waitUntilReached())
    handled.resume()
    app.monitor.stop()
    #expect(app.steps.value == MonitoredApp.interruption)
}

@Test("Without a usable login session nothing starts, and whoever finds that out stops Arpino")
func nothingStartsWithoutAUsableSession() {
    let app = MonitoredApp()
    app.session.isUsable.value = false
    #expect(!app.isSafe && !app.isSafe && !app.recover())
    #expect(app.steps.value == MonitoredApp.interruption && app.app.phase == .unavailable)
    app.session.isUsable.value = true
    #expect(!app.isSafe)
    #expect(app.recover() && app.isSafe)
    app.monitor.stop()
}

@Test("A monitor that was stopped does nothing any more")
func stoppedMonitor() {
    let app = MonitoredApp()
    app.monitor.stop()
    for interruption in FakeLoginSession.Interruption.allCases {
        app.session.begin(interruption)
        app.monitor.look()
        app.session.end(interruption)
        app.monitor.look()
    }
    #expect(app.steps.value.isEmpty && !app.isSafe && !app.recover())
}

@Test("Stopping the monitor waits until an interruption has been handled, also one that no announcement came with",
      arguments: [true, false])
func stoppingWaitsForAnInterruption(wasAnnounced: Bool) throws {
    let app = MonitoredApp()
    let handling = PausePoint()
    defer { handling.resume() }
    app.duringInterruption.once { handling.stop() }
    app.session.isUsable.value = wasAnnounced
    let interruption = onAnotherThread {
        if wasAnnounced { app.session.begin(.lock) } else { _ = app.isSafe }
    }
    try #require(handling.waitUntilReached())

    let end = onAnotherThread { app.monitor.stop() }
    // If the stop did not wait, it would end now.
    Thread.sleep(forTimeInterval: 0.05)
    #expect(end.values.isEmpty)
    handling.resume()
    #expect(interruption.waitForCount(1))
    #expect(end.waitForCount(1))
    #expect(app.steps.value == MonitoredApp.interruption)
}

@Test("A recovery and an interruption take turns, and the later one decides", arguments: [true, false])
func recoveryAndInterruptionTakeTurns(recoveryComesFirst: Bool) throws {
    let app = MonitoredApp()
    let turn = PausePoint()
    defer { turn.resume() }
    // The session looks usable all the time, so only the order decides.
    let interrupt: @Sendable () -> Void = {
        app.session.announce(FakeLoginSession.Interruption.lock.beginning, of: .lock)
    }
    let recover: @Sendable () -> Void = { app.recover() }
    if recoveryComesFirst {
        interrupt()
        app.steps.value = []
    }

    (recoveryComesFirst ? app.duringRecovery : app.duringInterruption).once { turn.stop() }
    let earlier = onAnotherThread(recoveryComesFirst ? recover : interrupt)
    try #require(turn.waitUntilReached())
    let later = onAnotherThread(recoveryComesFirst ? interrupt : recover)
    // If the later one did not wait, it would end now.
    Thread.sleep(forTimeInterval: 0.05)
    #expect(later.values.isEmpty)
    turn.resume()
    #expect(earlier.waitForCount(1))
    #expect(later.waitForCount(1))

    #expect(app.steps.value == (recoveryComesFirst
        ? [.recover] + MonitoredApp.interruption : MonitoredApp.interruption + [.recover]))
    #expect(app.app.phase == (recoveryComesFirst ? .unavailable : .ready))
    app.monitor.stop()
}

@Test("The login session is usable only when it is on the console, logged in, awake and not locked")
func loginSessionIsJudgedStrictly() {
    let console = kCGSessionOnConsoleKey as String
    let loggedIn = kCGSessionLoginDoneKey as String
    let locked = MacLoginWindowCompatibility.screenLockedSessionKey
    func isUsable(_ changes: [String: Any?] = [:], displayIsAsleep: Bool = false) -> Bool {
        var session: [String: Any] = [console: true, loggedIn: true, locked: false]
        for (key, value) in changes { session[key] = value }
        return MacRuntimeSessionReadiness.evaluate(session: session as NSDictionary,
                                                   mainDisplayIsAsleep: displayIsAsleep)
    }
    #expect(isUsable())
    // macOS need not say anything about the lock of an open screen.
    #expect(isUsable([locked: nil]))

    #expect(!isUsable(displayIsAsleep: true))
    #expect(!isUsable([console: false]))
    #expect(!isUsable([console: nil]))
    #expect(!isUsable([loggedIn: false]))
    #expect(!isUsable([loggedIn: nil]))
    #expect(!isUsable([locked: true]))
    // A number in the place of a Boolean is not what this code knows.
    #expect(!isUsable([console: NSNumber(value: 1)]))
    #expect(!isUsable([loggedIn: NSNumber(value: 1)]))
    #expect(!isUsable([locked: NSNumber(value: 0)]))
}
