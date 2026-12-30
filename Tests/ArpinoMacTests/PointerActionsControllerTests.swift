@testable import ArpinoCore
@testable import ArpinoMac
import Foundation
import Testing

private typealias Situation = PointerActionsController.Situation

/// An app with the real switch in front of the pointer output, and a runtime that takes or refuses the environment it
/// gets.
@MainActor
private final class FakeApp {
    let output = MacPointerActionsSwitch()
    let defaults = MemoryDefaults()
    var situation = Situation.ready
    var runtimeAccepts = true
    var sessionIsSafe = true
    /// Runs when the runtime has just taken an environment.
    var afterApplying: (FakeApp) -> Void = { _ in }
    /// Runs when the safe section begins, before the controller looks again.
    var beforeSafeWork: (FakeApp) -> Void = { _ in }
    /// Whether Pointer Actions was on in each environment.
    private(set) var environments: [Bool] = []

    init(saved: Any? = nil) { defaults.set(saved, forKey: PointerActionsController.key) }

    private(set) lazy var controller = PointerActionsController(
        output: output, defaults: defaults,
        app: .init(
            situation: { [unowned self] in situation },
            applyEnvironment: { [unowned self] in
                environments.append(output.isOn)
                guard runtimeAccepts else { return false }
                afterApplying(self)
                return true
            },
            whileSessionIsSafe: { [unowned self] work in
                guard sessionIsSafe else { return }
                beforeSafeWork(self)
                work()
            }))

    /// The choice for the next launch.
    var saved: Bool? { defaults.object(forKey: PointerActionsController.key) as? Bool }
}

private extension Situation {
    static let ready = Situation(phase: .ready, listenerRun: 1, settingsGeneration: 1)
    /// macOS does not run the keyboard tap, or a mode is open, for example.
    static let notReady = Situation(phase: .ready, listenerRun: nil, settingsGeneration: 1)
    /// The settings file had an error when Arpino started.
    static let unknownSettings = Situation(phase: .ready, listenerRun: 1, settingsGeneration: nil)
}

@MainActor
@Suite("Pointer Actions")
struct PointerActionsControllerTests {
    // MARK: The person's choice

    @Test("Turn On works only while Arpino is ready and macOS runs its keyboard tap", arguments: [
        nil, .stopped, .ready, .modeOpen, .paused, .unavailable, .quitting,
    ] as [RuntimePhase?])
    func situation(phase: RuntimePhase?) {
        let app = FakeApp()
        app.situation = Situation(phase: phase, listenerRun: 1, settingsGeneration: 1)
        #expect(app.controller.canTurnOn == (phase == .ready))
        #expect(!Situation(phase: phase, listenerRun: nil, settingsGeneration: 1).allowsTurningOn)
    }

    @Test("Turn On opens the output and is remembered. While it cannot work, it does nothing")
    func turnOn() {
        let app = FakeApp()
        app.situation = .notReady
        app.controller.turnOn()
        #expect(!app.controller.areOn && app.environments.isEmpty && app.saved == nil)

        app.situation = .ready
        app.controller.turnOn()
        #expect(app.controller.areOn && app.environments == [true] && app.saved == true)
        app.controller.turnOn()
        #expect(app.environments == [true], "choosing it again changes nothing")
    }

    @Test("Turn On goes off again, and is not remembered, when the runtime refuses the environment")
    func refusedByTheRuntime() {
        let app = FakeApp()
        app.runtimeAccepts = false
        app.controller.turnOn()
        #expect(!app.controller.areOn && !app.output.currentAuthority().isOpen && app.saved == nil)
    }

    @Test("Turn Off works in every situation, is remembered, and never turns anything on")
    func turnOff() {
        let app = FakeApp()
        app.controller.turnOn()
        app.situation = .notReady
        app.runtimeAccepts = false
        app.controller.turnOff()
        #expect(!app.controller.areOn && app.saved == false)
        app.controller.turnOff()
        #expect(!app.controller.areOn && app.environments == [true, false], "a late Turn Off changes nothing")
    }

    // MARK: The saved choice

    @Test("Only a stored Boolean counts as a saved choice")
    func storedValue() {
        for value in [nil, false, 1 as NSNumber, 1, "YES", "true", Data([1]), [true], 1.0] as [Any?] {
            let app = FakeApp(saved: value)
            app.controller.restoreSavedChoice()
            #expect(!app.controller.areOn, "\(String(describing: value))")
        }
        let app = FakeApp(saved: true)
        app.controller.restoreSavedChoice()
        #expect(app.controller.areOn)
        #expect(PointerActionsController.key == "works.merisi.arpino.pointerActionsChoice")
    }

