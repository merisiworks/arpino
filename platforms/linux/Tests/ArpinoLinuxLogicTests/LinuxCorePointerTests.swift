@testable import ArpinoCore
@testable import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import Testing

@Suite("ArpinoCore on the Linux pointer device")
struct LinuxCorePointerTests {
    private final class Rig: @unchecked Sendable {
        let layout = LinuxDisplayLayout(outputs: [
            .init(name: "Panel", modeWidth: 2400, modeHeight: 1350, logicalX: 0, logicalY: 0,
                  logicalWidth: 1600, logicalHeight: 900)
        ])!
        var permitted = true
        var arrives = true
        var records: [WindowsMouseInput] = []
        var notifications = 0
        let session = SessionToken(number: 12)
        let generations = PointerEffectGenerations(configuration: 1, display: 2, capability: 3, presentation: 4, request: 5)
        var request: PointerEffectRequest {
            .init(effectID: "action", session: session, generations: generations,
                  plan: .moveAndClick(target: .init(x: 120, y: 75), button: .secondary))
        }
        var drag: PointerDragOwner { .init(session: session, button: .primary, generations: generations) }
        func pointer(frontApps: LinuxFrontAppChanges? = nil) -> LinuxCorePointer {
            LinuxCorePointer(device: .init(
                send: { self.records.append($0); return true },
                cursorPixel: { .init(x: 180, y: 112) },
                facts: { .init(monitors: self.layout.monitors, desktop: self.layout.desktop, buttonsSwapped: false) },
                isOutputPermitted: { self.permitted }, isTargetPermitted: { _ in true },
                cursorPixelNear: { self.arrives ? $0 : nil }
            ), authority: {
                self.permitted ? LinuxPointerPermission(configuration: 1, display: 2, capability: 3,
                                                        monitors: self.layout.monitors) : nil
            }, frontApps: frontApps)
        }
        func post(_ step: PointerEffectPrimitive, on output: LinuxCorePointer) -> PointerPrimitiveOutputResult {
            output.post(step, submissionProbe: { _ in true }, submissionIsCurrent: { true }) { _ in
                self.notifications += 1
            }
        }
    }

    @Test(arguments: [1.0, 1.25, 1.45, 1.5, 1.75, 2.0])
    func freeModeReadsBackWholePositionsWithoutDrift(scale: Double) throws {
        let screen = LinuxOutput(name: "Panel", modeWidth: Int32(1280 * scale), modeHeight: Int32(800 * scale),
                                 logicalX: 0, logicalY: 0, logicalWidth: 1280, logicalHeight: 800)
        let monitors = try #require(LinuxDisplayLayout(outputs: [screen])).monitors
        for i in 0..<720 {
            let sent = DesktopPoint(x: Double(120 + i), y: Double(25 + (i % 41)))
            let pixel = try #require(LinuxCoreGeometry.pixel(sent, in: monitors))
            let seen = try #require(LinuxCoreGeometry.cursorPoint(pixel, in: monitors))
            if seen != sent {
                Issue.record("Lost a whole point at \(scale)×, sent \(sent) and read \(seen)")
                return
            }
        }
        for i in 0..<100 {
            let pixel = WindowsPhysicalPixel(x: Int32(i), y: 37)
            let point = try #require(LinuxCoreGeometry.cursorPoint(pixel, in: monitors))
            #expect(LinuxCoreGeometry.pixel(point, in: monitors) == pixel)
        }
    }

