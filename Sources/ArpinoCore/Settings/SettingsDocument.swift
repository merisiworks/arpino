import Foundation

/// A settings file that Arpino can use: its text, and the settings that it gives.
public struct SettingsDocument: Equatable, Sendable {
    /// The size of the largest file that Arpino reads.
    public static let maximumBytes = 64 * 1024

    public let settings: ArpinoSettings
    private let file: JSONDocument
    private let defaults: ArpinoSettings

    public var data: Data { file.data }

    /// Throws everything that is wrong with the text.
    public init(_ data: Data) throws(SettingsProblems) {
        try self.init(data, defaults: .defaults)
    }

    /// Use the platform's shortcuts for omitted keys, including in subsequent edits.
    /// Explicit keys and the original text always take precedence.
    public init(_ data: Data, defaults: ArpinoSettings) throws(SettingsProblems) {
        self.defaults = defaults
        guard data.count <= Self.maximumBytes else {
            throw SettingsProblems(SettingsProblem(
                at: 0, in: TextLines([]), "The file must be \(Self.maximumBytes / 1024) KB or smaller."))
        }
        do throws(JSONParser.SyntaxError) {
            file = try JSONParser.parse(data)
        } catch {
            throw SettingsProblems(SettingsProblem(at: error.offset, in: TextLines(Array(data)), error.message))
        }
        let values = file.value.completed(from: defaults.values)
        if let problems = SettingsCheck.problems(in: file, values: values) { throw problems }
        settings = ArpinoSettings(checked: values)
    }

    /// The file that Arpino makes for a person who has none. It changes no setting. The schema is for their editor.
    public static let new: SettingsDocument = {
        let text = "{\n  \"$schema\": \"\(SettingsSchema.address)\",\n  \"schemaVersion\": 1\n}\n"
        do { return try SettingsDocument(Data(text.utf8)) } catch { preconditionFailure("\(error)") }
    }()

    public static func == (first: Self, second: Self) -> Bool { first.file.bytes == second.file.bytes }

    // MARK: - Changing it

    /// This file after a change. Throws what would be wrong with it.
    public func changed(by change: SettingsChange) throws(SettingsProblems) -> SettingsDocument {
        switch change {
        case .values(let values, let seen):
            for (place, value) in values.sorted(by: { $0.key.description < $1.key.description }) {
                guard let old = seen[place] else { continue }
                if !JSONValue.canReplace(settings.values[place], value, seen: old) { throw conflict(at: place) }
            }
            return try setting(values)
        case .file(let file):
            return file
        case .step(let old, let new):
            return self == old ? new : try taking(old, new)
        }
    }

    /// This file with what is different between two others. All that has changed in it for another reason stays.
    private func taking(
        _ old: SettingsDocument, _ new: SettingsDocument
    ) throws(SettingsProblems) -> SettingsDocument {
        let places = new.settings.places(differingFrom: old.settings)
        // Only an import can do that. Nobody can say where its comments and lines belong in another text.
        guard !places.isEmpty || old == new else {
            throw SettingsProblems(SettingsProblem(
                at: 0, in: TextLines([]), "The import has changed only the text of the file, and no setting."))
        }
        var values: [SettingsPlace: JSONValue] = [:]
        for place in places {
            do throws(JSONValue.Conflict) {
                values[place] = try JSONValue.merged(
                    settings.values[place], new.settings.values[place], since: old.settings.values[place])
            } catch {
                throw conflict(at: place)
            }
        }
        return try setting(values)
    }

    private func conflict(at place: SettingsPlace) -> SettingsProblems {
        SettingsProblems(SettingsProblem(
            at: file.places.keys[place] ?? 0, in: TextLines(file.bytes), place: place,
            "This setting has another value now.", isConflict: true))
    }

