import ArpinoCore

/// The first lines of the menu: what Arpino does now and, after a problem, what the person can do.
struct MenuStatus: Equatable {
    let headline: String
    let detail: String
    /// What to do next. Nil while all is well, or while Arpino waits because the person told it to.
    private(set) var advice: String?

    private init(_ headline: String, _ detail: String, advice: String? = nil) {
        self.headline = headline
        self.detail = detail
        self.advice = advice
    }

    init(_ content: MenuContent) {
        let state = content.listening, runtime = state.runtime
        if let failure = content.quitFailure {
            self = Self.explaining(failure)
            return
        }
        switch runtime.phase {
        case .stopped:
            // A read can take a while, for example if macOS asks the person about the folder of the file.
            self.init(Self.starting, "Reading the settings file.")
        case .quitting:
            self.init("Quitting Arpino…", "Your keys work as usual.")
        case .ready, .modeOpen:
            if !state.tapRuns {
                self = Self.notReadyYet
            } else if runtime.phase == .modeOpen {
                self.init("Overlay open", "Press Escape to close it.")
            } else if let reason = content.closingReason {
                self = Self.explaining(reason)
            } else {
                self = Self.ready(content.shortcuts)
            }
        case .paused, .unavailable:
            self = state.isPausedByPerson
                ? Self("Arpino paused", "Your keys work as usual. Arpino is not listening.")
                : content.permission == .onlySomeApps ? Self.onlySomeApps
                : state.obstacle.map { Self.explaining($0, hasGivenUp: state.hasGivenUp) } ?? Self.notReadyYet
            if runtime.releaseIsUnconfirmed {
                // Without the permission, Arpino cannot let go of the button. With it, that goes by itself.
                advice = "A mouse button may still be held. " + (runtime.missing == .noPermission
                    ? Self.permissionAdvice
                    : "If this message stays, click once with the mouse, and then choose Release Mouse Button & Pause.")
            }
        }
    }

    private static let starting = "Starting Arpino…"

    /// The keys still go to the app in front, so the menu names none.
    private static var notReadyYet: Self { Self(starting, "Your keys go to the app in front until Arpino is ready.") }

    private static func ready(_ shortcuts: ActivationShortcuts) -> Self {
        let modes: [(ActivationShortcut?, String)] = [
            (shortcuts.grid, "the grid"), (shortcuts.quickMode, "Quick Mode"), (shortcuts.freeMode, "Free Mode"),
        ]
        let keys = modes.compactMap { shortcut, mode in shortcut?.instruction.map { "\($0) for \(mode)" } }
        // Not `lazy`: the compiler of Xcode 27.2 crashes on that in a release build.
        let lockNotice = modes.compactMap { $0?.lockNotice(for: $1) }.first
        return Self("Arpino ready", keys.isEmpty ? "No shortcut opens a mode now." : keys.joined(separator: " · "),
                    advice: lockNotice)
    }

