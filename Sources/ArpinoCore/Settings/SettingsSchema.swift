import Foundation

/// The rules of the settings file, written for people and for their editors.
public enum SettingsSchema {
    /// Where the schema is on the web, for editors.
    static let address = "https://raw.githubusercontent.com/merisiworks/arpino/main/docs/config.schema.json"

    /// A settings file with every key and its default. A comment says what each key does.
    public static let defaults = commented(SettingsRules.all, indentation: "") + "\n"

    /// The JSON Schema, for editors that check a file while a person types. `docs/config.schema.json` is this text.
    public static let json = schema(for: SettingsRules.all, description:
        "A key that is not in the file has its default. Arpino also refuses a key with two "
            + "jobs, a shortcut that macOS uses or that has a modifier twice, and text that is hard to read.")

    static func schema(for keys: [SettingsKey], description: String) -> String {
        JSONValue.object([
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "title": "Arpino settings file",
            "description": .string(description),
        ] + members(for: .object(keys)) + [
            "$defs": .object(JSONObject([KeyNames.action, .repeatAction, .freeMode, .freeModeScroll].map {
                ($0.id, ["enum": .array($0.names.map(JSONValue.string))])
            }) + ["tap": ["enum": .array(taps)], "keyShortcut": ["type": "string", "pattern": .string(keyShortcut)]]),
        ]).text() + "\n"
    }

    // MARK: - The defaults

    static func commented(_ keys: [SettingsKey], indentation: String) -> String {
        let inner = indentation + "  "
        let members = keys.compactMap { key -> String? in
            guard let standard = key.name == "$schema" ? .string(address) : key.standard else { return nil }
            let hasDefaults = key.rule.keys.contains { $0.standard != nil }
            let value = hasDefaults ? commented(key.rule.keys, indentation: inner) : standard.line
            return "\(inner)// \(key.description)\n\(inner)\(JSONValue.quoted(key.name)): \(value)"
        }
        return "{\n\(members.joined(separator: ",\n"))\n\(indentation)}"
    }

    // MARK: - The schema

    private static func members(for rule: SettingsRule) -> JSONObject {
        switch rule {
        case .version: ["const": 1]
        case .text(let maximum): ["type": "string", "maxLength": .number(Decimal(maximum))]
        case .boolean: ["type": "boolean"]
        case .whole(let range):
            ["type": "integer", "minimum": .number(Decimal(range.lowerBound)),
             "maximum": .number(Decimal(range.upperBound))]
        case .number(let range):
            ["type": "number", "minimum": .number(range.lowerBound), "maximum": .number(range.upperBound)]
        case .positive(let maximum): ["type": "number", "exclusiveMinimum": 0, "maximum": .number(maximum)]
        case .oneOf(let names): ["enum": .array(names.map(JSONValue.string))]
        case .color: ["type": "string", "pattern": "^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"]
        case .key(let names): ["$ref": .string("#/$defs/\(names.id)")]
        case .gridKeys:
            ["type": "array", "minItems": 4, "maxItems": 4,
             "items": ["type": "string", "pattern": .string("^ *\(gridKey)( +\(gridKey)){3} *$")]]
        case .shortcut(orTap: false): ["$ref": "#/$defs/keyShortcut"]
        case .shortcut(orTap: true): ["anyOf": [["$ref": "#/$defs/tap"], ["$ref": "#/$defs/keyShortcut"]]]
        case .object(let keys):
            ["type": "object", "additionalProperties": false, "properties": .object(JSONObject(keys.map { key in
                var members: JSONObject = ["description": .string(key.description)]
                if let standard = key.standard, key.rule.keys.isEmpty { members.set(standard, for: "default") }
                return (key.name, .object(members + Self.members(for: key.rule)))
            }))]
        case .orNull(let rule): ["anyOf": [["type": "null"], .object(members(for: rule))]]
        }
    }

    private static let gridKey = "(\(KeyNames.grid.names.joined(separator: "|")))"

    /// A list, so that an editor can offer the taps.
    private static let taps = ["tap", "doubleTap"].flatMap { tap in
        ActivationGestureModifier.allCases.map { JSONValue.string("\(tap) \($0.rawValue)") }
    }

    /// F13 to F20 with any modifiers, or another key with two modifiers, of which one is control or command.
    private static let keyShortcut: String = {
        let anyModifier = "((\(KeyModifier.allCases.map(\.rawValue).joined(separator: "|")))\\+)"
        let mainModifier = "((control|command)\\+)"
        let two = "(\(mainModifier)\(anyModifier)+|\(anyModifier)+\(mainModifier)\(anyModifier)*)"
        return "^(\(anyModifier)*(\(KeyNames.freeFunctionKeys.joined(separator: "|")))"
            + "|\(two)(\(KeyNames.all.joined(separator: "|"))))$"
    }()
}
