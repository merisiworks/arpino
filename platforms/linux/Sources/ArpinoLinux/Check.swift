import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// `arpino --watch-tap`: ten seconds to press the tap key in.
func runWatchTap() -> Int32 {
    say("""
        For 10 seconds: tap Right Ctrl a few times, and nothing else.
        Arpino only listens now. It shows which device each key press comes from and
        whether it was Right Ctrl. It never shows or keeps which other key it was.
        """)
    let report = watchTaps(for: 10) { say("  " + $0) }
    say(report.conclusion)
    return report.taps.isEmpty || report.taps.contains { !$0.others.isEmpty } ? 1 : 0
}

/// Only these summaries cross into the permissions window. Terminal-only
/// device names, file paths, native errors and screen IDs stay out of JSON.
private struct AccessReport: Encodable {
    struct Check: Encodable {
        let title: String
        let ok: Bool
        let detail: String
    }
    let format = 1
    let version: String
    let savedPointerActions: Bool
    var desktopAccessibility: Bool?
    var checks: [Check] = []
    var ready: Bool { checks.allSatisfy(\.ok) }
}

/// `arpino --check` uses the same passive checks in the terminal and GUI.
/// It takes no keyboard, makes no device, draws nothing and moves nothing.
func runCheck(json: Bool) -> Int32 {
    let root = LinuxConfigurationLocation.root(environment: ProcessInfo.processInfo.environment)
    let saved = LinuxPointerActionsStore(root: root).savedOn
    var report = AccessReport(version: arpinoVersion, savedPointerActions: saved)
    func terminal(_ text: String) { if !json { say(text) } }
    func record(_ title: String, _ ok: Bool, _ detail: String, console: String? = nil) {
        report.checks.append(.init(title: title, ok: ok, detail: detail))
        terminal((ok ? "ok       " : "PROBLEM  ") + (console ?? detail))
    }

    let survey = surveyLinuxInput { terminal("         " + $0) }
    let keyboards = survey.devices.filter { $0.role == .keyboard }
    record("Keyboard and pointer access", survey.access.ready, survey.access.detail,
           console: survey.access.ready ? "Keyboards: " + keyboards.map(\.name).joined(separator: ", ") : nil)
    let mice = survey.devices.filter { $0.role == .pointer }
    terminal("         Watched during a tap: " + (mice.isEmpty ? "none" : mice.map(\.name).joined(separator: ", ")))
    for device in survey.devices where device.isHeld {
        terminal("         Something is held down on \(device.name). While it is, the grid does not open.")
    }
    let input = access("/dev/uinput", R_OK | W_OK) == 0
    record("Virtual input", input, input ? "Arpino can make its own mouse and keyboard (/dev/uinput)."
           : "Cannot use /dev/uinput. Check that uinput is available and your login has read and write access.")
    if !survey.access.ready || !input {
        terminal("         See Device access in the Arch Linux guide. Run Arpino as yourself, never with sudo.")
    }

    do {
        let compositor = try LinuxCompositor()
        if let layout = compositor.layout {
            let count = layout.entries.count
            let screens = layout.entries.map { entry in
                let rect = entry.monitor.monitorRect
                return "Screen \(entry.output.name): \(rect.width) x \(rect.height) at \(Int((entry.scale * 100).rounded()))%"
            }
            record("Wayland displays", true, count == 1 ? "One display is available." : "\(count) displays are available.",
                   console: screens.joined(separator: "\nok       "))
        } else {
            record("Wayland displays", false, "Check for overlapping displays or unsupported scaling in Display Configuration.")
        }
    } catch {
        record("Wayland displays", false, "Open Arpino in your local KDE Plasma Wayland session.",
               console: "Screen overlay: \(error)")
    }

    do {
        let cursor = try LinuxKWinCursor()
        let found = cursor.position(within: 1) != nil
        cursor.stop()
        record("Pointer position", found, found ? "KWin reports the pointer position."
               : "KWin did not report the pointer position. Check again after the desktop is ready.")
    } catch {
        record("Pointer position", false, "Check that KWin and your session bus are running.",
               console: "Pointer position: \(error)")
    }

    let bus = LinuxDesktopBus()
    do {
        try bus.open()
        let active = bus.isSessionUsable
        bus.close()
        record("Lock screen and sleep", true,
               active ? "Arpino can follow session changes." : "Session checks work. Listening waits for an active, unlocked desktop.",
               console: "Lock screen and sleep are followed (now \(active ? "unlocked" : "locked"))")
    } catch {
        record("Lock screen and sleep", false, "Arpino needs a local login with working lock and sleep notifications.",
               console: "Lock screen and sleep: \(error)")
    }

    let hasEditor = linuxProgramFolder().map { access($0 + "/arpino-settings", X_OK) == 0 } ?? false
    record("Desktop tools", hasEditor, hasEditor ? "Settings and Getting Started are present."
           : "Missing arpino-settings beside the program. Reinstall the complete package.")
    terminal(saved ? "         Saved Pointer Actions on. A new launch can move and click when ready."
                   : "         Saved Pointer Actions off. A new launch starts in preview.")
    if let data = loadPackagedLinuxDefault(),
       ConfigurationCompiler.compileCompleteDocument(
           ConfigurationDocument(data: data), requestedPlatform: .linux).normalizedConfiguration != nil {
        terminal("ok       Default settings are present")
        if let root, let paths = LinuxConfigurationLocation.paths(root: root) {
            // Load through the same guarded reader as the listener, without
            // writing its last-known-good copy or creating a settings folder.
            do {
                let store = try LinuxProfileStore(root: root, legacyDefault: data)
                let bytes = try store.read()
                let profile = try store.decode(bytes)
                if bytes == nil && profile.isLegacy {
                    record("Configuration", true, "Arpino will use its built-in settings with your saved button guidance.")
                } else if bytes == nil {
                    record("Configuration", true, "Arpino will use its built-in settings.",
                           console: "No layout at \(paths.configurationFile). Using built-in settings.")
                } else {
                    record("Configuration", true, "Your saved settings are valid.",
                           console: "Your settings are valid at \(paths.configurationFile)")
                }
            } catch {
                record("Configuration", false,
                       "Your settings are invalid or unreadable. A new launch keeps Pointer Actions off.")
            }
        } else {
            record("Configuration", false, "No absolute configuration folder is available.")
        }
    } else {
        record("Configuration", false, "The default settings file is missing or invalid. Reinstall the complete package.")
    }
    // Optional. The grid can still point anywhere without AT-SPI.
    let discovery = arpino_accessibility_enabled()
    if discovery >= 0 { report.desktopAccessibility = discovery != 0 }
    switch report.desktopAccessibility {
    case true: terminal("ok       Desktop accessibility is on. Apps choose which controls to expose.")
    case false: terminal("OPTIONAL Desktop accessibility is off. For Firefox, enable it in Getting Started or Settings → General.")
    case nil: terminal("OPTIONAL Desktop accessibility is unavailable. Check the AT-SPI service.")
    }
    if json {
        guard let data = try? JSONEncoder().encode(report) else { return 2 }
        say(String(decoding: data, as: UTF8.self))
    } else {
        say("         If the grid does not open: arpino --watch-tap shows whether Right Ctrl arrives once.")
        say(report.ready ? "Arpino can work here." : "Check the problems above before starting Arpino.")
    }
    return report.ready ? 0 : 1
}

/// Available even before the listener can start or create a tray item.
func showAccessWindow() -> Int32 {
    guard let folder = linuxProgramFolder() else { return 1 }
    let executable = folder + "/arpino-settings"
    let arguments = [strdup(executable), strdup("--permissions"), nil]
    defer { arguments.forEach { free($0) } }
    if arguments[0] != nil && arguments[1] != nil { _ = execv(executable, arguments) }
    complain("cannot open Check Permissions. Check the installation or run arpino --check.")
    return 1
}
