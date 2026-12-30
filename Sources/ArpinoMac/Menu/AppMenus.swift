import AppKit
import ArpinoCore

/// Arpino's two menus: the one in the menu bar, and the main menu of the app. macOS never shows the main menu of an app
/// without a Dock icon, but it takes shortcuts such as ⌘W from there while one of the app's windows has the focus.
///
/// This type owns the items, their words and their order. The app says what they show, and every choice goes back to
/// the app as a `Command`.
@MainActor
public final class AppMenus: NSObject, NSMenuDelegate {
    public enum Command: Equatable, Sendable {
        case turnOnPointerActions, turnOffPointerActions
        case pause, resume
        case checkPermissions, openSettings, showSettingsFile, openGettingStarted, openUserGuide
        case quit
    }

    public let statusMenu = NSMenu(title: "Arpino")
    public let mainMenu = NSMenu(title: "Main Menu")

    private let perform: (Command) -> Void
    private let update: () -> Void
    private let menuIsOpen: (Bool) -> Void
    private let now: () -> ContinuousClock.Instant
    private var isOpen = false {
        didSet { menuIsOpen(isOpen) }
    }
    private var openedAt: ContinuousClock.Instant?
    /// When the menu closed, if that was sooner than a person can do it.
    private var cutShortAt: ContinuousClock.Instant?

    private let headline = AppMenus.line()
    private let detail = AppMenus.line()
    private let advice = AppMenus.line()
    private let secureTyping = AppMenus.line(MacSecureInputNotice.menuLine)
    private let settingsProblem = AppMenus.line()
    private let showSettingsFile = CommandItem("Show Settings File in Finder", .showSettingsFile)
    private let turnOnPointerActions = CommandItem("Turn On Pointer Actions", .turnOnPointerActions)
    private let turnOffPointerActions = CommandItem("Turn Off Pointer Actions", .turnOffPointerActions)
    private let pointerActionsReason = AppMenus.line()
    private let pause = CommandItem("Pause Arpino", .pause)
    private let resume = CommandItem("Resume Arpino", .resume)
    private let pauseKeysReason = AppMenus.line()
    private let checkPermissions = CommandItem("Check Permissions…", .checkPermissions)

    /// - Parameters:
    ///   - perform: Does what the person chose.
    ///   - update: Calls `show(_:)` with the facts of now. It runs before the menu opens.
    ///   - menuIsOpen: Runs when the menu in the menu bar opens, and when it closes.
    public init(
        perform: @escaping (Command) -> Void, update: @escaping () -> Void,
        menuIsOpen: @escaping (Bool) -> Void = { _ in }, now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.perform = perform
        self.update = update
        self.menuIsOpen = menuIsOpen
        self.now = now
        super.init()
        buildStatusMenu()
        buildMainMenu()
    }

    private func buildStatusMenu() {
        for reason in [pointerActionsReason, pauseKeysReason] { reason.indentationLevel = 1 }
        statusMenu.delegate = self
        add([headline, detail, advice, secureTyping, settingsProblem, showSettingsFile,
             .separator(),
             turnOnPointerActions, turnOffPointerActions, pointerActionsReason,
             pause, resume, pauseKeysReason,
             .separator(),
             checkPermissions,
             CommandItem("Settings…", .openSettings, key: ","),
             CommandItem("Getting Started…", .openGettingStarted),
             CommandItem("Arpino Help", .openUserGuide),
             .separator(),
             CommandItem("Quit Arpino", .quit, key: "q"),
             // The version that a person can quote in a request for help.
             AppMenus.line(AppVersionLine.text())], to: statusMenu)
    }

    private func buildMainMenu() {
        let applicationMenu = NSMenu(title: "Arpino")
        add([CommandItem("Settings…", .openSettings, key: ","),
             // Goes to the window that has the focus. That window can refuse.
             NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
             CommandItem("Quit Arpino", .quit, key: "q")], to: applicationMenu)

        // For Settings. The window names the change that Undo takes back.
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: #selector(SettingsWindow.undo(_:)), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: #selector(SettingsWindow.redo(_:)), keyEquivalent: "z")
            .keyEquivalentModifierMask = [.shift, .command]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        for menu in [applicationMenu, editMenu] {
            mainMenu.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        }
    }

    private func add(_ items: [NSMenuItem], to menu: NSMenu) {
        menu.autoenablesItems = false
        for item in items {
            if item is CommandItem { item.target = self }
            menu.addItem(item)
        }
    }

