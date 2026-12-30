import ArpinoCore
import CoreGraphics
import Foundation

/// Everything that the Getting Started window shows: what is true now, what the person has done, and the words for it.
/// The view only draws it.
public struct GettingStartedState: Equatable {
    /// What the app knows at this moment.
    public struct Facts: Equatable {
        public var permission = MacPermission.missing
        public var listening = ListeningState.launching
        /// A Quit has ended with a button that may still be down, so Arpino goes on, but it no longer hears the keys.
        public var quitHasFailed = false
        public var secureTypingIsOn = false
        public var pointerActionsAreOn = false
        public var canTurnOnPointerActions = false
        /// Nil if another app has the pause shortcut.
        public var pauseKeys: String?
        /// Whether another version of the app has taken the place of the one that runs.
        public var appWasReplaced = false
        var appPath = Bundle.main.bundlePath
        var page = PermissionPage.current
        let shortcuts: ActivationShortcuts
        let clickKey: String
        /// What the keys of the shortcuts print. With another layout, an open window gets new words.
        let legend = KeyLegends.current

        public init(settings: ArpinoSettings) {
            shortcuts = settings.runtime.shortcuts
            clickKey = settings.runtime.actionKeys.name(of: .click)
        }

        /// macOS runs a downloaded app from a hidden, read-only place until the person moves it in Finder.
        var isTemporaryCopy: Bool { appPath.contains("/AppTranslocation/") }
    }

    enum Row: Int, CaseIterable { case permission = 1, grid, click }

    /// Who pressed the yellow button.
    enum Press {
        case arpino, mouse, other

        init(_ event: CGEvent?) {
            // The space bar while the button has the focus, and VoiceOver, press it without a click.
            guard let event, event.type == .leftMouseUp else {
                self = .other
                return
            }
            self = event.isFromArpino ? .arpino : .mouse
        }
    }

    /// A sentence, and the button that solves what it says.
    struct Line: Equatable {
        struct Button: Equatable {
            let title: String
            let command: AppMenus.Command
        }

        let text: String
        var button: Button?
    }

    var facts: Facts
    var hasOpenedGrid = false
    var lastPress: Press?

    // MARK: The rows

    func isDone(_ row: Row) -> Bool {
        switch row {
        case .permission: facts.permission == .granted
        case .grid: hasOpenedGrid
        case .click: lastPress == .arpino
        }
    }

    /// Nil when everything is done.
    var firstOpenRow: Row? { Row.allCases.first { !isDone($0) } }

    func title(of row: Row) -> String {
        switch row {
        case .permission: "Allow Arpino in System Settings"
        case .grid: openTheGrid
        case .click: "Click the yellow button"
        }
    }

    private var openTheGrid: String { facts.shortcuts.grid.instruction ?? "Open the grid" }

    /// What to do. If the keys cannot work now, the first open row says why instead.
    func line(of row: Row) -> Line {
        if row == firstOpenRow, row != .permission, let obstacle { return obstacle }
        switch row {
        case .permission:
            return Line(text: facts.permission == .onlySomeApps
                ? "macOS lets Arpino control only the apps that you chose. Arpino needs all of them, because your keys "
                    + "and the pointer belong to every app."
                : "Arpino hears the keys to know its shortcuts, reads the controls of the app in front, and moves and "
                    + "clicks the pointer. It stores none of this and has no network code.")
        case .grid:
            let result = "A grid covers the display with the pointer. Press Escape to close it."
            guard facts.shortcuts.grid.tap != nil else { return Line(text: result) }
            return Line(text: "\(result) Nothing opens? Tap faster, and press no other key with it. If your keyboard "
                + "doesn't have this key, choose another one in Settings → Shortcuts.")
        case .click:
            let hints = [
                lastPress == .mouse ? "That was the mouse." : lastPress == .other ? "That wasn't Arpino." : nil,
                facts.pointerActionsAreOn ? nil : "First turn on Pointer Actions.",
            ]
            let way = "\(openTheGrid), type a pair of grid keys over the yellow button, "
                + "then press \(facts.clickKey)."
            return Line(text: (hints.compactMap(\.self) + [way]).joined(separator: " "))
        }
    }

