import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// Session facts and the tray icon, over D-Bus. UI thread only.
public final class LinuxDesktopBus {
    private var bus: OpaquePointer?
    private var facts = LinuxSessionFacts()
    private var trayItems: [WindowsTrayItemID] = []
    private var darkTrayInk = LinuxDesktopAppearance.current.darkTrayInk
    private var pointerActions: WindowsPointerActionsStatus?
    private static let enableActions: Int32 = 90
    private static let disableActions: Int32 = 91
    private static let enableGuidance: Int32 = 92
    private static let disableGuidance: Int32 = 93
    private static let enableAutomaticMove: Int32 = 94
    private static let disableAutomaticMove: Int32 = 95
    private var guidance: LinuxGuidanceSettings?
    private var guidanceSaveFailed = false
    private static let openSettings: Int32 = 96
    private static let enableFreeShortcut: Int32 = 97
    private static let disableFreeShortcut: Int32 = 98
    private static let openGuide: Int32 = 100
    private static let enablePauseShortcut: Int32 = 101
    private static let disablePauseShortcut: Int32 = 102
    private static let shareDisplay: Int32 = 104
    private static let stopSharing: Int32 = 105
    private var loupe = LinuxLoupeState.hidden
    public var onLoupeChoice: (Bool) -> Void = { _ in }

    public func setLoupe(_ state: LinuxLoupeState) {
        guard loupe != state else { return }
        loupe = state
        refreshMenu()
    }

    private static let checkPermissions: Int32 = 103
    private var pauseShortcut: LinuxPauseShortcut?
    private var mayTogglePause = false
    private var guide: LinuxGettingStarted.State = .closed
    public var onGuide: () -> Void = {}
    public var onGuideUpdate: (String, Bool) -> Void = { _, _ in }
    private var freeShortcut: WindowsFreeShortcutStatus?
    private var configuredFreeShortcut: String?
    private var freeShortcutSaveFailed = false
    public var onFreeShortcutChoice: (Bool) -> Void = { _ in }
    private var settings: LinuxSettingsWindow.State = .closed
    public var onSettings: () -> Void = {}
    private var permissions: LinuxSettingsWindow.State = .closed
    public var onCheckPermissions: () -> Void = {}

    /// The person cannot see the desktop, or it is not known whether they can.
    /// Comes before the event, and may come more than once.
    public var onUnusable: () -> Void = {}
    public var onEvent: (WindowsSystemEvent) -> Void = { _ in }
    public var onAppearanceChange: () -> Void = {}
    public var onKeyboardLayoutChange: (UInt32) -> Void = { _ in }
    public var onTrayChoice: (WindowsTrayItemID) -> Void = { _ in }
    public var onGuidanceChoice: (LinuxGuidanceSettings) -> Void = { _ in }
    public var onPointerActionsChoice: (Bool) -> Void = { _ in }
    /// Calls back on the UI thread once nothing Arpino had begun to send can
    /// come out any more. The machine may sleep only then.
    public var whenOutputEnded: (@escaping () -> Void) -> Void = { $0() }

    public init() {}

    deinit { if let bus { arpino_bus_close(bus) } }

    /// Connects, and reports the session's present state through `onEvent`
    /// before returning.
    public func open() throws {
        let handler: ArpinoFactHandler = { context, fact, value in
            Unmanaged<LinuxDesktopBus>.fromOpaque(context!).takeUnretainedValue().received(Int(fact), Int(value))
        }
        // Opening can report an already locked or sleeping session. That
        // callback may redraw the tray, so it must be free to read self.bus
        // while C still has exclusive access to the result pointer.
        var opened: OpaquePointer?
        try withReason { arpino_bus_open(&opened, handler, Unmanaged.passUnretained(self).toOpaque(), $0, $1) }
        bus = opened
        if facts.isAsleep { acknowledgeSleepWhenReady() }
    }

