// Bind the shared Arpino runtime to Wayland, D-Bus and Linux input devices.
import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

let arpinoVersion = "0.3.1-linux"

func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
func complain(_ text: String) { FileHandle.standardError.write(Data(("arpino: " + text + "\n").utf8)) }

switch CommandLine.arguments.dropFirst().first {
case "--portal-peer" where CommandLine.arguments.count == 2: exit(arpino_portal_peer())
case nil: break
case "--at-login":
    guard CommandLine.arguments.count == 2, LinuxLoginItem.current().mayStartAtLogin else { exit(0) }
case "init", "check", "schema", "defaults":
    exit(configurationCommand(Array(CommandLine.arguments.dropFirst())))
case "--version" where CommandLine.arguments.count == 2:
    say("Arpino \(arpinoVersion)")
    exit(0)
case "--check":
    switch Array(CommandLine.arguments.dropFirst(2)) {
    case []: exit(runCheck(json: false))
    case ["--json"]: exit(runCheck(json: true))
    case ["--window"]: exit(showAccessWindow())
    default: complain("usage: arpino --check [--json | --window]"); exit(2)
    }
case "--watch-tap":
    guard geteuid() != 0, arpino_forbid_dumps() == 0 else {
        complain("this must not run as root, nor while memory dumps cannot be switched off")
        exit(1)
    }
    exit(runWatchTap())
default:
    say("""
        Usage: arpino [COMMAND]
          init          create a commented config.json if it does not exist
          defaults      print the Linux settings file with every default
          check [FILE]  validate settings without starting the listener
          schema        print the JSON Schema
          --version     print the installed version
          (nothing)     start Arpino
          --check       say whether Arpino can work here, without starting it
            --json      print a summary without device names or personal paths
            --window    open Check Permissions without starting the listener
          --watch-tap   for 10 seconds, show which device each key press comes from
                        and whether it was Right Ctrl; takes and changes nothing
        """)
    exit(["--help", "-h"].contains(CommandLine.arguments[1]) ? 0 : 2)
}

/// Started from the menu, there is no terminal to read.
func tell(_ title: String, _ text: String) {
    if isatty(STDERR_FILENO) == 0 { _ = arpino_notify(title, text) }
}

func fail(_ reason: String) -> Never {
    complain(reason)
    tell("Arpino cannot start", reason)
    exit(1)
}

// Arpino needs only the rights of the person at the keyboard.
guard geteuid() != 0 else { fail("Arpino does not run as root. Start it as yourself.") }

let signals = arpino_signal_open()  // before any thread exists
guard signals >= 0 else { fail("signals cannot be handled") }

guard let runtimeFolder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"] else {
    fail("XDG_RUNTIME_DIR is not set, so this is not a desktop session")
}
let instanceLock = arpino_lock_file(runtimeFolder + "/arpino.lock")
if instanceLock == -EWOULDBLOCK {
    if CommandLine.arguments.count == 1 {
        if arpino_reopen_guide() != 0 {
            say("Arpino is already running. Requested Getting Started.")
        } else {
            say("Arpino is already running. Check the system tray.")
            tell("Arpino is already running", "Quit it from the tray before starting a different copy.")
        }
    }
    exit(0)
}
guard instanceLock >= 0 else { fail("the lock file cannot be created") }

// The second process needs a readable /proc/<pid>/exe for the handover.
// Only the owner continues. Disable dumps before any keyboard is read.
guard arpino_forbid_dumps() == 0 else { fail("memory dumps cannot be switched off") }

/// The services need the assembly for their callbacks, and the assembly needs
/// the services. UI thread only.
final class Box: @unchecked Sendable {
    var assembly: LinuxAppAssembly?
    var resumeIsPossible = true
}
let box = Box()
let uiThread = LinuxUIThread()

let compositor: LinuxCompositor
let cursor: LinuxKWinCursor
let native: LinuxNativeApp
let bus = LinuxDesktopBus()
/// D-Bus objects are not for other threads; this carries them to the UI thread.
struct UIOnly<Value>: @unchecked Sendable { let value: Value }
let tray = UIOnly(value: bus)
let guide = LinuxGettingStarted(ui: uiThread) { tray.value.setGuideState($0) }
let preferencesRoot = LinuxConfigurationLocation.root(environment: ProcessInfo.processInfo.environment)
let guidance = LinuxGuidanceSettings.load(root: preferencesRoot)
bus.setGuidance(guidance)