    /// Why the last mode closed or did not open.
    private static func explaining(_ reason: ClosingReason) -> Self {
        switch reason {
        case .window(.spanningDisplays):
            Self("Nothing opened",
                 "The front window is on more than one display.",
                 advice: "Move the window to one display, or use the display grid.")
        case .window(.tooSmall):
            Self("Nothing opened",
                 "The front window is too small for the grid.",
                 advice: "Use Quick Mode or the display grid.")
        case .window(.unavailable):
            Self("Nothing opened",
                 "Arpino found no front window that it can read.",
                 advice: "Click a window and try again, or use the display grid.")
        case .clickCancelledByKey:
            Self("Nothing was clicked",
                 "Another key came before the click.",
                 advice: "Look at what that key has done in the app. Next time, wait for the click.")
        case .clickCancelledByScroll:
            Self("Nothing was clicked",
                 "The page was scrolled before the click.",
                 advice: "Look at the screen, and choose the spot again.")
        case .clickCancelledByAppChange:
            Self("Nothing was clicked",
                 "Another app came to the front before the click.",
                 advice: "Look at the screen, and choose the spot again.")
        case .clickCancelledByWindowChange:
            Self("Nothing was clicked",
                 "The front window may have changed before the click, or something covered it.",
                 advice: "Look at the screen, and choose the spot again.")
        case .dragEndedByWindowChange:
            Self("Drag ended",
                 "The front window may have changed, or something covered it.",
                 advice: "Look where the item is. The display grid also drags from window to window.")
        case .dragEndedByMouse:
            Self("Drag ended",
                 "The mouse, trackball or trackpad moved the pointer during the drag.",
                 advice: "Look where the item is. To drag by hand, hold the button of the mouse.")
        case .controlChanged:
            Self("Nothing was clicked",
                 "The control may have moved before the click.",
                 advice: "When the page is still, choose the control again.")
        case .keyClash(let clash):
            Self("Free Mode closed",
                 "\(clash == .scrollAndClick ? "Scroll and button" : "Scroll and drag") keys were pressed together.",
                 advice: "A click or a drop is possible. Look at the result before you try again.")
        case .pointerOnOtherDisplay:
            Self("Free Mode closed",
                 "The pointer is on another display.",
                 advice: "Open Free Mode again. It then works on the display with the pointer.")
        case .pointerDidNotMove:
            Self("The pointer did not move",
                 "An app may hold it in its place, or this Mac is very busy. So Arpino closed the mode.",
                 advice: "Look where the pointer is before you try again.")
        case .clickWasCutShort:
            Self("Not all clicks were made",
                 "The next one would have come too late, or something stopped it.",
                 advice: "Look at the result before you try again.")
        case .dragIsUncertain:
            Self("Drag ended",
                 "macOS did not confirm the move in time, so Arpino cannot tell whether the item got to its place.",
                 advice: "Look where the item is.")
        }
    }

    /// Why Arpino does not listen.
    ///
    /// - Parameter hasGivenUp: Arpino does not try to listen again.
    private static func explaining(_ reason: RuntimeUnavailableReason, hasGivenUp: Bool) -> Self {
        switch reason {
        case .noPermission:
            cannotListen("Arpino needs your permission in System Settings.", advice: permissionAdvice)
        case .permissionLost:
            cannotListen("Arpino lost its permission. Your keys work as usual.", advice: permissionAdvice)
        case .noDisplay:
            cannotListen("Arpino found no active display.",
                         advice: "Connect a display or wake it. Arpino then listens again by itself.")
        case .tapFailure:
            cannotListen("macOS stopped Arpino's keyboard listener. Your keys work as usual.",
                         advice: hasGivenUp ? "Arpino stopped trying. Choose Resume Arpino to try again." : isTrying)
        case .systemSessionUnavailable:
            cannotListen("Your Mac slept, locked or switched users. Your keys work as usual.", advice: isTrying)
        case .runtimeHeartbeatStalled:
            cannotListen("Arpino stopped responding for a moment. Your keys work as usual.",
                         advice: hasGivenUp ? "Arpino stopped trying. Choose Resume Arpino to try again." : isTrying)
        case .pointerReleaseUnconfirmed:
            cannotListen("Arpino waits until macOS confirms that the button is up. Your keys go to the app in front.")
        }
    }

    private static func cannotListen(_ detail: String, advice: String? = nil) -> Self {
        Self("Arpino can't listen yet", detail, advice: advice)
    }

    private static let isTrying = "Arpino is trying to listen again."

    private static var onlySomeApps: Self {
        cannotListen("macOS lets Arpino control only some apps, and it needs all of them.", advice: permissionAdvice)
    }

    private static let permissionAdvice = "Choose Check Permissions… below. A small window then shows you the steps."

    private static func explaining(_ failure: MacQuitCoordinator.Failure) -> Self {
        let detail = switch failure {
        case .releaseIsLate: "Arpino couldn't confirm your keys and mouse were released, so it is still running."
        case .releaseFailed: "A mouse button may still be held, so Arpino is still running."
        }
        return Self("Arpino couldn't quit safely yet", detail,
                    advice: "Click once with the mouse, and then choose Quit Arpino to try again. "
                        + "If you turned off Arpino's permission in System Settings, turn it back on first.")
    }
}

extension ActivationShortcut {
    /// Why the shortcut does not open this mode. Nil if it does.
    func lockNotice(for mode: String) -> String? {
        guard locksTheScreen else { return nil }
        return "With this keyboard layout, \(label) locks your Mac, so it doesn't open \(mode). Choose another "
            + "shortcut in Settings → Shortcuts."
    }
}
