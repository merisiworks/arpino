import Foundation

/// A JSON value. Its numbers are decimal, because a `Double` would round them: then a limit such as 0.1 is not exact.
public enum JSONValue: Equatable, Sendable {
    case object(JSONObject)
    case array([JSONValue])
    case string(String)
    case number(Decimal)
    case boolean(Bool)
    case null

    /// The value on one line, as a person writes it: `{ "step": 2, "wasd": true }`.
    public var line: String {
        switch self {
        case .object(let object):
            let members = object.map { "\(Self.quoted($0.name)): \($0.value.line)" }
            return members.isEmpty ? "{}" : "{ \(members.joined(separator: ", ")) }"
        case .array(let values): return "[\(values.map(\.line).joined(separator: ", "))]"
        case .string(let text): return Self.quoted(text)
        case .number(let number): return "\(number)"
        case .boolean(let isTrue): return isTrue ? "true" : "false"
        case .null: return "null"
        }
    }

    /// The value on one line if it is short, and otherwise with each member of an object on a line of its own.
    func text(indentation: String = "", after start: String = "") -> String {
        let line = line, inner = indentation + "  "
        if start.count + line.count <= 100 { return line }
        switch self {
        case .object(let object):
            let members = object.map { member in
                let key = "\(inner)\(Self.quoted(member.name)): "
                return key + member.value.text(indentation: inner, after: key)
            }
            return "{\n\(members.joined(separator: ",\n"))\n\(indentation)}"
        case .array(let values):
            let lines = values.map(\.line).reduce(into: [inner]) { lines, value in
                let last = lines[lines.count - 1]
                if last.count + value.count > 98 { lines.append(inner) }
                lines[lines.count - 1] += (lines[lines.count - 1] == inner ? "" : " ") + value + ","
            }
            return "[\n\(lines.joined(separator: "\n").dropLast())\n\(indentation)]"
        default:
            return line
        }
    }

    static func quoted(_ text: String) -> String {
        let characters = text.unicodeScalars.map { character in
            switch character {
            case "\"", "\\": "\\\(character)"
            case _ where character.value < 0x20: String(format: "\\u%04x", character.value)
            default: String(character)
            }
        }
        return "\"\(characters.joined())\""
    }
}

/// The members of a JSON object, in the order of the text. For a comparison, the order does not count.
public struct JSONObject: Equatable, Sendable, Sequence {
    private var names: [String] = []
    private var values: [String: JSONValue] = [:]

    public subscript(name: String) -> JSONValue? { values[name] }

    mutating func set(_ value: JSONValue, for name: String) {
        if values.updateValue(value, forKey: name) == nil { names.append(name) }
    }

    public func makeIterator() -> some IteratorProtocol<(name: String, value: JSONValue)> {
        names.lazy.compactMap { name in values[name].map { (name: name, value: $0) } }.makeIterator()
    }

    public static func == (first: Self, second: Self) -> Bool { first.values == second.values }

    /// The members of both. The second object wins.
    static func + (first: Self, second: Self) -> Self {
        second.reduce(into: first) { $0.set($1.value, for: $1.name) }
    }
}

// MARK: - Places

public extension JSONValue {
    /// Nil if nothing is at this place.
    subscript(place: SettingsPlace) -> JSONValue? {
        place.names.reduce(self) { value, name in
            switch value {
            case .object(let object)?: object[name]
            case .array(let values)?: Int(name).flatMap { values.indices.contains($0) ? values[$0] : nil }
            default: nil
            }
        }
    }
}

extension JSONValue {
    /// The same value with another one at this place. Objects on the way that do not exist yet are made.
    func setting(_ value: JSONValue, at place: SettingsPlace) -> JSONValue { setting(value, at: place.names[...]) }

    private func setting(_ value: JSONValue, at names: ArraySlice<String>) -> JSONValue {
        guard let name = names.first else { return value }
        var object = if case .object(let object) = self { object } else { JSONObject() }
        object.set((object[name] ?? .null).setting(value, at: names.dropFirst()), for: name)
        return .object(object)
    }

    /// This value with everything that it leaves out, at any depth.
    func completed(from defaults: JSONValue) -> JSONValue {
        guard case .object(let own) = self, case .object(var all) = defaults else { return self }
        for (name, value) in own { all.set(all[name].map(value.completed) ?? value, for: name) }
        return .object(all)
    }
}

// MARK: - Swift values

public extension JSONValue {
    /// The shortest decimal number that means this one: 0.1, and not 0.1000000000000000055.
    init(_ number: Double) { self = .number(Decimal(string: "\(number)") ?? 0) }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .boolean(value) }
    public init(integerLiteral value: Int) { self = .number(Decimal(value)) }
    public init(floatLiteral value: Double) { self.init(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(JSONObject(elements)) }
}

extension JSONObject: ExpressibleByDictionaryLiteral {
    init(_ members: [(String, JSONValue)]) {
        for (name, value) in members { set(value, for: name) }
    }

    public init(dictionaryLiteral elements: (String, JSONValue)...) { self.init(elements) }
}