    public func close() {
        pauseShortcut = nil
        if let bus { arpino_bus_close(bus) }
        bus = nil
    }

    public var isSessionUsable: Bool { facts.isUsable }

    public func preparePauseShortcut(root: String?, route: LinuxPauseRoute, preferred: @escaping () -> InputChord?) {
        pauseShortcut = LinuxPauseShortcut(root: root, route: route, preferred: preferred)
        refreshMenu()
    }

    private func received(_ fact: Int, _ value: Int) {
        let events: [WindowsSystemEvent]
        switch fact {
        case Int(ARPINO_FACT_BLOCKED.rawValue): events = facts.block(.init(rawValue: value))
        case Int(ARPINO_FACT_AWAKE.rawValue): facts.awake(); events = []
        case Int(ARPINO_FACT_WHOLE_STATE.rawValue): events = facts.replace(with: .init(rawValue: value))
        case Int(ARPINO_FACT_SHUTTING_DOWN.rawValue): events = [.endSession]
        case Int(ARPINO_FACT_APPEARANCE_CHANGED.rawValue):
            let dark = LinuxDesktopAppearance.current.darkTrayInk
            if darkTrayInk != dark {
                darkTrayInk = dark
                refreshMenu()
            }
            onAppearanceChange()
            return
        case Int(ARPINO_FACT_KEYBOARD_LAYOUT.rawValue): onKeyboardLayoutChange(UInt32(value)); return
        case Int(ARPINO_FACT_TRAY_ITEM.rawValue):
            if value == Self.enableActions, pointerActions?.canEnable == true { onPointerActionsChoice(true) }
            if value == Self.disableActions { onPointerActionsChoice(false) }
            if value == Self.openSettings { onSettings(); return }
            if value == Self.checkPermissions {
                if facts.isUsable && permissions != .open { onCheckPermissions() }
                return
            }
            if value == Self.shareDisplay || value == Self.stopSharing {
                if value == Self.stopSharing || facts.isUsable { onLoupeChoice(value == Self.shareDisplay) }
                return
            }
            if value == Self.openGuide {
                if facts.isUsable { onGuide() }
                return
            }
            if value == Self.enablePauseShortcut || value == Self.disablePauseShortcut {
                if value == Self.disablePauseShortcut || (facts.isUsable && mayTogglePause) {
                    pauseShortcut?.choose(value == Self.enablePauseShortcut)
                    refreshMenu()
                }
                return
            }
            if value == Self.enableFreeShortcut || value == Self.disableFreeShortcut {
                if freeShortcut?.canChange == true { onFreeShortcutChoice(value == Self.enableFreeShortcut) }
                return
            }
            if settings != .open, settings != .opening, var choice = guidance {
                switch Int32(value) {
                case Self.enableGuidance: choice.enabled = true
                case Self.disableGuidance: choice.enabled = false
                case Self.enableAutomaticMove where choice.enabled: choice.automaticMove = true
                case Self.disableAutomaticMove where choice.enabled: choice.automaticMove = false
                default: break
                }
                if choice != guidance { onGuidanceChoice(choice) }
            }
            if trayItems.indices.contains(value - 1) { onTrayChoice(trayItems[value - 1]) }
            return
        default: return
        }
        if !facts.isUsable || events == [.endSession] { onUnusable() }
        events.forEach(onEvent)
        set(.sleepNotEnded, facts.isWaitingForWake)
        // Everything is let go by now, so the machine may sleep. Also when this
        // is no news, because it was not awake for long.
        if bus != nil, fact == Int(ARPINO_FACT_BLOCKED.rawValue), value & Int(ARPINO_BLOCKED_SLEEPING.rawValue) != 0 {
            acknowledgeSleepWhenReady()
        }
    }

    private func acknowledgeSleepWhenReady() {
        whenOutputEnded { [weak self] in
            // It may be awake again by then.
            if let self, let bus, facts.isAsleep { arpino_bus_sleep_ready(bus) }
        }
    }

