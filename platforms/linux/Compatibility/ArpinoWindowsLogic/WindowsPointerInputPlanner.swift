import MerisiCore

/// The fields of the Win32 `MOUSEINPUT` structure that Arpino sets.
public struct WindowsMouseInput: Sendable, Equatable {
    public var dx: Int32
    public var dy: Int32
    public var mouseData: UInt32
    public var flags: UInt32
    public var extraInfo: UInt

    public init(dx: Int32 = 0, dy: Int32 = 0, mouseData: UInt32 = 0, flags: UInt32, extraInfo: UInt) {
        self.dx = dx
        self.dy = dy
        self.mouseData = mouseData
        self.flags = flags
        self.extraInfo = extraInfo
    }

    public static let MOUSEEVENTF_MOVE: UInt32 = 0x0001
    public static let MOUSEEVENTF_LEFTDOWN: UInt32 = 0x0002
    public static let MOUSEEVENTF_LEFTUP: UInt32 = 0x0004
    public static let MOUSEEVENTF_RIGHTDOWN: UInt32 = 0x0008
    public static let MOUSEEVENTF_RIGHTUP: UInt32 = 0x0010
    public static let MOUSEEVENTF_MIDDLEDOWN: UInt32 = 0x0020
    public static let MOUSEEVENTF_MIDDLEUP: UInt32 = 0x0040
    public static let MOUSEEVENTF_XDOWN: UInt32 = 0x0080
    public static let MOUSEEVENTF_XUP: UInt32 = 0x0100
    public static let MOUSEEVENTF_WHEEL: UInt32 = 0x0800
    public static let MOUSEEVENTF_HWHEEL: UInt32 = 0x1000
    public static let MOUSEEVENTF_VIRTUALDESK: UInt32 = 0x4000
    public static let MOUSEEVENTF_ABSOLUTE: UInt32 = 0x8000
    public static let XBUTTON1: UInt32 = 1
    public static let XBUTTON2: UInt32 = 2
    public static let WHEEL_DELTA: Int32 = 120
}

/// The virtual screen in physical pixels (`SM_XVIRTUALSCREEN` and friends).
public struct WindowsVirtualDesktop: Sendable, Equatable {
    public let left: Int32
    public let top: Int32
    public let width: Int32
    public let height: Int32

    public init(left: Int32, top: Int32, width: Int32, height: Int32) {
        self.left = left
        self.top = top
        self.width = width
        self.height = height
    }
}

/// Turns one Core pointer primitive into the `MOUSEINPUT` record(s) for it.
///
/// Safety shape, same as the Mac adapter: one primitive never carries both a
/// button-down and its button-up. A click is separate primitives in Core, so
/// the kernel can stop between them. The only multi-record result is a scroll
/// on both axes, because a `MOUSEINPUT` carries one wheel.
///
/// Click count: the Mac adapter stamps `mouseEventClickState` (1, 2, 3 for a
/// `moveAndClickSequence`). Windows has no such field; it recognises a double
/// click from timing and distance. The caller sends the down/up pairs in
/// sequence at the same pixel and the system does the rest.
public struct WindowsPointerInputPlanner: Sendable {
    public let marker: UInt
    public let desktop: WindowsVirtualDesktop
    public let buttonsSwapped: Bool

    /// Windows has no pixel-scroll unit; a wheel record of 120 is one notch.
    /// Pixel deltas are converted at this many pixels per notch. This is a
    /// tuning guess, not a measured value.
    public static let pixelsPerNotch: Int64 = 40

    /// Same per-axis bound the Mac adapter enforces for line and pixel scroll.
    public static let scrollAxisLimit: Int32 = 100

    public init(marker: UInt, desktop: WindowsVirtualDesktop, buttonsSwapped: Bool) {
        self.marker = marker
        self.desktop = desktop
        self.buttonsSwapped = buttonsSwapped
    }

    // MARK: Moves

