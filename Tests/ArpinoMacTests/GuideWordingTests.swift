@testable import ArpinoCore
@testable import ArpinoMac
import Foundation
import Testing

/// The guides quote the words that Arpino shows, so a person can search for what they see. When a word changes in the
/// app, this test finds the guide.
@Suite("The guides quote Arpino's own words")
struct GuideWordingTests {
    private static func guide(_ name: String) throws -> String {
        try String(contentsOf: RepositoryFiles.root.appending(path: "docs/\(name)"), encoding: .utf8)
    }

    /// The first lines of the menu while Arpino stands like this.
    private static func menu(_ state: ListeningState, permission: MacPermission = .missing) -> MenuStatus {
        var content = MenuContent.example(state)
        if content.permission != .granted { content.permission = permission }
        return MenuStatus(content)
    }

    /// The start of a text, up to `end`: guides leave out the rest.
    private static func start(of text: String?, to end: String) throws -> String {
        let text = try #require(text)
        return String(text[..<(try #require(text.range(of: end))).lowerBound])
    }

    @Test("Troubleshooting quotes the menu's messages as they are")
    func menuMessages() throws {
        let guide = try Self.guide("troubleshooting.md")
        for words in [
            Self.menu(.phase(.paused)).headline,
            Self.menu(.phase(.ready)).headline,
            try Self.start(of: Self.menu(.after(.permissionLost, missing: .noPermission)).detail, to: "."),
            try Self.start(of: Self.menu(.after(.noPermission, missing: .noPermission)).detail, to: " in "),
            try Self.start(of: Self.menu(.after(.noPermission, missing: .noPermission), permission: .onlySomeApps)
                .detail, to: ","),
            try Self.start(of: Self.menu(.after(.tapFailure)).advice, to: "."),
            try Self.start(of: Self.menu(.after(.tapFailure, hasGivenUp: true)).advice, to: "."),
            try Self.start(of: Self.menu(.phase(.paused, releaseIsUnconfirmed: true)).advice, to: "."),
            try Self.start(of: MacSecureInputNotice.menuLine, to: ","),
        ] {
            #expect(guide.contains("*\(words)*"), "\(words)")
        }
    }

    @Test("Troubleshooting quotes the messages near the pointer as they are")
    func reasonsNearThePointer() throws {
        let guide = try Self.guide("troubleshooting.md")
        for (reason, words) in ClosingNoticeTests.reasons where reason != .keyClash(.scrollAndDrag) {
            #expect(guide.contains("**\(words).**") || guide.contains("**\(words)** ("), "\(reason)")
        }
        #expect(ClosingReason.keyClash(.scrollAndDrag).words.contains("scroll and drag keys"))
        #expect(guide.contains("(or *scroll and drag keys*)"))
    }

    @Test("Troubleshooting explains what the overlay says if there is no control, no label or no click")
    func answersOfTheOverlay() throws {
        let guide = try Self.guide("troubleshooting.md")
        let inQuickMode = QuickModeWithoutLabels.allCases.map(\.rawValue)
            + QuickModeStatus.noRoomForAreas.filter { $0.kind == .answer }.map(\.text)
            + [QuickModeStatus.controlChanged, QuickModeStatus.appDidNotAnswer]
        for words in OverlayGuidanceState.allCases.compactMap(\.answer) + inQuickMode {
            #expect(guide.contains("*\(words)*"), "\(words)")
        }
        #expect(guide.contains("*\(OverlayStatusFragment.clicksOff.compactText ?? "")*"))
    }

    private typealias Quote = (reason: SettingsFileProblem, end: String)

    @Test("Troubleshooting quotes the messages about the settings file")
    func settingsFile() throws {
        let problems = try #require(throws: SettingsProblems.self) { try SettingsDocument("[]") }
        let aboutTheFile: [Quote] = [
            (.linkLeadsNowhere, "."), (.notAFile, "."), (.tooLarge, "."), (.belongsToAnotherUser, "."),
            (.othersCanWrite, "."), (.listLetsOthersWrite, "."), (.system(ENOSPC), ":"),
        ]
        let aboutAChange: [Quote] = [
            (.readOnly, "."), (.folderIsReadOnly("/x"), " /x"), (.changeDoesNotFit([problems.first]), "."),
            (.busy, ","), (.changeIsLost, "."), (.changedBeforeImport, "."), (.system(ENOSPC), ":"),
        ]
        let sections = try Self.guide("troubleshooting.md").components(separatedBy: "\n## ")
        for (title, quotes) in [
            ("The settings file has an error", aboutTheFile), ("A change in Settings is not saved", aboutAChange),
        ] {
            let section = try #require(sections.first { $0.hasPrefix("\(title)\n") })
            for quote in quotes {
                let words = try Self.start(of: quote.reason.sentence, to: quote.end)
                #expect(section.contains("| *\(words)* |"), "\(title): \(words)")
            }
        }
    }

    @Test("Troubleshooting names the commands of the menu as the menu does")
    @MainActor
    func commands() throws {
        let guide = try Self.guide("troubleshooting.md")
        let menus = MenuUser().menus!
        for title in ["Turn On Pointer Actions", "Pause Arpino", "Release Mouse Button & Pause", "Resume Arpino",
                      "Check Permissions…", "Quit Arpino"] {
            menus.show(.example(.phase(.paused, releaseIsUnconfirmed: title.hasPrefix("Release"))))
            #expect(menus.statusMenu.item(withTitle: title) != nil, "\(title)")
            #expect(guide.contains("**\(title)**"), "\(title)")
        }
    }

    @Test("The guides name the page in System Settings as each version of macOS does",
          arguments: ["troubleshooting.md", "guide.md", "../INSTALL.md"])
    func permissionPage(name: String) throws {
        let guide = try Self.guide(name)
        for page in [PermissionPage.withSwitches, .withButtons] {
            #expect(guide.contains("**\(page.name)**"), "\(page.name)")
        }
    }

    @Test("The install guide names the buttons of System Settings as macOS does")
    func permissionButtons() throws {
        let guide = try Self.guide("../INSTALL.md"), buttons = try #require(PermissionPage.withButtons.buttons)
        for button in [buttons.override, buttons.allow] {
            #expect(guide.contains("**\(button)**"), "\(button)")
        }
    }
}
