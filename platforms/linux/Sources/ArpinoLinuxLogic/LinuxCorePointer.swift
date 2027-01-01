import ArpinoCore
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// An immutable permission snapshot is published before every change to the
/// runtime. An old request cannot regain authority by waiting through a pause.
struct LinuxPointerPermission: Equatable, Sendable {
    let configuration: UInt64
    let display: UInt64
    let capability: UInt64
    let monitors: [WindowsMonitorRecord]

    func covers(_ request: ArpinoCore.PointerEffectGenerations) -> Bool {
        configuration == request.configuration && display == request.display && capability == request.capability
    }
}

/// ArpinoCore owns the sequence of steps and its recovery ledger. The final
/// device boundary independently checks where each step will land and who
/// owns a button. Nothing waits for KWin or AT-SPI under the posting lock.
final class LinuxCorePointer: ArpinoCore.PointerEffectOutput, @unchecked Sendable {
    typealias Request = ArpinoCore.PointerEffectRequest
    typealias Drag = ArpinoCore.PointerDragOwner
    typealias Step = ArpinoCore.PointerEffectPrimitive
    typealias Point = ArpinoCore.DesktopPoint
    typealias Button = ArpinoCore.PointerButton
    typealias Result = ArpinoCore.PointerPrimitiveOutputResult

    private enum Owner: Equatable {
        case click(Request)
        case drag(Drag)
    }
    private struct Plan {
        let request: Request
        let facts: WindowsPointerFacts
        let target: WindowsPhysicalPixel
        var index = 0
        var lastPress: UInt64?
        var next: Step? {
            let steps = request.plan.primitives
            return steps.indices.contains(index) ? steps[index] : nil
        }
    }

    private let device: WindowsPointerDevice
    private let authority: @Sendable () -> LinuxPointerPermission?
    private let modifiersAgree: @Sendable (Set<ArpinoCore.KeyModifier>) -> Bool
    private let now: @Sendable () -> UInt64
    private let frontApps: LinuxFrontAppChanges?
    private let posting = NSLock()
    private var plan: Plan?
    private var held: Owner?
    private var released: Owner?

    init(device: WindowsPointerDevice, authority: @escaping @Sendable () -> LinuxPointerPermission?,
         frontApps: LinuxFrontAppChanges? = nil,
         modifiersAgree: @escaping @Sendable (Set<ArpinoCore.KeyModifier>) -> Bool = { $0.isEmpty },
         now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.device = device
        self.frontApps = frontApps
        self.authority = authority
        self.modifiersAgree = modifiersAgree
        self.now = now
    }

    var isAvailable: Bool { authority() != nil }

    private func facts(for generations: ArpinoCore.PointerEffectGenerations) -> WindowsPointerFacts? {
        guard let permission = authority(), permission.covers(generations),
              device.isOutputPermitted(), let facts = device.facts(), !facts.buttonsSwapped,
              facts.monitors == permission.monitors else { return nil }
        return facts
    }

    func begin(_ request: Request) -> ArpinoCore.PointerEffectPreparationResult {
        guard request.plan.isValid else { return .unavailable }
        if case .click = request.plan {
            guard request.session.mode == .free, request.plan.button == .primary,
                  request.completionPolicy == .endSession else { return .unavailable }
        }
        guard let facts = facts(for: request.generations) else { return .stale }
        let target: WindowsPhysicalPixel?
        if let place = request.plan.place { target = LinuxCoreGeometry.pixel(place, in: facts.monitors) }
        else { target = device.cursorPixel() }
        guard let target else { return .unavailable }
        return posting.withLock {
            guard held == nil, plan == nil, authority()?.covers(request.generations) == true else { return .stale }
            plan = Plan(request: request, facts: facts, target: target)
            return .ready
        }
    }

    func finish(effectID: String) {
        posting.withLock { if plan?.request.effectID == effectID { plan = nil } }
    }

    func post(
        _ primitive: Step, submissionProbe: @escaping @Sendable (Point) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable (Point?) -> Void
    ) -> Result {
        guard let active = posting.withLock({ plan }), active.next == primitive else { return .failedBeforePosting }
        let request = active.request, target = active.target
        guard let facts = facts(for: request.generations), facts == active.facts,
              let place = LinuxCoreGeometry.point(target, in: facts.monitors),
              let records = records(for: primitive, target: target, facts: facts),
              !records.isEmpty else { return .failedBeforePosting }

        // Ask before the final position and permission checks. No compositor
        // request may run under the posting lock or delay a release.
        let acts = primitive.isPress || primitive.isMove
        let focus = acts ? frontApps?.target(target) : nil
        // A physical move between the move and the press cancels the click.
        let start = primitive.isMove ? device.cursorPixel().flatMap { LinuxCoreGeometry.cursorPoint($0, in: facts.monitors) } : nil
        if !primitive.isMove && !primitive.isRelease {
            guard device.cursorPixelNear(target) == target else { return .failedBeforePosting }
        }
        guard !primitive.isPress || device.isTargetPermitted(target),
              submissionProbe(place), submissionIsCurrent() else { return .failedBeforePosting }
        let result: Result = posting.withLock {
            guard plan?.request == request, plan?.index == active.index,
                  authority()?.covers(request.generations) == true else { return .failedBeforePosting }
            if primitive.isRelease {
                guard held == .click(request) else { return .failedBeforePosting }
            } else {
                guard held == nil else { return .failedBeforePosting }
                if primitive.isPress {
                    guard modifiersAgree(request.modifiers(of: primitive)) else { return .failedBeforePosting }
                    if let when = active.lastPress, now() &- when > 400_000_000 { return .failedBeforePosting }
                }
            }
            for (index, record) in records.enumerated() {
                guard send(record, step: primitive, focus: focus) else {
                    return index == 0 ? .failedBeforePosting : .postedButUnconfirmed
                }
            }
            if primitive.isPress {
                held = .click(request)
                plan?.lastPress = now()
            } else if primitive.isRelease {
                released = held
                held = nil
            }
            plan?.index += 1
            return .posted
        }
        guard result != .failedBeforePosting else { return result }
        didSubmit(start)
        if primitive.isMove, device.cursorPixelNear(target) != target { return .postedButUnconfirmed }
        return result
    }

