import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Synchronization
import Testing
@testable import ArpinoLinuxLogic

@Suite("Quick Mode range selection")
struct LinuxSelectionModifierTests {
    private final class Probe: LinuxSelectionShiftProbe {
        func isNeutral() -> Bool { true }
        func hasOnlyShift(waitForPress: Bool) -> Bool { true }
    }

    private func request(_ id: String = "range", mode: SessionLaunchMode = .quick,
                         scope: OverlayScope = .activeWindow, extend: Bool = true) -> PointerEffectRequest {
        .init(effectID: id, session: .init(id: "selection", policyGeneration: 1, safetyEpoch: 1,
                                          expiresAtNanoseconds: .max, activationScope: scope, launchMode: mode),
              generations: .init(configuration: 1, display: 1, desktopContext: 1,
                                 capability: 1, presentation: 1, request: 1),
              plan: .moveAndPrimaryClick(target: .init(x: 10, y: 20)), extendsSelection: extend)
    }

    private struct Fixture {
        let mouse: SimulatedMouse
        let gate = LinuxOutputGate()
        let pointer: LinuxPointerSubmission
        let device: WindowsPointerDevice

        func prepare(_ request: PointerEffectRequest, permitted: Bool = true) -> Bool {
            pointer.prepareShift(for: request, authorize: { permitted })
        }

        init(onBroken: @escaping @Sendable () -> Void = {}) {
            mouse = SimulatedMouse(layout: LinuxDisplayLayout(outputs: [
                .init(name: "TEST-1", modeWidth: 1920, modeHeight: 1080, logicalX: 0, logicalY: 0,
                      logicalWidth: 1920, logicalHeight: 1080)
            ])!)
            pointer = LinuxPointerSubmission(port: mouse.port, gate: gate, cursor: mouse,
                                             layout: { [mouse] in mouse.layout }, readingLimit: 0.05,
                                             confirmationLimit: 0.05, makeShiftProbe: { Probe() }, onBroken: onBroken)
            device = pointer.device()
            gate.authorise(startedAt: gate.epoch)
            _ = device.isOutputPermitted()
        }
    }

    @Test func onlyAnAuthorisedQuickSelectionMayPressShift() {
        let f = Fixture()
        for invalid in [request(mode: .grid), request(scope: .pointerSelectedDisplay), request(extend: false)] {
            #expect(!f.prepare(invalid))
        }
        #expect(!f.prepare(request(), permitted: false))
        #expect(!f.pointer.pressWithShift(for: request()))
        #expect(f.mouse.sent.isEmpty)
    }

    @Test func theConfirmationIsConsumedOnceByItsOwner() throws {
        let f = Fixture(), owner = request(), other = request("other")
        try #require(f.prepare(owner))
        f.pointer.finishSelection(for: other)
        #expect(!f.pointer.pressWithShift(for: owner))
        #expect(!f.pointer.shiftIsCurrent(for: other))
        #expect(!f.device.send(.init(flags: WindowsMouseInput.MOUSEEVENTF_LEFTDOWN, extraInfo: 0)))
        try #require(f.pointer.shiftIsCurrent(for: owner))
        #expect(!f.pointer.pressWithShift(for: other))
        try #require(f.pointer.pressWithShift(for: owner))
        #expect(!f.pointer.pressWithShift(for: owner))
        #expect(!f.pointer.shiftIsCurrent(for: owner))
        f.pointer.releaseButtons()
        f.pointer.finishSelection(for: owner)
        #expect(f.mouse.sent == ["shift-down", "down", "up", "shift-up"])
    }

    @Test func renewedOutputPermissionCannotReviveTheSelection() throws {
        let f = Fixture(), owner = request()
        try #require(f.prepare(owner))
        try #require(f.pointer.shiftIsCurrent(for: owner))
        f.gate.revoke()
        f.gate.authorise(startedAt: f.gate.epoch)
        #expect(f.device.isOutputPermitted())
        #expect(!f.pointer.pressWithShift(for: owner))
        f.pointer.releaseButtons()
        #expect(f.mouse.sent == ["shift-down", "shift-up"])
    }

