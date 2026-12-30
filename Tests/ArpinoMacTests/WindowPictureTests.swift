import AppKit
@testable import ArpinoCore
import SwiftUI
import Testing

@testable import ArpinoMac

/// Draws the windows of the app for a person to look at, without opening the app:
///
///     ARPINO_PICTURES=/tmp/arpino swift test --no-parallel --filter WindowPictureTests
@MainActor
@Suite("Pictures of the windows", .enabled(if: pictureFolder != nil))
struct WindowPictureTests {
    private let looks: [(name: String, appearance: NSAppearance.Name, contrast: ColorSchemeContrast)] = [
        ("light", .aqua, .standard), ("dark", .darkAqua, .standard),
        ("light-contrast", .accessibilityHighContrastAqua, .increased),
        ("dark-contrast", .accessibilityHighContrastDarkAqua, .increased),
    ]

    @Test("Draws Getting Started in every situation that a person can meet")
    func gettingStarted() throws {
        for situation in GettingStartedSituation.all {
            try draw("GettingStarted-\(situation.name)", GettingStartedView(
                state: situation.state, perform: { _ in }, pressYellowButton: {}))
        }
    }

    @Test("Draws the window beside System Settings")
    func permissionHelp() throws {
        for (name, permission, page): (String, MacPermission, PermissionPage) in [
            ("27.2", .missing, .withSwitches), ("27.3", .missing, .withButtons),
            ("27.3-only-some-apps", .onlySomeApps, .withButtons), ("this-Mac", .missing, .current),
        ] {
            try draw("PermissionHelp-\(name)", PermissionHelpView(
                steps: PermissionSteps(for: permission, on: page, appName: "Arpino")))
        }
    }

    private func draw(_ name: String, _ view: some View) throws {
        for look in looks {
            // As in the window of the active app. The appearance alone does not raise the contrast of SwiftUI.
            let view = view.environment(\.appearsActive, true).environment(\._colorSchemeContrast, look.contrast)
            let size = NSHostingView(rootView: view).fittingSize
            try writePicture("\(name)-\(look.name)", of: view, size: size, look: look.appearance)
        }
    }

    // In these pictures, the chosen row of the list of panes is black. On the screen, macOS draws it.

    @Test("Draws every pane of Settings, first at its usual size and then with everything in it")
    func settings() async throws {
        let person = try await SettingsPerson(#"{ "loupe": { "enabled": true } }"#)
        for pane in SettingsPane.allCases {
            person.editor.pane = pane
            try writeSettings(pane.rawValue, person)
            try writeSettings("\(pane.rawValue)-whole", person, height: pane == .shortcuts ? 1_500 : 1_100)
        }
    }

    @Test("Draws Settings while something is not saved, with a wrong file, and with the list of an import")
    func settingsWithProblems() async throws {
        let person = try await SettingsPerson("{}", showing: .behavior)
        try person.type("0", in: "nudge.step")
        try person.press(.keyReturn, "\r")
        try writeSettings("refused-number", person)

        person.editor.pane = .appearance
        person.editor.look = .highContrast
        for (color, value) in [("border", "#BB9966"), ("selection", "#FFFFFF")] {
            try person.type(value, in: "appearance.highContrast.colors.\(color)")
            try person.press(.keyReturn, "\r")
        }
        try writeSettings("unreadable-color", person, height: 1_100)

        person.editor.pane = .shortcuts
        person.layOut()
        person.editor.give("S", to: .gridKey(0))
        person.editor.startRecording(.gridKey(5))
        try writeSettings("swapped-and-recording", person, height: 1_100)
        person.editor.stopRecording()

        let other = ##"""
            { "actions": { "click": "O" }, "drag": null, "appearance": { "colors": { "border": "#BB9966" } } }
            """##
        let file = ImportedSettings(name: "mine.json", document: try SettingsDocument(other))
        for look in looks {
            try writePicture("Settings-import-\(look.name)", of: ImportSheet(file: file, editor: person.editor),
                             size: CGSize(width: 620, height: 400), look: look.appearance)
        }
        try person.folder.write(#"{ "nudge": { "step": "far" } }"#)
        #expect(await eventually { person.store.problem != nil })
        try writeSettings("wrong-file", person)
    }

    private func writeSettings(_ name: String, _ person: SettingsPerson, height: CGFloat = 600) throws {
        for look in looks {
            try writePicture("Settings-\(name)-\(look.name)", of: SettingsView(editor: person.editor),
                             size: CGSize(width: 900, height: height), look: look.appearance)
        }
    }
}
