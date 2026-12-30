import Foundation

/// JSON text, and where each value is in it. So one value can change while all other text stays: comments, order and
/// layout.
struct JSONDocument: Sendable {
    /// The end of an object.
    struct End: Sendable {
        /// Where the last value ends. Nil if the object is empty.
        let lastValue: Int?
        /// A comma follows the last value.
        let hasComma: Bool
        let bracket: Int
    }

    struct Places: Sendable {
        var values: [SettingsPlace: Range<Int>] = [:]
        /// Where each member of an object starts.
        var keys: [SettingsPlace: Int] = [:]
        /// The comma behind each value that has one.
        var commas: [SettingsPlace: Int] = [:]
        var ends: [SettingsPlace: End] = [:]
        /// Each key that its object already has. The value has the last one.
        var repeatedKeys: [(place: SettingsPlace, offset: Int)] = []
    }

    /// A line that Arpino writes is not longer than this if it can be broken.
    private static let longestLine = 100

    let bytes: [UInt8]
    let value: JSONValue
    let places: Places

    var data: Data { Data(bytes) }

    // MARK: - Changing one value

    /// The text with another value at this place. A key that the text does not have yet goes to the end of its object.
    func setting(_ new: JSONValue, at place: SettingsPlace) throws(JSONParser.SyntaxError) -> JSONDocument {
        switch (value[place], new) {
        case (let old?, _) where old == new:
            return self
        case (.array(let old)?, .array(let new)) where old.count == new.count:
            var document = self
            for (index, item) in new.enumerated() {
                document = try document.setting(item, at: place.appending("\(index)"))
            }
            return document
        case (.object(let old)?, .object(let members)):
            var document = self
            for (name, _) in old where members[name] == nil { document = try document.removing(place.appending(name)) }
            for (name, member) in members { document = try document.setting(member, at: place.appending(name)) }
            return document
        default:
            guard let range = places.values[place] else { return try inserting(new, at: place) }
            return try replacing([(range, new.line)])
        }
    }

    private func inserting(_ new: JSONValue, at place: SettingsPlace) throws(JSONParser.SyntaxError) -> JSONDocument {
        // Objects on the way that the text does not have yet are a part of the new text.
        var names = place.names, value = new
        guard var name = names.popLast() else { return self }
        while places.values[SettingsPlace(names: names)] == nil, let parent = names.popLast() {
            value = JSONValue.null.setting(value, at: SettingsPlace(names: [name]))
            name = parent
        }
        let object = SettingsPlace(names: names)
        guard let end = places.ends[object], let range = places.values[object] else {
            // Something else is there, such as null.
            return try setting(JSONValue.null.setting(value, at: SettingsPlace(names: [name])), at: object)
        }

        let member = "\(JSONValue.quoted(name)): \(value.line)" + (end.hasComma ? "," : "")
        let comma = end.lastValue == nil || end.hasComma ? "" : ","
        let content = contentEnd(before: end.bracket)
        if !bytes[range].contains(UInt8(ascii: "\n")) {
            let line = lineRange(at: range.lowerBound)
            guard !names.isEmpty, line.count + comma.count + member.count + 2 <= Self.longestLine else {
                return try brokenIntoLines(object, range, end).inserting(new, at: place)
            }
            // "{}" becomes "{ ... }", but "{...}" gets no space.
            let space = end.lastValue == nil && content == end.bracket ? " " : ""
            return try replacing([
                (at(end.lastValue ?? content), comma), (at(content), " \(member)\(space)"),
            ])
        }
        let indentation = lastKey(of: object).map(indentation) ?? indentation(at: range.lowerBound) + indentationStep
        return try replacing([
            (at(end.lastValue ?? content), comma), (at(content), newLine + indentation + member),
        ])
    }

