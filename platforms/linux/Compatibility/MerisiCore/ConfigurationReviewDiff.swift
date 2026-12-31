import Foundation

/// JSON tree shared by native and CLI configuration reviews.
///
/// Numbers keep their lexeme. The tree is only built from
/// `NormalizedConfiguration.canonicalJSON()`, whose numbers are already
/// canonical, so lexeme equality is numeric equality there. Booleans are a
/// separate case and never compare equal to numbers.
public indirect enum ConfigurationReviewJSONValue: Equatable, Sendable {
    case object([String: ConfigurationReviewJSONValue])
    case array([ConfigurationReviewJSONValue])
    case string(String)
    case number(String)
    case boolean(Bool)
    case null

    /// Sorted keys, no insignificant whitespace, the same string escaping as
    /// the shared compiler's canonical form.
    public var canonicalString: String {
        switch self {
        case .object(let object):
            let members = object.keys.sorted().map { key in
                "\(Self.encode(key)):\(object[key]!.canonicalString)"
            }
            return "{\(members.joined(separator: ","))}"
        case .array(let values):
            return "[\(values.map(\.canonicalString).joined(separator: ","))]"
        case .string(let string):
            return Self.encode(string)
        case .number(let lexeme):
            return lexeme
        case .boolean(let value):
            return value ? "true" : "false"
        case .null:
            return "null"
        }
    }

    private static func encode(_ string: String) -> String {
        let data = try! JSONSerialization.data(
            withJSONObject: [string],
            options: [.withoutEscapingSlashes]
        )
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }
}

extension ConfigurationReviewJSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral,
    ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .boolean(value) }
    public init(integerLiteral value: Int) { self = .number(String(value)) }
    public init(arrayLiteral elements: ConfigurationReviewJSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, ConfigurationReviewJSONValue)...) {
        self = .object(Dictionary(uniqueKeysWithValues: elements))
    }
}

extension ConfigurationReviewJSONValue {
    /// Parses canonical compiler output. This is not a configuration parser:
    /// user documents only ever reach `ConfigurationCompiler`.
    public init?(compilerCanonicalJSON data: Data) {
        var reader = CanonicalReader(bytes: Array(data))
        guard let value = reader.value(), reader.atEnd else {
            return nil
        }
        self = value
    }

    /// Parses a stored document the shared compiler already accepted, keeping
    /// its number lexemes, so a review can show the exact stored leaves. Only
    /// insignificant whitespace is tolerated beyond the canonical form.
    public init?(acceptedDocumentJSON data: Data) {
        var reader = CanonicalReader(bytes: Array(data), allowsWhitespace: true)
        guard let value = reader.value() else {
            return nil
        }
        reader.skipWhitespace()
        guard reader.atEnd else {
            return nil
        }
        self = value
    }
}

private struct CanonicalReader {
    let bytes: [UInt8]
    var allowsWhitespace = false
    var index = 0

    var atEnd: Bool { index == bytes.count }

