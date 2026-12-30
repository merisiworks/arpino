import Foundation

/// Compares a settings file with the rules, and collects every mistake.
///
/// Each value is first compared with its own rule. Then the values that depend on each other are compared: a key has
/// one job, a shortcut does one thing, and text stays readable. A value that breaks its own rule takes no part in that.
struct SettingsCheck {
    /// One key of the keyboard, and the setting that uses it.
    private struct Job {
        let place: SettingsPlace
        let key: String
        let modes: Set<KeyNames.Mode>
    }

    private struct Mistake {
        let offset: Int
        let place: SettingsPlace
        let message: String
        let other: SettingsPlace?
    }

    /// Nobody reads more sentences than this at once.
    static let mostProblems = 100

    private let file: JSONDocument
    private var jobs: [Job] = []
    private var shortcuts: [(place: SettingsPlace, shortcut: ActivationShortcut)] = []
    private var found: [Mistake] = []

    /// Everything that is wrong, or nil if nothing is. `values` has the values of the file, and the defaults for the
    /// rest.
    static func problems(in file: JSONDocument, values: JSONValue) -> SettingsProblems? {
        var check = Self(file: file)
        // A file for another version has other keys, so only its version counts.
        if let version = values["schemaVersion"] { check.compare(version, with: .version, at: "schemaVersion") }
        if check.found.isEmpty {
            for key in file.places.repeatedKeys {
                check.report(at: key.place, offset: key.offset, "This key is in the file twice.")
            }
            check.compare(values, with: .object(SettingsRules.all), at: "")
            check.compareJobs()
            check.compareShortcuts()
            check.compareColors(of: values)
        }
        guard !check.found.isEmpty else { return nil }
        let text = TextLines(file.bytes)
        return SettingsProblems(check.found.sorted { $0.offset < $1.offset }.prefix(mostProblems).map { mistake in
            SettingsProblem(at: mistake.offset, in: text, place: named(mistake.place), mistake.message,
                            other: mistake.other.flatMap(named))
        }, others: max(0, check.found.count - mostProblems))
    }

    private init(file: JSONDocument) {
        self.file = file
    }

    // MARK: - Each value by itself

    private mutating func compare(_ value: JSONValue, with rule: SettingsRule, at place: SettingsPlace) {
        if !accepts(value, with: rule, at: place) { report(at: place, rule.sentence) }
    }

    /// False if the sentence of the rule says what is wrong. The functions for keys, shortcuts and objects report more
    /// exactly, and then this is true.
    private mutating func accepts(_ value: JSONValue, with rule: SettingsRule, at place: SettingsPlace) -> Bool {
        switch (rule, value) {
        case (.boolean, .boolean), (.orNull, .null): true
        case (.orNull(let rule), _): accepts(value, with: rule, at: place)
        case (.version, .number(let number)): number == 1
        // The JSON Schema counts in the same way.
        case (.text(let maximum), .string(let text)): text.unicodeScalars.count <= maximum
        case (.whole(let range), .number(let number)):
            number.isWhole && number >= Decimal(range.lowerBound) && number <= Decimal(range.upperBound)
        case (.number(let range), .number(let number)): range.contains(number)
        case (.positive(let maximum), .number(let number)): number > 0 && number <= maximum
        case (.oneOf(let names), .string(let text)): names.contains(text)
        case (.color, .string(let text)): ThemeColor(text) != nil
        case (.key(let names), .string(let name)): acceptsKey(name, with: names, at: place)
        case (.gridKeys, .array(let rows)): acceptsGrid(rows, at: place)
        case (.shortcut(let orTap), .string(let text)): acceptsShortcut(text, orTap: orTap, at: place)
        case (.object(let keys), .object(let object)): acceptsObject(object, with: keys, at: place)
        default: false
        }
    }

    private mutating func acceptsObject(
        _ object: JSONObject, with keys: [SettingsKey], at place: SettingsPlace
    ) -> Bool {
        for (name, value) in object {
            if let key = keys.first(where: { $0.name == name }) {
                compare(value, with: key.rule, at: place.appending(name))
            } else {
                let names = keys.map(\.name).filter { !$0.hasPrefix("$") }.joined(separator: ", ")
                report(at: place.appending(name), "Arpino does not know this key. The keys here are \(names).")
            }
        }
        return true
    }

    private mutating func acceptsKey(_ name: String, with names: KeyNames, at place: SettingsPlace) -> Bool {
        do throws(SettingsRefusal) {
            try names.check(name)
            jobs.append(Job(place: place, key: name, modes: names.modes))
        } catch {
            report(at: place, error.message)
        }
        return true
    }

    private mutating func acceptsGrid(_ rows: [JSONValue], at place: SettingsPlace) -> Bool {
        let names = rows.map { row -> [String] in
            guard case .string(let text) = row else { return [] }
            return text.split(separator: " ").map(String.init)
        }
        guard names.count == 4, names.allSatisfy({ $0.count == 4 }) else { return false }
        for (index, row) in names.enumerated() {
            for name in row { _ = acceptsKey(name, with: .grid, at: place.appending("\(index)")) }
        }
        return true
    }

