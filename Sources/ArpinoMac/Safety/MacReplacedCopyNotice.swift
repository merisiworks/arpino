import Foundation

/// Notices that another version was installed over the app that runs. When a person then opens the new app, macOS often
/// brings the running copy forward and starts no new one. So the running copy must say it itself. It compares its own
/// version with the Info.plist on disk.
public enum MacReplacedCopyNotice {
    /// A line for Getting Started. It says "different", because the version on disk can also be older.
    public static let line = "A different version of Arpino was installed. Quit Arpino, then open it again."

    /// False when one of the two versions is not known.
    public static func bundleWasReplaced(
        running: MacSingleInstanceGuard.Build?, bundleURL: URL
    ) -> Bool {
        guard let running, let installed = installedVersion(bundleURL: bundleURL) else { return false }
        return installed != running
    }

    /// Reads the file each time. `Bundle` would give its answer from memory.
    static func installedVersion(bundleURL: URL) -> MacSingleInstanceGuard.Build? {
        let url = bundleURL.appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        guard let data = try? Data(contentsOf: url),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any]
        else { return nil }
        return MacSingleInstanceGuard.Build(infoDictionary: info)
    }
}
