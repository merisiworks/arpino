import ArpinoCore

/// A key or a shortcut that a person can record.
enum KeySlot: Hashable {
    /// A setting with one key or one shortcut.
    case setting(SettingsPlace)
    /// One of the 16 grid keys, from 0.
    case gridKey(Int)

    /// Where the settings file has it.
    var place: SettingsPlace {
        switch self {
        case .setting(let place): place
        case .gridKey: "grid.keys"
        }
    }

    /// What the settings file has for it. Nil if the setting is off.
    func text(in settings: ArpinoSettings) -> String? {
        switch self {
        case .gridKey(let index): return settings.runtime.gridKeys.keys[index]
        case .setting(let place):
            // A person can write the modifiers of a shortcut in any order.
            if case .shortcut(_, let shortcut)? = SettingsRow.at(place)?.control { return shortcut(settings)?.text }
            return settings.key(at: place)
        }
    }

    /// In a sentence.
    func title(in settings: ArpinoSettings) -> String {
        switch self {
        case .setting(let place): SettingsRow.at(place)?.title ?? place.description
        case .gridKey(let index): "the grid key \(KeyLegends.name(of: settings.runtime.gridKeys.keys[index]))"
        }
    }
}

/// The change that gives a key to a slot. If another slot has this key, the two change places.
struct KeyChange {
    let values: [SettingsPlace: JSONValue]
    let swapped: KeySlot?

    /// Throws what is wrong if neither the key alone nor the swap is possible.
    init(_ text: String, for slot: KeySlot, in document: SettingsDocument) throws(SettingsProblems) {
        let settings = document.settings, alone = Self.values([slot: text], in: settings)
        do throws(SettingsProblems) {
            _ = try document.changed(by: .values(alone))
            (values, swapped) = (alone, nil)
        } catch {
            // A key can have a job in the grid and another one in Free Mode.
            let others = Set(error.places.compactMap { place in
                place == "grid.keys" ? settings.runtime.gridKeys.index(of: text).map(KeySlot.gridKey) : .setting(place)
            }).subtracting([slot])
            guard others.count == 1, let other = others.first, other.text(in: settings) == text,
                  let old = slot.text(in: settings),
                  case let both = Self.values([slot: text, other: old], in: settings),
                  (try? document.changed(by: .values(both))) != nil else { throw error }
            (values, swapped) = (both, other)
        }
    }

    /// The settings file has the grid keys in one value.
    private static func values(
        _ texts: [KeySlot: String], in settings: ArpinoSettings
    ) -> [SettingsPlace: JSONValue] {
        var values: [SettingsPlace: JSONValue] = [:]
        for (slot, text) in texts {
            switch slot {
            case .setting(let place): values[place] = .string(text)
            case .gridKey(let number):
                let rows = values[slot.place] ?? settings.values[slot.place]
                values[slot.place] = rows?.replacingGridKey(number, with: text)
            }
        }
        return values
    }
}

extension SettingsProblems {
    /// The settings that are wrong together. A key with two jobs is a problem of both.
    var places: [SettingsPlace] { all.flatMap { [$0.place, $0.other] }.compactMap { $0 } }
}

extension SettingsEditor {
    /// The one key press that a recorder takes. Nil if macOS does not say which key it is.
    func record(_ event: KeyEvent?) {
        guard let slot = recording else { return }
        let seen = seenByRecorder
        stopRecording()
        // A key such as Home has only its number, so no setting can name it.
        guard let event, MacInputEventAdapter.keyCodes[event.physicalKey] != nil else {
            return tell("Arpino can't use this key. Choose another one.", at: .setting(slot.place))
        }
        guard event.physicalKey != GridKeys.cancel else { return }
        let chord = KeyChord(physicalKey: event.physicalKey, modifiers: event.modifiers)
        if slot.place.isIn("shortcuts") {
            // The settings file refuses these keys by their place on a US keyboard. This layout can have another Q.
            guard !chord.locksTheScreen else {
                return tell("macOS uses this shortcut. Choose another one.", at: .setting(slot.place))
            }
            return give(ActivationShortcut.press(chord).text, to: slot, seen: seen)
        }
        guard chord.modifiers.isEmpty else {
            return tell("Press one key without modifiers.", at: .setting(slot.place))
        }
        give(chord.physicalKey, to: slot, seen: seen)
    }

    /// Gives a key or a shortcut to a slot, and says what else has changed or why it is not possible.
    ///
    /// - Parameter seen: The settings when the person began to choose, if that was earlier. Another program can have
    ///   changed one of two keys since then, and the two do not change places then.
    func give(_ text: String, to slot: KeySlot, seen: ArpinoSettings? = nil) {
        finishStep()
        let old = store.settings
        do throws(SettingsProblems) {
            let change = try KeyChange(text, for: slot, in: store.document)
            let isSaved = try store.change(
                .values(change.values, seen: self.seen(at: change.values.keys, in: seen)),
                name: SettingsRow.at(slot.place)?.change ?? "")
            guard isSaved, let other = change.swapped else { return }
            let titles = "\(slot.title(in: old)) and \(other.title(in: old))"
            tell("\(titles.prefix(1).uppercased())\(titles.dropFirst()) have changed places.",
                 at: .setting(slot.place))
        } catch {
            // Without a place, it is not about the key.
            tell(SettingsRow.sentence(for: error.first) + (error.first.place == nil ? "" : " Choose another one."),
                 at: .setting(slot.place))
        }
    }
}
