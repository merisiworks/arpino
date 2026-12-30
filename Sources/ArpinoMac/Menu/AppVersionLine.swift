import Foundation

/// The one line a person can read and quote in a support request, for example "Arpino 1.0.0 (1)". It is read from the
/// app bundle, never hard-coded, so it always names the build that is running.
public enum AppVersionLine {
    public static let unknown = "Arpino version unknown"

    /// `info` is the bundle's Info.plist dictionary.
    public static func text(info: [String: Any]?) -> String {
        guard let info,
              let version = clean(info["CFBundleShortVersionString"]) else {
            return unknown
        }
        let name = clean(info["CFBundleName"]) ?? "Arpino"
        guard let build = clean(info["CFBundleVersion"]) else {
            return "\(name) \(version)"
        }
        return "\(name) \(version) (\(build))"
    }

    public static func text(bundle: Bundle = .main) -> String {
        text(info: bundle.infoDictionary)
    }

    /// Only short plain strings are shown; anything else counts as missing.
    private static func clean(_ value: Any?) -> String? {
        guard let text = (value as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty, text.count <= 32,
            !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return text
    }
}
