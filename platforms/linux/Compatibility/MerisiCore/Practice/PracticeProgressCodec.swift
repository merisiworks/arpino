import Foundation

/// Bounded, deterministic aggregate-only practice-progress interchange.
public enum PracticeProgressCodec {
    public static func decode(_ input: Data) throws -> PracticeProgress {
        guard input.count <= maximumBytes else { throw PracticeProgressCodecError.invalid }
        var parser = BoundedJSONParser(input)
        let root = try parser.parseDocument()
        return try decode(root)
    }

    public static func encode(_ progress: PracticeProgress) throws -> Data {
        try validate(progress)
        let completed = progress.completedLessonIDs.sorted { $0.rawValue < $1.rawValue }
        let bests = progress.bestRecords.sorted { lhs, rhs in
            if lhs.key.lessonID.rawValue != rhs.key.lessonID.rawValue {
                return lhs.key.lessonID.rawValue < rhs.key.lessonID.rawValue
            }
            return lhs.key.scoringVersion < rhs.key.scoringVersion
        }
        let completedJSON = completed.map { "\"\($0.rawValue)\"" }.joined(separator: ",")
        let bestsJSON = bests.map { entry in
            let key = entry.key
            let record = entry.value
            return "{\"lessonID\":\"\(key.lessonID.rawValue)\",\"scoringVersion\":\(key.scoringVersion),\"correctCount\":\(record.correctCount),\"resolvedAttemptCount\":\(record.resolvedAttemptCount),\"bestStreak\":\(record.bestStreak),\"elapsedNanoseconds\":\(record.elapsedNanoseconds)}"
        }.joined(separator: ",")
        let encoded = Data("{\"schemaVersion\":1,\"lessonCatalogVersion\":1,\"completedLessonIDs\":[\(completedJSON)],\"bests\":[\(bestsJSON)]}".utf8)
        guard encoded.count <= maximumBytes else { throw PracticeProgressCodecError.invalid }
        return encoded
    }

    private static let maximumBytes = 65_536
    private static let schemaVersion = 1
    private static let lessonCatalogVersion = 1
    private static let scoringVersion = 1

    private static func decode(_ root: JSONValue) throws -> PracticeProgress {
        guard case let .object(rootMembers) = root else { throw PracticeProgressCodecError.invalid }
        let discriminatorFields = Dictionary(uniqueKeysWithValues: rootMembers)
        let schemaVersion = try integer(discriminatorFields["schemaVersion"])
        guard schemaVersion == Self.schemaVersion else { throw PracticeProgressCodecError.unsupported }
        let catalogVersion = try integer(discriminatorFields["lessonCatalogVersion"])
        guard catalogVersion == Self.lessonCatalogVersion else { throw PracticeProgressCodecError.unsupported }
        let rootFields = try exactObject(root, keys: ["schemaVersion", "lessonCatalogVersion", "completedLessonIDs", "bests"])

        guard case let .array(completionValues)? = rootFields["completedLessonIDs"] else {
            throw PracticeProgressCodecError.invalid
        }
        guard completionValues.count <= 64 else { throw PracticeProgressCodecError.invalid }
        var completed = Set<PracticeLessonID>()
        for value in completionValues {
            guard case let .string(identifier) = value else { throw PracticeProgressCodecError.invalid }
            guard identifier.utf8.count <= 64 else { throw PracticeProgressCodecError.invalid }
            guard let lessonID = PracticeLessonID(rawValue: identifier) else { throw PracticeProgressCodecError.unsupported }
            guard completed.insert(lessonID).inserted else { throw PracticeProgressCodecError.invalid }
        }

        guard case let .array(bestValues)? = rootFields["bests"] else {
            throw PracticeProgressCodecError.invalid
        }
        guard bestValues.count <= 256 else { throw PracticeProgressCodecError.invalid }
        var bests: [PracticeBestKey: PracticeBestRecord] = [:]
        for value in bestValues {
            let fields = try exactObject(value, keys: ["lessonID", "scoringVersion", "correctCount", "resolvedAttemptCount", "bestStreak", "elapsedNanoseconds"])
            guard case let .string(identifier)? = fields["lessonID"] else { throw PracticeProgressCodecError.invalid }
            guard identifier.utf8.count <= 64, let lessonID = PracticeLessonID(rawValue: identifier) else {
                throw PracticeProgressCodecError.unsupported
            }
            let recordScoringVersion = try integer(fields["scoringVersion"])
            guard recordScoringVersion == Self.scoringVersion else { throw PracticeProgressCodecError.unsupported }
            guard let lesson = PracticeLesson.descriptor(for: lessonID),
                  let targetCount = lesson.challengeTargetCount,
                  completed.contains(lessonID)
            else {
                throw PracticeProgressCodecError.invalid
            }
            let correctCount = try integer(fields["correctCount"])
            let resolvedAttemptCount = try integer(fields["resolvedAttemptCount"])
            let bestStreak = try integer(fields["bestStreak"])
            let elapsedNanoseconds = try unsignedInteger(fields["elapsedNanoseconds"])
            guard correctCount == targetCount,
                  let record = PracticeBestRecord(
                    validatedCorrectCount: correctCount,
                    resolvedAttemptCount: resolvedAttemptCount,
                    bestStreak: bestStreak,
                    elapsedNanoseconds: elapsedNanoseconds,
                    scoringVersion: recordScoringVersion
                  )
            else {
                throw PracticeProgressCodecError.invalid
            }
            let key = PracticeBestKey(lessonID: lessonID, scoringVersion: recordScoringVersion)
            guard bests[key] == nil else { throw PracticeProgressCodecError.invalid }
            bests[key] = record
        }
        guard let progress = PracticeProgress(restoring: completed, bestRecords: bests) else {
            throw PracticeProgressCodecError.invalid
        }
        return progress
    }

