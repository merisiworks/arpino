import CoreGraphics
import Foundation

@testable import ArpinoCore
@testable import ArpinoMac

extension GettingStartedState {
    /// The window of a person who has given the permission and done nothing else. `change` makes another situation.
    static func example(
        settings: ArpinoSettings = .defaults, _ change: (inout GettingStartedState) -> Void = { _ in }
    ) -> GettingStartedState {
        var state = GettingStartedState(facts: Facts(settings: settings))
        state.facts.permission = .granted
        state.facts.page = .withButtons
        state.facts.listening = .ready
        state.facts.canTurnOnPointerActions = true
        state.facts.pauseKeys = settings.runtime.pauseShortcut.label
        change(&state)
        return state
    }

    /// "✓ 2 3" if only the first row is done.
    var rows: String { Row.allCases.map { isDone($0) ? "✓" : "\($0.rawValue)" }.joined(separator: " ") }

    /// What the window tells the person to do now, with its button.
    var advice: String {
        let line = problemWithCopy ?? firstOpenRow.map(line(of:)) ?? ending
        return line.text + (line.button.map { " [\($0.title)]" } ?? "")
    }
}

/// Every situation that a person can meet in the Getting Started window, and what the window says then.
/// `GettingStartedTests` reads the words, and `WindowPictureTests` draws the window.
struct GettingStartedSituation {
    let name: String
    let rows: String
    let advice: String
    let state: GettingStartedState

    private init(
        _ name: String, _ rows: String, _ advice: String, _ change: (inout GettingStartedState) -> Void = { _ in }
    ) {
        (self.name, self.rows, self.advice, state) = (name, rows, advice, .example(change))
    }

    @MainActor static let all = [
        Self("1-first-launch", "1 2 3", why) {
            $0.facts.permission = .missing
            $0.facts.canTurnOnPointerActions = false
        },
        Self("1-first-launch-macOS-27.2", "1 2 3", why) {
            $0.facts.permission = .missing
            $0.facts.canTurnOnPointerActions = false
            $0.facts.page = .withSwitches
        },
        Self("1-only-some-apps", "1 2 3",
             "macOS lets Arpino control only the apps that you chose. Arpino needs all of them, because your keys and "
                + "the pointer belong to every app.") {
            $0.facts.permission = .onlySomeApps
            $0.facts.canTurnOnPointerActions = false
        },
        Self("1-temporary-copy", "1 2 3",
             "Quit Arpino, move it to the Applications folder, and open it there. Until then, macOS runs it from a "
                + "temporary place, and what you allow may not last. [Quit Arpino]") {
            $0.facts.permission = .missing
            $0.facts.appPath = "/private/var/folders/x/AppTranslocation/1-2/d/Arpino.app"
        },
        Self("2-starting", "✓ 2 3", starting) { $0.facts.listening = .launching },
        Self("2-returns", "✓ 2 3", starting) { $0.facts.listening = .after(.systemSessionUnavailable) },
        Self("2-listening", "✓ 2 3",
             "A grid covers the display with the pointer. Press Escape to close it. Nothing opens? Tap faster, and "
                + "press no other key with it. If your keyboard doesn't have this key, choose another one in Settings "
                + "→ Shortcuts."),
        Self("2-paused", "✓ 2 3", "Arpino is paused. [Resume Arpino]") { $0.facts.listening = .phase(.paused) },
        Self("2-stopped", "✓ 2 3", "Arpino isn't listening to the keys. [Resume Arpino]") {
            $0.facts.listening = .after(.tapFailure, hasGivenUp: true)
        },
        Self("2-password-field", "✓ 2 3", secureTyping) { $0.facts.secureTypingIsOn = true },
        Self("3-actions-off", "✓ ✓ 3", "First turn on Pointer Actions. " + way) { $0.hasOpenedGrid = true },
        Self("3-actions-on", "✓ ✓ 3", way, clicksWork),
        Self("3-mouse", "✓ ✓ 3", "That was the mouse. " + way) {
            clicksWork(&$0)
            $0.lastPress = .mouse
        },
        Self("3-mouse-actions-off", "✓ ✓ 3", "That was the mouse. First turn on Pointer Actions. " + way) {
            $0.hasOpenedGrid = true
            $0.lastPress = .mouse
        },
        Self("3-space-bar", "✓ ✓ 3", "That wasn't Arpino. " + way) {
            clicksWork(&$0)
            $0.lastPress = .other
        },
        Self("3-password-field", "✓ ✓ 3", secureTyping) {
            clicksWork(&$0)
            $0.facts.secureTypingIsOn = true
        },
        Self("3-paused", "✓ ✓ 3", "Arpino is paused. [Resume Arpino]") {
            $0.hasOpenedGrid = true
            $0.facts.listening = .phase(.paused)
        },
        Self("3-button-held", "✓ ✓ 3",
             "A mouse button may still be held. If this message stays, click once with the mouse. "
                + "[Release Mouse Button & Pause]") {
            clicksWork(&$0)
            $0.facts.listening = .phase(.paused, releaseIsUnconfirmed: true)
        },
        Self("4-done", "✓ ✓ ✓", "Arpino now works in every app.", everythingIsDone),
        Self("4-paused", "✓ ✓ ✓", "Arpino is paused. [Resume Arpino]") {
            everythingIsDone(&$0)
            $0.facts.listening = .phase(.paused)
        },
        Self("4-quit-failed", "✓ ✓ ✓",
             "Arpino couldn't quit safely yet. Click once with the mouse, and then quit it again. [Quit Arpino]") {
            everythingIsDone(&$0)
            $0.facts.listening = .phase(.quitting)
            $0.facts.quitHasFailed = true
        },
        Self("4-actions-off", "✓ ✓ ✓",
             "Pointer Actions is off, so Arpino only shows where a click would land. [Turn On Pointer Actions]") {
            everythingIsDone(&$0)
            $0.facts.pointerActionsAreOn = false
        },
        Self("4-permission-gone", "1 ✓ ✓", why) {
            everythingIsDone(&$0)
            $0.facts.permission = .missing
        },
        Self("4-replaced", "✓ ✓ ✓",
             "A different version of Arpino was installed. Quit Arpino, then open it again. [Quit Arpino]") {
            everythingIsDone(&$0)
            $0.facts.appWasReplaced = true
        },
        Self("4-own-shortcuts", "✓ ✓ ✓", "Arpino now works in every app.") {
            $0 = .example(settings: try! .with([
                "shortcuts.grid": "doubleTap rightCommand", "shortcuts.freeMode": "control+option+shift+command+M",
            ]), everythingIsDone)
            $0.facts.pauseKeys = nil
        },
    ]

    private static let starting = "Arpino isn't listening to the keys yet. It starts by itself in a moment."
    private static let why = "Arpino hears the keys to know its shortcuts, reads the controls of the app in front, "
        + "and moves and clicks the pointer. It stores none of this and has no network code."
    private static let way = "Tap Right Command, type a pair of grid keys over the yellow button, then press Space."
    private static let secureTyping = "Secure typing is on, so Arpino can't read keys. Leave the password field, or "
        + "turn off Secure Keyboard Entry in Terminal. If this message stays, quit your password manager."

    private static func clicksWork(_ state: inout GettingStartedState) {
        state.hasOpenedGrid = true
        state.facts.pointerActionsAreOn = true
    }

    private static func everythingIsDone(_ state: inout GettingStartedState) {
        clicksWork(&state)
        state.lastPress = .arpino
    }
}
