/// How Free Mode works: its keys, its speeds, and when it closes by itself.
public struct FreeModeSettings: Equatable, Sendable {
    public internal(set) var keys: FreeModeKeys
    /// How fast the pointer moves, in points per second.
    var pointerSpeed: Double
    /// How long the pointer takes to reach that speed.
    var easeInMilliseconds: Double
    /// How far each press of a scroll key scrolls at once.
    public internal(set) var scrollLines: Int
    /// How fast the page then scrolls on while the key stays down, in points per second.
    var scrollSpeed: Double
    /// Free Mode closes after this time without a key. Nil if it stays open.
    var autoOffSeconds: Double?
}