    private static func validate(_ progress: PracticeProgress) throws {
        guard progress.completedLessonIDs.count <= 64, progress.bestRecords.count <= 256 else {
            throw PracticeProgressCodecError.invalid
        }
        for lessonID in progress.completedLessonIDs {
            guard lessonID.rawValue.utf8.count <= 64 else { throw PracticeProgressCodecError.invalid }
        }
        for (key, record) in progress.bestRecords {
            guard key.scoringVersion == Self.scoringVersion,
                  key.scoringVersion == record.scoringVersion,
                  progress.completedLessonIDs.contains(key.lessonID),
                  let targetCount = PracticeLesson.descriptor(for: key.lessonID)?.challengeTargetCount,
                  record.correctCount == targetCount,
                  PracticeBestRecord(
                    validatedCorrectCount: record.correctCount,
                    resolvedAttemptCount: record.resolvedAttemptCount,
                    bestStreak: record.bestStreak,
                    elapsedNanoseconds: record.elapsedNanoseconds,
                    scoringVersion: record.scoringVersion
                  ) != nil
            else {
                throw PracticeProgressCodecError.invalid
            }
        }
    }

    private static func exactObject(_ value: JSONValue?, keys: Set<String>) throws -> [String: JSONValue] {
        guard case let .object(members)? = value, members.count == keys.count else {
            throw PracticeProgressCodecError.invalid
        }
        let fields = Dictionary(uniqueKeysWithValues: members)
        guard Set(fields.keys) == keys else { throw PracticeProgressCodecError.invalid }
        return fields
    }

    private static func integer(_ value: JSONValue?) throws -> Int {
        guard case let .number(token)? = value,
              token.allSatisfy({ $0.isNumber }),
              let integer = Int(token)
        else {
            throw PracticeProgressCodecError.invalid
        }
        return integer
    }

    private static func unsignedInteger(_ value: JSONValue?) throws -> UInt64 {
        guard case let .number(token)? = value,
              token.allSatisfy({ $0.isNumber }),
              let integer = UInt64(token)
        else {
            throw PracticeProgressCodecError.invalid
        }
        return integer
    }
}

public enum PracticeProgressCodecError: Error, Equatable, Sendable {
    case malformed
    case invalid
    case unsupported
}

private indirect enum JSONValue {
    case object([(String, JSONValue)])
    case array([JSONValue])
    case string(String)
    case number(String)
    case boolean
    case null
}

private struct BoundedJSONParser {
    private static let maximumDepth = 64
    private static let maximumMembers = 256
    private let bytes: [UInt8]
    private var index = 0

    init(_ input: Data) {
        bytes = Array(input)
    }

    mutating func parseDocument() throws -> JSONValue {
        skipWhitespace()
        let value = try parseValue(depth: 0)
        skipWhitespace()
        guard index == bytes.count else { throw PracticeProgressCodecError.malformed }
        return value
    }

    private mutating func parseValue(depth: Int) throws -> JSONValue {
        guard depth <= Self.maximumDepth else { throw PracticeProgressCodecError.invalid }
        guard let byte = peek() else { throw PracticeProgressCodecError.malformed }
        switch byte {
        case 0x7B: return try parseObject(depth: depth + 1)
        case 0x5B: return try parseArray(depth: depth + 1)
        case 0x22: return .string(try parseString())
        case 0x2D, 0x30...0x39: return .number(try parseNumber())
        case 0x74: try consumeLiteral("true"); return .boolean
        case 0x66: try consumeLiteral("false"); return .boolean
        case 0x6E: try consumeLiteral("null"); return .null
        default: throw PracticeProgressCodecError.malformed
        }
    }

