import Foundation
import Testing

@testable import ArpinoMac

/// Some apps describe the web pages in their windows only later, or only on request. The files in the app tell it.
struct PageDescriptionTests {
    private func pages(of app: URL?, asksChromiumApps: Bool = true) -> PageDescription {
        PageDescription(ofAppIn: app, asksChromiumApps: asksChromiumApps)
    }

    @Test("VS Code and Spotify can get a request for their pages if the person allows it. Firefox needs a moment",
          arguments: [
        ("Contents/Frameworks/Electron Framework.framework", .ofElectron, .never),
        ("Contents/Frameworks/Chromium Embedded Framework.framework", .ofSpotify, .never),
        ("Contents/MacOS/XUL", .afterAMoment, .afterAMoment),
        ("Contents/Frameworks/Another.framework", .atFirstQuestion, .atFirstQuestion),
    ] as [(String, PageDescription, PageDescription)])
    func pages(path: String, description: PageDescription, withoutRequests: PageDescription) throws {
        let app = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        try FileManager.default.createDirectory(at: app.appending(path: path), withIntermediateDirectories: true)
        #expect(pages(of: app) == description)
        #expect(pages(of: app, asksChromiumApps: false) == withoutRequests)
    }

    @Test("A program that is no app has nothing special")
    func noApp() {
        #expect(pages(of: nil) == .atFirstQuestion)
    }
}
