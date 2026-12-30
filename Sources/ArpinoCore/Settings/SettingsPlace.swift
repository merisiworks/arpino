import Foundation

/// A place in the settings file, such as `freeMode.keys.up`.
public struct SettingsPlace: Hashable, Sendable {
    /// The names on the way there. A value in a list has its number, from 0.
    let names: [String]

    func appending(_ name: String) -> SettingsPlace { SettingsPlace(names: names + [name]) }

    /// Whether this is the other place or a part of it.
    public func isIn(_ other: SettingsPlace) -> Bool { names.starts(with: other.names) }
}

extension SettingsPlace: ExpressibleByStringLiteral, CustomStringConvertible {
    public init(stringLiteral text: String) { names = text.split(separator: ".").map(String.init) }
    public var description: String { names.joined(separator: ".").visible }
}

extension String {
    /// The text with an escape for each character that nobody can see. The keys of a file can have any characters, also
    /// those that give commands to Terminal.
    var visible: String {
        unicodeScalars.map { character in
            switch character.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: String(format: "\\u%04x", character.value)
            default: String(character)
            }
        }.joined()
    }
}