    private func setting(_ values: [SettingsPlace: JSONValue]) throws(SettingsProblems) -> SettingsDocument {
        var file = file, wanted = file.value
        // A default that stays needs no line in the file.
        let changed = values.filter { settings.values[$0.key] != $0.value }
        for (place, value) in changed.sorted(by: { $0.key.description < $1.key.description }) {
            wanted = wanted.setting(value, at: place)
            if let new = try? file.setting(value, at: place) { file = new }
        }
        // The text must say exactly what the person chose, whatever a file looks like.
        guard file.value == wanted else {
            throw SettingsProblems(SettingsProblem(
                at: 0, in: TextLines([]), "Arpino can't change this file. Change it in your editor."))
        }
        return try SettingsDocument(file.data, defaults: defaults)
    }
}

/// One change of the settings file.
public enum SettingsChange: Equatable, Sendable {
    /// New values for some settings. All other text stays.
    ///
    /// `seen` has the values that the person saw when they began to choose the new ones. Nil is a color that was not
    /// their own. If another program has changed one of these settings since then, its value stays, and the change is
    /// not possible.
    case values([SettingsPlace: JSONValue], seen: [SettingsPlace: JSONValue?] = [:])
    /// A whole new file, such as an import.
    case file(SettingsDocument)
    /// A change that somebody has made in one version of the file, for the version that is there now. Another program
    /// can have changed the file in between, and its changes stay. If it has changed the same setting, the step is not
    /// possible any more.
    case step(from: SettingsDocument, to: SettingsDocument)
}

private extension JSONValue {
    /// Whether a new value can take the place of the one that is there now. It cannot if somebody else has changed that
    /// one since the person saw it, and not to the same new value. Each grid key counts alone.
    static func canReplace(_ now: JSONValue?, _ new: JSONValue, seen: JSONValue?) -> Bool {
        if now == seen || now == new { return true }
        guard case (.array(let now)?, .array(let new), .array(let seen)?) = (now, new, seen) else { return false }
        return zip(now, zip(new, seen)).allSatisfy { now, others in
            zip(now.keys, zip(others.0.keys, others.1.keys)).allSatisfy { $0 == $1.0 || $0 == $1.1 }
        }
    }

    /// Two versions of a value are different from the one before them, and from each other.
    struct Conflict: Error {}

    /// The value with the changes of both versions since an earlier one. Nil is a version that does not have the value.
    static func merged(
        _ first: JSONValue?, _ second: JSONValue?, since base: JSONValue?
    ) throws(Conflict) -> JSONValue? {
        if second == base || second == first { return first }
        if first == base { return second }
        switch (first, second, base) {
        // Two people can change two colors of one look.
        case (.object(let first)?, .object(let second)?, .object(let base)?):
            var both = JSONObject()
            for (name, _) in first + second {
                if let value = try merged(first[name], second[name], since: base[name]) { both.set(value, for: name) }
            }
            return .object(both)
        // The only list is the one with the four rows of grid keys. Two people can change two of its keys.
        case (.array(let first)?, .array(let second)?, .array(let base)?):
            var rows: [JSONValue] = []
            for (row, (first, second)) in zip(base, zip(first, second)) {
                rows.append(try row.with(first, second))
            }
            return .array(rows)
        default:
            throw Conflict()
        }
    }

    /// A row of grid keys, with the changes of two versions of it.
    private func with(_ first: JSONValue, _ second: JSONValue) throws(Conflict) -> JSONValue {
        var row = first
        for (index, (key, (first, second))) in zip(self.keys, zip(first.keys, second.keys)).enumerated()
            where second != key {
            guard first == key || first == second else { throw Conflict() }
            row = row.replacingKey(index, with: second)
        }
        return row
    }

    private var keys: [String] {
        guard case .string(let text) = self else { return [] }
        return text.split(separator: " ").map(String.init)
    }

    /// The space between the keys stays as somebody has written it.
    func replacingKey(_ index: Int, with key: String) -> JSONValue {
        guard case .string(let text) = self else { return self }
        let old = text.split(separator: " ")[index]
        return .string(text.replacingCharacters(in: old.startIndex..<old.endIndex, with: key))
    }
}

public extension JSONValue {
    /// The rows of the grid keys with another key at this number, from 0. All other text stays.
    func replacingGridKey(_ number: Int, with key: String) -> JSONValue {
        guard case .array(var rows) = self else { return self }
        rows[number / 4] = rows[number / 4].replacingKey(number % 4, with: key)
        return .array(rows)
    }
}