    /// An item that only says something.
    private static func line(_ title: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: What the menu shows

    public func show(_ content: MenuContent) {
        let status = MenuStatus(content), pauseItem = content.listening.pauseItem
        for (line, words) in [
            (headline, status.headline), (detail, status.detail), (advice, status.advice),
            (settingsProblem, content.settingsProblem), (pointerActionsReason, content.pointerActionsReason),
            (pauseKeysReason, content.pauseKeysReason),
        ] {
            line.title = words ?? ""
            line.isHidden = words == nil
        }
        secureTyping.isHidden = !content.secureTypingIsOn
        showSettingsFile.isHidden = content.settingsProblem == nil

        turnOnPointerActions.isHidden = content.pointerActionsAreOn
        turnOnPointerActions.isEnabled = content.canTurnOnPointerActions
        turnOffPointerActions.isHidden = !content.pointerActionsAreOn

        pause.title = pauseItem == .releaseAndPause ? "Release Mouse Button & Pause" : "Pause Arpino"
        pause.isHidden = pauseItem == .resume
        pause.isEnabled = pauseItem != .unavailable
        resume.isHidden = pauseItem != .resume
        // AppKit gives a key also to a hidden item.
        for item in [pause, resume] { item.show(item.isHidden ? nil : content.pauseKeys) }

        checkPermissions.isHidden = content.permission == .granted
    }

    // MARK: Choosing and opening

    @objc fileprivate func choose(_ item: NSMenuItem) {
        guard let item = item as? CommandItem else { return }
        perform(item.command)
    }

    /// Gives a key with Control to the item that shows it, and then closes the menu. False if no item shows it.
    ///
    /// AppKit does this for all other keys. But it reads ⌃P as "one item up", also together with other modifiers, so
    /// ⌃⌥⌘P would never get to the Pause item.
    public func takesKey(_ event: NSEvent) -> Bool {
        guard isOpen, event.modifierFlags.contains(.control), statusMenu.performKeyEquivalent(with: event)
        else { return false }
        statusMenu.cancelTracking()
        return true
    }

    /// Another app has become the active one. True if this closed the menu that the person opened, once for each time.
    ///
    /// While one of Arpino's windows is in front, the menu bar belongs to another app. A click on Arpino's icon also
    /// activates that app. If macOS says so just after the menu has opened, AppKit closes the menu again.
    public func anotherAppClosedMenu() -> Bool {
        defer { cutShortAt = nil }
        return cutShortAt.map { $0.duration(to: now()) < .milliseconds(500) } ?? false
    }

    public func menuNeedsUpdate(_ menu: NSMenu) { update() }

    public func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        openedAt = now()
    }

    public func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        let closedAt = now()
        cutShortAt = openedAt.flatMap { $0.duration(to: closedAt) < .milliseconds(100) ? closedAt : nil }
    }
}

/// A menu item with one command for good. What a menu shows can change between a choice and its action. What an item
/// does cannot.
@MainActor
final class CommandItem: NSMenuItem {
    let command: AppMenus.Command

    init(_ title: String, _ command: AppMenus.Command, key: String = "") {
        self.command = command
        super.init(title: title, action: #selector(AppMenus.choose(_:)), keyEquivalent: key)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("Arpino makes its menus in code.")
    }

    /// Shows these keys beside the title. While the menu is open, they choose the item.
    func show(_ keys: KeyChord?) {
        // They are the same keys in every layout, so AppKit must not look for better ones.
        allowsAutomaticKeyEquivalentLocalization = false
        keyEquivalent = keys.map { Self.keyEquivalent(for: $0.physicalKey) } ?? ""
        keyEquivalentModifierMask = keys.map { Self.modifierFlags($0.modifiers) } ?? []
    }

    /// The character that AppKit knows a key by. Empty for a name that no key has.
    static func keyEquivalent(for key: String) -> String {
        let glyph = KeyLegends.current.glyph(forKey: key)
        if glyph.count == 1 { return glyph.lowercased() }
        let special = [
            "Space": Int(UnicodeScalar(" ").value), "Return": NSCarriageReturnCharacter, "Tab": NSTabCharacter,
            "Delete": NSBackspaceCharacter, "PageUp": NSPageUpFunctionKey, "PageDown": NSPageDownFunctionKey,
            "ArrowUp": NSUpArrowFunctionKey, "ArrowDown": NSDownArrowFunctionKey,
            "ArrowLeft": NSLeftArrowFunctionKey, "ArrowRight": NSRightArrowFunctionKey,
        ]
        let functionKey = key.hasPrefix("F") ? Int(key.dropFirst()).map { NSF1FunctionKey + $0 - 1 } : nil
        return (special[key] ?? functionKey).flatMap(UnicodeScalar.init).map(String.init) ?? ""
    }

    private static func modifierFlags(_ modifiers: Set<KeyModifier>) -> NSEvent.ModifierFlags {
        let flags: [KeyModifier: NSEvent.ModifierFlags] = [
            .control: .control, .option: .option, .shift: .shift, .command: .command,
        ]
        return NSEvent.ModifierFlags(modifiers.compactMap { flags[$0] })
    }
}
