import Foundation

/// One key of the settings file: its name, what it does, its rule and its default.
struct SettingsKey: Sendable {
    let name: String
    /// One or two short sentences. The JSON Schema and the printed defaults show them.
    let description: String
    let rule: SettingsRule
    /// Counts if the file does not have the key. Nil for a key that means nothing to Arpino.
    let standard: JSONValue?

    init(_ name: String, _ description: String, _ rule: SettingsRule, _ standard: JSONValue?) {
        self.name = name
        self.description = description
        self.rule = rule
        self.standard = standard
    }

    /// An object. Its default is made of those of its keys.
    init(_ name: String, _ description: String, _ keys: [SettingsKey], orNull: Bool = false) {
        let rule = SettingsRule.object(keys)
        self.init(name, description, orNull ? .orNull(rule) : rule, keys.standard)
    }
}

extension [SettingsKey] {
    /// The object with all defaults.
    var standard: JSONValue {
        var object = JSONObject()
        for key in self {
            if let value = key.standard { object.set(value, for: key.name) }
        }
        return .object(object)
    }
}

/// What is wrong with one value of the settings file, as a sentence.
struct SettingsRefusal: Error, Equatable {
    let message: String
}

/// The values that a key of the settings file accepts.
indirect enum SettingsRule: Sendable {
    /// The version of the format, which is always 1.
    case version
    /// Text with at most this many characters.
    case text(upTo: Int)
    case boolean
    case whole(ClosedRange<Int>)
    case number(ClosedRange<Decimal>)
    /// A number above 0, up to and including a maximum.
    case positive(upTo: Decimal)
    case oneOf([String])
    /// `#RRGGBB` or `#RRGGBBAA`.
    case color
    case key(KeyNames)
    /// Four rows of four key names, such as `"A S D F"`.
    case gridKeys
    /// A key with modifiers, or F13 to F20. An opening shortcut can also be a tap.
    case shortcut(orTap: Bool)
    case object([SettingsKey])
    /// `null` turns the function off.
    case orNull(SettingsRule)

    /// What to say about a value of another type or outside the limits. Keys and shortcuts in it have no other job in
    /// the defaults, so a person can use them.
    var sentence: String { "Must be \(accepted)." }

    private var accepted: String {
        switch self {
        case .version: "1"
        case .text(let maximum): "text in double quotes, with at most \(maximum) characters"
        case .boolean: "true or false"
        case .whole(let range): "a whole number from \(range.lowerBound) to \(range.upperBound)"
        case .number(let range): "a number from \(range.lowerBound) to \(range.upperBound)"
        case .positive(let maximum): "a number more than 0, up to \(maximum)"
        case .oneOf(let names):
            names.dropLast().map { "\"\($0)\"" }.joined(separator: ", ") + " or \"\(names.last ?? "")\""
        case .color: "a color such as \"#22D3EE\" or \"#22D3EE80\""
        case .key(let names): names.accepted
        case .gridKeys:
            "four rows of four key names, such as [\"A S D F\", \"G H J K\", \"L Semicolon Q W\", \"E R T Y\"]"
        case .shortcut(orTap: true): "a shortcut, such as \"tap rightControl\", \"control+option+G\" or \"F13\""
        case .shortcut(orTap: false): "a shortcut, such as \"control+option+command+P\" or \"F13\""
        case .object: "an object, in { }"
        case .orNull(let rule): "null or \(rule.accepted)"
        }
    }

    /// The keys of an object, also of one that can be `null`.
    var keys: [SettingsKey] {
        switch self {
        case .object(let keys): keys
        case .orNull(let rule): rule.keys
        default: []
        }
    }
}
