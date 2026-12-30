import Foundation

/// Reads JSON as RFC 8259 defines it, and also comments (`//` and `/* */`) and a comma after a last value.
///
/// Unlike `JSONSerialization`, it keeps every digit of a number, finds a key that an object has twice, knows where each
/// value is in the text, and says what is wrong in words that a person can act on.
struct JSONParser {
    struct SyntaxError: Error, Equatable {
        /// Where it is in the bytes of the text.
        let offset: Int
        /// One sentence.
        let message: String
    }

    /// How many objects and lists can be inside each other. Each one is a recursive call, so a file must not choose the
    /// depth.
    static let maximumDepth = 64

    private let bytes: [UInt8]
    private var index = 0
    private var places = JSONDocument.Places()

    static func parse(_ data: Data) throws(SyntaxError) -> JSONDocument {
        guard String(data: data, encoding: .utf8) != nil else {
            throw SyntaxError(offset: 0, message: "The file is not UTF-8 text.")
        }
        var parser = Self(bytes: Array(data))
        // Some editors begin a file with a byte order mark.
        _ = parser.consume("\u{FEFF}")
        try parser.skipSpace()
        guard parser.next != nil else { throw parser.error("The file is empty.", at: 0) }
        let value = try parser.value(at: "", depth: 0)
        try parser.skipSpace()
        guard parser.next == nil else { throw parser.error("Expected the end of the file.") }
        return JSONDocument(bytes: parser.bytes, value: value, places: parser.places)
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    // MARK: - Values

    private mutating func value(at place: SettingsPlace, depth: Int) throws(SyntaxError) -> JSONValue {
        let start = index
        let value = try unplacedValue(at: place, depth: depth)
        places.values[place] = start..<index
        return value
    }

    private mutating func unplacedValue(at place: SettingsPlace, depth: Int) throws(SyntaxError) -> JSONValue {
        guard let first = next else { throw error("Expected a value.") }
        switch first {
        case "{": return try object(at: place, depth: depth + 1)
        case "[": return try array(at: place, depth: depth + 1)
        case "\"": return .string(try string())
        case "-", "0"..."9": return .number(try number())
        default:
            if consume("true") { return .boolean(true) }
            if consume("false") { return .boolean(false) }
            if consume("null") { return .null }
            throw error("Expected a value.")
        }
    }

    private mutating func object(at place: SettingsPlace, depth: Int) throws(SyntaxError) -> JSONValue {
        var object = JSONObject()
        places.ends[place] = try items(until: "}", depth: depth) { parser throws(SyntaxError) in
            guard parser.next == "\"" else { throw parser.error("Expected a key in double quotes.") }
            let start = parser.index
            let name = try parser.string()
            try parser.skipSpace()
            guard parser.consume(":") else { throw parser.error("Expected a colon after the key.") }
            try parser.skipSpace()
            let member = place.appending(name)
            if object[name] != nil { parser.places.repeatedKeys.append((member, start)) }
            object.set(try parser.value(at: member, depth: depth), for: name)
            parser.places.keys[member] = start
            return member
        }
        return .object(object)
    }

    private mutating func array(at place: SettingsPlace, depth: Int) throws(SyntaxError) -> JSONValue {
        var values: [JSONValue] = []
        _ = try items(until: "]", depth: depth) { parser throws(SyntaxError) in
            let item = place.appending("\(values.count)")
            values.append(try parser.value(at: item, depth: depth))
            return item
        }
        return .array(values)
    }

    /// Reads what is between two brackets, with a comma between each two items. `item` reads one, and gives its place.
    private mutating func items(
        until bracket: String, depth: Int, item: (inout Self) throws(SyntaxError) -> SettingsPlace
    ) throws(SyntaxError) -> JSONDocument.End {
        guard depth <= Self.maximumDepth else { throw error("There are too many brackets inside each other.") }
        index += 1
        var lastValue: Int?, hasComma = false
        while true {
            try skipSpace()
            let end = index
            if consume(bracket) { return .init(lastValue: lastValue, hasComma: hasComma, bracket: end) }
            guard lastValue == nil || hasComma else { throw error("Expected a comma or \(bracket).") }
            let place = try item(&self)
            lastValue = index
            try skipSpace()
            hasComma = consume(",")
            places.commas[place] = hasComma ? index - 1 : nil
        }
    }

    private mutating func string() throws(SyntaxError) -> String {
        let start = index
        index += 1
        while let character = next, character != "\"" {
            guard character.value >= 0x20 else { throw error("Expected a double quote at the end of the text.") }
            index += character == "\\" ? 2 : 1
        }
        guard consume("\"") else { throw error("Expected a double quote at the end of the text.") }
        let list = Data("[".utf8) + bytes[start..<index] + Data("]".utf8)
        guard let text = ((try? JSONSerialization.jsonObject(with: list)) as? [String])?.first else {
            throw error("This text has an escape that JSON does not have.", at: start)
        }
        return text
    }

    private mutating func number() throws(SyntaxError) -> Decimal {
        let start = index
        while let character = next, "+-.0123456789Ee".unicodeScalars.contains(character) { index += 1 }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        guard text.wholeMatch(of: #/-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/#) != nil else {
            throw error("JSON does not write numbers like this.", at: start)
        }
        // A decimal number keeps 38 digits.
        guard text.count(where: \.isNumber) <= 38 else { throw error("This number has too many digits.", at: start) }
        guard let number = Decimal(string: text) else {
            throw error("This number is too large or too small.", at: start)
        }
        return number
    }

    // MARK: - Text

    /// The next character. All syntax is ASCII, so one byte is enough.
    private var next: Unicode.Scalar? {
        index < bytes.count ? Unicode.Scalar(bytes[index]) : nil
    }

    /// Skips space and comments.
    private mutating func skipSpace() throws(SyntaxError) {
        while let character = next {
            let start = index
            if " \t\n\r".unicodeScalars.contains(character) {
                index += 1
            } else if consume("//") {
                index = bytes[index...].firstIndex { Array("\n\r".utf8).contains($0) } ?? bytes.count
            } else if consume("/*") {
                guard let end = bytes[index...].firstRange(of: Array("*/".utf8)) else {
                    throw error("This comment has no end.", at: start)
                }
                index = end.upperBound
            } else {
                return
            }
        }
    }

    private mutating func consume(_ text: String) -> Bool {
        guard index < bytes.count, bytes[index...].starts(with: text.utf8) else { return false }
        index += text.utf8.count
        return true
    }

    private func error(_ message: String, at offset: Int? = nil) -> SyntaxError {
        guard (offset ?? index) < bytes.count || bytes.isEmpty else {
            return SyntaxError(offset: bytes.count, message: "The file ends too early.")
        }
        return SyntaxError(offset: offset ?? index, message: message)
    }
}
