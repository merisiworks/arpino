import Foundation
import MerisiCore

/// The facts of one low-level keyboard hook call: the fields of Win32
/// `KBDLLHOOKSTRUCT`, plus the direction the message name carries.
public struct WindowsRawKeyEvent: Equatable, Sendable {
    public static let LLKHF_EXTENDED: UInt32 = 0x01
    public static let LLKHF_LOWER_IL_INJECTED: UInt32 = 0x02
    public static let LLKHF_INJECTED: UInt32 = 0x10
    public static let LLKHF_ALTDOWN: UInt32 = 0x20
    public static let LLKHF_UP: UInt32 = 0x80

    public var virtualKey: UInt32
    public var scanCode: UInt32
    public var flags: UInt32
    public var timeMilliseconds: UInt32
    public var extraInfo: UInt
    /// True for WM_KEYDOWN and WM_SYSKEYDOWN.
    public var isKeyDown: Bool

    public init(
        virtualKey: UInt32, scanCode: UInt32, flags: UInt32,
        timeMilliseconds: UInt32, extraInfo: UInt, isKeyDown: Bool
    ) {
        self.virtualKey = virtualKey
        self.scanCode = scanCode
        self.flags = flags
        self.timeMilliseconds = timeMilliseconds
        self.extraInfo = extraInfo
        self.isKeyDown = isKeyDown
    }
}

/// A side-specific modifier edge, with what the hook needs to drive the
/// modifier gesture recognizer and `modifierStateChanged`.
public struct WindowsModifierChange: Equatable, Sendable {
    public let key: WindowsModifierKey
    public let isDown: Bool
    /// Every side-specific modifier held after this edge.
    public let heldModifiers: Set<WindowsModifierKey>
    public let modifiers: Set<PortableModifier>
    public let timestampNanoseconds: UInt64
    public let eligibility: InputEligibility

    /// Public for the Linux translator, which reads evdev instead of a hook.
    public init(
        key: WindowsModifierKey, isDown: Bool, heldModifiers: Set<WindowsModifierKey>,
        modifiers: Set<PortableModifier>, timestampNanoseconds: UInt64, eligibility: InputEligibility
    ) {
        self.key = key
        self.isDown = isDown
        self.heldModifiers = heldModifiers
        self.modifiers = modifiers
        self.timestampNanoseconds = timestampNanoseconds
        self.eligibility = eligibility
    }
}

/// Right Alt on a layout with AltGr. Control and Alt are never in the sets.
public struct WindowsAltGrChange: Equatable, Sendable {
    public let isDown: Bool
    /// True when the Left Control reported just before this event was the
    /// layout's fake one. The hook must cancel any gesture that Left Control
    /// began.
    public let retractsLeftControl: Bool
    public let heldModifiers: Set<WindowsModifierKey>
    public let modifiers: Set<PortableModifier>
    public let timestampNanoseconds: UInt64
    public let eligibility: InputEligibility
}

/// A key Arpino has no name for. It still has an identity and a time so the
/// gesture recognizer can track its release, as the Mac does for unmapped keys.
public struct WindowsUnmappedKey: Equatable, Sendable {
    /// Stable per physical key, never equal to a mapped key's identity.
    public let identity: UInt16
    public let isDown: Bool
    public let isRepeat: Bool
    public let modifiers: Set<PortableModifier>
    public let timestampNanoseconds: UInt64
    public let eligibility: InputEligibility

    public init(
        identity: UInt16, isDown: Bool, isRepeat: Bool, modifiers: Set<PortableModifier>,
        timestampNanoseconds: UInt64, eligibility: InputEligibility
    ) {
        self.identity = identity
        self.isDown = isDown
        self.isRepeat = isRepeat
        self.modifiers = modifiers
        self.timestampNanoseconds = timestampNanoseconds
        self.eligibility = eligibility
    }
}