    @Test func secondaryClickUsesScaledPixelsAndBothEdges() {
        let rig = Rig(), output = rig.pointer()
        #expect(output.begin(rig.request) == .ready)
        for step in rig.request.plan.primitives { #expect(rig.post(step, on: output) == .posted) }
        #expect(rig.notifications == 3)
        #expect(rig.records.count == 3)
        #expect(rig.records[1].flags == WindowsMouseInput.MOUSEEVENTF_RIGHTDOWN)
        #expect(rig.records[2].flags == WindowsMouseInput.MOUSEEVENTF_RIGHTUP)
        #expect(WindowsPointerInputPlanner.pixel(forNormalised: rig.records[0].dx, origin: 0, extent: 2400) == 180)
        #expect(WindowsPointerInputPlanner.pixel(forNormalised: rig.records[0].dy, origin: 0, extent: 1350) == 112)
    }

    @Test func onlyMovesAndPressesRegisterTheirActualDevicePixelsForFocus() {
        let rig = Rig(), owner = rig.drag
        nonisolated(unsafe) var targets: [WindowsPhysicalPixel] = []
        let changes = LinuxFrontAppChanges(now: { 0 }, target: { targets.append($0); return Int32(targets.count) })
        let output = rig.pointer(frontApps: changes)
        #expect(output.begin(rig.request) == .ready)
        for step in rig.request.plan.primitives { #expect(rig.post(step, on: output) == .posted) }
        output.finish(effectID: rig.request.effectID)
        let start = WindowsPhysicalPixel(x: 180, y: 112)
        #expect(targets == [start, start] && changes.isOwn(2))

        for step in [PointerDragPrimitive.buttonDown, .move(to: .init(x: 152, y: 64)), .buttonUp] {
            #expect(output.postDrag(step, owner: owner, from: nil, submissionProbe: { _ in true },
                                    submissionIsCurrent: { true }, holdIsCurrent: { true }, didSubmit: {}) == .posted)
        }
        #expect(targets == [start, start, start, .init(x: 228, y: 96)] && changes.isOwn(4))
    }

    @Test func revokedInsideProbeAndMissedArrivalCannotPress() {
        let rig = Rig(), output = rig.pointer()
        #expect(output.begin(rig.request) == .ready)
        let move = rig.request.plan.primitives[0]
        #expect(rig.post(move, on: output) == .posted)
        rig.arrives = false
        #expect(rig.post(.buttonDown(.secondary), on: output) == .failedBeforePosting)
        rig.arrives = true
        let status = output.post(.buttonDown(.secondary), submissionProbe: { _ in rig.permitted = false; return true },
                                 submissionIsCurrent: { true }, didSubmit: { _ in Issue.record("Unexpected press") })
        #expect(status == .failedBeforePosting)
        #expect(rig.records.count == 1)
    }

    @Test func cleanupSurvivesPermissionLossAndHasOneOwner() {
        let rig = Rig(), output = rig.pointer()
        #expect(output.begin(rig.request) == .ready)
        for step in rig.request.plan.primitives.prefix(2) { #expect(rig.post(step, on: output) == .posted) }
        rig.permitted = false
        #expect(output.releaseForRecovery(.primary, expectedOwner: rig.request) == .failedBeforePosting)
        #expect(output.releaseForRecovery(.secondary, expectedOwner: rig.request) == .posted)
        #expect(output.releaseForRecovery(.secondary, expectedOwner: rig.request) == .posted)
        #expect(rig.records.count == 3)
        #expect(rig.records.last?.flags == WindowsMouseInput.MOUSEEVENTF_RIGHTUP)
    }

    @Test func dragReleaseDoesNotWaitForLiveReads() {
        let rig = Rig(), output = rig.pointer(), owner = rig.drag
        func press(_ held: Bool) -> PointerPrimitiveOutputResult {
            output.postDrag(.buttonDown, owner: owner, from: nil, submissionProbe: { _ in true },
                            submissionIsCurrent: { true }, holdIsCurrent: { held }, didSubmit: {})
        }
        #expect(press(false) == .withheld)
        #expect(rig.records.isEmpty)
        #expect(press(true) == .posted)
        #expect(output.releaseDragForRecovery(owner: rig.drag) == .failedBeforePosting)
        let moved = output.postDrag(.move(to: .init(x: 152, y: 64)), owner: owner, from: nil,
                                    submissionProbe: { _ in
            output.releaseDragForRecovery(owner: owner) == .posted
        }, submissionIsCurrent: { true }, holdIsCurrent: { true }, didSubmit: { Issue.record("late move") })
        #expect(moved == .failedBeforePosting)
        #expect(rig.records.map(\.flags) == [WindowsMouseInput.MOUSEEVENTF_LEFTDOWN, WindowsMouseInput.MOUSEEVENTF_LEFTUP])
    }
}