    private mutating func parseObject(depth: Int) throws -> JSONValue {
        try consume(0x7B)
        skipWhitespace()
        var members: [(String, JSONValue)] = []
        var names = Set<String>()
        if consumeIf(0x7D) { return .object(members) }
        while true {
            guard members.count < Self.maximumMembers else { throw PracticeProgressCodecError.invalid }
            guard peek() == 0x22 else { throw PracticeProgressCodecError.malformed }
            let name = try parseString()
            guard names.insert(name).inserted else { throw PracticeProgressCodecError.invalid }
            skipWhitespace()
            try consume(0x3A)
            skipWhitespace()
            members.append((name, try parseValue(depth: depth)))
            skipWhitespace()
            if consumeIf(0x7D) { return .object(members) }
            try consume(0x2C)
            skipWhitespace()
        }
    }

    private mutating func parseArray(depth: Int) throws -> JSONValue {
        try consume(0x5B)
        skipWhitespace()
        var values: [JSONValue] = []
        if consumeIf(0x5D) { return .array(values) }
        while true {
            guard values.count < Self.maximumMembers else { throw PracticeProgressCodecError.invalid }
            values.append(try parseValue(depth: depth))
            skipWhitespace()
            if consumeIf(0x5D) { return .array(values) }
            try consume(0x2C)
            skipWhitespace()
        }
    }

    private mutating func parseString() throws -> String {
        try consume(0x22)
        var output: [UInt8] = []
        while let byte = peek() {
            index += 1
            if byte == 0x22 {
                guard let string = String(bytes: output, encoding: .utf8) else {
                    throw PracticeProgressCodecError.malformed
                }
                return string
            }
            guard byte >= 0x20 else { throw PracticeProgressCodecError.malformed }
            guard byte == 0x5C else {
                output.append(byte)
                continue
            }
            guard let escaped = take() else { throw PracticeProgressCodecError.malformed }
            switch escaped {
            case 0x22, 0x5C, 0x2F: output.append(escaped)
            case 0x62: output.append(0x08)
            case 0x66: output.append(0x0C)
            case 0x6E: output.append(0x0A)
            case 0x72: output.append(0x0D)
            case 0x74: output.append(0x09)
            case 0x75:
                let scalar = try unicodeScalar()
                output.append(contentsOf: String(scalar).utf8)
            default: throw PracticeProgressCodecError.malformed
            }
        }
        throw PracticeProgressCodecError.malformed
    }

    private mutating func unicodeScalar() throws -> UnicodeScalar {
        let first = try fourHexDigits()
        if (0xD800...0xDBFF).contains(first) {
            try consume(0x5C)
            try consume(0x75)
            let second = try fourHexDigits()
            guard (0xDC00...0xDFFF).contains(second) else { throw PracticeProgressCodecError.malformed }
            return UnicodeScalar(0x10000 + (first - 0xD800) * 0x400 + second - 0xDC00)!
        }
        guard !(0xDC00...0xDFFF).contains(first), let scalar = UnicodeScalar(first) else {
            throw PracticeProgressCodecError.malformed
        }
        return scalar
    }

    private mutating func fourHexDigits() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let byte = take() else { throw PracticeProgressCodecError.malformed }
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
            default: throw PracticeProgressCodecError.malformed
            }
            value = value * 16 + digit
        }
        return value
    }

    private mutating func parseNumber() throws -> String {
        let start = index
        _ = consumeIf(0x2D)
        guard let first = take() else { throw PracticeProgressCodecError.malformed }
        if first == 0x30 {
            guard peek()?.isASCIIDigit != true else { throw PracticeProgressCodecError.malformed }
        } else {
            guard first.isASCIIDigit else { throw PracticeProgressCodecError.malformed }
            while peek()?.isASCIIDigit == true { index += 1 }
        }
        if consumeIf(0x2E) {
            guard peek()?.isASCIIDigit == true else { throw PracticeProgressCodecError.malformed }
            while peek()?.isASCIIDigit == true { index += 1 }
        }
        if peek() == 0x65 || peek() == 0x45 {
            index += 1
            _ = consumeIf(0x2B) || consumeIf(0x2D)
            guard peek()?.isASCIIDigit == true else { throw PracticeProgressCodecError.malformed }
            while peek()?.isASCIIDigit == true { index += 1 }
        }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    private mutating func consumeLiteral(_ literal: String) throws {
        for byte in literal.utf8 { try consume(byte) }
    }

    private mutating func consume(_ expected: UInt8) throws {
        guard take() == expected else { throw PracticeProgressCodecError.malformed }
    }

    private mutating func consumeIf(_ expected: UInt8) -> Bool {
        guard peek() == expected else { return false }
        index += 1
        return true
    }

    private mutating func take() -> UInt8? {
        guard index < bytes.count else { return nil }
        defer { index += 1 }
        return bytes[index]
    }

    private func peek() -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func skipWhitespace() {
        while let byte = peek(), byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 {
            index += 1
        }
    }
}

private extension UInt8 {
    var isASCIIDigit: Bool { (0x30...0x39).contains(self) }
}
