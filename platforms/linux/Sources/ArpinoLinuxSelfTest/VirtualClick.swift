import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// The real pointer planner, Linux mapping, cursor readback and final gates.
/// The port only writes test records to stdout. window-check.py can apply
/// these to its own private virtual KWin while the overlay is still visible.
func checkVirtualClick(
    _ target: RuntimeQuickModeConfirmedTarget, disable: Bool, range: Bool, layout: LinuxDisplayLayout,
    cursor: any LinuxCursorSource, windows: LinuxWindowProvider, window: any RuntimeWindowSessionAuthorizing
) throws {
    let gate = LinuxOutputGate()
    try require(gate.authorise(startedAt: gate.epoch), "output gate did not open")
    defer { _ = gate.revoke() }
    let port = LinuxPointerPort(write: { frame in
        if frame.count == 2, frame[0].type == 3, frame[0].code == 0, frame[1].type == 3, frame[1].code == 1 {
            // Decode the emitted ABS_X and ABS_Y, independently of the target.
            let x = Double(frame[0].value) * Double(layout.logicalWidth) / 65536
            let y = Double(frame[1].value) * Double(layout.logicalHeight) / 65536
            report("Virtual pointer", "move", "\(x) \(y)")
        } else if frame == [LinuxPointerEvent(1, 0x110, 1)] {
            report("Virtual pointer", "down", "primary")
        } else if frame == [LinuxPointerEvent(1, 0x110, 0)] {
            report("Virtual pointer", "up", "primary")
        } else if range, frame == [LinuxPointerEvent(1, LinuxKeyTable.leftShift, 1)] {
            report("Virtual pointer", "shift-down", "Left Shift")
        } else if range, frame == [LinuxPointerEvent(1, LinuxKeyTable.leftShift, 0)] {
            report("Virtual pointer", "shift-up", "Left Shift")
        } else { return false }
        return true
    }, remove: {}, isRemoved: { false }, restore: { false })
    let makeShift: (@Sendable () -> (any LinuxSelectionShiftProbe)?)?
    if range {
        try require(LinuxSelectionMonitor()?.isNeutral() == true, "no neutral KWin modifier state")
        makeShift = { LinuxSelectionMonitor() }
    } else { makeShift = nil }
    let pointer = LinuxPointerSubmission(port: port, gate: gate, cursor: cursor, layout: { layout },
                                         readingLimit: 0.1, confirmationLimit: 0.1, makeShiftProbe: makeShift)
    var device = pointer.device()
    device.isTargetPermitted = { windows.permitsPress(at: $0) }
    let output = WindowsPointerOutputCore(device: device, authority: {
        WindowsPointerAuthority(capabilityGeneration: 1, displayGeneration: 1,
                                desktopContextGeneration: 1, monitors: layout.monitors)
    })
    let request = PointerEffectRequest(
        effectID: "gtk",
        session: ProvisionalSessionToken(id: "test", policyGeneration: 1, safetyEpoch: 1, expiresAtNanoseconds: .max,
                                         activationScope: .activeWindow, launchMode: .quick),
        generations: PointerEffectGenerations(configuration: 1, display: 1, desktopContext: 1,
                                              capability: 1, presentation: 1, request: 1),
        plan: range ? .moveAndPrimaryClick(target: target.point) : .moveAndClick(target: target.point, button: .primary),
        extendsSelection: range)
    try require(output.begin(request) == .ready, "click preparation refused")
    defer { output.finish(effectID: request.effectID) }

    let verified = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var proof: (any RuntimeWindowSubmissionAuthorizing)?
    window.prepareSubmission(target: target.point) { proof = $0; verified.signal() }
    guard verified.wait(timeout: .now() + 1) == .success, let authorization = proof, authorization.isCurrent
    else { throw Failed("window changed before the click") }
    let current: @Sendable () -> Bool = {
        target.submissionProbe() && authorization.isCurrent && target.submissionCheck()
    }
    for step in request.plan.primitives {
        if case .buttonDown = step, range {
            try require(output.prepareSelectionModifier(for: request, submissionIsCurrent: current),
                        "could not confirm Shift on KWin")
            if disable {
                report("Virtual pointer", "shift-ready", "confirmed by KWin")
                try require(readLine() == "changed", "fixture did not change the row")
            }
        }
        let result = output.post(step, submissionIsCurrent: current, didSubmit: {})
        if case .buttonDown = step, disable {
            try require(result == .failedBeforePosting && authorization.isCurrent && !target.submissionCheck(),
                        "disabling the button after motion failed to revoke the press")
            output.finish(effectID: request.effectID)
            report("Virtual pointer", "cancel", range ? "disabled while Shift held" : "disabled after pointer readback")
            break
        }
        try require(result == .posted, "virtual pointer refused \(step): \(result)")
        if case .move = step {
            report("Virtual pointer", "arrived", "confirmed by KWin")
            try require(readLine() == "continue", "fixture did not acknowledge pointer readback")
        }
    }
    report("Virtual pointer", "confirm", "waiting for the GTK result")
    try require(readLine() == "done", "fixture did not confirm the GTK result")
    if range { try require(LinuxSelectionMonitor()?.isNeutral() == true, "Shift stayed active after the click") }
}
