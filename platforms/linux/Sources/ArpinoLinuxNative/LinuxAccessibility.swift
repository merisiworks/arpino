import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import CSystemATSPITypes
import Glibc
import MerisiCore

/// A fresh, synchronous AT-SPI connection used only by LinuxControlReader.
/// The reader serializes requests. No global application cache or listener
/// survives a Quick session.
final class LinuxAccessibility: LinuxButtonNaming, @unchecked Sendable {
    private let connection: OpaquePointer
    let isGecko: Bool

    init?(pid: Int32, deadline: UInt64) {
        guard let opened = arpino_accessible_open(pid, deadline) else { return nil }
        connection = opened
        isGecko = arpino_accessible_is_gecko(opened) != 0
    }

    deinit { arpino_accessible_close(connection) }
    func setDeadline(_ deadline: UInt64) { arpino_accessible_deadline(connection, deadline) }

    func children(of path: String?, limit: Int) throws -> [String] {
        final class Paths { var values = [String]() }
        let paths = Paths()
        let count = arpino_accessible_children(connection, path, Int32(limit), { context, name in
            guard let context, let name else { return }
            Unmanaged<Paths>.fromOpaque(context).takeUnretainedValue().values.append(String(cString: name))
        }, Unmanaged.passUnretained(paths).toOpaque())
        guard count == paths.values.count else {
            throw count == -E2BIG ? LinuxControlReadError.overflow : LinuxControlReadError.incomplete
        }
        return paths.values
    }

    func facts(_ path: String) throws -> LinuxAccessibleFacts {
        var role: UInt32 = 0, states: UInt64 = 0
        guard arpino_accessible_facts(connection, path, &role, &states) == 0
        else { throw LinuxControlReadError.incomplete }
        func has(_ flag: AtspiStateType) -> Bool { states & (UInt64(1) << flag.rawValue) != 0 }
        let kind: LinuxAccessibleFacts.Kind
        switch AtspiRole(rawValue: role) {
        case ATSPI_ROLE_FRAME, ATSPI_ROLE_WINDOW, ATSPI_ROLE_DIALOG: kind = .window
        case ATSPI_ROLE_BUTTON, ATSPI_ROLE_TOGGLE_BUTTON: kind = .control(.button)
        case ATSPI_ROLE_CHECK_BOX, ATSPI_ROLE_SWITCH: kind = .control(.checkBox)
        case ATSPI_ROLE_RADIO_BUTTON: kind = .control(.radioButton)
        case ATSPI_ROLE_COMBO_BOX: kind = .control(.popUpButton)
        case ATSPI_ROLE_PUSH_BUTTON_MENU: kind = .control(.menuButton)
        case ATSPI_ROLE_LINK: kind = .control(.link)
        case ATSPI_ROLE_LIST_ITEM, ATSPI_ROLE_TREE_ITEM, ATSPI_ROLE_TABLE_ROW, ATSPI_ROLE_TABLE_CELL:
            // GTK 4 reports SELECTABLE and FOCUSABLE on both active and
            // disabled rows. SENSITIVE distinguishes the two. Qt also reports
            // ENABLED. Never infer that a row works from focusability alone.
            let plain = has(ATSPI_STATE_SELECTABLE) && has(ATSPI_STATE_SENSITIVE)
                && (has(ATSPI_STATE_ENABLED) || has(ATSPI_STATE_FOCUSABLE))
                && !has(ATSPI_STATE_EDITABLE) && !has(ATSPI_STATE_CHECKABLE)
                && !has(ATSPI_STATE_EXPANDABLE) && !has(ATSPI_STATE_HAS_POPUP)
            kind = plain ? .control(.selectableItem) : .container
        case ATSPI_ROLE_ENTRY, ATSPI_ROLE_TEXT:
            kind = has(ATSPI_STATE_EDITABLE) && has(ATSPI_STATE_FOCUSABLE) ? .control(.textField) : .ignore
        case ATSPI_ROLE_PASSWORD_TEXT, ATSPI_ROLE_TERMINAL: kind = .protectedInput
        case ATSPI_ROLE_LABEL, ATSPI_ROLE_IMAGE:
            kind = has(ATSPI_STATE_FOCUSABLE) || has(ATSPI_STATE_EDITABLE) ? .ignore : .decoration
        case ATSPI_ROLE_SEPARATOR: kind = .ignore
        default: kind = .container
        }
        // On Wayland, Gecko often omits SHOWING below the window. In
        // that case require OPAQUE too. Even a CSS opacity-zero link can
        // report VISIBLE and accept hits. Never relax the window check.
        let showing = has(ATSPI_STATE_SHOWING) || (isGecko && kind != .window && has(ATSPI_STATE_OPAQUE))
        var visible = has(ATSPI_STATE_VISIBLE) && showing && !has(ATSPI_STATE_DEFUNCT)
        if isGecko && visible && role == ATSPI_ROLE_INTERNAL_FRAME.rawValue {
            // A zero-size iframe may still contain links with nonempty
            // bounds. Do not request its document or expose those links.
            visible = try !isUnrendered(bounds(path))
        }
        return LinuxAccessibleFacts(
            kind: kind, nativeRole: role, active: has(ATSPI_STATE_ACTIVE),
            visible: visible,
            sensitive: has(ATSPI_STATE_SENSITIVE))
    }

