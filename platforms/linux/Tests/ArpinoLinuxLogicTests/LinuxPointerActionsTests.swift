import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

private final class Choice: @unchecked Sendable {
    private let lock = NSLock()
    private var last: WindowsPointerActionsStatus?
    private var saves: [Bool] = []
    private let savedOn: Bool
    private let canSave: Bool

    init(_ savedOn: Bool = false, canSave: Bool = true) {
        self.savedOn = savedOn
        self.canSave = canSave
    }

    var preference: WindowsPointerActionsPreference {
        WindowsPointerActionsPreference(savedOn: savedOn, save: { [self] enabled in
            lock.withLock { saves.append(enabled) }
            return canSave
        }, show: { [self] status in lock.withLock { last = status } })
    }

    var status: WindowsPointerActionsStatus? { lock.withLock { last } }
    var written: [Bool] { lock.withLock { saves } }
}

@Suite("Linux Pointer Actions")
struct LinuxPointerActionsTests {
    @Test func firstLaunchIsAPreviewAndEnablingRequiresAnIdleListener() throws {
        let choice = Choice(), app = try AppRig(pointerActions: choice.preference)
        #expect(choice.status?.enabled == false && choice.status?.canEnable == true)
        try #require(app.openGrid())
        #expect(app.drawing.contains {
            if case .text(let label) = $0 { label.string.contains("Clicks off") } else { false }
        })
        app.onUI { $0.setPointerActionsEnabled(true) }
        #expect(choice.written.isEmpty && choice.status?.enabled == false)
        app.chooseAlmost()
        app.edge(Key.d, false)
        app.tap(Key.space)
        #expect(app.mouse.sent.isEmpty)
        if app.phase == .previewing { app.tap(Key.esc) }
        try #require(app.eventually { app.phase == .ready })
        app.onUI { $0.setPointerActionsEnabled(true) }
        #expect(choice.written == [true] && choice.status?.enabled == true)
        try #require(app.openGrid())
        app.chooseAlmost()
        app.edge(Key.d, false)
        #expect(app.eventually { app.mouse.sent == ["move", "down", "up"] })
    }

    @Test func previewFreeModeCannotMoveScrollOrDrag() throws {
        let choice = Choice(), app = try AppRig(pointerActions: choice.preference)
        try #require(app.openGrid())
        app.tap(Key.m)
        app.edge(Key.d, true)
        usleep(150_000)
        app.edge(Key.d, false)
        app.tap(103) // Up
        app.edge(Key.space, true)
        usleep(200_000)
        app.edge(Key.space, false)
        app.tap(Key.esc)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func freeModeMarksTheDragOriginOnlyWhilePreviewingAMovementWithAButton() throws {
        let choice = Choice(), app = try AppRig(pointerActions: choice.preference)
        func markers() -> [WindowsDrawRect] {
            app.drawing.compactMap {
                if case .pendingDragOrigin(let rect, _, _) = $0 { rect } else { nil }
            }
        }
        func badge(_ name: String) -> WindowsDrawText? {
            for case .text(let text) in app.drawing where text.string == name { return text }
            return nil
        }
        try #require(app.openGrid())
        app.tap(Key.m)
        app.edge(Key.space, true)
        try #require(app.eventually { badge("PENDING") != nil })
        #expect(markers().isEmpty)
        app.edge(Key.d, true)
        try #require(app.eventually { !markers().isEmpty })
        let mark = try #require(markers().first)
        #expect(mark.width == 28 && mark.height == 28)
        #expect(mark.x + 14 == 960 && mark.y + 14 == 540)
        let pending = try #require(badge("PENDING DRAG"))
        #expect(pending.box.width >= 100)
        app.edge(Key.d, false)
        try #require(app.eventually { markers().isEmpty && badge("PENDING") != nil })
        app.edge(Key.space, false)
        #expect(app.eventually { badge("PENDING") == nil })
        app.tap(Key.esc)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func savedOnSurvivesLockAndPauseAndDoesNotWriteThePreference() throws {
        let choice = Choice(true), app = try AppRig(pointerActions: choice.preference)
        try #require(choice.status?.enabled == true)
        #expect(choice.status?.listening == true)
        app.onUI { $0.handle(systemEvent: .sessionLocked) }
        #expect(!app.gate.isOpen)
        #expect(choice.status?.listening == false)
        app.onUI { $0.handle(systemEvent: .sessionUnlocked) }
        try #require(app.eventually { app.phase == .ready && app.gate.isOpen })
        #expect(choice.status?.listening == true)
        app.onUI { $0.togglePause() }
        #expect(!app.gate.isOpen)
        #expect(choice.status?.listening == false)
        app.onUI { $0.setInteractiveSettingsOpen(true) }
        #expect(choice.status?.listening == false)
        app.onUI { $0.setInteractiveSettingsOpen(false) }
        app.onUI { $0.togglePause() }
        try #require(app.eventually { app.phase == .ready && app.gate.isOpen })
        #expect(choice.status?.enabled == true && choice.status?.listening == true)
        #expect(choice.written.isEmpty)
        try #require(app.openGrid())
        app.chooseAlmost()
        app.edge(Key.d, false)
        #expect(app.eventually { app.mouse.clicks == 1 })
    }

    @Test func recoveringFromLockCannotStartTheKeyboardWhileEditingSettings() throws {
        let choice = Choice(), app = try AppRig(pointerActions: choice.preference)
        try #require(app.gate.isOpen)
        app.onUI { $0.setInteractiveSettingsOpen(true) }
        #expect(!app.gate.isOpen)
        app.onUI { $0.handle(systemEvent: .sessionLocked) }
        app.onUI { $0.handle(systemEvent: .sessionUnlocked) }
        try #require(app.eventually { app.phase == .ready })
        app.onUI { $0.setPointerActionsEnabled(true) }
        #expect(!app.gate.isOpen && choice.status?.canEnable == false && choice.written.isEmpty)
        app.onUI { $0.setInteractiveSettingsOpen(false) }
        try #require(app.eventually { app.gate.isOpen && choice.status?.canEnable == true })
        try #require(app.openGrid())
        app.tap(Key.esc)
    }

    @Test func aLateSettingsCloseCannotUndoEmergencyPause() throws {
        let choice = Choice(true), app = try AppRig(pointerActions: choice.preference)
        app.onUI { $0.setInteractiveSettingsOpen(true) }
        app.onUI { $0.emergencyReleaseAndPause() }
        app.onUI { $0.setInteractiveSettingsOpen(false) }
        #expect(!app.gate.isOpen && choice.status?.enabled == false && choice.status?.emergencyLocked == true)
    }

    @Test func turningOffBeforeTheLastReleaseDropsTheClickAndKeepsPreviewAvailable() throws {
        let choice = Choice(true), app = try AppRig(pointerActions: choice.preference)
        try #require(app.openGrid())
        app.chooseAlmost()
        let old = app.gate.epoch
        app.onUI { $0.setPointerActionsEnabled(false) }
        #expect(!app.gate.permits(old))
        app.edge(Key.d, false)
        #expect(choice.written == [false] && choice.status?.enabled == false)
        #expect(app.mouse.sent.isEmpty && app.kernel.grabbed.isEmpty)
        try #require(app.openGrid())
        app.chooseAlmost()
        app.edge(Key.d, false)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func turningOffDuringADragReleasesTheButtonEvenWhenSavingFails() throws {
        let choice = Choice(true, canSave: false), app = try AppRig(pointerActions: choice.preference)
        try #require(app.openGrid())
        app.tap(Key.m)
        usleep(150_000)
        app.edge(Key.space, true)
        try #require(app.eventually { app.mouse.isPressed })
        app.onUI { $0.setPointerActionsEnabled(false) }
        #expect(!app.mouse.isPressed)
        #expect(choice.status?.saveFailed == true && choice.status?.enabled == false)
        #expect(choice.written == [false])
        app.edge(Key.space, false)
        #expect(app.mouse.sent.filter { $0 == "down" || $0 == "up" } == ["down", "up"])
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func emergencyReleaseBlocksManualAndAutomaticEnableUntilRelaunch() throws {
        let choice = Choice(true), app = try AppRig(pointerActions: choice.preference)
        try #require(app.openGrid())
        app.onUI { $0.emergencyReleaseAndPause() }
        try #require(choice.status?.emergencyLocked == true && choice.status?.enabled == false)
        app.onUI { $0.togglePause() }
        app.onUI { $0.setPointerActionsEnabled(true) }
        #expect(choice.status?.enabled == false && choice.status?.canEnable == false)
        #expect(choice.written.isEmpty && choice.status?.savedOn == true)
        try #require(app.openGrid())
        app.chooseAlmost()
        app.edge(Key.d, false)
        #expect(app.mouse.sent.isEmpty)
        app.onUI { $0.setPointerActionsEnabled(false) }
        #expect(choice.written == [false] && choice.status?.savedOn == false)
    }

    @Test func aHookFaultDoesNotRepeatTheSavedConsent() throws {
        let choice = Choice(true), app = try AppRig(pointerActions: choice.preference)
        try #require(choice.status?.enabled == true)
        app.onUI { $0.hookStatusChanged(.lost) }
        #expect(app.eventually { choice.status?.enabled == false })
        app.onUI { $0.togglePause() }
        #expect(choice.status?.enabled == false && choice.written.isEmpty)
    }
}