    /// The person chose Resume. If all that is missing is the word that the
    /// machine is awake, this is it. Everything else is read again.
    public func resumeByHand() {
        guard let bus, facts.isWaitingForWake else { return }
        facts.awake()
        arpino_bus_read_again(bus)
        _ = arpino_bus_process(bus)
    }

    /// Handles what has arrived, for a caller without a UI loop. False when
    /// the connection is gone.
    public func processWaiting() -> Bool { bus.map { arpino_bus_process($0) >= 0 } ?? false }

    public func source(onLost: @escaping () -> Void) -> LinuxUIThread.Source {
        LinuxUIThread.Source(
            wait: { [self] in
                guard let bus else { return ([], .max) }
                var descriptors: [Int32] = [-1, -1], events: [Int32] = [0, 0], deadline = UInt64.max
                _ = arpino_bus_poll_info(bus, &descriptors, &events, &deadline)
                var all = zip(descriptors, events).map { ($0, Int16($1)) }
                pauseShortcut?.poll(&all, &deadline)
                return (all, deadline)
            },
            process: { [self] in
                guard let bus else { return true }
                guard arpino_bus_process(bus) >= 0 else { return false }
                if let pauseShortcut {
                    let before = pauseShortcut.state
                    let pressed = pauseShortcut.process()
                    if before != pauseShortcut.state { refreshMenu() }
                    if pressed, facts.isUsable, mayTogglePause { onTrayChoice(.pauseOrResume) }
                }
                return true
            },
            onBroken: onLost)
    }

    // MARK: Tray

    private var notes: Set<LinuxNote> = []
    private var shown: (model: WindowsTrayModel, resumeIsPossible: Bool)?

    public func set(_ note: LinuxNote, _ isOn: Bool) {
        guard notes.contains(note) != isOn else { return }
        if isOn { notes.insert(note) } else { notes.remove(note) }
        if let shown { render(shown.model, resumeIsPossible: shown.resumeIsPossible) }
    }

    public func setSettingsWindow(_ state: LinuxSettingsWindow.State) {
        settings = state
        refreshMenu()
    }

    public func setPermissionsWindow(_ state: LinuxSettingsWindow.State) {
        permissions = state
        refreshMenu()
    }

    public func setGuideState(_ state: LinuxGettingStarted.State) {
        guide = state
        refreshMenu()
    }

    public func guideAvailability(_ diagnostics: WindowsAssemblyDiagnostics) -> LinuxGuideAvailability {
        LinuxGuideAvailability(
            sessionUsable: facts.isUsable, editing: settings == .opening || settings == .open,
            paused: diagnostics.userPaused, listening: diagnostics.hookInstalled, notes: notes)
    }

    public func setFreeShortcut(_ status: WindowsFreeShortcutStatus, configured: String? = nil) {
        guard freeShortcut != status || configuredFreeShortcut != configured else { return }
        freeShortcut = status
        configuredFreeShortcut = configured
        refreshMenu()
    }

    public func freeShortcutSaved(_ saved: Bool) {
        freeShortcutSaveFailed = !saved
        refreshMenu()
    }

    public func refreshMenu() {
        if let shown { render(shown.model, resumeIsPossible: shown.resumeIsPossible) }
    }

    public func setGuidance(_ choice: LinuxGuidanceSettings, saveFailed: Bool = false) {
        guidance = choice
        guidanceSaveFailed = saveFailed
        if let shown { render(shown.model, resumeIsPossible: shown.resumeIsPossible) }
    }

    private var closingNotice: String?
    public func setClosingNotice(_ text: String?) {
        guard text != closingNotice else { return }
        closingNotice = text
        refreshMenu()
    }

    public func setPointerActions(_ status: WindowsPointerActionsStatus) {
        guard pointerActions != status else { return }
        pointerActions = status
        if let shown { render(shown.model, resumeIsPossible: shown.resumeIsPossible) }
    }