    @Test func aLateButtonReleaseCannotEndShiftForANewSelection() throws {
        let f = Fixture(), owner = request()
        try #require(f.prepare(owner))
        try #require(f.device.send(.init(flags: WindowsMouseInput.MOUSEEVENTF_LEFTUP, extraInfo: 0)))
        #expect(f.mouse.sent == ["shift-down"])
        try #require(f.pointer.shiftIsCurrent(for: owner))
        try #require(f.pointer.pressWithShift(for: owner))
        try #require(f.device.send(.init(flags: WindowsMouseInput.MOUSEEVENTF_LEFTUP, extraInfo: 0)))
        #expect(f.mouse.sent == ["shift-down", "down", "up", "shift-up"])
    }

    @Test func expiryReleasesWithoutWaitingForThePointerWorker() throws {
        let f = Fixture(), owner = request()
        try #require(f.prepare(owner))
        try #require(f.pointer.shiftIsCurrent(for: owner))
        let deadline = Date().addingTimeInterval(1)
        while f.mouse.sent.last != "shift-up" && Date() < deadline { usleep(2_000) }
        #expect(!f.pointer.pressWithShift(for: owner))
        #expect(f.mouse.sent == ["shift-down", "shift-up"])
    }

    @Test func aFailedReleaseRemovesTheDeviceAndReportsTheLoss() throws {
        let lost = Atomic(false)
        let f = Fixture(onBroken: { lost.store(true, ordering: .relaxed) }), owner = request()
        try #require(f.prepare(owner))
        f.mouse.setWorks(false)
        f.pointer.finishSelection(for: owner)
        let reported = lost.load(ordering: .relaxed)
        #expect(reported)
        #expect(f.mouse.port.isRemoved())
        #expect(f.mouse.sent == ["shift-down", "shift-up"])
        f.mouse.setWorks(true)
        try #require(f.pointer.restore())
        #expect(!f.pointer.shiftIsCurrent(for: owner))
        #expect(!f.pointer.pressWithShift(for: owner))
    }

    @Test func accessibilityOptionsAndUnknownValuesFailClosed() {
        for key in ["StickyKeys", "SlowKeys", "BounceKeys"] {
            for value in ["true", "1", "YES", "on", "", "unexpected"] {
                #expect(!LinuxSelectionAccessibility.allowsShift(in: "[Keyboard][$i]\n\(key)[$i]=\(value)"))
            }
            for value in ["false", "0", " NO ", "Off"] {
                #expect(LinuxSelectionAccessibility.allowsShift(in: "[Keyboard]\n\(key)=\(value)"))
            }
        }
        #expect(LinuxSelectionAccessibility.allowsShift(in: "[Other]\nStickyKeys=true\n[Keyboard]\n#SlowKeys=1"))
        #expect(!LinuxSelectionAccessibility.allowsShift(in: "[Keyboard]\nStickyKeys=true\nStickyKeys=false"))
    }

    @Test func preferencesAreReadAgainAtSelectionTimeAndLinksAreRefused() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let user = root.appendingPathComponent("user")
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let environment = ["XDG_CONFIG_HOME": user.path, "XDG_CONFIG_DIRS": root.path]
        let system = root.appendingPathComponent("kaccessrc")
        #expect(LinuxSelectionAccessibility.allowsShift(environment: environment))
        try Data("[Keyboard]\nSlowKeys=true".utf8).write(to: system)
        #expect(!LinuxSelectionAccessibility.allowsShift(environment: environment))
        try Data("[Keyboard]\nSlowKeys=false".utf8).write(to: system)
        #expect(LinuxSelectionAccessibility.allowsShift(environment: environment))
        try FileManager.default.createSymbolicLink(at: user.appendingPathComponent("kaccessrc"),
                                                  withDestinationURL: system)
        #expect(!LinuxSelectionAccessibility.allowsShift(environment: environment))
    }
}
