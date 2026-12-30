/// The 16 keys that choose in the grid, in the order of its rows. The first one chooses the first row, the first column
/// and the first point. The labels of the grid and of Quick Mode use the same keys.
public struct GridKeyMatrix: Equatable, Sendable {
    public let rows: [[String]]
    public let keys: [String]
    /// The keys as labels of Quick Mode, in the same order.
    let hintAlphabet: QuickModeAlphabet
    private let indices: [String: Int]

    /// Nil unless these are four rows of four different keys.
    public init?(_ rows: [[String]]) {
        let keys = rows.flatMap { $0 }
        guard rows.count == 4, rows.allSatisfy({ $0.count == 4 }), Set(keys).count == 16 else { return nil }
        self.rows = rows
        self.keys = keys
        hintAlphabet = QuickModeAlphabet(keys: keys)
        indices = Dictionary(uniqueKeysWithValues: zip(keys, 0...))
    }

    /// From 0 to 15. Nil if this key does not choose.
    public func index(of key: String) -> Int? { indices[key] }

    /// What the keyboard in use prints on each key. This is read for every frame, so a new keyboard layout shows in the
    /// next grid.
    public var labels: [String] { keys.map(KeyLegends.name(of:)) }
}

/// The keys of an open mode that no setting changes.
public enum GridKeys {
    public static let cancel = "Escape"
    public static let undo = "Delete"
    /// Goes to the next control that was found. In Quick Mode, it shows the 16 areas of the window.
    public static let next = "Tab"
    /// Looks for a control near the choice.
    public static let findControl = "C"
    /// Turns Continuous Grid on and off.
    public static let continuousGrid = "B"
    /// Opens Free Mode.
    public static let freeMode = "M"
    /// Goes back from Free Mode to the grid.
    static let backToGrid = "G"
    public static let displays: [String: DisplayCycleDirection] = ["LeftBracket": .previous, "RightBracket": .next]
    /// They nudge: each press moves the chosen spot, the item of a drag or, in Free Mode, the pointer by an exact step.
    /// In Free Mode, the settings can give them another job.
    static let arrows: [String: Direction] = [
        "ArrowUp": .up, "ArrowDown": .down, "ArrowLeft": .left, "ArrowRight": .right,
    ]
    /// These nudge as well while the confirm key or a click key is held, if the person wants that.
    static let letterNudges: [String: Direction] = ["W": .up, "S": .down, "A": .left, "D": .right]
}
