/// A passive check should agree with the listener about which unreadable
/// devices prevent it from safely recognizing a tap. No names or paths
/// belong in the report sent to the permissions window.
public struct LinuxInputReadiness: Sendable {
    public let listed: Bool
    public private(set) var keyboards = 0
    public private(set) var pointers = 0
    public private(set) var missing = 0
    public private(set) var held = false

    public init(listed: Bool) { self.listed = listed }

    public mutating func observe(role: LinuxDeviceRole?, held: Bool?) {
        guard let role else { missing += 1; return }
        guard role != .ignored else { return }
        guard let held else {
            if role.isEssential { missing += 1 }
            return
        }
        if role == .keyboard { keyboards += 1 }
        if role == .pointer { pointers += 1 }
        if held { self.held = true }
    }

    public var ready: Bool { listed && keyboards > 0 && missing == 0 }

    /// Terminal only. Only report a canonical kernel node for an essential
    /// device. In particular, never copy a name supplied by a USB device.
    public static func blockedDevice(node: String, role: LinuxDeviceRole) -> String? {
        guard role.isEssential, let number = UInt32(node.dropFirst(5)),
              node == "event\(number)" else { return nil }
        let kind = role == .keyboard ? "keyboard" : "pointing device"
        return "Read access needed for \(kind) at /dev/input/\(node)"
    }

    public var detail: String {
        if !listed { return "Cannot list input devices. Check access to /dev/input for your desktop login." }
        if missing > 0 {
            return "Cannot read every required device in /dev/input. Run arpino --check in a terminal to see which devices need permission."
        }
        if keyboards == 0 {
            return "No supported keyboard is readable. Connect a keyboard and check your access to /dev/input."
        }
        let keyboardCount = keyboards == 1 ? "1 keyboard" : "\(keyboards) keyboards"
        let pointerCount = pointers == 1 ? "1 pointing device" : "\(pointers) pointing devices"
        let release = held ? " Release held keys and buttons before tapping." : ""
        return "Can read \(keyboardCount) and \(pointerCount)." + release
    }
}
