import Foundation

/// What System Settings calls the page for Arpino's permission, and the buttons on the way to it.
public struct PermissionPage: Equatable, Sendable {
    /// The way to the whole permission has two buttons. The blue one beside the first gives only a part of it.
    struct Buttons: Equatable, Sendable {
        let override: String
        /// Below the list of warnings.
        let allow: String
    }

    let name: String
    /// Nil before macOS 27.3, where the page has a switch for each app.
    let buttons: Buttons?

    /// The page has the same address in every version of macOS.
    public static let address = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    static let withSwitches = PermissionPage(name: "Device Control and Data Access", buttons: nil)
    static let withButtons = PermissionPage(
        name: "System & App Protection Override",
        buttons: Buttons(override: "Override System Protections", allow: "Allow System & App Protection Override"))

    /// The page in the macOS that runs. Since macOS 27.3, its words are in the language of the person: Arpino speaks
    /// English, but help that names other words than the page can lead to the wrong button. Before that, the page has
    /// only one switch for each app, and Arpino opens the page itself.
    static let current: PermissionPage = {
        guard #available(macOS 27.3, *) else { return withSwitches }
        return read(systemWords, languages: Locale.preferredLanguages) ?? withButtons
    }()

    /// The words of System Settings for this part of its window, in all its languages.
    static let systemWords = URL(filePath: "/System/Library/ExtensionKit/Extensions/SecurityPrivacyExtension.appex/"
        + "Contents/Resources/Localizable.loctable")

    /// Nil if macOS keeps its words in another way.
    static func read(_ file: URL, languages: [String]) -> PermissionPage? {
        guard let table = NSDictionary(contentsOf: file) as? [String: Any] else { return nil }
        // Without a language of the person, the first one counts.
        let known = ["en"] + table.keys.filter { $0 != "en" }.sorted()
        guard let language = Bundle.preferredLocalizations(from: known, forPreferences: languages).first,
              let words = table[language] as? [String: Any],
              let name = words["ACCESSIBILITY"] as? String,
              let override = words["ACCESSIBILITY_ADD_BYPASS"] as? String,
              let allow = words["ACCESSIBILITY_BYPASS_ALLOW"] as? String else { return nil }
        return PermissionPage(name: name, buttons: Buttons(override: override, allow: allow))
    }
}