    public func render(_ model: WindowsTrayModel, resumeIsPossible: Bool = true) {
        shown = (model, resumeIsPossible)
        guard let bus else { return }
        var titles: [(id: Int32, title: String, enabled: Bool)] = []
        // Why Arpino is not working, as a line that cannot be chosen.
        var news = LinuxNote.allCases.filter(notes.contains).map(\.text)
        if loupe == .failed { news.append("Could not share that display. The regular grid is still available.") }
        if settings == .failed { news.append("Settings closed unexpectedly or could not start.") }
        if permissions == .failed { news.append("Check Permissions could not open. Try arpino --check in a terminal.") }
        if settings == .unavailable { news.append("Settings could not open. Restore listening and try again.") }
        if guide == .failed { news.append("Getting Started could not open or closed unexpectedly.") }
        if guidanceSaveFailed { news.append("Could not save button guidance for next launch.") }
        if freeShortcutSaveFailed { news.append("Could not save the Free Mode shortcut for next launch.") }
        if pauseShortcut?.state == .unavailable { news.append("Pause shortcut unavailable. Check KDE Shortcuts or use the tray.") }
        if pauseShortcut?.state == .missingEntry {
            news.append("KDE could not identify Arpino. Install its application menu entry to use a pause shortcut.")
        }
        if pauseShortcut?.saveFailed == true { news.append("Could not save the pause shortcut choice for next launch.") }
        if pointerActions?.saveFailed == true {
            news.append("Could not save Pointer Actions. The previous choice may return at next launch.")
        }
        if pointerActions?.emergencyLocked == true {
            news.append("Emergency release keeps Pointer Actions off until you restart Arpino.")
        }
        for problem in [model.problemLine ?? "", closingNotice ?? ""] + news where !problem.isEmpty {
            for line in Self.lines(of: problem, limit: 60) { titles.append((99, line, false)) }
            titles.append((0, "", false))
        }
        trayItems = []
        let editing = settings == .opening || settings == .open
        titles.append((Self.openGuide, guide == .open ? "Getting Started Open" : "Getting Started…",
                       guide != .open && facts.isUsable))
        titles.append((Self.openSettings, editing ? "Settings Open" : "Settings…", !editing))
        titles.append((Self.checkPermissions, permissions == .open ? "Check Permissions Open" : "Check Permissions…",
                       permissions != .open && facts.isUsable))
        titles.append((0, "", false))
        if let actions = pointerActions {
            if actions.enabled {
                titles.append((Self.disableActions, "Turn Off Pointer Actions", true))
            } else {
                titles.append((Self.enableActions, "Turn On Pointer Actions", !editing && actions.canEnable))
                if actions.savedOn || actions.saveFailed {
                    titles.append((Self.disableActions, "Keep Pointer Actions Off at Next Launch", true))
                }
            }
            titles.append((0, "", false))
        }
        switch loupe {
        case .hidden: break
        case .available, .failed:
            titles.append((Self.shareDisplay, "Share a Display for the Loupe…", facts.isUsable && !editing))
        case .choosing:
            titles.append((Self.stopSharing, "Cancel Display Sharing", true))
        case .sharing(let screen):
            titles.append((Self.stopSharing, "Stop Sharing " + screen + " for the Loupe", true))
        }
        if let guidance {
            if guidance.enabled {
                titles.append((Self.disableGuidance, "Turn Off Button Guidance", !editing))
                titles.append(guidance.automaticMove
                    ? (Self.disableAutomaticMove, "Stop Moving to Single Controls", !editing)
                    : (Self.enableAutomaticMove, "Move to Single Controls", !editing))
            } else {
                titles.append((Self.enableGuidance, "Turn On Button Guidance", !editing))
            }
            titles.append((0, "", false))
        }
        if let configuredFreeShortcut {
            titles.append((Self.enableFreeShortcut, "Free Mode Shortcut (\(configuredFreeShortcut) in Settings)", false))
        } else if let shortcut = freeShortcut {
            let keys = "Ctrl+Shift+" + KeyLegends.glyph(forKey: IdleInputPolicy.freeShortcut.physicalKey)
            let action = shortcut.enabled ? "Turn Off" : "Turn On"
            let label = shortcut.conflict ? "Free Mode Shortcut (\(keys) in use)" : "\(action) Free Mode Shortcut (\(keys))"
            titles.append((shortcut.enabled ? Self.disableFreeShortcut : Self.enableFreeShortcut,
                           label, !editing && shortcut.canChange))
        }
        mayTogglePause = !editing && resumeIsPossible && model.items.contains {
            if case .action(.pauseOrResume, _, let enabled, _) = $0 { return enabled }
            return false
        }
        if let shortcut = pauseShortcut {
            switch shortcut.state {
            case .off, .unavailable, .missingEntry:
                titles.append((Self.enablePauseShortcut, "Set Up Pause Shortcut…", mayTogglePause && facts.isUsable))
                if shortcut.saved {
                    titles.append((Self.disablePauseShortcut, "Keep Pause Shortcut Off at Next Launch", true))
                }
            case .requesting:
                titles.append((Self.disablePauseShortcut, "Cancel Pause Shortcut Setup", true))
            case .active(let keys):
                titles.append((Self.disablePauseShortcut, "Turn Off Pause Shortcut (\(keys))", true))
            }
        }
        if freeShortcut != nil || pauseShortcut != nil { titles.append((0, "", false)) }
        for item in model.items {
            switch item {
            case .separator: titles.append((0, "", false))
            case .action(let id, let title, let isEnabled, _):
                trayItems.append(id)
                titles.append((
                    Int32(trayItems.count), title,
                    isEnabled && ((!editing && resumeIsPossible) || id != .pauseOrResume)))
            }
        }
        // Like the Mac menu bar, keep the hand visible even when the dots dim.
        // Opening Settings temporarily gives the editor the keyboard. Keep
        // the live mark while it is the only reason a ready listener is idle,
        // so closing the editor never silently changes a preview into clicks.
        let editingReady = editing && model.icon == .ready && facts.isUsable
        let solidDots = pointerActions.map { $0.enabled && ($0.listening || editingReady) } ?? false
        let attention = switch model.icon {
        case .ready: !news.isEmpty
        case .paused: notes.contains(.outputPending)
        case .attention: true
        }
        let strings = titles.map { strdup($0.title) }
        defer { strings.forEach { free($0) } }
        let items = zip(titles, strings).map {
            ArpinoTrayItem(id: $0.id, title: UnsafePointer($1), enabled: $0.enabled ? 1 : 0)
        }
        let suffix = pointerActions.map { $0.enabled ? " · Pointer Actions on" : " · Pointer Actions off" } ?? ""
        let icon = ArpinoTrayIcon(darkInk: darkTrayInk ? 1 : 0, solidDots: solidDots ? 1 : 0,
                                  attention: attention ? 1 : 0)
        _ = arpino_tray_set(bus, model.tooltip + suffix, icon, items, Int32(items.count))
        if guide == .open {
            let message = editing ? "Close Settings to try the grid." : news.first ?? model.problemLine ?? closingNotice ?? model.statusLine
            onGuideUpdate(message, pointerActions?.enabled == true)
        }
    }

    /// A menu line does not wrap, so a long sentence becomes several.
    static func lines(of text: String, limit: Int) -> [String] {
        var lines = [""]
        for word in text.split(separator: " ") {
            if lines[lines.count - 1].isEmpty { lines[lines.count - 1] = String(word) }
            else if lines[lines.count - 1].count + word.count < limit { lines[lines.count - 1] += " " + word }
            else if lines.count == 5 { lines[4] += "…"; break }
            else { lines.append(String(word)) }
        }
        return lines
    }
}
