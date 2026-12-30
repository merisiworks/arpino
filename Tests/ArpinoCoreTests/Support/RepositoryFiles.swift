import Foundation

/// Files of this checkout that the tests read.
enum RepositoryFiles {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
}

/// The texts that the tutorial shows as the words of the app's overlay.
enum TutorialPage {
    static func statuses() throws -> Set<String> {
        let page = try String(contentsOf: RepositoryFiles.root.appending(path: "tutorial/index.html"), encoding: .utf8)
        return Set(page.matches(of: /"status":"([^"]+)"/).map { String($0.1) })
    }
}