    private mutating func acceptsShortcut(_ text: String, orTap: Bool, at place: SettingsPlace) -> Bool {
        do throws(SettingsRefusal) {
            let shortcut = try ActivationShortcut(text: text, orTap: orTap)
            shortcuts.append((place, shortcut))
            // It works in every mode too.
            if let chord = shortcut.chord, chord.modifiers.isEmpty {
                jobs.append(Job(place: place, key: chord.physicalKey, modes: [.grid, .freeMode]))
            }
        } catch {
            report(at: place, error.message)
        }
        return true
    }

    // MARK: - Values that depend on each other

    /// One key has one job in the grid, and one job in Free Mode. If it already has two other jobs, the problem names
    /// the grid key, because a grid needs all of its keys.
    private mutating func compareJobs() {
        let jobs = jobs.sorted { position($0.place) < position($1.place) }
        for (index, job) in jobs.enumerated() {
            let others = jobs[..<index].filter {
                $0.key == job.key && !$0.modes.isDisjoint(with: job.modes) && !Self.mayShare($0.place, job.place)
            }
            guard let other = others.first(where: { $0.place.isIn("grid.keys") }) ?? others.first else { continue }
            report(at: job.place, "\"\(job.key)\" is already \(use(of: other.place)).", other: other.place)
        }
    }

    private func use(of place: SettingsPlace) -> String {
        if place.isIn("grid.keys") { return "a grid key" }
        return "used by \(place)" + (isInFile(place) ? "" : ", which has its default")
    }

    /// The left button in Free Mode may have the confirm key. Then this key clicks, and Free Mode stays open.
    private static func mayShare(_ first: SettingsPlace, _ second: SettingsPlace) -> Bool {
        [first, second].contains("actions.confirm") && [first, second].contains("freeMode.keys.leftButton")
    }

    /// One shortcut does one thing. One tap of a key is also the beginning of two.
    private mutating func compareShortcuts() {
        let shortcuts = shortcuts.sorted { position($0.place) < position($1.place) }
        for (index, (place, shortcut)) in shortcuts.enumerated() {
            guard let other = shortcuts[..<index].first(where: { $0.shortcut.conflicts(with: shortcut) }),
                  shortcut.chord?.modifiers.isEmpty != true else { continue }
            let name = shortcut.tap.map { "\"\($0.modifier.rawValue)\"" } ?? "This shortcut"
            report(at: place, "\(name) is already \(use(of: other.place)).", other: other.place)
        }
    }

    /// Text and lines are readable on their background, in both looks.
    private mutating func compareColors(of values: JSONValue) {
        guard case .string(let name)? = values["appearance.colorway"], let colorway = Colorway(rawValue: name)
        else { return }
        for (look, place) in [(OverlayLook.standard, SettingsPlace("appearance.colors")),
                              (.highContrast, "appearance.highContrast.colors")] {
            func color(_ part: OverlayColor) -> String {
                guard case .string(let own)? = values[place.appending(part.rawValue)] else {
                    return colorway.color(of: part, in: look)
                }
                return own
            }
            for (text, plate) in OverlayColor.readable {
                guard let ratio = ThemeColor.contrast(of: color(text), on: color(plate), over: color(.backdrop)),
                      ratio < look.lowestContrast,
                      // Every colorway is readable, so one of the three colors is in the file. The last one counts.
                      let last = [text, plate, .backdrop].map({ place.appending($0.rawValue) }).filter(isInFile)
                          .max(by: { position($0) < position($1) })
                else { continue }
                report(at: last, "The contrast of \(text) on \(plate) "
                    // 4.49 is not 4.5, so this rounds down.
                    + String(format: "is %.1f, but must be at least %g.", floor(ratio * 10) / 10, look.lowestContrast))
            }
        }
    }

    // MARK: - Places

    private func isInFile(_ place: SettingsPlace) -> Bool { file.places.values[place] != nil }

    /// Where a value is in the text. The defaults come before everything in the file.
    private func position(_ place: SettingsPlace) -> Int { file.places.values[place]?.lowerBound ?? -1 }

    /// A problem with a member of an object is at its key, so the line is right also if the value is an object.
    private mutating func report(
        at place: SettingsPlace, offset: Int? = nil, _ message: String, other: SettingsPlace? = nil
    ) {
        let offset = offset ?? file.places.keys[place] ?? file.places.values[place]?.lowerBound ?? 0
        found.append(Mistake(offset: offset, place: place, message: message, other: other))
    }

    /// The whole file has no name, and neither has a row of the grid.
    private static func named(_ place: SettingsPlace) -> SettingsPlace? {
        if place.names.isEmpty { return nil }
        return place.isIn("grid.keys") ? "grid.keys" : place
    }
}

private extension Decimal {
    /// `1.0` and `1e2` are whole numbers too.
    var isWhole: Bool {
        var number = self, rounded = Decimal()
        NSDecimalRound(&rounded, &number, 0, .plain)
        return rounded == number
    }
}