    mutating func skipWhitespace() {
        guard allowsWhitespace else { return }
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) {
            index += 1
        }
    }

    mutating func value() -> ConfigurationReviewJSONValue? {
        skipWhitespace()
        guard index < bytes.count else {
            return nil
        }
        switch bytes[index] {
        case UInt8(ascii: "{"):
            index += 1
            var object: [String: ConfigurationReviewJSONValue] = [:]
            if consume("}") {
                return .object(object)
            }
            repeat {
                guard case .string(let key)? = value(), consume(":"),
                      let member = value(), object[key] == nil
                else {
                    return nil
                }
                object[key] = member
            } while consume(",")
            return consume("}") ? .object(object) : nil
        case UInt8(ascii: "["):
            index += 1
            var array: [ConfigurationReviewJSONValue] = []
            if consume("]") {
                return .array(array)
            }
            repeat {
                guard let element = value() else {
                    return nil
                }
                array.append(element)
            } while consume(",")
            return consume("]") ? .array(array) : nil
        case UInt8(ascii: "\""):
            let start = index
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
                index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard index < bytes.count else {
                return nil
            }
            index += 1
            let token = Data([UInt8(ascii: "[")] + bytes[start..<index] + [UInt8(ascii: "]")])
            guard let decoded = (try? JSONSerialization.jsonObject(with: token)) as? [String],
                  let string = decoded.first
            else {
                return nil
            }
            return .string(string)
        case UInt8(ascii: "t"):
            return literal("true", .boolean(true))
        case UInt8(ascii: "f"):
            return literal("false", .boolean(false))
        case UInt8(ascii: "n"):
            return literal("null", .null)
        default:
            let start = index
            while index < bytes.count,
                  "-+.eE0123456789".utf8.contains(bytes[index]) {
                index += 1
            }
            guard index > start else {
                return nil
            }
            return .number(String(decoding: bytes[start..<index], as: UTF8.self))
        }
    }

    private mutating func consume(_ character: Unicode.Scalar) -> Bool {
        skipWhitespace()
        guard index < bytes.count, bytes[index] == UInt8(ascii: character) else {
            return false
        }
        index += 1
        return true
    }

    private mutating func literal(_ text: String, _ result: ConfigurationReviewJSONValue) -> ConfigurationReviewJSONValue? {
        let expected = Array(text.utf8)
        guard bytes.count - index >= expected.count,
              Array(bytes[index..<index + expected.count]) == expected
        else {
            return nil
        }
        index += expected.count
        return result
    }
}


/// One leaf difference between two normalized configurations.
public struct ConfigurationReviewChange: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case added
        case removed
        case changed
    }

    public let kind: Kind
    /// RFC 6901 reference tokens, unescaped.
    public let pathTokens: [String]
    public let old: ConfigurationReviewJSONValue?
    public let new: ConfigurationReviewJSONValue?

    /// RFC 6901 JSON Pointer (`~` → `~0`, `/` → `~1`).
    public var pointer: String {
        pathTokens.map {
            "/" + $0.replacingOccurrences(of: "~", with: "~0")
                .replacingOccurrences(of: "/", with: "~1")
        }.joined()
    }

    public var json: ConfigurationReviewJSONValue {
        var object: [String: ConfigurationReviewJSONValue] = [
            "op": .string(kind.rawValue),
            "path": .string(pointer),
        ]
        if let old { object["old"] = old }
        if let new { object["new"] = new }
        return .object(object)
    }
}

public enum ConfigurationReviewDiff {
    /// Objects are compared member by member; a key present on one side only
    /// is `added` or `removed`. Arrays are compared as whole values, matching
    /// the compiler rule that a candidate array replaces the default array
    /// wholesale. Any other difference, including a type change such as
    /// `true` versus `1`, is `changed`. Results are sorted by path tokens.
    public static func changes(
        from before: ConfigurationReviewJSONValue,
        to after: ConfigurationReviewJSONValue
    ) -> [ConfigurationReviewChange] {
        var result: [ConfigurationReviewChange] = []
        collect(before, after, path: [], into: &result)
        return result.sorted { left, right in
            left.pathTokens.lexicographicallyPrecedes(right.pathTokens) { $0 < $1 }
        }
    }

    private static func collect(
        _ before: ConfigurationReviewJSONValue,
        _ after: ConfigurationReviewJSONValue,
        path: [String],
        into result: inout [ConfigurationReviewChange]
    ) {
        guard case .object(let beforeObject) = before,
              case .object(let afterObject) = after
        else {
            if before != after {
                result.append(ConfigurationReviewChange(
                    kind: .changed, pathTokens: path, old: before, new: after
                ))
            }
            return
        }
        for key in Set(beforeObject.keys).union(afterObject.keys) {
            let childPath = path + [key]
            switch (beforeObject[key], afterObject[key]) {
            case let (old?, new?):
                collect(old, new, path: childPath, into: &result)
            case let (old?, nil):
                result.append(ConfigurationReviewChange(
                    kind: .removed, pathTokens: childPath, old: old, new: nil
                ))
            case let (nil, new?):
                result.append(ConfigurationReviewChange(
                    kind: .added, pathTokens: childPath, old: nil, new: new
                ))
            case (nil, nil):
                break
            }
        }
    }
}