do {
    compositor = try LinuxCompositor()
    cursor = try LinuxKWinCursor(
        onTrouble: { failing in uiThread.post { tray.value.set(.pointerUnknown, failing) } },
        onFrontAppChange: { target in uiThread.post { box.assembly?.frontAppChanged(target: target) } })
    let layoutSource = compositor
    let overlay = compositor.surfaces(on: uiThread)
    native = try makeLinuxAppServices(
        uiThread: uiThread, layout: { layoutSource.layout }, overlay: overlay,
        cursor: cursor, windowSource: cursor.windows, guidance: guidance,
        renderTray: { model in tray.value.render(model, resumeIsPossible: box.resumeIsPossible) },
        onEmergency: { box.assembly?.emergencyReleaseAndPause() },
        onHookStatus: { box.assembly?.hookStatusChanged($0) },
        onNote: { tray.value.set($0, $1) })
} catch {
    fail("cannot start: \(error)")
}

let pointerActions = LinuxPointerActionsStore(root: preferencesRoot)
let freeShortcut = LinuxFreeShortcutStore(root: preferencesRoot)
var services = native.services
let sendPointer = services.pointerDevice.send
services.pointerDevice.send = { record in
    guard sendPointer(record) else { return false }
    if record.flags & WindowsMouseInput.MOUSEEVENTF_LEFTUP != 0 {
        let time = nowNanoseconds()
        uiThread.post { guide.released(at: time) }
    }
    return true
}
services.directFreeModeEnabled = freeShortcut.savedOn
services.showFreeShortcut = { tray.value.setFreeShortcut($0, configured: box.assembly?.configuredFreeShortcut) }
services.pointerActions = WindowsPointerActionsPreference(
    savedOn: pointerActions.savedOn, save: { pointerActions.save($0) },
    show: { tray.value.setPointerActions($0) })
let loupe = LinuxLoupe(compositor: compositor)
loupe.onState = { tray.value.setLoupe($0) }
uiThread.add(loupe.source())
bus.onLoupeChoice = { start in
    uiThread.post {
        if !start { loupe.close() }
        else if box.assembly?.diagnostics.runtimePhase == .ready { loupe.choose() }
    }
}
let assembly = LinuxAppAssembly(
    services: services, targets: makeLinuxCoreTargets(native),
    focusTarget: { pixel in
        guard let layout = compositor.layout else { return nil }
        return cursor.windows.focusTarget(at: pixel, in: layout)
    },
    draw: { loupe.show($0, monitor: $1, commands: $2) },
    shown: {
        if $0 == nil { loupe.hide() }
        guide.preview(LinuxGuidePreview($0), layout: compositor.layout)
    },
    configureLoupe: { loupe.configure(zoom: $0, listening: $1) },
    closingNotice: { tray.value.setClosingNotice($0) },
    guidance: { tray.value.setGuidance($0) },
    connect: { [input = native.input] runtime, location in input.attachCore(runtime, location: location) })
box.assembly = assembly
let settingsWindow = LinuxSettingsWindow(.editor(native.input), ui: uiThread) { state in
    tray.value.setSettingsWindow(state)
    // A quick close may beat the directory watch. Decode the saved revision,
    // including the guidance sidecar only for layouts that still use it.
    if state == .closed || state == .failed { assembly.reloadConfiguration() }
    assembly.setInteractiveSettingsOpen(state == .open)
}
let permissionsWindow = LinuxSettingsWindow(.permissions, ui: uiThread) { tray.value.setPermissionsWindow($0) }
bus.onSettings = {
    guide.cancelOffer()
    uiThread.post { settingsWindow.show() }
}
bus.onCheckPermissions = {
    guide.cancelOffer()
    uiThread.post { permissionsWindow.show() }
}
bus.onGuide = {
    guide.cancelOffer()
    uiThread.post { if tray.value.isSessionUsable { guide.show(recordAt: preferencesRoot) } }
}
bus.onGuideUpdate = { status, actions in
    guide.update(status: status, actions: actions, keys: assembly.guideBindings,
                 availability: bus.guideAvailability(assembly.diagnostics))
}