    /// The text without one member of an object. Every comment that is not inside of this member stays.
    private func removing(_ member: SettingsPlace) throws(JSONParser.SyntaxError) -> JSONDocument {
        guard let start = places.keys[member], var end = places.values[member]?.upperBound else { return self }
        var commas: [Range<Int>] = []
        if let comma = places.commas[member] {
            // A comment can stand between the value and its comma.
            if contentEnd(before: comma) == end { end = comma + 1 } else { commas = [comma..<comma + 1] }
        } else if let comma = places.commas.filter({ $0.key.names.dropLast() == member.names.dropLast() }).values
            .filter({ $0 < start }).max() {
            // The last member had no comma, so the new last one has none either.
            commas = [comma..<comma + 1]
        }
        let line = lineRange(at: start).lowerBound, lineEnd = lineRange(at: end).upperBound
        let next = contentStart(from: end)
        let range = switch (contentEnd(before: start) <= line, next >= lineEnd, bytes[next] == UInt8(ascii: "}")) {
        // Nothing else is on its lines.
        case (true, true, _): line..<lineEnd + 1
        // It is the end of its line, or of its object.
        case (false, true, _), (false, _, true): contentEnd(before: start)..<end
        default: start..<next
        }
        return try replacing((commas + [range]).sorted { $0.lowerBound < $1.lowerBound }.map { ($0, "") })
    }

    /// The text with each member of an object on a line of its own.
    private func brokenIntoLines(
        _ object: SettingsPlace, _ range: Range<Int>, _ end: End
    ) throws(JSONParser.SyntaxError) -> JSONDocument {
        let outer = newLine + indentation(at: range.lowerBound), inner = outer + indentationStep
        let keys = keys(of: object).map { (contentEnd(before: $0)..<$0, inner) }
        return try replacing(keys + [(contentEnd(before: end.bracket)..<end.bracket, outer)])
    }

    private func replacing(
        _ changes: [(range: Range<Int>, text: String)]
    ) throws(JSONParser.SyntaxError) -> JSONDocument {
        var result: [UInt8] = [], index = 0
        for (range, text) in changes {
            result += bytes[index..<range.lowerBound] + Array(text.utf8)
            index = range.upperBound
        }
        return try JSONParser.parse(Data(result + bytes[index...]))
    }

    // MARK: - The layout

    private func at(_ offset: Int) -> Range<Int> { offset..<offset }

    /// Where the members of an object start, in the order of the text.
    private func keys(of object: SettingsPlace) -> [Int] {
        places.keys.filter { $0.key.names.dropLast() == object.names[...] }.values.sorted()
    }

    private func lastKey(of object: SettingsPlace) -> Int? { keys(of: object).last }

    /// The end of the last text before an offset that is not space.
    private func contentEnd(before offset: Int) -> Int {
        (bytes[..<offset].lastIndex { !Array(" \t\r\n".utf8).contains($0) }).map { $0 + 1 } ?? 0
    }

    /// The start of the first text from an offset on that is not space. The bracket of an object always follows.
    private func contentStart(from offset: Int) -> Int {
        bytes[offset...].firstIndex { !Array(" \t\r\n".utf8).contains($0) } ?? bytes.count - 1
    }

    private func lineRange(at offset: Int) -> Range<Int> {
        let newLine = UInt8(ascii: "\n")
        let start = bytes[..<offset].lastIndex(of: newLine).map { $0 + 1 } ?? 0
        return start..<(bytes[offset...].firstIndex(of: newLine) ?? bytes.count)
    }

    /// The space at the start of the line at an offset.
    private func indentation(at offset: Int) -> String {
        let line = bytes[lineRange(at: offset)]
        return String(decoding: line.prefix { Array(" \t".utf8).contains($0) }, as: UTF8.self)
    }

    /// How far each level of this text is indented.
    private var indentationStep: String {
        let step = keys(of: "").first.map(indentation) ?? ""
        return step.isEmpty ? "  " : step
    }

    private var newLine: String { bytes.contains(UInt8(ascii: "\r")) ? "\r\n" : "\n" }
}
