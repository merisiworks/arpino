import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// The window that the live check may press on.
struct LiveWindow {
    /// Waits until it has heard everything the compositor had to say. False
    /// when it does not answer.
    var sync: () -> Bool
    /// Takes in what has arrived meanwhile, without waiting. False when lost.
    var update: () -> Bool
    /// Open, on top and under the pointer, by what was heard so far. Only looks
    /// at memory.
    var isUnderPointer: () -> Bool
}

/// The one way in which the live check moves, presses or turns the wheel. The
/// check "the live check's own hand" runs exactly this, with a mouse that
/// is held back from the desktop.
final class LiveHand {
    private let device: WindowsPointerDevice
    private let planner: WindowsPointerInputPlanner
    private let owner: OwnerWatch
    private let window: LiveWindow
    private let gate: LinuxOutputGate

    init(output: LinuxPointerOutput, gate: LinuxOutputGate, layout: LinuxDisplayLayout, owner: OwnerWatch, window: LiveWindow) {
        (self.gate, self.owner, self.window) = (gate, owner, window)
        device = output.device()
        planner = WindowsPointerInputPlanner(marker: 1, desktop: layout.desktop, buttonsSwapped: false)
    }

    /// Where the pointer is, asked until it is at `target` or time is up.
    func place(near target: WindowsPhysicalPixel) -> WindowsPhysicalPixel? { device.cursorPixelNear(target) }

    func move(to target: WindowsPhysicalPixel) throws {
        guard let move = planner.move(toPixelX: target.x, pixelY: target.y) else { throw Failed("no record for \(target)") }
        try submit([move], asking: {}, isStillRight: { true })
    }

    /// Back to where the pointer was when all began. It counts only when the
    /// desktop says that it is there. If somebody moved it, it stays.
    func putBack(to home: WindowsPhysicalPixel, from last: WindowsPhysicalPixel) throws {
        guard place(near: last) == last else { throw Skipped("the pointer was moved; it stays where it is") }
        try move(to: home)
        let now = place(near: home)
        guard now == home else {
            throw Failed("the pointer was not put back to \(home.x),\(home.y): it is "
                + (now.map { "at \($0.x),\($0.y)" } ?? "not known where"))
        }
    }

    /// Returns when it was sent.
    @discardableResult
    func press(_ button: PointerButton, at target: WindowsPhysicalPixel) throws -> UInt64 {
        try submitOnWindow([planner.button(button, isDown: true), planner.button(button, isDown: false)], at: target)
    }

    @discardableResult
    func turnWheel(_ amount: Int32, at target: WindowsPhysicalPixel) throws -> UInt64 {
        try submitOnWindow([WindowsMouseInput(
            mouseData: UInt32(bitPattern: amount), flags: WindowsMouseInput.MOUSEEVENTF_WHEEL, extraInfo: 1)], at: target)
    }

    /// The window is still there and on top, and the pointer on it, at
    /// `target`, by the window's and by KWin's word of this moment.
    private func submitOnWindow(_ records: [WindowsMouseInput], at target: WindowsPhysicalPixel) throws -> UInt64 {
        try submit(records, asking: { [self] in
            guard device.cursorPixelNear(target) == target else { throw Skipped("the pointer was moved; nothing was pressed") }
            guard window.sync() else { throw Skipped("the test window does not answer; nothing was pressed") }
        }, isStillRight: window.isUnderPointer)
    }

    /// Permission comes first and holds for this submission alone: whatever
    /// takes it away while the questions are asked, a lock for example, also
    /// stops what is sent at the end. After the questions nothing waits any more.
    @discardableResult
    private func submit(
        _ records: [WindowsMouseInput], asking questions: () throws -> Void, isStillRight: () -> Bool
    ) throws -> UInt64 {
        let epoch = gate.epoch
        guard device.isOutputPermitted(), gate.permits(epoch) else { throw Skipped("the session changed; nothing was sent") }
        try questions()
        try owner.requireAlone()    // asks for the session too, so it comes before the last look
        guard window.update() else { throw Skipped("the test window is gone; nothing was sent") }
        try owner.glance()
        guard isStillRight() else { throw Skipped("the test window is not under the pointer; nothing was sent") }
        let sent = nowNanoseconds()
        let first = device.send(records[0])
        // What let a button go is never held up.
        let rest = records.dropFirst().map(device.send)
        guard first, rest.allSatisfy({ $0 }) else {
            throw gate.permits(epoch) ? Failed("the kernel refused it") : Skipped("the session changed; nothing was sent")
        }
        return sent
    }
}