public enum WindowsKeyTranslation: Equatable, Sendable {
    /// An ordinary key, in Core's vocabulary, with the physical key's identity
    /// (scan code, plus 0x100 when extended).
    case key(NormalizedInputEvent, identity: UInt16)
    /// A modifier went down or up.
    case modifierChanged(WindowsModifierChange)
    /// AltGr went down or up.
    case altGr(WindowsAltGrChange)
    /// The layout's fake Left Control around AltGr. It carries no meaning.
    case altGrCompanion
    /// Auto-repeat of a modifier or AltGr that is already held.
    case heldRepeat
    /// A key Arpino does not use; the hook passes it through.
    case unmapped(WindowsUnmappedKey)
}

/// Turns hook calls into Core's events, one at a time.
///
/// AltGr design: Windows sends Left Control down and then Right Alt down, with
/// the same tick, when AltGr is pressed. The first event cannot be told apart
/// from a real Left Control, and the hook must answer it at once. So Left
/// Control is reported as an ordinary modifier change, and the Right Alt that
/// follows is reported as `altGr` with `retractsLeftControl: true`. The hook
/// then cancels any gesture the Control began. AltGr never appears as Control,
/// Alt or Right Alt in the modifier sets, so it cannot look like a tap of
/// either. A Left Control the user already held, or one followed by Right Alt
/// at a different tick, is a real Control+Alt.
public struct WindowsKeyEventTranslator: Sendable {
    private let ownMarker: UInt
    private var heldModifiers: Set<WindowsModifierKey> = []
    private var heldKeys: Set<UInt16> = []

    // Time: the 32-bit tick count wraps. The last 64-bit tick (milliseconds
    // since boot) carries the wrap count, and it starts from the app's own
    // 64-bit tick so event times and every "now" share one timeline.
    private var lastTick64: UInt64?
    // The last time handed out. Several events of one tick each get a later
    // time than the one before (see `nanosecondsFor`).
    private var lastNanoseconds: UInt64?

    // AltGr tracking.
    private var pendingControlTick: UInt32?
    private var altGrActive = false
    private var fakeControlHeld = false
    private var trailingFakeControlTick: UInt32?

    /// - Parameter initialTickCount64: `GetTickCount64()` when the translator
    ///   is created. Event ticks are only 32 bits, so without this the first
    ///   event after 49.7 days of uptime would land in epoch 0, far behind the
    ///   64-bit "now" the gesture cutoff uses, and no tap could complete.
    ///   0 means unknown: the first event is taken as it is.
    public init(ownMarker: UInt, initialTickCount64: UInt64 = 0) {
        self.ownMarker = ownMarker
        lastTick64 = initialTickCount64 == 0 ? nil : initialTickCount64
    }

    /// True when no key and no modifier is held, as far as the translator
    /// knows. The idle hook refresh may only run then.
    public var isNothingHeld: Bool {
        heldModifiers.isEmpty && heldKeys.isEmpty && !altGrActive && !fakeControlHeld
    }

    /// The identity of a physical key: scan code, plus 0x100 when extended; a
    /// key with no usable scan code (or a text packet) is identified by its
    /// virtual key instead. One formula for hook events and for the held-key
    /// snapshot taken at hook start.
    public static func keyIdentity(virtualKey: UInt32, scanCode: UInt32, isExtended: Bool) -> UInt16 {
        // The fake Control often has bit 0x200 set on the scan code.
        let scan = scanCode == 0x21D ? 0x1D : scanCode
        let isPacket = virtualKey == 0xE7
        let hasScanIdentity = scan != 0 && scan <= 0xFF && !isPacket
        return hasScanIdentity
            ? UInt16(scan) | (isExtended ? 0x100 : 0)
            : 0x8000 | UInt16(virtualKey & 0xFF)
    }

    /// The 64-bit tick (milliseconds) that a 32-bit hook tick means, taken as
    /// the one nearest `reference`. A tick slightly behind the reference's low
    /// 32 bits is the past, not a wrap; one just past a wrap boundary is the
    /// next epoch. Pure: both hooks use it.
    public static func timelineTick(for tick: UInt32, near reference: UInt64) -> UInt64 {
        let low = UInt32(truncatingIfNeeded: reference)
        // Modular difference, read as signed: positive is ahead of the reference.
        let delta = Int64(Int32(bitPattern: tick &- low))
        if delta >= 0 { return reference &+ UInt64(delta) }
        let behind = UInt64(-delta)
        return reference >= behind ? reference - behind : 0
    }

