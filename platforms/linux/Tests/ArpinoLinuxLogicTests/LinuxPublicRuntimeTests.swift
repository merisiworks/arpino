import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing
@testable import ArpinoLinuxLogic

@Suite("Public runtime through the Linux input, overlay and pointer stack", .serialized)
struct LinuxPublicRuntimeTests {
    private final class Desktop {
        let home: URL
        let app: AppRig
        var path: URL { home.appendingPathComponent("arpino/config.json") }
        var strings: [String] {
            app.drawing.compactMap { if case .text(let text) = $0 { return text.string }; return nil }
        }

        init(_ text: String = #"{"controls":{"guided":false}}"#, scale: Int32 = 1,
             window: FrontWindow? = nil, controls: (any LinuxAccessibleApplication)? = nil,
             clicks: Bool = true, locked: Bool = false) throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            home = root
            try FileManager.default.createDirectory(at: root.appendingPathComponent("arpino"),
                                                    withIntermediateDirectories: true)
            try Data(text.utf8).write(to: root.appendingPathComponent("arpino/config.json"))
            let layout = LinuxDisplayLayout(outputs: [
                .init(name: "Test", modeWidth: 1920 * scale, modeHeight: 1080 * scale, logicalX: 0, logicalY: 0,
                      logicalWidth: 1920, logicalHeight: 1080)
            ])!
            app = try AppRig(windowSource: window, pointerActions: WindowsPointerActionsPreference(
                savedOn: clicks, save: { _ in true }, show: { _ in }),
                quickConnect: { pid, _ in pid == 42 ? controls : nil }, layout: layout, linuxRoot: root.path,
                lockedAtLaunch: locked)
        }