    func postDrag(
        _ primitive: ArpinoCore.PointerDragPrimitive, owner: Drag, from start: Point?,
        submissionProbe: @escaping @Sendable (Point) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        holdIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> Result {
        guard let facts = facts(for: owner.generations) else { return .failedBeforePosting }
        let step: Step
        let target: WindowsPhysicalPixel?
        switch primitive {
        case .buttonDown:
            step = .buttonDown(owner.button)
            if let start { target = LinuxCoreGeometry.pixel(start, in: facts.monitors) }
            else { target = device.cursorPixel() }
        case .move(let goal):
            step = .move(to: goal)
            target = LinuxCoreGeometry.pixel(goal, in: facts.monitors)
        case .buttonUp:
            step = .buttonUp(owner.button)
            target = device.cursorPixel()
        }
        guard let target, let place = LinuxCoreGeometry.point(target, in: facts.monitors),
              let record = records(for: step, target: target, facts: facts)?.first else { return .failedBeforePosting }
        let focus = step.isRelease ? nil : frontApps?.target(target)
        if step.isPress && (device.cursorPixelNear(target) != target || !device.isTargetPermitted(target)) { return .failedBeforePosting }
        guard submissionProbe(place), submissionIsCurrent() else { return .failedBeforePosting }
        let keysHeld = holdIsCurrent()
        let result: Result = posting.withLock {
            guard plan == nil, authority()?.covers(owner.generations) == true,
                  step.isPress ? held == nil : held == .drag(owner) else { return .failedBeforePosting }
            guard step.isRelease || keysHeld else { return .withheld }
            if step.isPress && !modifiersAgree(owner.modifiers) { return .failedBeforePosting }
            guard send(record, step: step, focus: focus) else { return .failedBeforePosting }
            if step.isPress { held = .drag(owner) }
            if step.isRelease { released = held; held = nil }
            return .posted
        }
        guard result == .posted else { return result }
        didSubmit()
        if step.isMove && device.cursorPixelNear(target) != target { return .postedButUnconfirmed }
        return .posted
    }

    private func send(_ record: WindowsMouseInput, step: Step, focus: Int32?) -> Bool {
        guard step.isMove || step.isPress, let frontApps else { return device.send(record) }
        return frontApps.submitting(focus) { device.send(record) }
    }

    func releaseForRecovery(_ button: Button, expectedOwner: Request) -> Result {
        guard expectedOwner.plan.button == button else { return .failedBeforePosting }
        return release(button, for: .click(expectedOwner))
    }

    func releaseDragForRecovery(owner: Drag) -> Result { release(owner.button, for: .drag(owner)) }

    private func release(_ button: Button, for owner: Owner) -> Result {
        // The device always accepts an owed release, even with no monitors,
        // no permission for another press, or a closed output gate.
        guard posting.try() else { return .failedBeforePosting }
        defer { posting.unlock() }
        guard held == owner else { return released == owner ? .posted : .failedBeforePosting }
        let planner = WindowsPointerInputPlanner(
            marker: 0, desktop: .init(left: 0, top: 0, width: 1, height: 1), buttonsSwapped: false)
        guard device.send(planner.button(button.host, isDown: false)) else { return .failedBeforePosting }
        released = held
        held = nil
        return .posted
    }

    private func records(
        for step: Step, target: WindowsPhysicalPixel, facts: WindowsPointerFacts
    ) -> [WindowsMouseInput]? {
        let planner = WindowsPointerInputPlanner(marker: 0, desktop: facts.desktop, buttonsSwapped: false)
        switch step {
        case .move: return planner.move(toPixelX: target.x, pixelY: target.y).map { [$0] }
        case .buttonDown(let button): return [planner.button(button.host, isDown: true)]
        case .buttonUp(let button): return [planner.button(button.host, isDown: false)]
        case .scroll(let delta):
            return planner.scroll(MerisiCore.PointerPixelScrollDelta(horizontal: delta.horizontal, vertical: delta.vertical))
        case .lineScroll(let delta):
            return planner.scroll(MerisiCore.PointerLineScrollDelta(horizontal: delta.horizontal, vertical: delta.vertical))
        }
    }
}

private extension ArpinoCore.PointerButton {
    var host: MerisiCore.PointerButton {
        switch self {
        case .primary: .primary
        case .secondary: .secondary
        case .middle: .middle
        case .back: .back
        case .forward: .forward
        }
    }
}