    /// Absolute move over the whole virtual desktop, normalised to 0...65535.
    /// Windows maps back with `origin + (n * extent) / 65536` (integer
    /// division), so the ceiling used here lands exactly on the pixel.
    public func move(toPixelX x: Int32, pixelY y: Int32) -> WindowsMouseInput? {
        guard let nx = Self.normalise(pixel: x, origin: desktop.left, extent: desktop.width),
              let ny = Self.normalise(pixel: y, origin: desktop.top, extent: desktop.height)
        else { return nil }
        return WindowsMouseInput(
            dx: nx, dy: ny, mouseData: 0,
            flags: WindowsMouseInput.MOUSEEVENTF_MOVE | WindowsMouseInput.MOUSEEVENTF_ABSOLUTE
                | WindowsMouseInput.MOUSEEVENTF_VIRTUALDESK,
            extraInfo: marker)
    }

    static func normalise(pixel: Int32, origin: Int32, extent: Int32) -> Int32? {
        guard extent > 0 else { return nil }
        let offset = Int64(pixel) - Int64(origin)
        guard offset >= 0, offset < Int64(extent) else { return nil }
        let value = (offset * 65536 + Int64(extent) - 1) / Int64(extent)
        guard value <= 65535 else { return nil }
        return Int32(value)
    }

    /// Windows' documented reverse mapping. For tests only.
    public static func pixel(forNormalised value: Int32, origin: Int32, extent: Int32) -> Int32 {
        Int32(Int64(origin) + (Int64(value) * Int64(extent)) / 65536)
    }

    // MARK: Buttons

    /// `SendInput` injects physical buttons and Windows applies the user's
    /// swap afterwards, so with swapped buttons we send RIGHT to produce a
    /// primary click.
    public func button(_ button: PointerButton, isDown: Bool) -> WindowsMouseInput {
        let flags: UInt32
        var data: UInt32 = 0
        switch button {
        case .primary:
            flags = buttonsSwapped ? rightFlag(isDown) : leftFlag(isDown)
        case .secondary:
            flags = buttonsSwapped ? leftFlag(isDown) : rightFlag(isDown)
        case .middle:
            flags = isDown ? WindowsMouseInput.MOUSEEVENTF_MIDDLEDOWN : WindowsMouseInput.MOUSEEVENTF_MIDDLEUP
        case .back:
            // The Mac adapter sends button numbers 3 (back) and 4 (forward).
            flags = isDown ? WindowsMouseInput.MOUSEEVENTF_XDOWN : WindowsMouseInput.MOUSEEVENTF_XUP
            data = WindowsMouseInput.XBUTTON1
        case .forward:
            flags = isDown ? WindowsMouseInput.MOUSEEVENTF_XDOWN : WindowsMouseInput.MOUSEEVENTF_XUP
            data = WindowsMouseInput.XBUTTON2
        }
        return WindowsMouseInput(mouseData: data, flags: flags, extraInfo: marker)
    }

    private func leftFlag(_ down: Bool) -> UInt32 {
        down ? WindowsMouseInput.MOUSEEVENTF_LEFTDOWN : WindowsMouseInput.MOUSEEVENTF_LEFTUP
    }

    private func rightFlag(_ down: Bool) -> UInt32 {
        down ? WindowsMouseInput.MOUSEEVENTF_RIGHTDOWN : WindowsMouseInput.MOUSEEVENTF_RIGHTUP
    }

    // MARK: Scroll

    /// `vertical` and `horizontal` are in Core's Quartz wheel sign, because
    /// the Mac composition applies its polarity inside Core
    /// (`FreeModeScrollPixelMapping`, both axes `.inverted`) and Core hands the
    /// result to `CGEvent` unchanged. In that convention positive vertical
    /// scrolls up (same as Windows WHEEL, so it passes through) and positive
    /// horizontal scrolls LEFT (opposite of Windows HWHEEL, so it is negated).
    /// Hence the same key scrolls the same visual way on both platforms,
    /// provided the Windows composition uses the same `.inverted` polarities.
    /// Amounts are in notches; one notch is `WHEEL_DELTA` (120).
    /// Returns nil for an all-zero or out-of-bounds amount, as the Mac adapter does.
    public func scroll(notchesVertical vertical: Int32, notchesHorizontal horizontal: Int32) -> [WindowsMouseInput]? {
        scroll(wheelVertical: Int64(vertical) * 120, wheelHorizontal: Int64(horizontal) * 120,
               validate: (vertical, horizontal))
    }

