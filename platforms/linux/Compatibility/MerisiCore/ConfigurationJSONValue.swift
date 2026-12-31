import Foundation

enum ConfigurationJSONValue: Sendable {
    case object([String: ConfigurationJSONValue])
    case array([ConfigurationJSONValue])
    case string(String)
    case number(ConfigurationJSONNumber)
    case boolean(Bool)
    case null

    var canonicalJSON: Data {
        Data(canonicalJSONString.utf8)
    }

    var canonicalJSONString: String {
        switch self {
        case .object(let object):
            let members = object.keys.sorted().map { key in
                "\(canonicalString(key)):\(object[key]!.canonicalJSONString)"
            }
            return "{\(members.joined(separator: ","))}"
        case .array(let values):
            return "[\(values.map(\.canonicalJSONString).joined(separator: ","))]"
        case .string(let string):
            return canonicalString(string)
        case .number(let number):
            return number.canonicalJSONString
        case .boolean(let value):
            return value ? "true" : "false"
        case .null:
            return "null"
        }
    }

    var strictIntegerValue: Int64? {
        guard case .number(let number) = self else {
            return nil
        }
        return number.strictIntegerValue
    }

    private func canonicalString(_ string: String) -> String {
        let data = try! JSONSerialization.data(
            withJSONObject: [string],
            options: [.withoutEscapingSlashes]
        )
        let encoded = String(decoding: data, as: UTF8.self)
        return String(encoded.dropFirst().dropLast())
    }
}

struct ConfigurationJSONNumber: Sendable {
    private let negative: Bool
    private let digits: [UInt8]
    private let scale: ConfigurationJSONExponent
    private let usesFractionOrExponent: Bool

    init?(lexeme: String) {
        let bytes = Array(lexeme.utf8)
        guard !bytes.isEmpty else {
            return nil
        }

        var index = 0
        let negative = bytes[index] == 45
        if negative {
            index += 1
        }
        guard index < bytes.count else {
            return nil
        }

        let integerStart = index
        if bytes[index] == 48 {
            index += 1
        } else {
            guard Self.isNonzeroDigit(bytes[index]) else {
                return nil
            }
            index += 1
            while index < bytes.count, Self.isDigit(bytes[index]) {
                index += 1
            }
        }
        let integerDigits = Array(bytes[integerStart..<index])

        var fractionalDigits: [UInt8] = []
        var usesFractionOrExponent = false
        if index < bytes.count, bytes[index] == 46 {
            usesFractionOrExponent = true
            index += 1
            let fractionStart = index
            while index < bytes.count, Self.isDigit(bytes[index]) {
                index += 1
            }
            guard fractionStart != index else {
                return nil
            }
            fractionalDigits = Array(bytes[fractionStart..<index])
        }

        var exponent = ConfigurationJSONExponent.zero
        if index < bytes.count, bytes[index] == 69 || bytes[index] == 101 {
            usesFractionOrExponent = true
            index += 1
            var exponentSign = 1
            if index < bytes.count, bytes[index] == 45 || bytes[index] == 43 {
                exponentSign = bytes[index] == 45 ? -1 : 1
                index += 1
            }
            let exponentStart = index
            while index < bytes.count, Self.isDigit(bytes[index]) {
                index += 1
            }
            guard exponentStart != index else {
                return nil
            }
            exponent = ConfigurationJSONExponent(
                bytes[exponentStart..<index],
                sign: exponentSign
            )
        }
        guard index == bytes.count else {
            return nil
        }

        var normalizedDigits = integerDigits + fractionalDigits
        if let firstNonzero = normalizedDigits.firstIndex(where: { $0 != 48 }) {
            normalizedDigits = Array(normalizedDigits[firstNonzero...])
        } else {
            normalizedDigits = [48]
        }
        var scale = exponent.adding(-fractionalDigits.count)
        while normalizedDigits.count > 1, normalizedDigits.last == 48 {
            normalizedDigits.removeLast()
            scale = scale.adding(1)
        }
        let isZero = normalizedDigits.allSatisfy { $0 == 48 }

        self.negative = negative && !isZero
        self.digits = isZero ? [48] : normalizedDigits
        self.scale = isZero ? .zero : scale
        self.usesFractionOrExponent = usesFractionOrExponent
    }

    init(integer: Int64) {
        negative = integer < 0
        let magnitude = integer.magnitude
        digits = Array(String(magnitude).utf8)
        scale = .zero
        usesFractionOrExponent = false
    }