    /// Event time in nanoseconds on the app's timeline, never decreasing. The
    /// pointer hook converts its own ticks through this so both streams agree.
    public mutating func nanoseconds(forTick tick: UInt32) -> UInt64 {
        nanosecondsFor(tick: tick)
    }

    /// Replaces the tracked state from a snapshot, so a release missed while
    /// the hook was away cannot leave a modifier stuck.
    public mutating func resynchronize(heldModifiers: Set<WindowsModifierKey>) {
        self.heldModifiers = heldModifiers
        heldKeys = []
        pendingControlTick = nil
        altGrActive = false
        fakeControlHeld = false
        trailingFakeControlTick = nil
    }

    /// Forgets every hold that is physically up, given what is down now. A key
    /// whose release the hook never saw (Windows removed the hook after the
    /// press) would otherwise stay recorded as held for good and keep
    /// `isNothingHeld` false, so the idle refresh that repairs the hook could
    /// never run. Holds that are still down stay; nothing is added.
    public mutating func dropHoldsThatAreUp(
        heldKeyIdentities: Set<UInt16>, heldModifiers physical: Set<WindowsModifierKey>
    ) {
        heldKeys.formIntersection(heldKeyIdentities)
        heldModifiers.formIntersection(physical)
        // AltGr is Right Alt with the layout's Left Control beside it.
        if altGrActive, !physical.contains(.rightAlt) { altGrActive = false }
        if fakeControlHeld, !physical.contains(.leftControl) { fakeControlHeld = false }
        pendingControlTick = nil
        trailingFakeControlTick = nil
    }

    public mutating func translate(_ event: WindowsRawKeyEvent) -> WindowsKeyTranslation {
        let nanoseconds = nanosecondsFor(tick: event.timeMilliseconds)
        let isFeedback = event.flags & WindowsRawKeyEvent.LLKHF_INJECTED != 0
            && event.extraInfo == ownMarker
        let eligibility: InputEligibility = isFeedback ? .merisiFeedback : .eligibleSessionInput

        // Each event ends any waiting for a partner, except the partner itself.
        let previousPending = isFeedback ? nil : pendingControlTick
        let previousTrailing = isFeedback ? nil : trailingFakeControlTick
        if !isFeedback {
            pendingControlTick = nil
            trailingFakeControlTick = nil
        }

        // Packet events carry text, not a key position.
        let isPacket = event.virtualKey == 0xE7
        // The fake Control often has bit 0x200 set on the scan code.
        let scanCode = event.scanCode == 0x21D ? 0x1D : event.scanCode
        let isExtended = event.flags & WindowsRawKeyEvent.LLKHF_EXTENDED != 0
        let identity = Self.keyIdentity(
            virtualKey: event.virtualKey, scanCode: event.scanCode, isExtended: isExtended)

        if scanCode != 0, !isPacket,
           let modifier = WindowsPhysicalKey.modifier(scanCode: scanCode, isExtended: isExtended) {
            return translateModifier(
                modifier, event: event, nanoseconds: nanoseconds, eligibility: eligibility,
                isFeedback: isFeedback, previousPending: previousPending,
                previousTrailing: previousTrailing)
        }

        // Arpino's own events never change what the user is holding.
        var isRepeat = false
        if !isFeedback {
            if event.isKeyDown {
                isRepeat = !heldKeys.insert(identity).inserted
            } else {
                heldKeys.remove(identity)
            }
        }

        if scanCode != 0, !isPacket,
           let name = WindowsPhysicalKey.name(scanCode: scanCode, isExtended: isExtended) {
            return .key(NormalizedInputEvent(
                physicalKey: name,
                phase: event.isKeyDown ? .down : .up,
                modifiers: portableModifiers,
                eligibility: eligibility,
                timestampNanoseconds: nanoseconds,
                isRepeat: isRepeat), identity: identity)
        }
        return .unmapped(WindowsUnmappedKey(
            identity: identity, isDown: event.isKeyDown, isRepeat: isRepeat,
            modifiers: portableModifiers, timestampNanoseconds: nanoseconds,
            eligibility: eligibility))
    }