    private func scroll(wheelVertical: Int64, wheelHorizontal: Int64,
                        validate: (Int32, Int32)) -> [WindowsMouseInput]? {
        let limit = Self.scrollAxisLimit
        guard validate.0 != 0 || validate.1 != 0,
              (-limit...limit).contains(validate.0), (-limit...limit).contains(validate.1)
        else { return nil }
        var records: [WindowsMouseInput] = []
        if wheelVertical != 0 {
            records.append(wheelRecord(flag: WindowsMouseInput.MOUSEEVENTF_WHEEL, amount: wheelVertical))
        }
        if wheelHorizontal != 0 {
            // Negated: Quartz positive horizontal is left, Windows positive is right.
            records.append(wheelRecord(flag: WindowsMouseInput.MOUSEEVENTF_HWHEEL, amount: -wheelHorizontal))
        }
        return records
    }

    private func wheelRecord(flag: UInt32, amount: Int64) -> WindowsMouseInput {
        // Two's complement of the signed amount in the UInt32 field.
        let signed = Int32(truncatingIfNeeded: amount)
        return WindowsMouseInput(mouseData: UInt32(bitPattern: signed), flags: flag, extraInfo: marker)
    }

    /// Pixel scroll: converted to high-resolution wheel units at `pixelsPerNotch`.
    public func scroll(_ delta: PointerPixelScrollDelta) -> [WindowsMouseInput]? {
        scroll(wheelVertical: Self.wheelUnits(forPixels: delta.vertical),
               wheelHorizontal: Self.wheelUnits(forPixels: delta.horizontal),
               validate: (delta.vertical, delta.horizontal))
    }

    /// Line scroll: one Core line is one notch (120).
    public func scroll(_ delta: PointerLineScrollDelta) -> [WindowsMouseInput]? {
        scroll(notchesVertical: delta.vertical, notchesHorizontal: delta.horizontal)
    }

    private static func wheelUnits(forPixels pixels: Int32) -> Int64 {
        // 120 / 40 = 3 units per pixel, so a nonzero pixel never rounds to zero.
        Int64(pixels) * 120 / pixelsPerNotch
    }

    // MARK: Core primitives

    /// One primitive becomes its record(s), in order. `pixel` is the already
    /// converted physical pixel; it is required for `.move` and ignored
    /// otherwise (buttons and wheels act at the current cursor). Returns nil
    /// when a move has no pixel or the pixel is off the desktop.
    public func plan(_ primitive: PointerEffectPrimitive, pixel: (x: Int32, y: Int32)?) -> [WindowsMouseInput]? {
        switch primitive {
        case .move:
            guard let pixel, let record = move(toPixelX: pixel.x, pixelY: pixel.y) else { return nil }
            return [record]
        case .buttonDown(let b):
            return [button(b, isDown: true)]
        case .buttonUp(let b):
            return [button(b, isDown: false)]
        case .scroll(let delta):
            return scroll(delta)
        case .lineScroll(let delta):
            return scroll(delta)
        }
    }

    /// A drag primitive. The owner's button comes from the caller. A drag
    /// move is a plain absolute move: Windows turns it into a drag because the
    /// button is held, so no separate "dragged" event exists.
    public func plan(_ primitive: PointerDragPrimitive, button b: PointerButton,
                     pixel: (x: Int32, y: Int32)?) -> [WindowsMouseInput]? {
        switch primitive {
        case .buttonDown:
            return [button(b, isDown: true)]
        case .buttonUp:
            return [button(b, isDown: false)]
        case .move:
            guard let pixel, let record = move(toPixelX: pixel.x, pixelY: pixel.y) else { return nil }
            return [record]
        }
    }
}
