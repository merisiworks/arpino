import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@Suite("The menu")
struct MenuTests {
    /// How Arpino stands, and the menu down to Pause and Resume. A command stands in brackets, and in parentheses while
    /// it cannot be chosen.
    struct Situation: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let content: MenuContent
        let text: String

        init(_ name: String, _ state: ListeningState, _ text: String,
             change: (inout MenuContent) -> Void = { _ in }) {
            var content = MenuContent.example(state)
            change(&content)
            (testDescription, self.content, self.text) = (name, content, text)
        }
    }

    static let situations: [Situation] = [
        // MARK: Arpino works

        Situation("Launch", .launching, """
            Starting Arpino…
            Reading the settings file.
            -
            (Turn On Pointer Actions)
            (Pause Arpino ⌃⌥⌘P)
            """),
        Situation("macOS does not run the keyboard tap yet", .phase(.ready), """
            Starting Arpino…
            Your keys go to the app in front until Arpino is ready.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("Ready", .ready, """
            Arpino ready
            Press ⇧⌘Space for the grid · Press ⌃⇧⌘Space for Quick Mode
            -
            [Turn On Pointer Actions]
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("Ready with Pointer Actions, and other opening keys", .ready, """
            Arpino ready
            Press ⌃⌥7 for the grid · Tap Right Option for Free Mode
            -
            [Turn Off Pointer Actions]
            [Pause Arpino ⌃⌥⌘P]
            """) {
                $0.pointerActionsAreOn = true
                $0.shortcuts = ActivationShortcuts(
                    grid: .press(KeyChord(physicalKey: "7", modifiers: [.control, .option])), quickMode: nil,
                    freeMode: .tap(.oneOptionTap))
            },
        Situation("Another app has the Pause keys", .ready, """
            Arpino ready
            Press ⇧⌘Space for the grid · Press ⌃⇧⌘Space for Quick Mode
            -
            [Turn On Pointer Actions]
            [Pause Arpino]
              Another app has taken its keys, so they pause but don't resume. Choose other ones in Settings → Shortcuts.
            """) { ($0.pauseKeys, $0.pauseKeysAreTaken) = (nil, true) },
        Situation("A click was not made, and Arpino is ready again", .ready, """
            Nothing was clicked
            The control may have moved before the click.
            When the page is still, choose the control again.
            -
            [Turn On Pointer Actions]
            [Pause Arpino ⌃⌥⌘P]
            """) { $0.closingReason = .controlChanged },
        Situation("Someone types a password", .ready, """
            Arpino ready
            Press ⇧⌘Space for the grid · Press ⌃⇧⌘Space for Quick Mode
            \(MacSecureInputNotice.menuLine)
            -
            [Turn On Pointer Actions]
            [Pause Arpino ⌃⌥⌘P]
            """) { $0.secureTypingIsOn = true },
        Situation("The settings file has an error, and Pointer Actions was on at the last quit", .ready, """
            Arpino ready
            Press ⇧⌘Space for the grid · Press ⌃⇧⌘Space for Quick Mode
            The settings file is read-only.
            [Show Settings File in Finder]
            -
            [Turn On Pointer Actions]
              It comes back when Arpino can use your settings file. Until then, all keys have their defaults.
            [Pause Arpino ⌃⌥⌘P]
            """) {
                $0.settingsProblem = SettingsFileProblem.readOnly.sentence
                $0.savedChoiceWaits = true
            },
        Situation("A mode is open", .phase(.modeOpen, tapRuns: true), """
            Overlay open
            Press Escape to close it.
            -
            (Turn On Pointer Actions)
              Press Escape to close the overlay first.
            [Pause Arpino ⌃⌥⌘P]
            """),

        // MARK: Pause

        Situation("Pause", .phase(.paused), """
            Arpino paused
            Your keys work as usual. Arpino is not listening.
            -
            (Turn On Pointer Actions)
              Choose Resume Arpino first.
            [Resume Arpino ⌃⌥⌘P]
            """),
        Situation("Pause, and a button may be held", .phase(.paused, releaseIsUnconfirmed: true), """
            Arpino paused
            Your keys work as usual. Arpino is not listening.
            A mouse button may still be held. If this message stays, click once with the mouse, and then choose \
            Release Mouse Button & Pause.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Release Mouse Button & Pause ⌃⌥⌘P]
            """),
        Situation("Pause after a lock", .after(.systemSessionUnavailable, isPausedByPerson: true), """
            Arpino paused
            Your keys work as usual. Arpino is not listening.
            -
            [Turn Off Pointer Actions]
            [Resume Arpino ⌃⌥⌘P]
            """) { $0.pointerActionsAreOn = true },
        Situation("Pause without the permission",
                  .after(.permissionLost, missing: .noPermission, isPausedByPerson: true), """
            Arpino paused
            Your keys work as usual. Arpino is not listening.
            -
            (Turn On Pointer Actions)
              Choose Check Permissions… below first.
            [Resume Arpino ⌃⌥⌘P]
            """),

        // MARK: Arpino cannot listen

        Situation("No permission yet", .after(.noPermission, missing: .noPermission), """
            Arpino can't listen yet
            Arpino needs your permission in System Settings.
            Choose Check Permissions… below. A small window then shows you the steps.
            -
            (Turn On Pointer Actions)
              Choose Check Permissions… below first.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("Since macOS 27.3: the permission covers only some apps",
                  .after(.noPermission, missing: .noPermission), """
            Arpino can't listen yet
            macOS lets Arpino control only some apps, and it needs all of them.
            Choose Check Permissions… below. A small window then shows you the steps.
            -
            (Turn On Pointer Actions)
              Choose Check Permissions… below first.
            [Pause Arpino ⌃⌥⌘P]
            """) { $0.permission = .onlySomeApps },
        Situation("The permission is lost", .after(.permissionLost, missing: .noPermission), """
            Arpino can't listen yet
            Arpino lost its permission. Your keys work as usual.
            Choose Check Permissions… below. A small window then shows you the steps.
            -
            (Turn On Pointer Actions)
              Choose Check Permissions… below first.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("The permission is back", .after(.permissionLost), """
            Starting Arpino…
            Your keys go to the app in front until Arpino is ready.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("The permission is lost while a button may be held",
                  .after(.permissionLost, missing: .noPermission, releaseIsUnconfirmed: true), """
            Arpino can't listen yet
            Arpino lost its permission. Your keys work as usual.
            A mouse button may still be held. Choose Check Permissions… below. A small window then shows you the steps.
            -
            (Turn On Pointer Actions)
              Choose Check Permissions… below first.
            [Release Mouse Button & Pause ⌃⌥⌘P]
            """),
        Situation("No display", .after(.noDisplay, missing: .noDisplay), """
            Arpino can't listen yet
            Arpino found no active display.
            Connect a display or wake it. Arpino then listens again by itself.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("The Mac slept", .after(.systemSessionUnavailable), """
            Arpino can't listen yet
            Your Mac slept, locked or switched users. Your keys work as usual.
            Arpino is trying to listen again.
            -
            [Turn Off Pointer Actions]
            [Pause Arpino ⌃⌥⌘P]
            """) { $0.pointerActionsAreOn = true },
        Situation("The Mac slept, and no display is there", .after(.systemSessionUnavailable, missing: .noDisplay), """
            Arpino can't listen yet
            Arpino found no active display.
            Connect a display or wake it. Arpino then listens again by itself.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("macOS stopped the keyboard tap", .after(.tapFailure), """
            Arpino can't listen yet
            macOS stopped Arpino's keyboard listener. Your keys work as usual.
            Arpino is trying to listen again.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("macOS stopped the keyboard tap too often", .after(.tapFailure, hasGivenUp: true), """
            Arpino can't listen yet
            macOS stopped Arpino's keyboard listener. Your keys work as usual.
            Arpino stopped trying. Choose Resume Arpino to try again.
            -
            (Turn On Pointer Actions)
              Choose Resume Arpino first.
            [Resume Arpino ⌃⌥⌘P]
            """),
        Situation("A stall", .after(.runtimeHeartbeatStalled), """
            Arpino can't listen yet
            Arpino stopped responding for a moment. Your keys work as usual.
            Arpino is trying to listen again.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Pause Arpino ⌃⌥⌘P]
            """),
        Situation("One stall after the other", .after(.runtimeHeartbeatStalled, hasGivenUp: true), """
            Arpino can't listen yet
            Arpino stopped responding for a moment. Your keys work as usual.
            Arpino stopped trying. Choose Resume Arpino to try again.
            -
            (Turn On Pointer Actions)
              Choose Resume Arpino first.
            [Resume Arpino ⌃⌥⌘P]
            """),
        Situation("A mode closed, and its button may be held",
                  .after(.pointerReleaseUnconfirmed, releaseIsUnconfirmed: true, tapRuns: true), """
            Arpino can't listen yet
            Arpino waits until macOS confirms that the button is up. Your keys go to the app in front.
            A mouse button may still be held. If this message stays, click once with the mouse, and then choose \
            Release Mouse Button & Pause.
            -
            (Turn On Pointer Actions)
              Arpino isn't listening yet.
            [Release Mouse Button & Pause ⌃⌥⌘P]
            """),

        // MARK: Quit

        Situation("Quit", .phase(.quitting), """
            Quitting Arpino…
            Your keys work as usual.
            -
            (Turn On Pointer Actions)
            (Pause Arpino ⌃⌥⌘P)
            """),
        Situation("Arpino could not quit in time", .phase(.quitting), """
            Arpino couldn't quit safely yet
            Arpino couldn't confirm your keys and mouse were released, so it is still running.
            Click once with the mouse, and then choose Quit Arpino to try again. If you turned off Arpino's \
            permission in System Settings, turn it back on first.
            -
            (Turn On Pointer Actions)
            (Pause Arpino ⌃⌥⌘P)
            """) { $0.quitFailure = .releaseIsLate },
        Situation("Arpino could not quit with a button that may be held", .phase(.quitting), """
            Arpino couldn't quit safely yet
            A mouse button may still be held, so Arpino is still running.
            Click once with the mouse, and then choose Quit Arpino to try again. If you turned off Arpino's \
            permission in System Settings, turn it back on first.
            -
            (Turn On Pointer Actions)
            (Pause Arpino ⌃⌥⌘P)
            """) { $0.quitFailure = .releaseFailed },
    ]

    @Test("The menu says how Arpino stands and what to do, and offers the commands that work", arguments: situations)
    @MainActor
    func situation(_ situation: Situation) throws {
        let user = MenuUser(), content = situation.content
        user.menus.show(content)
        let sections = user.text(of: user.menus.statusMenu).split(separator: "-")
        try #require(sections.count == 4)
        #expect(sections[0] + ["-"] + sections[1] == situation.text.split(separator: "\n").map(String.init)[...])
        #expect(Array(sections[2]) == (content.permission == .granted ? [] : ["[Check Permissions…]"])
            + ["[Settings… ⌘,]", "[Getting Started…]", "[Arpino Help]"])
        #expect(Array(sections[3]) == ["[Quit Arpino ⌘Q]", AppVersionLine.text()])

        // The first lines and the advice fit the commands.
        let status = MenuStatus(content), item = content.listening.pauseItem
        #expect(content.listening.isListening
            == (["Arpino ready", "Overlay open"].contains(status.headline) || content.closingReason != nil))
        #expect(status.advice?.contains("Resume Arpino") != true || item == .resume)
        #expect(status.advice?.contains("Release Mouse Button") != true || item == .releaseAndPause)
    }

    // MARK: Choosing

    @Test("Each item hands its own command to the app")
    @MainActor
    func commands() throws {
        let user = MenuUser(), menu = user.menus.statusMenu
        var content = MenuContent.example(.ready)
        content.permission = .missing
        content.settingsProblem = "The settings file is read-only."
        user.menus.show(content)
        for (title, command): (String, AppMenus.Command) in [
            ("Show Settings File in Finder", .showSettingsFile), ("Turn On Pointer Actions", .turnOnPointerActions),
            ("Pause Arpino", .pause), ("Check Permissions…", .checkPermissions), ("Settings…", .openSettings),
            ("Getting Started…", .openGettingStarted), ("Arpino Help", .openUserGuide), ("Quit Arpino", .quit),
        ] {
            try user.choose(title, in: menu)
            #expect(user.chosen.last == command, "\(title)")
        }
        content = .example(.phase(.paused))
        content.pointerActionsAreOn = true
        user.menus.show(content)
        try user.choose("Turn Off Pointer Actions", in: menu)
        try user.choose("Resume Arpino", in: menu)
        #expect(user.chosen.suffix(2) == [.turnOffPointerActions, .resume])
    }

    @Test("A choice that arrives after the menu has changed still does what the person chose")
    @MainActor
    func lateChoice() throws {
        let user = MenuUser()
        user.menus.show(.example(.ready))
        let pause = try #require(user.menus.statusMenu.item(withTitle: "Pause Arpino"))
        user.menus.show(.example(.phase(.paused)))
        _ = (pause.target as AnyObject).perform(pause.action, with: pause)
        #expect(user.chosen == [.pause])
    }

    @Test("The app brings the menu up to date before it opens, and hears when it opens and closes")
    @MainActor
    func opening() {
        let user = MenuUser(), menu = user.menus.statusMenu
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(user.updates == 1 && user.openings.isEmpty)
        menu.delegate?.menuWillOpen?(menu)
        menu.delegate?.menuDidClose?(menu)
        #expect(user.updates == 1 && user.openings == [true, false])
    }

    @Test("In the open menu, the keys for Pause choose the item that shows them")
    @MainActor
    func pauseKeysInTheOpenMenu() throws {
        let user = MenuUser(), menu = user.menus.statusMenu
        func press(_ character: String, _ modifiers: NSEvent.ModifierFlags) throws -> Bool {
            user.menus.takesKey(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: 0)))
        }
        let pauseKeys: NSEvent.ModifierFlags = [.control, .option, .command]
        user.menus.show(.example(.ready))
        // While the menu is closed, the keyboard listener or a hot key of macOS takes them.
        #expect(try !press("p", pauseKeys))
        menu.delegate?.menuWillOpen?(menu)
        #expect(try press("p", pauseKeys))
        #expect(user.chosen == [.pause])
        user.menus.show(.example(.phase(.paused)))
        #expect(try press("p", pauseKeys))
        #expect(user.chosen == [.pause, .resume])

        // Everything else stays with AppKit.
        #expect(try !press("p", .control))
        #expect(try !press("k", pauseKeys))
        #expect(try !press("q", .command))
        menu.delegate?.menuDidClose?(menu)
        #expect(try !press("p", pauseKeys))
        #expect(user.chosen == [.pause, .resume])
    }

    @Test("A menu that another app closed at once is owed to the person, one time", arguments: [
        (open: 5, later: 20, isOwed: true), (open: 99, later: 499, isOwed: true),
        // The person closed the menu, or the other app became active for another reason.
        (open: 100, later: 0, isOwed: false), (open: 5, later: 500, isOwed: false),
    ])
    @MainActor
    func menuClosedByAnotherApp(open: Int, later: Int, isOwed: Bool) {
        let user = MenuUser(), menu = user.menus.statusMenu
        #expect(!user.menus.anotherAppClosedMenu())
        menu.delegate?.menuWillOpen?(menu)
        user.now += .milliseconds(open)
        menu.delegate?.menuDidClose?(menu)
        user.now += .milliseconds(later)
        #expect(user.menus.anotherAppClosedMenu() == isOwed)
        #expect(!user.menus.anotherAppClosedMenu())
    }

    @Test("AppKit knows each key that a person can choose for Pause")
    @MainActor
    func pauseKeys() {
        let characters = KeyNames.all.map(CommandItem.keyEquivalent(for:))
        #expect(characters.allSatisfy { $0.unicodeScalars.count == 1 })
        #expect(Set(characters).count == KeyNames.all.count)
        for (key, character) in [
            ("P", "p"), ("7", "7"), ("Semicolon", ";"), ("Space", " "), ("Return", "\r"), ("Delete", "\u{8}"),
            ("ArrowUp", "\u{F700}"), ("PageDown", "\u{F72D}"), ("F1", "\u{F704}"), ("F20", "\u{F717}"),
        ] {
            #expect(CommandItem.keyEquivalent(for: key) == character, "\(key)")
        }
    }

    // MARK: The main menu

    @Test("The main menu gives an open window its shortcuts")
    @MainActor
    func mainMenu() throws {
        let user = MenuUser()
        #expect(user.menus.mainMenu.items.map { $0.submenu?.title } == ["Arpino", "Edit"])
        let menu = try #require(user.menus.mainMenu.items.first?.submenu)
        #expect(user.text(of: menu) == ["[Settings… ⌘,]", "[Close Window ⌘W]", "[Quit Arpino ⌘Q]"])
        // No target, so the window with the focus gets it.
        let close = try #require(menu.item(withTitle: "Close Window"))
        #expect(close.target == nil && close.action == #selector(NSWindow.performClose(_:)))
        try user.choose("Settings…", in: menu)
        try user.choose("Quit Arpino", in: menu)
        #expect(user.chosen == [.openSettings, .quit])
    }

    @Test("The Settings window gets Undo and Redo from the Edit menu, and its text fields the other four")
    @MainActor
    func editMenu() throws {
        let user = MenuUser(), menu = try #require(user.menus.mainMenu.items.last?.submenu)
        #expect(user.text(of: menu) == [
            "[Undo ⌘Z]", "[Redo ⇧⌘Z]", "-", "[Cut ⌘X]", "[Copy ⌘C]", "[Paste ⌘V]", "[Select All ⌘A]",
        ])
        let items = menu.items.filter { !$0.isSeparatorItem }
        #expect(items.map { $0.action.map(NSStringFromSelector) } == [
            "undo:", "redo:", "cut:", "copy:", "paste:", "selectAll:",
        ])
        // No target, so the text field with the cursor or the window gets it.
        #expect(items.allSatisfy { $0.target == nil })
    }
}