    private var portableModifiers: Set<PortableModifier> {
        Set(heldModifiers.map(\.portable))
    }

    private mutating func translateModifier(
        _ modifier: WindowsModifierKey, event: WindowsRawKeyEvent, nanoseconds: UInt64,
        eligibility: InputEligibility, isFeedback: Bool,
        previousPending: UInt32?, previousTrailing: UInt32?
    ) -> WindowsKeyTranslation {
        let isDown = event.isKeyDown
        let tick = event.timeMilliseconds

        // Arpino's own modifier events are not the user's keys.
        if isFeedback {
            return .modifierChanged(WindowsModifierChange(
                key: modifier, isDown: isDown, heldModifiers: heldModifiers,
                modifiers: portableModifiers, timestampNanoseconds: nanoseconds,
                eligibility: eligibility))
        }

        if altGrActive {
            if modifier == .leftControl && fakeControlHeld {
                if !isDown { fakeControlHeld = false }
                return .altGrCompanion
            }
            if modifier == .rightAlt {
                if isDown { return .heldRepeat }
                altGrActive = false
                // The fake Control may still be released right after.
                if fakeControlHeld { trailingFakeControlTick = tick }
                return .altGr(WindowsAltGrChange(
                    isDown: false, retractsLeftControl: false, heldModifiers: heldModifiers,
                    modifiers: portableModifiers, timestampNanoseconds: nanoseconds,
                    eligibility: eligibility))
            }
        }

        if modifier == .leftControl, !isDown, previousTrailing == tick, fakeControlHeld {
            fakeControlHeld = false
            return .altGrCompanion
        }

        if modifier == .rightAlt, isDown, previousPending == tick,
           heldModifiers.contains(.leftControl), !heldModifiers.contains(.rightAlt) {
            heldModifiers.remove(.leftControl)
            altGrActive = true
            fakeControlHeld = true
            return .altGr(WindowsAltGrChange(
                isDown: true, retractsLeftControl: true, heldModifiers: heldModifiers,
                modifiers: portableModifiers, timestampNanoseconds: nanoseconds,
                eligibility: eligibility))
        }

        if isDown {
            if heldModifiers.contains(modifier) { return .heldRepeat }
            heldModifiers.insert(modifier)
            if modifier == .leftControl { pendingControlTick = tick }
        } else {
            heldModifiers.remove(modifier)
        }
        return .modifierChanged(WindowsModifierChange(
            key: modifier, isDown: isDown, heldModifiers: heldModifiers,
            modifiers: portableModifiers, timestampNanoseconds: nanoseconds,
            eligibility: eligibility))
    }

    /// Nanoseconds that never decrease, and that strictly increase for events
    /// of one tick (the tick clock ticks about every 16 ms, so a quick key
    /// down and up often share it, and Core's recognizer treats an equal time
    /// as stale history). Such events get one nanosecond more than the one
    /// before, in arrival order; the raw tick stays available to the AltGr
    /// pairing. A big backwards jump is a wrap; a small one is an event
    /// delivered out of order and is held at the high-water mark, equal to it,
    /// so Core still sees it as stale.
    private mutating func nanosecondsFor(tick: UInt32) -> UInt64 {
        let last = lastTick64
        let timeline = last.map { Self.timelineTick(for: tick, near: $0) } ?? UInt64(tick)
        let effective = max(timeline, last ?? 0)
        lastTick64 = effective
        let candidate = effective &* 1_000_000
        if let last, timeline < last {
            return lastNanoseconds ?? candidate // older than what was seen: stale
        }
        var stamp = candidate
        if let previous = lastNanoseconds, stamp <= previous { stamp = previous &+ 1 }
        lastNanoseconds = stamp
        return stamp
    }
}
