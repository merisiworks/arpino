import AppKit
import ArpinoCore
import ArpinoMac

// What the menu, its icon, Getting Started and the note near the pointer say.
extension AppDelegate {
    // MARK: What happened

    /// The statuses of the runtime arrive here one after the other, in the order in which they happened.
    func runtimeStatusArrived(_ status: RuntimeStatus) {
        MacLifecycleLog.record(status)
        sayWhyAModeClosed(status)
        // Settings that waited come first. The saved choice of Pointer Actions must not apply to other opening
        // shortcuts.
        takeNewSettings()
        listeningController?.lookAgain()
        listenerChanged()
    }

    /// macOS runs the keyboard tap, or it has stopped.
    func listenerChanged() {
        pointerActions.restoreSavedChoice()
        refreshMenu()
    }

    private func sayWhyAModeClosed(_ status: RuntimeStatus) {
        switch closingNotice.take(status, phase: runtime?.snapshot.phase) {
        case .show(let words): overlay.showPointerNotice(words, theme: theme(for: settings))
        case .hide: overlay.hidePointerNotice()
        case .keep: break
        }
    }

    // MARK: The menu

    func installMenus() {
        NSApplication.shared.mainMenu = menus.mainMenu
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.menu = menus.statusMenu
        menuBarIcon = item.button.map { MenuBarIcon(button: $0, mark: NSImage(named: "MenuBarIcon")) }
        statusItem = item
        refreshMenu()
    }

    /// Brings the menu, its icon and Getting Started up to date.
    func refreshMenu() {
        // Another copy that opens now must not hand over to one that is about to quit.
        MacSingleInstanceGuard.noteQuitting(isQuitting)
        let content = menuContent
        menus.show(content)
        menuBarIcon?.show(content)
        settingsWindow.showPauseKeys(areTaken: content.pauseKeysAreTaken)
        refreshGettingStarted()
    }

    private var menuContent: MenuContent {
        var content = MenuContent(listening, shortcuts: settings.runtime.shortcuts)
        content.permission = permissions.permission
        content.pointerActionsAreOn = pointerActions.areOn
        content.canTurnOnPointerActions = pointerActions.canTurnOn
        content.savedChoiceWaits = pointerActions.savedChoiceWaits
        content.pauseKeys = pauseKeys?.working
        content.pauseKeysAreTaken = pauseKeys?.areTaken == true
        content.secureTypingIsOn = MacSecureInputNotice.isActiveNow()
        content.closingReason = closingNotice.reason
        content.quitFailure = quitting?.failure
        content.settingsProblem = settingsStore.problem?.sentence
        return content
    }
}