compositor.onLayoutChange = {
    loupe.close()
    native.windows?.displaysChanged()
    assembly.displaysChanged()
}
// Like MacKeyboardLegendMonitor, install the first map before showing a
// grid. The same physical binding works through a layout change.
var keyboardGroup: UInt32 = 0
func refreshLegend() {
    if KeyLegends.install(compositor.legend(group: keyboardGroup)) {
        assembly.keyboardLegendChanged()
        settingsWindow.refreshLegend()
        bus.refreshMenu()
    }
}
compositor.onKeymapChange = refreshLegend
bus.onKeyboardLayoutChange = { keyboardGroup = $0; refreshLegend() }
refreshLegend()
// Whatever else has to be done then, Arpino stops acting first.
bus.onUnusable = {
    native.input.revokeOutput()
    loupe.close()
    guide.cancelOffer()
}
bus.whenOutputEnded = { done in
    let done = UIOnly(value: done)
    native.input.whenOutputEnded { uiThread.post { done.value() } }
}
bus.onEvent = { assembly.handle(systemEvent: $0) }
bus.onAppearanceChange = { assembly.systemAppearanceChanged() }
bus.onGuidanceChoice = { choice in
    uiThread.post {
        box.assembly?.setSelectionGuidanceMode(choice.mode, automaticMove: choice.automaticMove)
        tray.value.setGuidance(choice, saveFailed: !assembly.saveGuidanceChoice(choice))
    }
}
bus.onPointerActionsChoice = { enabled in
    uiThread.post { box.assembly?.setPointerActionsEnabled(enabled) }
}
bus.onFreeShortcutChoice = { enabled in
    uiThread.post {
        if box.assembly?.setDirectFreeModeEnabled(enabled) == true {
            tray.value.freeShortcutSaved(freeShortcut.save(enabled))
        }
    }
}
bus.onTrayChoice = { choice in
    // Pausing stops everything at once; Resume opens it again when listening
    // has started.
    if [.pauseOrResume, .emergencyRelease, .quit].contains(choice) { native.input.revokeOutput() }
    // After the menu's own message is answered.
    uiThread.post {
        box.assembly?.handle(trayCommand: choice)
        if choice == .pauseOrResume { tray.value.resumeByHand() }
    }
}

/// The compositor or the session bus is gone, so the session is ending.
func sessionLost() {
    native.input.releaseEverything()
    uiThread.quit(exitCode: 1)
}
uiThread.add(compositor.source(onLost: sessionLost))
// The loop processes sources in reverse order. Pending lock, shutdown and
// session changes are handled before a second launch can show anything.
let reopen = arpino_reopen_listen()
if reopen >= 0 {
    uiThread.add(LinuxUIThread.Source(
        wait: { ([(reopen, Int16(POLLIN))], .max) },
        process: {
            let requester = arpino_reopen_take(reopen)
            guard requester >= 0 else { return requester == -EAGAIN }
            defer { _ = Glibc.close(requester) }
            guard bus.isSessionUsable, !settingsWindow.isPresented, !permissionsWindow.isPresented,
                  let phase = assembly.diagnostics.runtimePhase, [.ready, .paused, .unavailable].contains(phase)
            else { return true }
            var accepted: UInt8 = 1
            if Glibc.send(requester, &accepted, 1, Int32(MSG_DONTWAIT | MSG_NOSIGNAL)) == 1 {
                guide.show(recordAt: preferencesRoot)
            }
            return true
        },
        onBroken: { _ = Glibc.close(reopen) }))
}
uiThread.add(LinuxUIThread.Source(
    wait: { ([(signals, Int16(POLLIN))], .max) },
    process: {
        if arpino_signal_take(signals) != 0 { assembly.beginTermination() }
        return true
    },
    onBroken: {}))

// Facts first, input second: the bus reports a locked screen to the lifecycle
// policy before the assembly may start listening. Without those facts a lock
// screen would go unnoticed, so then Arpino does not listen at all.
do {
    try bus.open()
    uiThread.add(bus.source(onLost: sessionLost))
    assembly.start()
    bus.preparePauseShortcut(root: preferencesRoot, route: native.input.pauseRoute) { assembly.pauseShortcut }
    // The accepted opening keys are known. A missing input permission is a
    // reason to offer help, while an autostart or locked session stays quiet.
    if CommandLine.arguments.count == 1, assembly.guideBindings != nil {
        guide.offerOnce(root: preferencesRoot) {
            guard tray.value.isSessionUsable, !settingsWindow.isPresented, !permissionsWindow.isPresented,
                  let phase = box.assembly?.diagnostics.runtimePhase else { return false }
            return phase == .ready || phase == .unavailable
        }
    }
} catch {
    fail("cannot follow the lock screen: \(error)")
}

/// The reload debounce: the logic says when to look again.
@Sendable func pollConfiguration() {
    let now = nowNanoseconds()
    if let next = assembly.poll(at: now) {
        native.services.schedule(next > now ? next - now : 0) { pollConfiguration() }
    }
}
let configurationWatch = assembly.configurationDirectory.flatMap { folder in
    LinuxConfigurationWatch(folder: folder) {
        let now = nowNanoseconds()
        if let deadline = assembly.configurationDirectoryChanged(at: now) {
            native.services.schedule(deadline > now ? deadline - now : 0) { pollConfiguration() }
        }
    }
}
if let configurationWatch { uiThread.add(configurationWatch.source()) }

let exitCode = uiThread.run()

// However the loop ended, nothing may keep the keyboard or a button.
assembly.ensureHookStopped(waitingForReleaseUpTo: 2)
native.input.releaseEverything()
loupe.close()
guide.close()
permissionsWindow.close()
settingsWindow.close()
_ = compositor.hide()
cursor.stop()
bus.close()
exit(exitCode)
