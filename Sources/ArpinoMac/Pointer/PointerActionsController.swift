import ArpinoCore
import Foundation

/// Turns Pointer Actions on and off, and remembers the person's choice.
///
/// Arpino moves, clicks, drags and scrolls only while Pointer Actions is on. The menu, Getting Started and the choice
/// saved in an earlier launch can turn it on. All three go through `admit()`.
///
/// The saved choice is used at most once in a launch, and not after the person has turned Pointer Actions on or off.
/// Nothing else turns it off. After sleep, a lock or a fault it is as the person left it, but no mode opens until every
/// button is up.
@MainActor
public final class PointerActionsController {
    /// What a click depends on: the listener that hears its key, and the settings that give the key its job. The
    /// controller looks again for every decision.
    public struct Situation: Equatable, Sendable {
        /// The number of the listener that macOS runs. Nil if Arpino cannot hear the next opening key.
        var listenerRun: UInt64?
        /// The number of the settings in use. Nil if the settings file had an error when Arpino started: then the
        /// opening keys may not be the person's own, and none of them may lead to a click.
        var settingsGeneration: UInt64?

        /// Only a runtime that is ready takes another environment without closing a mode, and nothing that would stop
        /// a click is under way then: no Pause, no fault, no Quit and no missing permission.
        public init(phase: RuntimePhase?, listenerRun: UInt64?, settingsGeneration: UInt64?) {
            self.listenerRun = phase == .ready ? listenerRun : nil
            self.settingsGeneration = settingsGeneration
        }

        var allowsTurningOn: Bool { listenerRun != nil }
        /// The person who chooses Turn On sees what Arpino says. A saved choice needs more.
        var allowsRestoring: Bool { allowsTurningOn && settingsGeneration != nil }
    }

    /// The parts of the app that the controller works with.
    public struct App {
        var situation: () -> Situation
        /// Gives the runtime the environment again, with the switch as it is now. False when the runtime refuses it.
        var applyEnvironment: () -> Bool
        /// Runs the closure if the login session is safe. No sleep, lock or change of user can begin while it runs.
        var whileSessionIsSafe: (() -> Void) -> Void

        public init(
            situation: @escaping () -> Situation, applyEnvironment: @escaping () -> Bool,
            whileSessionIsSafe: @escaping (() -> Void) -> Void
        ) {
            self.situation = situation
            self.applyEnvironment = applyEnvironment
            self.whileSessionIsSafe = whileSessionIsSafe
        }
    }

    static let key = "works.merisi.arpino.pointerActionsChoice"

    private let output: MacPointerActionsSwitch
    private let defaults: UserDefaults
    private let app: App
    /// Pointer Actions was on at the last quit, and nothing has used this up yet.
    private var savedChoiceIsLeft: Bool

    public init(output: MacPointerActionsSwitch, defaults: UserDefaults = .standard, app: App) {
        self.output = output
        self.defaults = defaults
        self.app = app
        // Only a stored `true` is "on". A number or a word that merely converts to true is not.
        let value = defaults.object(forKey: Self.key) as? NSNumber
        savedChoiceIsLeft = value.map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
    }

    public var areOn: Bool { output.isOn }

    /// Whether Turn On works now.
    public var canTurnOn: Bool { app.situation().allowsTurningOn }

    /// Pointer Actions was on at the last quit, and is off now because of the settings file. The person can turn it on
    /// anyway.
    public var savedChoiceWaits: Bool {
        let situation = app.situation()
        return savedChoiceIsLeft && !areOn && situation.allowsTurningOn && !situation.allowsRestoring
    }

    // MARK: Commands

    public func turnOn() {
        if admit() { save(true) }
    }

    /// Works in every situation, because it only takes something away.
    public func turnOff() {
        guard areOn else { return }
        takeBack()
        save(false)
    }

    // MARK: The saved choice

    /// Turns Pointer Actions on again if it was on at the last quit. The app calls this each time something that it
    /// waits for may have happened.
    public func restoreSavedChoice() {
        let before = app.situation()
        guard savedChoiceIsLeft, !areOn, before.allowsRestoring else { return }
        app.whileSessionIsSafe {
            guard savedChoiceIsLeft, app.situation() == before, admit() else { return }
            // Applying the environment can stop the listener or bring other settings. Then the choice waits again.
            if app.situation() == before { savedChoiceIsLeft = false } else { takeBack() }
        }
    }

    // MARK: The switch

    /// The only place that turns Pointer Actions on.
    private func admit() -> Bool {
        guard !areOn, canTurnOn else { return false }
        output.switchOn()
        guard app.applyEnvironment() else {
            output.switchOff()
            return false
        }
        return true
    }

    private func takeBack() {
        output.switchOff()
        _ = app.applyEnvironment()
    }

    private func save(_ on: Bool) {
        savedChoiceIsLeft = false
        defaults.set(on, forKey: Self.key)
    }
}
