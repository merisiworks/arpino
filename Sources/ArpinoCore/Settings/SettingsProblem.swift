/// One mistake in a settings file, for the person who wrote the file.
public struct SettingsProblem: Error, Equatable, Sendable, CustomStringConvertible {
    /// Where it is in the text. The first line and the first column are 1.
    public let line: Int
    public let column: Int
    /// The setting. Nil for a mistake in the JSON itself.
    public let place: SettingsPlace?
    /// One sentence that says what is wrong, or what the value must be.
    public let message: String
    /// The other setting with the same key or shortcut, if that is the problem.
    public let other: SettingsPlace?
    /// The new value is right, but another program has changed the setting in the meantime.
    public let isConflict: Bool

    init(at offset: Int, in text: TextLines, place: SettingsPlace? = nil, _ message: String,
         other: SettingsPlace? = nil, isConflict: Bool = false) {
        (line, column) = text.position(of: offset)
        self.place = place
        self.message = message.visible
        self.other = other
        self.isConflict = isConflict
    }

    /// "Line 12, nudge.step: Must be a whole number from 1 to 100."
    public var description: String { "Line \(line)\(place.map { ", \($0)" } ?? ""): \(message)" }
}

/// The lines of a text, as an editor counts them.
struct TextLines {
    private let bytes: [UInt8]
    /// Where each line starts.
    private let starts: [Int]

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
        let (newLine, carriageReturn) = (UInt8(ascii: "\n"), UInt8(ascii: "\r"))
        starts = [0] + bytes.indices.filter { index in
            // The two together end one line.
            bytes[index] == newLine || bytes[index] == carriageReturn && bytes[(index + 1)...].first != newLine
        }.map { $0 + 1 }
    }

    /// The first line and the first column are 1. A byte order mark at the start of the text has no column.
    func position(of offset: Int) -> (line: Int, column: Int) {
        let line = (starts.lastIndex { $0 <= offset } ?? 0)
        let text = String(decoding: bytes[starts[line]..<offset], as: UTF8.self)
        return (line + 1, text.count { $0 != "\u{FEFF}" } + 1)
    }
}

/// Why Arpino cannot use a settings file.
public struct SettingsProblems: Error, Equatable, Sendable {
    /// In the order of the text, and not more than a person can read.
    public let all: [SettingsProblem]
    public let first: SettingsProblem
    /// How many more there are.
    public let others: Int

    /// Nil without a problem.
    init?(_ problems: [SettingsProblem], others: Int = 0) {
        guard let first = problems.first else { return nil }
        all = problems
        self.first = first
        self.others = others
    }

    init(_ problem: SettingsProblem) {
        all = [problem]
        first = problem
        others = 0
    }
}
