/// Whether one press of Right Ctrl reaches Arpino once. Some keyboards show
/// themselves as several devices and send a key on more than one of them. Then
/// no tap stands alone, and the grid never opens. Of every other key this
/// keeps only that there was one.
public struct LinuxTapReport: Sendable {
    /// One Right Ctrl, from its press to its release.
    public struct Tap: Equatable, Sendable {
        public var device: String
        /// Everything else that sent a key meanwhile.
        public var others: Set<String> = []
    }

    public private(set) var taps: [Tap] = []
    private var open: [String: Tap] = [:]
    /// When each device sent something last. A mirrored press may come a
    /// little earlier.
    private var last: [String: UInt64] = [:]
    private static let mirror: UInt64 = 40_000_000

    public init() {}

    /// - Parameter device: a name that no other device here has.
    /// - Returns: what to say about it, or nil: only presses are news.
    public mutating func add(_ event: LinuxKeyEvent, from device: String) -> String? {
        let isTapKey = LinuxKeyTable.modifier(event.code) == .rightControl
        if isTapKey, event.value == 1 {
            var tap = Tap(device: device)
            for (other, time) in last where other != device && event.timeNanoseconds <= time + Self.mirror {
                tap.others.insert(other)
            }
            open[device] = tap
        }
        for other in open.keys where other != device || !isTapKey { open[other]!.others.insert(device) }
        last[device] = event.timeNanoseconds
        if isTapKey, event.value == 0, let tap = open.removeValue(forKey: device) { taps.append(tap) }
        guard event.value == 1 else { return nil }
        return device + (isTapKey ? ": Right Ctrl" : ": another key")
    }

    public var conclusion: String {
        guard !taps.isEmpty else { return "Right Ctrl was not pressed and let go, so there is nothing to say." }
        let bad = taps.filter { !$0.others.isEmpty }
        guard !bad.isEmpty else { return "Good: each press of Right Ctrl came from one device, and nothing else came with it." }
        let names = Set(bad.flatMap { [$0.device] + $0.others }).sorted().joined(separator: " and ")
        return "\(bad.count) of \(taps.count) presses of Right Ctrl did not come alone. Something came from \(names) "
            + "during the same press. Such a tap does not open the grid. If you pressed nothing else, "
            + "the keyboard itself sends more than one key, and Arpino has to be changed for that."
    }
}
