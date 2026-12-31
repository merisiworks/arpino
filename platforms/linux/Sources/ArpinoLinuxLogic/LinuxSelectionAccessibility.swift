import Foundation

/// KWin can turn an unaccompanied Shift press into a latch, defer it, or
/// suppress it. Respect those options even if the user changes them while
/// Arpino is running. Never edit an accessibility preference.
public enum LinuxSelectionAccessibility {
    public static func allowsShift(environment: [String: String]) -> Bool {
        guard let home = LinuxConfigurationLocation.root(environment: environment) else { return false }
        let dirs = (environment["XDG_CONFIG_DIRS"] ?? "").split(separator: ":")
            .map(String.init).filter { $0.hasPrefix("/") }
        for root in [home] + (dirs.isEmpty ? ["/etc/xdg"] : dirs) {
            for file in ["kaccessrc", "kdeglobals", "system.kdeglobals"] {
                do {
                    let bytes = try readLinuxFile(root + "/" + file, limit: 1 << 20)
                    guard let text = String(data: bytes, encoding: .utf8), allowsShift(in: text) else { return false }
                } catch let error as LinuxFileError where error.code == ENOENT {
                    continue
                } catch { return false }
            }
        }
        return true
    }

    static func allowsShift(in text: String) -> Bool {
        var keyboard = false
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                keyboard = trimmed.hasPrefix("[Keyboard]")
                continue
            }
            guard keyboard, !trimmed.hasPrefix("#") else { continue }
            let fields = trimmed.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            // KConfig permits suffixes such as [$i] on groups and keys.
            let key = fields[0].prefix { $0 != "[" }.trimmingCharacters(in: .whitespaces)
            guard ["StickyKeys", "SlowKeys", "BounceKeys"].contains(key) else { continue }
            guard fields.count == 2,
                  ["false", "off", "no", "0"].contains(fields[1].trimmingCharacters(in: .whitespaces).lowercased())
            else { return false }
        }
        return true
    }
}
