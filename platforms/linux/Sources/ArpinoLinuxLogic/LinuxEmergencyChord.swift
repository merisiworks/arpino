/// Left Ctrl, Right Ctrl and Escape held together, on any keyboards. Read
/// from raw key codes before anything else sees the event, so it works when
/// Core or the UI thread does not.
public struct LinuxEmergencyChord: Sendable {
    private static let keys: Set<UInt16> = [
        LinuxKeyTable.leftControl, LinuxKeyTable.rightControl, LinuxKeyTable.escape,
    ]
    private var down: [LinuxDeviceID: Set<UInt16>] = [:]

    public init() {}

    /// Replaces what is known about one keyboard (opened, resynchronized).
    /// True when that completes the chord: its last press was among the lost.
    @discardableResult
    public mutating func resynchronize(device: LinuxDeviceID, held: Set<UInt16>) -> Bool {
        let wasComplete = isComplete
        down[device] = held.intersection(Self.keys)
        return isComplete && !wasComplete
    }

    /// True when this press completes the chord.
    public mutating func observe(_ code: UInt16, isDown: Bool, device: LinuxDeviceID) -> Bool {
        guard Self.keys.contains(code) else { return false }
        if isDown { down[device, default: []].insert(code) } else { down[device]?.remove(code) }
        return isDown && isComplete
    }

    private var isComplete: Bool {
        down.values.reduce(into: Set<UInt16>()) { $0.formUnion($1) } == Self.keys
    }
}
