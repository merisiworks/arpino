import Foundation

/// A narrow bridge for native editors outside the SwiftUI application.
/// The parser, field names and key lists stay in one place.
package enum PlatformSettings {
    package static let keys = [
        "opening": KeyNames.all, "action": KeyNames.action.names, "grid": KeyNames.grid.names,
        "repeat": KeyNames.repeatAction.names, "free": KeyNames.freeMode.names,
        "scroll": KeyNames.freeModeScroll.names
    ]
    package static let places = Set(SettingsRules.places)

    /// Change defaults and wording by field. In particular the default tap is
    /// only one choice in the schema, and every other tap remains valid.
    package static func documentation(
        defaults: ArpinoSettings, description: String, notes: [SettingsPlace: String]
    ) -> (example: String, schema: String) {
        func localized(_ keys: [SettingsKey], in parent: SettingsPlace) -> [SettingsKey] {
            keys.map { key in
                let place = parent.appending(key.name)
                let text = notes[place] ?? key.description
                if case .object(let children) = key.rule {
                    return SettingsKey(key.name, text, localized(children, in: place))
                }
                let standard = key.standard == nil ? nil : defaults.values[place] ?? key.standard
                return SettingsKey(key.name, text, key.rule, standard)
            }
        }
        let keys = localized(SettingsRules.all, in: "")
        return (SettingsSchema.commented(keys, indentation: "") + "\n",
                SettingsSchema.schema(for: keys, description: description))
    }

    package static func object(_ data: Data) -> JSONObject? {
        guard data.count <= SettingsDocument.maximumBytes,
              case .object(let fields) = try? JSONParser.parse(data).value else { return nil }
        return fields
    }

    package static func colors(_ overrides: [OverlayColor: String]) -> JSONValue {
        .object(JSONObject(OverlayColor.allCases.compactMap { part in
            overrides[part].map { (part.rawValue, .string($0)) }
        }))
    }
}
