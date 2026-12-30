import AppKit
import Testing

@testable import ArpinoMac

/// The help beside a System Settings that the test moves. Nothing appears on the screen.
@MainActor
private final class HelpStage {
    static let screen = CGRect(x: 0, y: 0, width: 1500, height: 900)
    /// Nil while the person is in another app.
    var settings: CGRect? = CGRect(x: 100, y: 200, width: 700, height: 600)
    private(set) var timesShown = 0
    var now = ContinuousClock.now
    let help = PermissionHelp()

    init() {
        help.settingsFrame = { [unowned self] in settings }
        help.screens = { [Self.screen] }
        help.show = { [unowned self] _ in timesShown += 1 }
        help.now = { [unowned self] in now }
    }
}

@MainActor
@Suite("The help with the permission")
struct PermissionHelpTests {
    @Test("The help stands beside System Settings, on the side that has room", arguments: [
        ("right", CGRect(x: 100, y: 200, width: 700, height: 600), CGPoint(x: 812, y: 650)),
        ("left", CGRect(x: 700, y: 200, width: 700, height: 600), CGPoint(x: 388, y: 650)),
        ("no room", CGRect(x: 200, y: 200, width: 1100, height: 600), CGPoint(x: 988, y: 212)),
        ("partly below the screen", CGRect(x: 100, y: -500, width: 700, height: 600), CGPoint(x: 812, y: 0)),
    ])
    func place(name: String, settings: CGRect, origin: CGPoint) {
        let help = PermissionHelp.place(CGSize(width: 300, height: 150), beside: settings, on: HelpStage.screen)
        #expect(help == CGRect(x: origin.x, y: origin.y, width: 300, height: 150))
    }

    @Test("The help follows System Settings, hides while the person is in another app, and never takes the keys")
    func followsSystemSettings() throws {
        let stage = HelpStage()
        stage.settings = nil
        stage.help.begin()
        defer { stage.help.end() }
        #expect(stage.help.panel == nil && stage.help.isActive)

        stage.settings = CGRect(x: 100, y: 200, width: 700, height: 600)
        stage.help.follow()
        let panel = try #require(stage.help.panel)
        #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.becomesKeyOnlyIfNeeded)
        #expect(panel.frame.minX == 812 && panel.frame.maxY == 800)

        stage.settings = CGRect(x: 120, y: 150, width: 700, height: 600)
        stage.help.follow()
        #expect(panel.frame.minX == 832 && panel.frame.maxY == 750)

        stage.settings = nil
        stage.help.follow()
        #expect(stage.help.panel == nil && stage.help.isActive)
        stage.settings = CGRect(x: 120, y: 150, width: 700, height: 600)
        stage.help.follow()
        #expect(stage.help.panel != nil && stage.timesShown == 2)
    }

    @Test("Where the person puts the help, it stays until System Settings moves")
    func personMovesTheHelp() throws {
        let stage = HelpStage()
        stage.help.begin()
        defer { stage.help.end() }
        let panel = try #require(stage.help.panel)
        panel.setFrameOrigin(CGPoint(x: 20, y: 30))
        stage.help.follow()
        #expect(panel.frame.origin == CGPoint(x: 20, y: 30))
    }

    @Test("The help ends when the person closes it, and Check Permissions… brings it back")
    func personClosesTheHelp() throws {
        let stage = HelpStage()
        stage.help.begin()
        try #require(stage.help.panel).close()
        #expect(!stage.help.isActive && stage.help.panel == nil)
        stage.help.begin()
        #expect(stage.help.isActive && stage.help.panel != nil)
        stage.help.end()
        #expect(!stage.help.isActive && stage.help.panel == nil)
    }

    @Test("The help waits for the person for ten minutes. After that, System Settings is open for something else")
    func personStaysAway() {
        let stage = HelpStage(), settings = stage.settings
        stage.help.begin()
        defer { stage.help.end() }
        // They are there for a while.
        stage.now += .seconds(900)
        stage.help.follow()
        stage.settings = nil
        stage.now += .seconds(599)
        stage.help.follow()
        #expect(stage.help.isActive && stage.help.panel == nil)
        stage.settings = settings
        stage.help.follow()
        #expect(stage.help.panel != nil && stage.timesShown == 2)

        stage.settings = nil
        stage.now += .seconds(600)
        stage.help.follow()
        #expect(!stage.help.isActive)
        // The help also waits for the first visit.
        stage.help.begin()
        #expect(stage.help.isActive)
    }

    @Test("The help follows the person from step to step, and ends when the permission is there")
    func followsThePermission() throws {
        let stage = HelpStage()
        stage.help.page = .withButtons
        stage.help.begin()
        defer { stage.help.end() }
        let panel = try #require(stage.help.panel)
        let before = panel.frame
        stage.help.permission = .onlySomeApps
        #expect(stage.help.panel === panel && panel.frame.height < before.height)
        #expect(panel.frame.minX == before.minX && panel.frame.maxY == before.maxY)
        stage.help.permission = .missing
        #expect(panel.frame == before)
        stage.help.permission = .granted
        #expect(stage.help.panel == nil && !stage.help.isActive)
        // The person takes the permission away again.
        stage.help.permission = .missing
        #expect(stage.help.panel == nil && !stage.help.isActive)
    }

    @Test("The help names the page or the buttons of this macOS, and VoiceOver reads what the icon is for")
    func words() throws {
        let icon = "Icon of Arpino 2, to drag into System Settings"
        for (permission, page, words): (MacPermission, PermissionPage, [String]) in [
            (.missing, .withSwitches, [
                "In Device Control and Data Access, turn on Arpino 2.",
                "On already? The entry is from another build. Select it, click −, and drag this icon into the list.",
                "Not in the list? Drag this icon into it.",
                "Still missing? Quit System Settings, then open this page from Arpino again.",
            ]),
            (.missing, .withButtons, [
                "Add Arpino 2 to the list.",
                "1., Click + below the list, then Arpino 2.",
                "2., Click Override System Protections, not the blue button.",
                "3., Click OK at every warning, and scroll down for the last ones. Then click Allow System & App "
                    + "Protection Override.",
                "4., Enter your password.",
                "In the list already? The entry is from another build. Select it, click −, and start with step 1.",
                "Did + open a file dialog? Drag this icon into it, and click Add.",
                "The warnings name everything that an app could do with this permission. Arpino needs it to hear its "
                    + "keys, to find controls, and to click. It has no network code.",
            ]),
            (.onlySomeApps, .withButtons, [
                "Arpino 2 needs all apps, not only some.",
                "1., If a list of apps is still open, click Done.",
                "2., Select Arpino 2 in the list, and click −.",
                "3., Enter your password.",
                "After that, you can add Arpino 2 again. The next steps then appear here.",
            ]),
        ] {
            let steps = PermissionSteps(for: permission, on: page, appName: "Arpino 2")
            let hosted = try HostedAccessibility(
                PermissionHelpView(steps: steps), size: CGSize(width: 320, height: 460))
            defer { hosted.close() }
            #expect(hosted.elements().compactMap { $0.label ?? $0.textValue }.filter { !$0.isEmpty } == [icon] + words)
        }
    }

    @Test("The help calls the app as the list of System Settings does: by its file name")
    func nameInTheList() throws {
        let app = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "/My Arpino.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        #expect(PermissionHelp.nameInTheList(try #require(Bundle(url: app))) == "My Arpino")
    }
}
