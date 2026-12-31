import ArpinoLinuxLogic
import CArpinoLinux
import Glibc
import MerisiCore

/// The portal owns the shortcut, including remapping in System Settings.
/// Arpino listens to one action on its own session, even when paused. Only
/// an explicit tray choice can open the desktop's shortcut chooser.
final class LinuxPauseShortcut {
    enum State: Equatable {
        case off, requesting, active(String), missingEntry, unavailable
    }

    private let store: LinuxPauseShortcutStore
    private let preferred: () -> InputChord?
    private let route: LinuxPauseRoute
    private var portal: OpaquePointer?
    private(set) var state: State = .off {
        didSet {
            guard state != oldValue else { return }
            if case .active(let keys) = state { route.update(assignment: keys) }
            else { route.update(assignment: nil) }
        }
    }
    private(set) var saved: Bool
    private(set) var saveFailed = false

    init(root: String?, route: LinuxPauseRoute, preferred: @escaping () -> InputChord?) {
        store = LinuxPauseShortcutStore(root: root)
        self.route = route
        self.preferred = preferred
        saved = store.savedOn
        if saved { connect(arpino_pause_open(nil)) }
    }

    deinit {
        route.update(assignment: nil)
        arpino_pause_close(portal)
    }

    func choose(_ enabled: Bool) {
        if !enabled {
            disconnect(.off)
            remember(false)
        } else if portal == nil {
            guard let chord = preferred(), let trigger = LinuxPauseShortcutStore.preferredTrigger(chord)
            else { state = .unavailable; return }
            connect(arpino_pause_open(trigger))
        }
    }

    private func connect(_ connection: OpaquePointer?) {
        portal = connection
        state = portal == nil ? .unavailable : .requesting
    }

    private func disconnect(_ next: State) {
        arpino_pause_close(portal)
        portal = nil
        state = next
    }

    private func remember(_ enabled: Bool) {
        saveFailed = enabled != saved && !store.save(enabled)
        if !saveFailed { saved = enabled }
    }

    func poll(_ descriptors: inout [(Int32, Int16)], _ deadline: inout UInt64) {
        guard let portal else { return }
        var fd: Int32 = -1, events: Int32 = 0, next = UInt64.max
        guard arpino_pause_poll_info(portal, &fd, &events, &next) == 0 else {
            deadline = 0
            return
        }
        descriptors.append((fd, Int16(events)))
        deadline = min(deadline, next)
    }

    /// Process a whole round after all lock and session events. A broken
    /// portal only disables this shortcut. The tray must stay usable.
    func process() -> Bool {
        guard let portal else { return false }
        var label: UnsafePointer<CChar>?
        let result = arpino_pause_process(portal, &label)
        guard result >= 0 else {
            if result == -ENODEV { disconnect(.missingEntry) }
            else { disconnect(result == -ECANCELED && !saved ? .off : .unavailable) }
            return false
        }
        guard let label, label.pointee != 0 else { return false }
        if state == .requesting { remember(true) }
        state = .active(String(cString: label))
        return result == 1
    }
}
