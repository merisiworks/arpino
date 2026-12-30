import AppKit
import ArpinoCore
import ArpinoMac

/// Makes the parts of the app, connects them, and passes on what macOS and the person ask for.
///
/// The parts are in `ArpinoCore` and `ArpinoMac`, where tests can reach them, so this class decides as little as
/// possible. Each extension has one subject:
///
/// - `+Launch` makes the parts, in the order that input safety needs.
/// - `+Environment` tells the runtime what it works with: the displays, the settings and what macOS allows.
/// - `+Settings` takes a changed settings file into use.
/// - `+Permissions` helps the person to turn the macOS permission on.
/// - `+GettingStarted` fills the window of that name.
/// - `+Status` keeps the menu and its icon up to date.
/// - `+Commands` carries out the commands of the menu.
/// - `+Quitting` lets go of everything before the app ends.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // MARK: The core

    let permissions: MacPermissionCenter
    let kernel: SafetyKernel
    let overlay = LiveOverlayPresenter()
    var runtime: AppRuntime?
    /// Hears the keys, and opens the modes.
    var listener: MacActivationTap?

    /// Real clicks go through this switch. Only `pointerActions` turns it on.
    let pointerActionsSwitch: MacPointerActionsSwitch
    lazy var pointerActions = PointerActionsController(
        output: pointerActionsSwitch,
        app: .init(
            situation: { [unowned self] in pointerActionsSituation },
            applyEnvironment: { [unowned self] in runtime?.replaceEnvironment(currentEnvironment()) == true },
            whileSessionIsSafe: { [unowned self] work in _ = loginSession?.performIfSessionSafe(work) }))

    // MARK: What stops the listener, and starts it again

    var watchdog: MacRuntimeSafetyWatchdog?
    var secureInputGuard: MacSecureInputSessionGuard?
    var loginSession: MacRuntimeLifecycleSafetyMonitor?
    /// Every start and every Pause goes through this.
    var listeningController: ListeningController?
    var listening: ListeningState { listeningController?.state ?? .launching }

    // MARK: The environment

    let displays = LiveDisplays()
    let frontAppChanges: FrontAppChanges
    var capabilityGeneration: UInt64 = 1

    // MARK: Settings

    let settingsStore = SettingsStore(file: .own)
    /// The settings that the runtime works with, and their number. New ones wait until no mode is open.
    var settings = ArpinoSettings.defaults
    var settingsGeneration: UInt64 = 1
    lazy var settingsWindow = SettingsWindowController(store: settingsStore) { [unowned self] isRecording in
        // The key press belongs to the window, also if it would open a mode or pause Arpino.
        runtime?.setKeyRecording(isRecording)
        pauseKeys?.keyIsRecorded = isRecording
    }
    var pauseKeys: PauseKeys?
    /// The keys on screen have the names that this keyboard layout gives them.
    var keyboardLayoutMonitor: MacKeyboardLegendMonitor?

    // MARK: Permissions

    let permissionHelp = PermissionHelp()

    // MARK: Getting Started

    lazy var gettingStarted = GettingStartedWindow(
        facts: { [unowned self] in gettingStartedFacts },
        perform: { [unowned self] in perform($0) })
    /// The version that runs. It stays the same when another copy is installed over this one.
    let runningVersion = MacSingleInstanceGuard.Build(infoDictionary: Bundle.main.infoDictionary)

    // MARK: The menu

    lazy var menus = AppMenus(
        perform: { [unowned self] in perform($0) },
        update: { [unowned self] in refreshMenu() },
        menuIsOpen: { [unowned self] in pauseKeys?.menuIsOpen = $0 })
    var statusItem: NSStatusItem?
    var menuBarIcon: MenuBarIcon?
    var closingNotice = ClosingNotice()

    // MARK: The app

    var quitting: MacQuitCoordinator?
    var terminationSignals: MacTerminationSignals?
    var isQuitting: Bool { quitting?.isQuitting == true }

    override init() {
        let permissions = MacPermissionCenter(), pointerActionsSwitch = MacPointerActionsSwitch()
        let frontAppChanges = FrontAppChanges()
        self.permissions = permissions
        self.pointerActionsSwitch = pointerActionsSwitch
        self.frontAppChanges = frontAppChanges
        kernel = MacSafetyKernelFactory.make(
            permissionCenter: permissions, pointerActionsSwitch: pointerActionsSwitch,
            frontAppChanges: frontAppChanges)
        super.init()
    }

    // MARK: What macOS asks for

    func applicationDidFinishLaunching(_ notification: Notification) { launch() }

    /// The person may come back from System Settings, so the permission is checked at once.
    func applicationDidBecomeActive(_ notification: Notification) { permissions.checkPermissionsSoon() }

    /// While one of Arpino's windows is in front, macOS can close the menu that a click on the icon has just opened.
    /// Then the menu opens again.
    func applicationDidResignActive(_ notification: Notification) {
        guard menus.anotherAppClosedMenu() else { return }
        // Not on the main queue. It would stand still for as long as the menu is open.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated { self?.statusItem?.button?.performClick(nil) }
        }
    }

    /// Someone opened the app that already runs. Getting Started shows the status and the main commands, also to a
    /// person who cannot see the menu bar icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !isQuitting { showGettingStarted() }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { prepareToQuit() }

    func applicationWillTerminate(_ notification: Notification) { stopEverything() }

    /// Runs `work` on the main thread, `delay` seconds from now.
    static func later(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
}
