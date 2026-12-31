import ArpinoWindowsLogic

/// One event for Arpino's own mouse.
public struct LinuxPointerEvent: Equatable, Sendable {
    public var type: UInt16
    public var code: UInt16
    public var value: Int32
    public init(_ type: UInt16, _ code: UInt16, _ value: Int32) {
        self.type = type
        self.code = code
        self.value = value
    }
}

/// A place Arpino has moved the pointer to.
public struct LinuxPointerTarget: Equatable, Sendable {
    public let pixel: WindowsPhysicalPixel
    // An identical logical reading after a monitor change proves nothing
    // about the pixel on the old synthetic desktop.
    let layout: LinuxDisplayLayout
    /// What the compositor reports once the pointer is there. It rounds to
    /// whole logical units.
    public let readingX: Int32
    public let readingY: Int32
}

/// Turns the shared planner's records into events for an absolute mouse whose
/// axes run 0...65535 over the compositor's whole logical space.
public struct LinuxPointerMapper: Sendable {
    public static let axisMaximum: Int32 = 65535

    static let key: UInt16 = 1, relative: UInt16 = 2, absolute: UInt16 = 3
    static let horizontalWheel: UInt16 = 6, verticalWheel: UInt16 = 8
    static let verticalWheelFine: UInt16 = 11, horizontalWheelFine: UInt16 = 12

    private var lastX: Int32 = -1
    private var lastY: Int32 = -1
    private var verticalRemainder: Int32 = 0
    private var horizontalRemainder: Int32 = 0

    public init() {}

    /// Frames of events, each to be followed by a synchronisation event. Nil
    /// for a record that cannot be sent; then nothing may be sent.
    public mutating func frames(
        for record: WindowsMouseInput, layout: LinuxDisplayLayout?
    ) -> (frames: [[LinuxPointerEvent]], target: LinuxPointerTarget?)? {
        typealias W = WindowsMouseInput
        if record.flags & W.MOUSEEVENTF_MOVE != 0 {
            guard let layout, let move = move(record, layout: layout) else { return nil }
            return (move.0, move.1)
        }
        if let button = Self.button(record) {
            return ([[LinuxPointerEvent(Self.key, button.code, button.isDown ? 1 : 0)]], nil)
        }
        let amount = Int32(bitPattern: record.mouseData)
        if record.flags == W.MOUSEEVENTF_WHEEL {
            return ([Self.wheel(amount, &verticalRemainder, Self.verticalWheelFine, Self.verticalWheel)], nil)
        }
        if record.flags == W.MOUSEEVENTF_HWHEEL {
            return ([Self.wheel(amount, &horizontalRemainder, Self.horizontalWheelFine, Self.horizontalWheel)], nil)
        }
        return nil
    }

    public static let buttons: [UInt16] = [0x110, 0x111, 0x112, 0x113, 0x114]

    static func button(_ record: WindowsMouseInput) -> (code: UInt16, isDown: Bool)? {
        typealias W = WindowsMouseInput
        let second = record.mouseData == W.XBUTTON2
        switch record.flags {
        case W.MOUSEEVENTF_LEFTDOWN: return (0x110, true)
        case W.MOUSEEVENTF_LEFTUP: return (0x110, false)
        case W.MOUSEEVENTF_RIGHTDOWN: return (0x111, true)
        case W.MOUSEEVENTF_RIGHTUP: return (0x111, false)
        case W.MOUSEEVENTF_MIDDLEDOWN: return (0x112, true)
        case W.MOUSEEVENTF_MIDDLEUP: return (0x112, false)
        case W.MOUSEEVENTF_XDOWN: return (second ? 0x114 : 0x113, true)
        case W.MOUSEEVENTF_XUP: return (second ? 0x114 : 0x113, false)
        default: return nil
        }
    }

    private mutating func move(
        _ record: WindowsMouseInput, layout: LinuxDisplayLayout
    ) -> ([[LinuxPointerEvent]], LinuxPointerTarget)? {
        let desktop = layout.desktop
        let pixel = WindowsPhysicalPixel(
            x: WindowsPointerInputPlanner.pixel(
                forNormalised: record.dx, origin: desktop.left, extent: desktop.width),
            y: WindowsPointerInputPlanner.pixel(
                forNormalised: record.dy, origin: desktop.top, extent: desktop.height))
        guard let point = layout.pointerPosition(of: pixel) else { return nil }
        let x = point.x.value, y = point.y.value
        var frames: [[LinuxPointerEvent]] = []
        // The kernel drops an axis value equal to the last one sent, even if
        // another mouse has moved the pointer since. One step aside makes
        // the real position count.
        if x == lastX, y == lastY {
            if let beside = point.x.adjacent {
                frames.append([LinuxPointerEvent(Self.absolute, 0, beside)])
            } else if let beside = point.y.adjacent {
                frames.append([LinuxPointerEvent(Self.absolute, 1, beside)])
            } else { return nil }
        }
        frames.append([
            LinuxPointerEvent(Self.absolute, 0, x), LinuxPointerEvent(Self.absolute, 1, y),
        ])
        (lastX, lastY) = (x, y)
        return (frames, LinuxPointerTarget(
            pixel: pixel, layout: layout,
            readingX: Int32(point.x.logical.rounded()), readingY: Int32(point.y.logical.rounded())))
    }

    /// The fine wheel carries the exact amount; the plain wheel steps once per
    /// full notch, as a real mouse does.
    private static func wheel(
        _ amount: Int32, _ remainder: inout Int32, _ fine: UInt16, _ coarse: UInt16
    ) -> [LinuxPointerEvent] {
        if (amount < 0) != (remainder < 0) { remainder = 0 }
        let total = Int64(remainder) + Int64(amount)
        let delta = Int64(WindowsMouseInput.WHEEL_DELTA)
        let notches = Int32(total / delta)
        remainder = Int32(total % delta)
        var events = [LinuxPointerEvent(relative, fine, amount)]
        if notches != 0 { events.append(LinuxPointerEvent(relative, coarse, notches)) }
        return events
    }
}

/// What a cursor reading means. The compositor reports whole logical units,
/// which at 145% are coarser than pixels.
public enum LinuxCursorReading {
    /// The pixel the pointer is on. When the reading is the one Arpino's last
    /// move produces, the pointer is where that move put it, to the pixel.
    public static func pixel(
        x: Int32, y: Int32, lastTarget: LinuxPointerTarget?, layout: LinuxDisplayLayout
    ) -> WindowsPhysicalPixel? {
        if let lastTarget, lastTarget.readingX == x, lastTarget.readingY == y, lastTarget.layout == layout {
            return lastTarget.pixel
        }
        return layout.pixel(atLogicalX: x, y: y)
    }
}
