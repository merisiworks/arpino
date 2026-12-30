/// What a person can open.
public enum SessionMode: Hashable, Sendable {
    case grid
    case quick
    case free
}

/// Names one session: one mode, from its opening to its end. Everything that belongs to a session carries its token,
/// so late work of an earlier session is recognized and dropped.
public struct SessionToken: Hashable, Sendable {
    /// Every session has its own number.
    let number: UInt64
    public let mode: SessionMode
    public let scope: OverlayScope

    public init(number: UInt64, mode: SessionMode = .grid, scope: OverlayScope = .display) {
        self.number = number
        self.mode = mode
        self.scope = scope
    }
}
