import ArpinoWindowsLogic
import MerisiCore

public typealias LinuxDeviceID = Int32

/// Turns key edges from any number of keyboards into the events the shared
/// hook session decides on. Two keyboards act as one: a key is down from its
/// first press to its last release.
public struct LinuxKeyTranslator: Sendable {
    private var holders: [UInt16: Set<LinuxDeviceID>] = [:]
    private var lastStamp: UInt64 = 0

    public init() {}

    public var heldModifiers: Set<WindowsModifierKey> {
        Set(holders.keys.compactMap(LinuxKeyTable.modifier))
    }

    /// Held keys that are not modifiers, for a gesture baseline.
    public var heldKeyIdentities: [UInt16] {
        holders.keys.filter { LinuxKeyTable.modifier($0) == nil }.sorted()
    }

    /// Event times that strictly increase. Core reads an equal or older time
    /// as stale, and events from two devices can arrive slightly out of order.
    public mutating func stamp(_ nanoseconds: UInt64) -> UInt64 {
        lastStamp = max(nanoseconds, lastStamp &+ 1)
        return lastStamp
    }

    /// A key that was already down when its keyboard was opened.
    public mutating func noteHeld(_ code: UInt16, device: LinuxDeviceID) {
        holders[code, default: []].insert(device)
    }

    public mutating func press(
        _ code: UInt16, device: LinuxDeviceID, at time: UInt64
    ) -> WindowsKeyTranslation {
        let wasHeld = holders[code] != nil
        holders[code, default: []].insert(device)
        return down(code, isRepeat: wasHeld, at: time)
    }

    /// The kernel's own auto-repeat. The key is down, even if its press went
    /// unseen because another program had the keyboard.
    public mutating func repeated(
        _ code: UInt16, device: LinuxDeviceID, at time: UInt64
    ) -> WindowsKeyTranslation {
        holders[code, default: []].insert(device)
        return down(code, isRepeat: true, at: time)
    }

    /// Nil when another keyboard still holds the key, or nothing held it.
    public mutating func release(
        _ code: UInt16, device: LinuxDeviceID, at time: UInt64
    ) -> WindowsKeyTranslation? {
        guard var remaining = holders[code], remaining.remove(device) != nil else { return nil }
        guard remaining.isEmpty else {
            holders[code] = remaining
            return nil
        }
        holders[code] = nil
        let stamp = stamp(time)
        if let modifier = LinuxKeyTable.modifier(code) {
            return change(modifier, isDown: false, at: stamp)
        }
        return edge(code, isDown: false, isRepeat: false, at: stamp)
    }

    private mutating func down(
        _ code: UInt16, isRepeat: Bool, at time: UInt64
    ) -> WindowsKeyTranslation {
        let stamp = stamp(time)
        if let modifier = LinuxKeyTable.modifier(code) {
            return isRepeat ? .heldRepeat : change(modifier, isDown: true, at: stamp)
        }
        return edge(code, isDown: true, isRepeat: isRepeat, at: stamp)
    }

    private var portableModifiers: Set<PortableModifier> { Set(heldModifiers.map(\.portable)) }

    private func change(
        _ key: WindowsModifierKey, isDown: Bool, at stamp: UInt64
    ) -> WindowsKeyTranslation {
        .modifierChanged(WindowsModifierChange(
            key: key, isDown: isDown, heldModifiers: heldModifiers, modifiers: portableModifiers,
            timestampNanoseconds: stamp, eligibility: .eligibleSessionInput))
    }

    private func edge(
        _ code: UInt16, isDown: Bool, isRepeat: Bool, at stamp: UInt64
    ) -> WindowsKeyTranslation {
        if let name = LinuxKeyTable.name(code) {
            return .key(NormalizedInputEvent(
                physicalKey: name, phase: isDown ? .down : .up, modifiers: portableModifiers,
                eligibility: .eligibleSessionInput, timestampNanoseconds: stamp,
                isRepeat: isRepeat), identity: code)
        }
        return .unmapped(WindowsUnmappedKey(
            identity: code, isDown: isDown, isRepeat: isRepeat, modifiers: portableModifiers,
            timestampNanoseconds: stamp, eligibility: .eligibleSessionInput))
    }
}
