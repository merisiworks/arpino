import Testing

@testable import ArpinoMac

@Suite("The version in the menu")
struct AppVersionLineTests {
    @Test("The line has the name, the version and the build of the app that is running")
    func fullLine() {
        #expect(AppVersionLine.text(info: [
            "CFBundleName": "Arpino", "CFBundleShortVersionString": "1.0.0", "CFBundleVersion": "1",
        ]) == "Arpino 1.0.0 (1)")
        #expect(AppVersionLine.text(info: [
            "CFBundleName": "Arpino", "CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "47",
        ]) == "Arpino 1.2.3 (47)")
    }

    @Test("The line leaves out what the app does not know, and never guesses a version")
    func missingParts() {
        #expect(AppVersionLine.text(info: ["CFBundleShortVersionString": "1.0.0"]) == "Arpino 1.0.0")
        #expect(AppVersionLine.text(info: ["CFBundleShortVersionString": "1.0.0", "CFBundleVersion": "1"])
            == "Arpino 1.0.0 (1)")
        #expect(AppVersionLine.text(info: nil) == AppVersionLine.unknown)
        #expect(AppVersionLine.text(info: [:]) == AppVersionLine.unknown)
    }

    @Test("A version that is not a short line of text counts as missing", arguments: [
        String(repeating: "9", count: 80), "1.0.0\nSupport: elsewhere",
    ])
    func unusableVersion(version: String) {
        #expect(AppVersionLine.text(info: ["CFBundleShortVersionString": version, "CFBundleVersion": "1"])
            == AppVersionLine.unknown)
        #expect(AppVersionLine.text(info: ["CFBundleShortVersionString": 7]) == AppVersionLine.unknown)
    }
}