    func buttonName(_ path: String, nativeRole: UInt32) throws -> String? {
        var bytes = [CChar](repeating: 0, count: 4 * QuickModeSearch.maximumNameLength + 1)
        let result = arpino_accessible_button_name(connection, path, nativeRole, &bytes, bytes.count)
        guard result >= 0 else { throw LinuxControlReadError.unavailable }
        guard result == 1 else { return nil }
        return bytes.withUnsafeBufferPointer { String(validatingCString: $0.baseAddress!) }
    }

    func bounds(_ path: String) throws -> DesktopRect {
        var b = [Int32](repeating: 0, count: 4)
        guard arpino_accessible_bounds(connection, path, &b) == 0 else { throw LinuxControlReadError.incomplete }
        return DesktopRect(x: Double(b[0]), y: Double(b[1]), width: Double(b[2]), height: Double(b[3]))
    }

    func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) throws -> Bool {
        guard let x = Int32(exactly: point.x), let y = Int32(exactly: point.y) else { return false }
        let result = arpino_accessible_hit(connection, window, control, x, y, role == .selectableItem ? 1 : 0)
        guard result >= 0 else { throw LinuxControlReadError.incomplete }
        return result == 1
    }
}

public func makeLinuxQuickModeProvider(windows: LinuxWindowProvider,
                                      supportsExtendedSelection: Bool = false) -> LinuxQuickModeProvider {
    LinuxQuickModeProvider(windows: windows, now: { nowNanoseconds() },
                           supportsExtendedSelection: supportsExtendedSelection,
                           connect: { LinuxAccessibility(pid: $0, deadline: $1) })
}

public func makeLinuxGuidedTargetProvider(windows: LinuxWindowProvider) -> LinuxGuidedTargetProvider {
    LinuxGuidedTargetProvider(windows: windows, now: { nowNanoseconds() },
                              connect: { LinuxAccessibility(pid: $0, deadline: $1) })
}

public func makeLinuxCoreTargets(_ app: LinuxNativeApp) -> LinuxCoreTargets {
    makeLinuxCoreTargets(windows: app.windows, monitors: app.services.monitors, now: app.services.nowNanoseconds)
}

package func makeLinuxCoreTargets(windows: LinuxWindowProvider?, monitors: @escaping @Sendable () -> [WindowsMonitorRecord],
                                  now: @escaping @Sendable () -> UInt64) -> LinuxCoreTargets {
    LinuxCoreTargets(windows: windows, monitors: monitors, now: now,
                     connect: { LinuxAccessibility(pid: $0, deadline: $1) })
}