    var strictIntegerValue: Int64? {
        guard !usesFractionOrExponent else {
            return nil
        }
        return integerValue
    }

    var integerValue: Int64? {
        guard isInteger else {
            return nil
        }
        guard let scale = scale.intValue else {
            return nil
        }
        let totalDigits = digits.count + scale
        guard totalDigits > 0, totalDigits <= 19 else {
            return nil
        }

        var magnitude: UInt64 = 0
        for digit in digits {
            let next = magnitude.multipliedReportingOverflow(by: 10)
            guard !next.overflow else {
                return nil
            }
            let accumulated = next.partialValue.addingReportingOverflow(UInt64(digit - 48))
            guard !accumulated.overflow else {
                return nil
            }
            magnitude = accumulated.partialValue
        }
        if scale > 0 {
            for _ in 0..<scale {
                let next = magnitude.multipliedReportingOverflow(by: 10)
                guard !next.overflow else {
                    return nil
                }
                magnitude = next.partialValue
            }
        }

        if negative {
            let lowerMagnitude = UInt64(Int64.max) + 1
            guard magnitude <= lowerMagnitude else {
                return nil
            }
            return magnitude == lowerMagnitude ? Int64.min : -Int64(magnitude)
        }
        guard magnitude <= UInt64(Int64.max) else {
            return nil
        }
        return Int64(magnitude)
    }

    var canonicalJSONString: String {
        if isZero {
            return "0"
        }
        let prefix = negative ? "-" : ""
        if let scale = scale.intValue {
            if scale == 0 {
                return prefix + String(decoding: digits, as: UTF8.self)
            }
            if scale > 0, scale <= 64 {
                return prefix + String(decoding: digits, as: UTF8.self)
                    + String(repeating: "0", count: scale)
            }
            if scale < 0 {
                let point = scale + digits.count
                if point > 0 {
                    let split = digits.index(digits.startIndex, offsetBy: point)
                    return prefix + String(decoding: digits[..<split], as: UTF8.self)
                        + "." + String(decoding: digits[split...], as: UTF8.self)
                }
                if point >= -64 {
                    return prefix + "0." + String(repeating: "0", count: -point)
                        + String(decoding: digits, as: UTF8.self)
                }
            }
        }
        return scientificString(prefix: prefix)
    }

    func compared(to other: ConfigurationJSONNumber) -> ComparisonResult {
        if isZero, other.isZero {
            return .orderedSame
        }
        if isZero {
            return other.negative ? .orderedDescending : .orderedAscending
        }
        if other.isZero {
            return negative ? .orderedAscending : .orderedDescending
        }
        if negative != other.negative {
            return negative ? .orderedAscending : .orderedDescending
        }
        let magnitude = comparedMagnitude(to: other)
        guard !negative else {
            switch magnitude {
            case .orderedAscending:
                return .orderedDescending
            case .orderedDescending:
                return .orderedAscending
            case .orderedSame:
                return .orderedSame
            }
        }
        return magnitude
    }

    private var isZero: Bool {
        digits == [48]
    }

    private var isInteger: Bool {
        isZero || scale.isNonnegative
    }