    @Test("A saved On comes back as soon as Arpino is ready and knows the person's shortcuts")
    func restoreWaits() {
        let app = FakeApp(saved: true)
        for situation in [Situation.notReady, .unknownSettings] {
            app.situation = situation
            app.controller.restoreSavedChoice()
            #expect(!app.controller.areOn && app.environments.isEmpty)
        }
        app.situation = .ready
        app.controller.restoreSavedChoice()
        #expect(app.controller.areOn && app.environments == [true] && app.saved == true)
    }

    @Test("While a saved On waits for the settings file, the menu can say so, and the person can turn it on anyway")
    func waitsForTheFile() {
        let app = FakeApp(saved: true)
        #expect(!app.controller.savedChoiceWaits, "it comes back at once")
        app.situation = .notReady
        #expect(!app.controller.savedChoiceWaits, "the menu has a stronger reason")
        app.situation = .unknownSettings
        #expect(app.controller.savedChoiceWaits)

        app.controller.turnOn()
        #expect(app.controller.areOn && !app.controller.savedChoiceWaits)
        app.controller.turnOff()
        #expect(!app.controller.savedChoiceWaits, "the person wants it off")
        let neverOn = FakeApp()
        neverOn.situation = .unknownSettings
        #expect(!neverOn.controller.savedChoiceWaits)
    }

    @Test("A saved On comes back at most once in a launch")
    func restoreOnce() {
        let app = FakeApp(saved: true)
        app.controller.restoreSavedChoice()
        app.output.switchOff()
        app.controller.restoreSavedChoice()
        #expect(!app.controller.areOn && app.environments == [true])
        #expect(app.saved == true, "the next launch restores it")
    }

    @Test("Any choice in this launch replaces the saved one")
    func newChoice() {
        let app = FakeApp(saved: true)
        app.controller.turnOn()
        app.controller.turnOff()
        app.controller.restoreSavedChoice()
        #expect(!app.controller.areOn && app.saved == false)

        // Also one that comes at the last moment.
        let late = FakeApp(saved: true)
        late.beforeSafeWork = {
            $0.controller.turnOn()
            $0.controller.turnOff()
        }
        late.controller.restoreSavedChoice()
        #expect(!late.controller.areOn && late.environments == [true, false])
    }

    @Test("A restore needs a safe login session")
    func safeSession() {
        let app = FakeApp(saved: true)
        app.sessionIsSafe = false
        app.controller.restoreSavedChoice()
        #expect(!app.controller.areOn && app.environments.isEmpty)
        app.sessionIsSafe = true
        app.controller.restoreSavedChoice()
        #expect(app.controller.areOn)
    }

    @Test("A restore needs the same listener and the same settings from its beginning to its end", arguments: [
        Situation.notReady, .unknownSettings, Situation(phase: .ready, listenerRun: 2, settingsGeneration: 1),
        Situation(phase: .ready, listenerRun: 1, settingsGeneration: 2),
    ])
    fileprivate func changeDuringARestore(to changed: Situation) {
        // Before the choice is applied: nothing happens.
        let early = FakeApp(saved: true)
        early.beforeSafeWork = { $0.situation = changed }
        early.controller.restoreSavedChoice()
        #expect(!early.controller.areOn && early.environments.isEmpty)
        // While it is applied: Pointer Actions goes off again, and the runtime gets the environment without it.
        let late = FakeApp(saved: true)
        late.afterApplying = { $0.situation = changed }
        late.controller.restoreSavedChoice()
        #expect(!late.controller.areOn && late.environments == [true, false])
        // The choice still waits.
        for app in [early, late] {
            app.beforeSafeWork = { _ in }
            app.afterApplying = { _ in }
            app.situation = .ready
            app.controller.restoreSavedChoice()
            #expect(app.controller.areOn && app.saved == true)
        }
    }

    @Test("A restore that the runtime refuses waits for the next time")
    func refusedRestore() {
        let app = FakeApp(saved: true)
        app.runtimeAccepts = false
        app.controller.restoreSavedChoice()
        #expect(!app.controller.areOn)
        app.runtimeAccepts = true
        app.controller.restoreSavedChoice()
        #expect(app.controller.areOn)
    }
}