    /// What the person finds in System Settings.
    var aboutThePage: String {
        let steps = "A small window beside the page shows you the steps. The install guide has them too."
        if facts.permission == .onlySomeApps { return steps }
        if facts.page.buttons == nil { return "The switch is on the page \(facts.page.name)." }
        return "The page is \(facts.page.name). macOS warns there about everything that an app could do with this "
            + "permission. \(steps)"
    }

    static let aboutPointerActions = "Until this is on, Arpino only shows where a click would land. "
        + "It remembers your choice."

    // MARK: What is in the way

    /// Why the person should not go on with this copy of the app.
    var problemWithCopy: Line? {
        if facts.isTemporaryCopy {
            return Line(
                text: "Quit Arpino, move it to the Applications folder, and open it there. Until then, macOS runs it "
                    + "from a temporary place, and what you allow may not last.",
                button: Self.quit)
        }
        return facts.appWasReplaced ? Line(text: MacReplacedCopyNotice.line, button: Self.quit) : nil
    }

    private static let quit = Line.Button(title: "Quit Arpino", command: .quit)

    /// Why no key opens the grid now.
    private var obstacle: Line? {
        let listening = facts.listening
        if facts.quitHasFailed {
            return Line(text: "Arpino couldn't quit safely yet. Click once with the mouse, and then quit it again.",
                        button: Self.quit)
        }
        if listening.isListening {
            if facts.secureTypingIsOn {
                return Line(text: "Secure typing is on, so Arpino can't read keys. Leave the password field, or turn "
                    + "off Secure Keyboard Entry in Terminal. If this message stays, quit your password manager.")
            }
            return facts.shortcuts.grid.lockNotice(for: "the grid").map {
                Line(text: $0, button: .init(title: "Open Settings", command: .openSettings))
            }
        }
        return switch listening.pauseItem {
        case .resume:
            Line(text: listening.isPausedByPerson ? "Arpino is paused." : "Arpino isn't listening to the keys.",
                 button: .init(title: "Resume Arpino", command: .resume))
        case .releaseAndPause:
            Line(text: "A mouse button may still be held. If this message stays, click once with the mouse.",
                 button: .init(title: "Release Mouse Button & Pause", command: .pause))
        case .pause, .unavailable:
            Line(text: "Arpino isn't listening to the keys yet. It starts by itself in a moment.")
        }
    }

    // MARK: After the last row

    var ending: Line {
        if let obstacle { return obstacle }
        if facts.pointerActionsAreOn { return Line(text: "Arpino now works in every app.") }
        return Line(
            text: "Pointer Actions is off, so Arpino only shows where a click would land.",
            button: .init(title: "Turn On Pointer Actions", command: .turnOnPointerActions))
    }

    struct Shortcut: Equatable {
        let result: String
        let keys: String
    }

    /// Only what works.
    var shortcuts: [Shortcut] {
        let shortcuts = facts.shortcuts, grid = shortcuts.grid.instruction
        return [
            grid.map { Shortcut(result: "Grid on the display with the pointer", keys: $0) },
            grid.map { Shortcut(result: "Grid on the front window", keys: "\($0) again") },
            shortcuts.quickMode?.instruction.map { Shortcut(result: "Quick Mode: labels on the controls", keys: $0) },
            shortcuts.freeMode?.instruction.map { Shortcut(result: "Free Mode: steer the pointer", keys: $0) },
            Shortcut(result: "Pause or resume", keys: facts.pauseKeys.map { "Press \($0)" } ?? "Use Arpino's menu"),
        ].compactMap(\.self)
    }

    static let wayBack = "Arpino stays in the menu bar. To see this window again, choose Getting Started… there, or "
        + "open Arpino again. To have Arpino after each start of your Mac, turn on Open Arpino at login in Settings → "
        + "General."
}