    private func comparedMagnitude(to other: ConfigurationJSONNumber) -> ComparisonResult {
        let power = scale.adding(digits.count)
        let otherPower = other.scale.adding(other.digits.count)
        let powerComparison = power.compared(to: otherPower)
        if powerComparison != .orderedSame {
            return powerComparison
        }

        let length = max(digits.count, other.digits.count)
        for index in 0..<length {
            let digit = index < digits.count ? digits[index] : 48
            let otherDigit = index < other.digits.count ? other.digits[index] : 48
            if digit != otherDigit {
                return digit < otherDigit ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    private func scientificString(prefix: String) -> String {
        let digits = String(decoding: digits, as: UTF8.self)
        let mantissa = digits.count == 1
            ? digits
            : "\(digits.prefix(1)).\(digits.dropFirst())"
        let exponent = scale.adding(digits.count - 1)
        return "\(prefix)\(mantissa)e\(exponent)"
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte)
    }

    private static func isNonzeroDigit(_ byte: UInt8) -> Bool {
        (49...57).contains(byte)
    }

}

private struct ConfigurationJSONExponent: Sendable, CustomStringConvertible {
    private let sign: Int
    private let magnitude: [UInt8]

    static let zero = ConfigurationJSONExponent(sign: 0, magnitude: [48])

    init(_ digits: ArraySlice<UInt8>, sign: Int) {
        self.init(sign: sign, magnitude: Array(digits))
    }

    private init(sign: Int, magnitude: [UInt8]) {
        let normalized = magnitude.drop { $0 == 48 }
        if normalized.isEmpty {
            self.sign = 0
            self.magnitude = [48]
        } else {
            self.sign = sign < 0 ? -1 : 1
            self.magnitude = Array(normalized)
        }
    }

    var isNonnegative: Bool {
        sign >= 0
    }

    var intValue: Int? {
        guard magnitude.count <= 18 else {
            return nil
        }
        var value = 0
        for digit in magnitude {
            let next = value.multipliedReportingOverflow(by: 10)
            guard !next.overflow else {
                return nil
            }
            let accumulated = next.partialValue.addingReportingOverflow(Int(digit - 48))
            guard !accumulated.overflow else {
                return nil
            }
            value = accumulated.partialValue
        }
        return sign < 0 ? -value : value
    }

    var description: String {
        (sign < 0 ? "-" : "") + String(decoding: magnitude, as: UTF8.self)
    }

    func adding(_ value: Int) -> ConfigurationJSONExponent {
        guard value != 0 else {
            return self
        }
        return adding(ConfigurationJSONExponent(integer: value))
    }

    func compared(to other: ConfigurationJSONExponent) -> ComparisonResult {
        if sign != other.sign {
            return sign < other.sign ? .orderedAscending : .orderedDescending
        }
        let magnitudeComparison = comparedMagnitude(to: other)
        guard sign < 0 else {
            return magnitudeComparison
        }
        switch magnitudeComparison {
        case .orderedAscending:
            return .orderedDescending
        case .orderedDescending:
            return .orderedAscending
        case .orderedSame:
            return .orderedSame
        }
    }

    private init(integer: Int) {
        if integer == 0 {
            self = .zero
        } else {
            self.init(sign: integer < 0 ? -1 : 1, magnitude: Array(String(integer.magnitude).utf8))
        }
    }

    private func adding(_ other: ConfigurationJSONExponent) -> ConfigurationJSONExponent {
        if sign == 0 {
            return other
        }
        if other.sign == 0 {
            return self
        }
        if sign == other.sign {
            return ConfigurationJSONExponent(
                sign: sign,
                magnitude: Self.addMagnitudes(magnitude, other.magnitude)
            )
        }
        switch comparedMagnitude(to: other) {
        case .orderedSame:
            return .zero
        case .orderedDescending:
            return ConfigurationJSONExponent(
                sign: sign,
                magnitude: Self.subtractMagnitudes(magnitude, other.magnitude)
            )
        case .orderedAscending:
            return ConfigurationJSONExponent(
                sign: other.sign,
                magnitude: Self.subtractMagnitudes(other.magnitude, magnitude)
            )
        }
    }

    private func comparedMagnitude(to other: ConfigurationJSONExponent) -> ComparisonResult {
        if magnitude.count != other.magnitude.count {
            return magnitude.count < other.magnitude.count ? .orderedAscending : .orderedDescending
        }
        for index in magnitude.indices {
            if magnitude[index] != other.magnitude[index] {
                return magnitude[index] < other.magnitude[index] ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    private static func addMagnitudes(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        var leftIndex = left.count - 1
        var rightIndex = right.count - 1
        var carry = 0
        while leftIndex >= 0 || rightIndex >= 0 || carry > 0 {
            let leftDigit = leftIndex >= 0 ? Int(left[leftIndex] - 48) : 0
            let rightDigit = rightIndex >= 0 ? Int(right[rightIndex] - 48) : 0
            let sum = leftDigit + rightDigit + carry
            result.append(UInt8(sum % 10 + 48))
            carry = sum / 10
            leftIndex -= 1
            rightIndex -= 1
        }
        return result.reversed()
    }

    private static func subtractMagnitudes(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        var leftIndex = left.count - 1
        var rightIndex = right.count - 1
        var borrow = 0
        while leftIndex >= 0 {
            var leftDigit = Int(left[leftIndex] - 48) - borrow
            let rightDigit = rightIndex >= 0 ? Int(right[rightIndex] - 48) : 0
            if leftDigit < rightDigit {
                leftDigit += 10
                borrow = 1
            } else {
                borrow = 0
            }
            result.append(UInt8(leftDigit - rightDigit + 48))
            leftIndex -= 1
            rightIndex -= 1
        }
        return Array(result.reversed().drop { $0 == 48 })
    }
}

struct ConfigurationJSONParser {
    // Bound recursion before entering a container. Every compiler caller uses
    // this parser, including configuration files and native editor imports.
    private static let maximumContainerDepth = 64
    private let source: String
    private var index: String.Index

    init?(data: Data) {
        guard !data.starts(with: [0xEF, 0xBB, 0xBF]),
              let source = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        self.source = source
        index = source.startIndex
    }

    mutating func parseDocument() -> ConfigurationJSONValue? {
        skipWhitespace()
        guard let value = parseValue(containerDepth: 0) else {
            return nil
        }
        skipWhitespace()
        return index == source.endIndex ? value : nil
    }

    private mutating func parseValue(containerDepth: Int) -> ConfigurationJSONValue? {
        guard index < source.endIndex else {
            return nil
        }
        switch source[index] {
        case "{":
            guard containerDepth < Self.maximumContainerDepth else { return nil }
            return parseObject(containerDepth: containerDepth + 1)
        case "[":
            guard containerDepth < Self.maximumContainerDepth else { return nil }
            return parseArray(containerDepth: containerDepth + 1)
        case "\"":
            return parseString().map(ConfigurationJSONValue.string)
        case "t":
            return consumeLiteral("true") ? .boolean(true) : nil
        case "f":
            return consumeLiteral("false") ? .boolean(false) : nil
        case "n":
            return consumeLiteral("null") ? .null : nil
        case "-", "0"..."9":
            return parseNumber().map(ConfigurationJSONValue.number)
        default:
            return nil
        }
    }

    private mutating func parseObject(containerDepth: Int) -> ConfigurationJSONValue? {
        guard consume("{") else {
            return nil
        }
        skipWhitespace()
        if consume("}") {
            return .object([:])
        }

        var object: [String: ConfigurationJSONValue] = [:]
        while true {
            guard let key = parseString() else {
                return nil
            }
            skipWhitespace()
            guard consume(":") else {
                return nil
            }
            skipWhitespace()
            guard let value = parseValue(containerDepth: containerDepth), object[key] == nil else {
                return nil
            }
            object[key] = value
            skipWhitespace()
            if consume("}") {
                return .object(object)
            }
            guard consume(",") else {
                return nil
            }
            skipWhitespace()
        }
    }

    private mutating func parseArray(containerDepth: Int) -> ConfigurationJSONValue? {
        guard consume("[") else {
            return nil
        }
        skipWhitespace()
        if consume("]") {
            return .array([])
        }

        var values: [ConfigurationJSONValue] = []
        while true {
            guard let value = parseValue(containerDepth: containerDepth) else {
                return nil
            }
            values.append(value)
            skipWhitespace()
            if consume("]") {
                return .array(values)
            }
            guard consume(",") else {
                return nil
            }
            skipWhitespace()
        }
    }

    private mutating func parseString() -> String? {
        guard index < source.endIndex, source[index] == "\"" else {
            return nil
        }
        let start = index
        advance()
        var escaped = false
        while index < source.endIndex {
            let character = source[index]
            advance()
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                let token = String(source[start..<index])
                let decoded = try? JSONSerialization.jsonObject(
                    with: Data("[\(token)]".utf8),
                    options: []
                )
                return (decoded as? [String])?.first
            }
        }
        return nil
    }

    private mutating func parseNumber() -> ConfigurationJSONNumber? {
        let start = index
        while index < source.endIndex {
            switch source[index] {
            case "-", "+", ".", "e", "E", "0"..."9":
                advance()
            default:
                return ConfigurationJSONNumber(lexeme: String(source[start..<index]))
            }
        }
        return ConfigurationJSONNumber(lexeme: String(source[start..<index]))
    }

    private mutating func consumeLiteral(_ literal: String) -> Bool {
        guard source[index...].hasPrefix(literal) else {
            return false
        }
        index = source.index(index, offsetBy: literal.count)
        return true
    }

    private mutating func skipWhitespace() {
        while index < source.endIndex, isJSONWhitespace(source[index]) {
            advance()
        }
    }

    private func isJSONWhitespace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\n" || character == "\r"
    }

    private mutating func consume(_ character: Character) -> Bool {
        guard index < source.endIndex, source[index] == character else {
            return false
        }
        advance()
        return true
    }

    private mutating func advance() {
        index = source.index(after: index)
    }
}