        deinit {
            app.onLinuxUI { $0.ensureHookStopped(waitingForReleaseUpTo: 1) }
            try? FileManager.default.removeItem(at: home)
        }
    }

    @Test(arguments: [Int32(1), 2])
    func gridNarrowsAndClicksOnTheThirdRelease(scale: Int32) throws {
        let desktop = try Desktop(scale: scale), app = desktop.app
        try #require(app.openGrid())
        try #require(app.eventually { desktop.strings.contains("AA") && desktop.strings.contains("YY") })
        #expect(desktop.strings.count == 257)
        app.tap(Key.a)
        #expect(desktop.strings.count == 17)
        app.tap(Key.s)
        #expect(desktop.strings.count == 17)
        let small = app.drawing.compactMap { command -> WindowsDrawRect? in
            guard case .text(let text) = command, ["A", "S"].contains(text.string) else { return nil }
            return text.box
        }
        try #require(small.count == 2)
        // Each label plate is inset by one point. The physical targets are
        // still spaced a full cell apart on either display.
        #expect(small[0].width == 28 * Double(scale))
        #expect(small[1].x - small[0].x == 30 * Double(scale))
        app.edge(Key.d, true)
        #expect(app.mouse.clicks == 0)
        app.edge(Key.d, false)
        try #require(app.eventually { app.mouse.sent.last == "up" }, "\(app.mouse.sent) \(desktop.strings.suffix(1))")
        #expect(app.mouse.clicks == 1)
        #expect(abs(app.mouse.lastMove.x - 195) < 1.1)
        #expect(abs(app.mouse.lastMove.y - 8) < 1.1)
        #expect(app.eventually { app.phase == .ready && app.drawing.isEmpty })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func backspaceRetractsClickAndNudgeWorksBeforeFirstKey() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.edge(Key.space, true)
        app.tap(14) // Backspace
        app.edge(Key.space, false)
        #expect(app.mouse.clicks == 0)
        app.edge(Key.leftShift, true)
        app.tap(106) // Right
        app.edge(Key.leftShift, false)
        app.tap(Key.space)
        try #require(app.eventually { app.mouse.clicks == 1 })
        #expect(abs(app.mouse.lastMove.x - 970) < 1.1)
    }

    @Test func f13LaunchAndRightClick() throws {
        let desktop = try Desktop(#"{"shortcuts":{"grid":"F13"}}"#), app = desktop.app
        app.tap(Key.rightCtrl)
        #expect(app.phase == .ready)
        app.tap(183)
        try #require(app.phase == .previewing)
        app.edge(49, true) // N
        #expect(app.mouse.clicks == 0)
        app.edge(49, false)
        #expect(app.eventually { app.mouse.sent.last == "up" })
        #expect(app.mouse.clicks == 1)
    }

    @Test func missingWindowExplainsTheFailureAndNeverCoversTheNextGrid() throws {
        let desktop = try Desktop(), app = desktop.app
        app.tap(100)
        try #require(app.eventually(1) { desktop.strings.first?.contains("front window") == true },
                     "\(app.phase as Any) \(desktop.strings.prefix(2))")
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
        try #require(app.openGrid())
        #expect(app.eventually { desktop.strings.contains("AA") })
        #expect(!desktop.strings.contains { $0.contains("readable front window") })
        app.tap(Key.esc)
        #expect(app.eventually { app.drawing.isEmpty })
    }

    @Test func quickExactNameSearchAndLastLook() throws {
        let controls = NamedControls(), window = FrontWindow()
        let desktop = try Desktop(window: window, controls: controls), app = desktop.app
        app.tap(100)
        try #require(app.eventually(1) { desktop.strings.contains("A") }, "\(desktop.strings)")
        for key: UInt16 in [53, 53, 31, 30, 47, 18] { app.tap(key) } // //save
        #expect(app.mouse.clicks == 0)
        app.tap(Key.space)
        try #require(app.eventually(1) { app.mouse.sent.last == "up" }, "\(desktop.strings) \(app.mouse.sent)")
        #expect(app.mouse.clicks == 1)
        #expect(!window.expectedReadings.isEmpty)
    }

    @Test func changedQuickTargetNeverReceivesAPress() throws {
        let controls = Controls(), window = FrontWindow()
        let desktop = try Desktop(window: window, controls: controls), app = desktop.app
        app.tap(100)
        try #require(app.eventually(1) { desktop.strings.contains("A") })
        app.tap(Key.a)
        controls.set(.changeRole)
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.clicks == 0)
    }

    @Test func aMissingNameCannotMakeAPartialMatchUnique() throws {
        final class PartialNames: Controls, LinuxButtonNaming, @unchecked Sendable {
            override func children(of path: String?, limit: Int) throws -> [String] {
                if path == "root" { return ["first", "second"] }
                return try super.children(of: path, limit: limit)
            }
            override func bounds(_ path: String) throws -> DesktopRect {
                if path == "second" { return .init(x: 270, y: 40, width: 100, height: 60) }
                return try super.bounds(path)
            }
            override func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) -> Bool {
                control == "second" || super.hit(window: window, control: control, at: point, role: role)
            }
            func buttonName(_ path: String, nativeRole: UInt32) throws -> String? {
                path == "first" ? "Save" : String(repeating: "x", count: 1_000)
            }
        }
        let desktop = try Desktop(window: FrontWindow(), controls: PartialNames()), app = desktop.app
        app.tap(100)
        try #require(app.eventually(1) { desktop.strings.contains("A") })
        app.tap(53); app.tap(31) // /s
        try #require(app.eventually(1) { desktop.strings.joined().contains("Some names are missing") },
                     "\(desktop.strings)")
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
    }

    @Test func guidedSelectionKeepsTheFaintGridAndAllowsThirdKey() throws {
        let controls = Cell(), window = FrontWindow(frame: Cell.frame)
        let desktop = try Desktop(#"{"controls":{"moveToOnlyControl":false}}"#, window: window, controls: controls)
        let app = desktop.app
        try #require(app.openGrid())
        app.tap(Key.a); app.tap(Key.a)
        try #require(app.eventually(1) { controls.hits > 0 && desktop.strings.contains("A") },
                     "\(controls.hits) \(desktop.strings)")
        let labels = app.drawing.compactMap { item -> WindowsDrawText? in
            if case .text(let text) = item, text.string.count == 1 { return text }
            return nil
        }
        #expect(labels.count == 16)
        #expect(labels.first?.color.alpha ?? 1 <= 0.18)
        app.tap(Key.d)
        app.settle()
        #expect(app.mouse.clicks == 0)
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 1 })
        #expect(app.mouse.lastMove.x > 60)
    }

    @Test func startsWithPreviewOnInvalidConfigAndProtectsEmergencyPause() throws {
        let desktop = try Desktop("{ broken"), app = desktop.app
        try #require(app.openGrid())
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
        try Data("{}".utf8).write(to: desktop.path)
        app.onLinuxUI { $0.reloadConfiguration(); $0.setPointerActionsEnabled(true) }
        try #require(app.openGrid())
        app.tap(Key.space)
        try #require(app.eventually(1) { app.mouse.clicks == 1 })
        app.onLinuxUI { $0.emergencyReleaseAndPause() }
        #expect(app.phase == .paused)
        app.onLinuxUI { $0.togglePause(); $0.setPointerActionsEnabled(true) }
        try #require(app.openGrid())
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.clicks == 1)
    }

    @Test func freeModeSwitchingScrollAndReturnToGrid() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.tap(Key.m)
        try #require(app.eventually(1) { desktop.strings.joined().contains("FREE") }, "\(desktop.strings)")
        app.tap(51) // Comma scrolls down
        #expect(app.eventually(1) { app.mouse.sent.contains("wheel") })
        app.tap(34) // G returns to the grid
        #expect(app.eventually(1) { desktop.strings.contains("AA") })
        app.tap(Key.esc)
        #expect(app.eventually(1) { app.phase == .ready })
    }

    @Test func tapToDragPicksUpAtChosenTargetAndReleases() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.tap(Key.a); app.tap(Key.s)
        app.tap(22) // U
        try #require(app.eventually(1) { app.mouse.isPressed }, "\(app.mouse.sent) \(desktop.strings)")
        app.tap(Key.d); app.tap(Key.d)
        app.tap(22)
        #expect(app.eventually(1) { app.mouse.sent.last == "up" })
        #expect(app.mouse.clicks == 1)
        #expect(app.mouse.lastMove.x > 250)
        #expect(!app.mouse.isPressed)
    }

    @Test func lockDuringDragAndUnlockNeedFreshInput() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.tap(Key.a); app.tap(Key.s); app.tap(22)
        try #require(app.eventually(1) { app.mouse.isPressed })
        app.onLinuxUI { $0.handle(systemEvent: .sessionLocked) }
        #expect(app.eventually(1) { !app.mouse.isPressed })
        #expect(app.kernel.grabbed.isEmpty)
        app.onLinuxUI { $0.handle(systemEvent: .sessionUnlocked) }
        #expect(app.eventually(1) { app.phase == .ready })
        #expect(app.mouse.clicks == 1)
    }

    @Test func initialUnlockRestoresTheSavedChoiceOnlyWhenReady() throws {
        let desktop = try Desktop(locked: true), app = desktop.app
        #expect(app.phase == .unavailable && !app.onLinuxUI { $0.diagnostics.hookInstalled })
        #expect(app.mouse.sent.isEmpty && app.kernel.grabbed.isEmpty)
        app.onLinuxUI { $0.handle(systemEvent: .sessionUnlocked) }
        try #require(app.eventually { app.phase == .ready && app.onLinuxUI { $0.diagnostics.hookInstalled } })
        try #require(app.openGrid())
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 1 && app.mouse.sent.last == "up" })
    }

    @Test func aBrokenStreamRecoversInPreviewUntilManuallyEnabled() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.chooseAlmost()
        app.onKeys { app.engine.streamWasLost() }
        app.onLinuxUI { $0.hookStatusChanged(.lost) }
        app.kernel.key(Key.d, 0, on: Rig.board)
        try #require(app.phase == .unavailable)
        #expect(app.kernel.grabbed.isEmpty && app.mouse.sent.isEmpty)
        try #require(app.eventually { app.phase == .ready && app.onLinuxUI { $0.diagnostics.hookInstalled } })
        try #require(app.openGrid())
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
        app.onLinuxUI { $0.setPointerActionsEnabled(true) }
        try #require(app.openGrid())
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 1 && app.mouse.sent.last == "up" })
    }

    @Test func newBindingsWaitForTheActiveGridAndBadEditsNeverReplaceThem() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        let start = app.onLinuxUI { $0.diagnostics.configurationGeneration }
        try Data(#"{"shortcuts":{"grid":"tap rightShift"}}"#.utf8).write(to: desktop.path)
        app.onLinuxUI { $0.reloadConfiguration() }
        #expect(app.onLinuxUI { $0.diagnostics.configurationGeneration } == start)
        app.tap(Key.esc)
        try #require(app.eventually { app.onLinuxUI { $0.diagnostics.configurationGeneration } > start })
        app.tap(Key.rightCtrl)
        #expect(app.phase == .ready)
        app.tap(54)
        try #require(app.phase == .previewing)
        app.tap(Key.esc)
        try Data("{".utf8).write(to: desktop.path)
        app.onLinuxUI { $0.reloadConfiguration() }
        app.tap(54)
        #expect(app.phase == .previewing)
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 1 })
    }

    @Test func unlockDuringEditingResumesOnlyAfterClosingTheEditor() throws {
        let desktop = try Desktop(clicks: false), app = desktop.app
        app.onLinuxUI { $0.setInteractiveSettingsOpen(true) }
        app.onLinuxUI { $0.handle(systemEvent: .sessionLocked) }
        #expect(!app.onLinuxUI { $0.diagnostics.hookInstalled })
        app.onLinuxUI { $0.handle(systemEvent: .sessionUnlocked) }
        #expect(!app.onLinuxUI { $0.diagnostics.hookInstalled })
        app.onLinuxUI { $0.reloadConfiguration(); $0.setInteractiveSettingsOpen(false) }
        #expect(app.eventually { app.phase == .ready && app.onLinuxUI { $0.diagnostics.hookInstalled } })
        app.onLinuxUI { $0.togglePause(); $0.setInteractiveSettingsOpen(true) }
        app.onLinuxUI { $0.handle(systemEvent: .sessionLocked); $0.handle(systemEvent: .sessionUnlocked) }
        app.onLinuxUI { $0.setInteractiveSettingsOpen(false) }
        #expect(!app.onLinuxUI { $0.diagnostics.hookInstalled })
        #expect(app.onLinuxUI { $0.diagnostics.userPaused })
    }

    @Test func rightAltAsAltGrAndAKeyHeldAcrossATapDoNotOpenAMode() throws {
        let desktop = try Desktop(), app = desktop.app
        app.edge(100, true); app.tap(Key.a); app.edge(100, false)
        #expect(app.phase == .ready)
        app.edge(Key.a, true); app.tap(Key.rightCtrl); app.edge(Key.a, false)
        #expect(app.phase == .ready)
        #expect(app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func rightAltDoesNotHideTheReleaseOfAKeyPressedBeforeIt() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.edge(Key.space, true)
        app.edge(100, true)
        app.edge(Key.space, false)
        app.edge(100, false)
        // The click key is up, so its click is decided and the mode is over.
        try #require(app.eventually { app.phase == .ready })
        let clicks = app.mouse.clicks
        #expect(!app.mouse.isPressed && app.kernel.grabbed.isEmpty)
        // The same key works the next time. Core must not think it is still down.
        try #require(app.openGrid())
        app.tap(Key.space)
        #expect(app.eventually { app.mouse.clicks == clicks + 1 && !app.mouse.isPressed })
    }

    @Test func anAltGrCharacterStillGoesToTheFrontApp() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        let before = desktop.strings.count
        app.edge(100, true); app.edge(Key.a, true)
        app.edge(100, false); app.edge(Key.a, false)
        #expect(app.phase == .previewing && desktop.strings.count == before)
        #expect(app.kernel.desktop.log.suffix(4) == ["100 down", "30 down", "100 up", "30 up"])
        #expect(app.kernel.desktop.orphanReleases == 0)
        app.tap(Key.a)
        #expect(app.eventually { desktop.strings.count == 17 })
    }

    @Test(arguments: [Key.a, UInt16(102), UInt16(148)]) // AltGr+A, Home and a programmable key
    func aKeyThatGoesToTheFrontAppCancelsAWaitingClick(code: UInt16) throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.edge(Key.space, true)
        if code == Key.a { app.edge(100, true) }
        app.tap(code)
        if code == Key.a { app.edge(100, false) }
        app.edge(Key.space, false)
        app.settle()
        #expect(app.phase == .ready && app.mouse.sent.isEmpty)
        #expect(app.kernel.grabbed.isEmpty && app.kernel.desktop.orphanReleases == 0)
        #expect(app.kernel.desktop.log.contains("\(code) down"))
        #expect(app.kernel.desktop.log.contains("\(code) up"))
    }

    @Test(arguments: [0, AppRig.focusTarget])
    func anotherAppInFrontTakesBackAClickThatStillWaits(target: Int32) throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.edge(Key.space, true)
        // Arpino has not moved the pointer, so the app came by itself.
        app.onLinuxUI { $0.frontAppChanged(target: target) }
        try #require(app.eventually { app.phase == .ready })
        app.edge(Key.space, false)
        app.settle()
        #expect(app.mouse.sent.isEmpty)
        #expect(app.kernel.grabbed.isEmpty && app.kernel.desktop.orphanReleases == 0)
        #expect(desktop.strings == ["Click cancelled because another app came to the front."])
        // Keys typed on without looking mean nothing until a pause of 0.4 seconds.
        usleep(500_000)
        try #require(app.openGrid())
        app.tap(Key.space)
        #expect(app.eventually { app.mouse.clicks == 1 && !app.mouse.isPressed })
    }

    @Test func anAppRaisedByArpinosOwnClickDoesNotTakeBackTheNextOne() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.tap(48) // B keeps the grid open
        app.tap(Key.space)
        try #require(app.eventually { app.mouse.clicks == 1 && !app.mouse.isPressed })
        app.settle()
        app.edge(Key.space, true)
        app.onLinuxUI { $0.frontAppChanged(target: AppRig.focusTarget) }
        #expect(app.phase == .previewing)
        // That click explains one change. The next one has another reason.
        app.onLinuxUI { $0.frontAppChanged(target: AppRig.focusTarget) }
        #expect(app.eventually { app.phase == .ready })
        app.edge(Key.space, false)
        app.settle()
        #expect(app.mouse.clicks == 1)
    }

    @Test(arguments: [0, AppRig.focusTarget + 1])
    func aDifferentAppCoveringThePreviousTargetStillCancelsTheNextClick(target: Int32) throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.tap(48) // Continuous Grid
        app.tap(Key.space)
        try #require(app.eventually { app.mouse.clicks == 1 && !app.mouse.isPressed })
        app.settle()
        app.edge(Key.space, true)
        app.onLinuxUI { $0.frontAppChanged(target: target) }
        try #require(app.eventually { app.phase == .ready })
        app.edge(Key.space, false)
        app.settle()
        #expect(app.mouse.clicks == 1 && !app.mouse.isPressed && app.kernel.grabbed.isEmpty)
        #expect(desktop.strings == ["Click cancelled because another app came to the front."])
    }

    @Test func onlyTheNextFocusChangeCanMatchARecentSubmittedAction() {
        final class Clock: @unchecked Sendable { var time: UInt64 = 5 }
        let clock = Clock(), changes = LinuxFrontAppChanges(now: { clock.time }, target: { _ in nil })
        #expect(!changes.isOwn(1))
        #expect(changes.submitting(1, { true }))
        clock.time += LinuxFrontAppChanges.maximumDelay
        #expect(changes.isOwn(1))
        #expect(!changes.isOwn(1))
        #expect(changes.submitting(2, { true }))
        clock.time += LinuxFrontAppChanges.maximumDelay + 1
        #expect(!changes.isOwn(2))
        #expect(changes.submitting(3, { true }))
        #expect(!changes.isOwn(0))
        #expect(!changes.isOwn(3))
        #expect(changes.submitting(4, { true }))
        #expect(changes.submitting(nil, { true }))
        #expect(!changes.isOwn(4))
        // The compositor can notify us as soon as the device accepts input.
        #expect(changes.submitting(5, { changes.isOwn(5) }))
        #expect(!changes.isOwn(5))
        #expect(!changes.submitting(6, { false }))
        #expect(!changes.isOwn(6))
    }

    @Test func aCancelledTapTracksEveryMouseButtonUntilItsRelease() throws {
        let desktop = try Desktop()
        let input = try #require(desktop.app.coreInput)
        var session = input.session(now: { 0 }, takeAndLocate: { nil }, heldButtons: { 0 }, onSlowDecision: { _ in })
        func edge(_ index: UInt8, _ down: Bool) -> Bool? {
            session.observePointer(.init(kind: .button(index: index, isDown: down)), timestampNanoseconds: 1)
        }
        #expect(edge(1, true) == true)
        #expect(edge(2, true) == nil)
        #expect(edge(1, false) == nil)
        #expect(session.pointerWatching && !session.shortcutButtonsAreUp)
        #expect(edge(2, false) == false)
        #expect(!session.pointerWatching && session.shortcutButtonsAreUp)
        session.restartGestures(heldKeyIdentities: [], heldButtonMask: 1, modifiersNeutral: true, cutoffNanoseconds: 2)
        #expect(session.pointerWatching)
        session.restartGestures(heldKeyIdentities: [], heldButtonMask: 0, modifiersNeutral: true, cutoffNanoseconds: 3)
        #expect(!session.pointerWatching && session.shortcutButtonsAreUp)
    }

    @Test func escapeDuringDragReleasesWithoutDisconnectingOrRevokingAnOrdinaryClick() throws {
        let desktop = try Desktop(), app = desktop.app
        try #require(app.openGrid())
        app.tap(Key.a); app.tap(Key.s); app.tap(22)
        try #require(app.eventually(1) { app.mouse.isPressed })
        let epoch = app.gate.epoch
        app.edge(Key.esc, true)
        try #require(app.eventually(1) { app.mouse.sent.last == "up" && app.phase == .ready })
        app.edge(Key.esc, false)
        #expect(app.gate.epoch == epoch)
        #expect(app.kernel.grabbed.isEmpty && app.kernel.desktop.orphanReleases == 0)
        try #require(app.openGrid())
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 2 && app.mouse.sent.last == "up" })
    }
}
