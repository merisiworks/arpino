import Foundation
import MerisiCore

// Windows pointer output: every decision, no Windows call.
//
// Windows is reached only through `WindowsPointerDevice` (four closures). The
// native file `PointerDevice.swift` fills them with SendInput, GetCursorPos and
// GetSystemMetrics. This class keeps the state and the rules of
// `Merisi/Mac/MacPointerEffectOutput.swift`.
//
// Mac result path (Mac line)                     -> here
// ---------------------------------------------------------------------------
// isAvailable (459)                              -> isAvailable
// begin: policy and plan checks (476-)           -> begin, "plan not sendable" -> .unavailable
// begin: not ready (authority.isReady)           -> begin, output not permitted / facts nil
//                                                   / generations 0 / monitor list invalid -> .unavailable
// begin: generations differ                      -> begin -> .staleAuthority
// begin: explicit target outside every display   -> begin -> .staleAuthority
// begin: pointer unreadable (current-pointer)    -> begin -> .unavailable
// begin: busy (drag, active, held, recovery)     -> begin -> .unavailable
// post: dragState/dragInFlight (575-)            -> post(admission) -> .failedBeforePosting
// post: preparation rejected (590)               -> post(authorization) -> .failedBeforePosting
// post: re-check after preparation (597-)        -> post(re-check under lock) -> .failedBeforePosting
// post: submissionIsCurrent false (623)          -> post -> .failedBeforePosting, nothing sent
// post: poster refused (627)                     -> post, send false -> .failedBeforePosting
// post: down recorded, didSubmit (636-)          -> post: held recorded, then didSubmit, before read-back
// post: validation observed (732)                -> post: SendInput accepted (and move read-back within
//                                                   one pixel) -> .posted
// post: validation rejected/unavailable          -> post: move read-back differs by more than one pixel,
//                                                   or cannot be read -> .postedButUnconfirmed
// (no Mac counterpart: Quartz posts one event    -> scroll with two records: both in one SendInput
//  for both axes)                                   call; none accepted -> .failedBeforePosting, only
//                                                   one accepted -> .postedButUnconfirmed, never .posted
// releaseForRecovery owner mismatch (675)        -> releaseForRecovery -> .failedBeforePosting
// releaseForRecovery location from the current   -> not needed on Windows: a button act where the
//  pointer (699)                                    cursor is. Nothing moves the pointer back to the
//                                                   old target.
// releaseForRecovery poster refused (720)        -> releaseForRecovery, send false -> .failedBeforePosting
//                                                   (button stays held, retry allowed)
// releaseForRecovery observed (732)              -> releaseForRecovery, send true -> .posted, held cleared
// finish (761)                                   -> finish
// postDrag refusals (781-)                       -> postDrag admission -> .failedBeforePosting
// postDrag predicate and poster (876-877)        -> postDrag inside the submission barrier
// postDrag held on failure (856-)                -> postDrag defer: held button -> phase uncertain
// postDrag result (897-)                         -> postDrag: .posted or .postedButUnconfirmed
// releaseDragForRecovery (918)                   -> releaseDragForRecovery
// confirmDragReleaseLocked (982)                 -> confirmDragReleaseLocked
//
// Windows differences, each on purpose:
// - SendInput reports only "accepted" or "blocked"; there is no receiver
//   evidence like the Mac observer. "Accepted" is the strongest proof of delivery
//   available, so a button-up counts as released when it is accepted.
// - A button-down lands at the cursor, not at a stated location. Before a planned
//   button-down the cursor must still be within one pixel of the planned point,
//   otherwise nothing is sent (the Mac stamps the planned location on the event).
// - A button-down also needs the window under the pointer to be one Windows
//   lets Arpino drive (`isTargetPermitted`); a release never asks.
// - The swapped-button setting is remembered per held button, so an up always
//   mirrors its down even if the user changes the setting in between.

/// The generations Core's requests carry, as the composition knows them now.
/// The same numbers that feed Core's display snapshot and capability state.
public struct WindowsPointerAuthority: Sendable, Equatable {
    public var capabilityGeneration: UInt64
    public var displayGeneration: UInt64
    public var desktopContextGeneration: UInt64
    /// The monitors the display generation was published with. Output reads
    /// the monitors fresh and stamps them with that generation, so while the
    /// display-change monitor is still waiting to advance it a fresh read that
    /// differs from these must be refused: a target chosen on the old layout
    /// would otherwise be converted with the new scale. nil: not bound.
    public var monitors: [WindowsMonitorRecord]?

    public init(
        capabilityGeneration: UInt64, displayGeneration: UInt64, desktopContextGeneration: UInt64,
        monitors: [WindowsMonitorRecord]? = nil
    ) {
        self.capabilityGeneration = capabilityGeneration
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.monitors = monitors
    }

    /// Same rule as the Mac's `isReady`: generation 0 means "never set".
    var isReady: Bool {
        capabilityGeneration > 0 && displayGeneration > 0 && desktopContextGeneration > 0
    }
}

/// What Windows says about the screen and the mouse right now.
public struct WindowsPointerFacts: Sendable, Equatable {
    public var monitors: [WindowsMonitorRecord]
    public var desktop: WindowsVirtualDesktop
    public var buttonsSwapped: Bool

    public init(monitors: [WindowsMonitorRecord], desktop: WindowsVirtualDesktop, buttonsSwapped: Bool) {
        self.monitors = monitors
        self.desktop = desktop
        self.buttonsSwapped = buttonsSwapped
    }
}

/// Optional for a host with an ordered modifier and button stream. A plain
/// mouse record is never a fallback when a modified press is requested.
public protocol SelectionModifierDevice: Sendable {
    func prepareShift(for request: PointerEffectRequest, authorize: @Sendable () -> Bool) -> Bool
    func shiftIsCurrent(for request: PointerEffectRequest) -> Bool
    func pressWithShift(for request: PointerEffectRequest) -> Bool
    func finishSelection(for request: PointerEffectRequest)
}

/// Every Windows call this output makes. Each is one closure so the logic is
/// tested with a recording fake.
public struct WindowsPointerDevice: Sendable {
    public var selectionModifier: (any SelectionModifierDevice)?
    /// Sends one record with SendInput. Returns true when Windows accepted it.
    public var send: @Sendable (WindowsMouseInput) -> Bool
    /// Sends several records in ONE SendInput call, so they enter the input
    /// stream together and are not interleaved with other input. Returns how
    /// many Windows accepted: 0 (nothing went out), all, or part of them. The
    /// default loops over `send`, stopping at the first refusal.
    public var sendBatch: @Sendable ([WindowsMouseInput]) -> Int
    /// The cursor's physical pixel now, or nil if it cannot be read.
    public var cursorPixel: @Sendable () -> WindowsPhysicalPixel?
    /// Monitors, virtual desktop and the swapped-button setting, read fresh.
    public var facts: @Sendable () -> WindowsPointerFacts?
    /// False while Windows would refuse or misdirect input (see W2.6).
    public var isOutputPermitted: @Sendable () -> Bool
    /// False when the window at this pixel is one Windows would not let a
    /// click reach (an administrator window merely under the pointer). Asked
    /// only immediately before a button-down, never before a release: a button
    /// press that brings such a window forward could leave its release blocked.
    public var isTargetPermitted: @Sendable (WindowsPhysicalPixel) -> Bool
    /// The cursor's pixel once it has reached `expected`, or the last pixel
    /// read after a short bounded wait. Windows queues SendInput, so a read
    /// straight after a move can still show the old place. A fake answers at
    /// once; the default is a single `cursorPixel` read.
    public var cursorPixelNear: @Sendable (WindowsPhysicalPixel) -> WindowsPhysicalPixel?

    public init(
        send: @escaping @Sendable (WindowsMouseInput) -> Bool,
        cursorPixel: @escaping @Sendable () -> WindowsPhysicalPixel?,
        facts: @escaping @Sendable () -> WindowsPointerFacts?,
        isOutputPermitted: @escaping @Sendable () -> Bool,
        isTargetPermitted: @escaping @Sendable (WindowsPhysicalPixel) -> Bool,
        cursorPixelNear: (@Sendable (WindowsPhysicalPixel) -> WindowsPhysicalPixel?)? = nil,
        sendBatch: (@Sendable ([WindowsMouseInput]) -> Int)? = nil
    ) {
        self.send = send
        self.sendBatch = sendBatch ?? { records in
            var accepted = 0
            for record in records {
                guard send(record) else { break }
                accepted += 1
            }
            return accepted
        }
        self.cursorPixelNear = cursorPixelNear ?? { _ in cursorPixel() }
        self.cursorPixel = cursorPixel
        self.facts = facts
        self.isOutputPermitted = isOutputPermitted
        self.isTargetPermitted = isTargetPermitted
    }
}

/// What lies under a pixel, as the native side found it.
public enum WindowsTargetWindow: Equatable, Sendable {
    /// No window (the desktop itself).
    case none
    /// A window whose process integrity could not be read.
    case unreadable
    case integrity(UInt32)
}

/// Whether a click may start on a window. The rule of the lifecycle policy for
/// the foreground window, applied to the window under the pointer: equal or
/// lower integrity is a window Windows lets Arpino drive; a window that cannot
/// be read is not; no window at all is.
public enum WindowsTargetWindowPolicy {
    public static func permits(_ window: WindowsTargetWindow, ownIntegrity: UInt32) -> Bool {
        switch window {
        case .none: true
        case .unreadable: false
        case .integrity(let level): level <= ownIntegrity
        }
    }
}

public final class WindowsPointerOutputCore: PointerDragOutput, PointerSelectionModifierPreparing, @unchecked Sendable {
    private enum DragPhase { case starting, held, uncertain }
    private struct DragState {
        let owner: PointerDragOwner
        var phase: DragPhase = .starting
    }
    /// A button this object may have pressed. `request` is nil for a drag.
    private struct HeldButton {
        let request: PointerEffectRequest?
        let swapped: Bool
    }
    private struct Environment {
        let facts: WindowsPointerFacts
        let authority: WindowsPointerAuthority
        let snapshot: DesktopSpaceSnapshot
    }

    private let device: WindowsPointerDevice
    private let authority: @Sendable () -> WindowsPointerAuthority?
    private let marker: UInt

    private let lock = NSLock()
    /// Serializes the short submit interval of drag posts against drag
    /// recovery, as the Mac's `dragSubmissionBarrier` does.
    private let dragSubmissionBarrier = NSLock()

    private var activeRequest: PointerEffectRequest?
    private var activePixel: WindowsPhysicalPixel?
    private var nextPrimitiveIndex = 0
    private var postInFlight = false
    private var heldButtons: [PointerButton: HeldButton] = [:]
    private var recoveryReservations: [PointerButton: PointerEffectRequest] = [:]
    private var dragState: DragState?
    private var dragInFlight: UUID?
    private var dragReleaseReservation: UUID?
    private var releasedDragOwner: PointerDragOwner?

    /// - Parameter authority: the generations Core stamps on requests; nil
    ///   means "not known", which makes output unavailable.
    /// - Parameter marker: `dwExtraInfo` for every record (`arpinoMarker`).
    public init(
        device: WindowsPointerDevice,
        authority: @escaping @Sendable () -> WindowsPointerAuthority?,
        marker: UInt = 0x4152_5049
    ) {
        self.device = device
        self.authority = authority
        self.marker = marker
    }

    // MARK: Availability and admission

    public var isAvailable: Bool {
        guard let env = environment() else { return false }
        return lock.withLock {
            if let drag = dragState {
                return drag.phase == .held && ownerMatches(drag.owner, env)
            }
            guard dragInFlight == nil else { return false }
            guard let activeRequest else { return heldButtons.isEmpty }
            return requestMatches(activeRequest, env)
        }
    }

    public func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult {
        guard let env = environment() else { return .unavailable }
        if request.extendsSelection {
            guard device.selectionModifier != nil, !env.facts.buttonsSwapped,
                  request.session.launchMode == .quick, request.session.activationScope == .activeWindow,
                  case .moveAndPrimaryClick = request.plan, request.completionPolicy == .endSession
            else { return .unavailable }
        }
        let planner = makePlanner(env.facts)
        // A scroll the planner refuses (zero, out of bounds) can never be sent.
        for primitive in request.plan.primitives {
            if case .move = primitive { continue }
            guard planner.plan(primitive, pixel: nil) != nil else { return .unavailable }
        }
        guard generationsMatch(request, env) else { return .staleAuthority }
        let pixel: WindowsPhysicalPixel
        switch targetRequirement(of: request.plan) {
        case .explicit(let target):
            guard let resolved = pixelFor(target, env),
                  planner.move(toPixelX: resolved.x, pixelY: resolved.y) != nil
            else { return .staleAuthority }
            pixel = resolved
        case .currentPointer:
            guard let resolved = currentPointerPixel(env) else { return .unavailable }
            pixel = resolved
        }
        return lock.withLock {
            guard dragState == nil, dragInFlight == nil, activeRequest == nil, !postInFlight,
                  heldButtons.isEmpty, recoveryReservations.isEmpty
            else { return .unavailable }
            activeRequest = request
            activePixel = pixel
            nextPrimitiveIndex = 0
            return .ready
        }
    }

    public func finish(effectID: String) {
        let ended = lock.withLock { () -> PointerEffectRequest? in
            guard let request = activeRequest, request.effectID == effectID else { return nil }
            activeRequest = nil
            activePixel = nil
            nextPrimitiveIndex = 0
            return request
        }
        if let ended, ended.extendsSelection { device.selectionModifier?.finishSelection(for: ended) }
    }

    public func prepareSelectionModifier(for request: PointerEffectRequest,
                                         submissionIsCurrent: @escaping @Sendable () -> Bool) -> Bool {
        guard request.extendsSelection, let modifier = device.selectionModifier,
              let env = environment(), !env.facts.buttonsSwapped, requestMatches(request, env),
              let pixel = lock.withLock({ () -> WindowsPhysicalPixel? in
                  guard activeRequest == request, let pixel = activePixel, nextPrimitiveIndex == 1,
                        !postInFlight, heldButtons.isEmpty, recoveryReservations.isEmpty else { return nil }
                  postInFlight = true
                  return pixel
              }) else { return false }
        defer { lock.withLock { postInFlight = false } }
        guard device.cursorPixelNear(pixel) == pixel, device.isTargetPermitted(pixel),
              modifier.prepareShift(for: request, authorize: submissionIsCurrent) else { return false }
        guard lock.withLock({ activeRequest == request }) else {
            modifier.finishSelection(for: request)
            return false
        }
        return true
    }

    // MARK: Planned primitives

    public func post(_ primitive: PointerEffectPrimitive) -> PointerPrimitiveOutputResult {
        post(primitive, submissionIsCurrent: { true }, didSubmit: {})
    }

    public func post(
        _ primitive: PointerEffectPrimitive,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        post(primitive, submissionIsCurrent: { true }, didSubmit: didSubmit)
    }

    public func post(
        _ primitive: PointerEffectPrimitive,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        // One planned post at a time; never alongside a drag.
        guard lock.withLock({
            guard dragState == nil, dragInFlight == nil, !postInFlight else { return false }
            postInFlight = true
            return true
        }) else { return .failedBeforePosting }
        defer { lock.withLock { postInFlight = false } }

        guard let env = environment() else { return .failedBeforePosting }
        guard let step = lock.withLock({ () -> (PointerEffectRequest, Int, WindowsPhysicalPixel?)? in
            guard let activeRequest,
                  nextPrimitiveIndex < activeRequest.plan.primitives.count,
                  activeRequest.plan.primitives[nextPrimitiveIndex] == primitive
            else { return nil }
            if case .buttonDown = primitive {
                guard heldButtons.isEmpty, recoveryReservations.isEmpty else { return nil }
            }
            return (activeRequest, nextPrimitiveIndex, activePixel)
        }) else { return .failedBeforePosting }
        let (request, index, plannedPixel) = step
        guard requestMatches(request, env) else { return .failedBeforePosting }

        // Convert the point on the monitor that holds it, then plan. An up uses
        // the swap setting its down used.
        var movePixel: WindowsPhysicalPixel?
        if case .move(let target) = primitive {
            guard let resolved = pixelFor(target, env) else { return .failedBeforePosting }
            movePixel = resolved
        }
        var swapped = env.facts.buttonsSwapped
        if case .buttonUp(let button) = primitive, let held = lock.withLock({ heldButtons[button] }) {
            swapped = held.swapped
        }
        let planner = WindowsPointerInputPlanner(marker: marker, desktop: env.facts.desktop, buttonsSwapped: swapped)
        guard let records = planner.plan(primitive, pixel: movePixel.map { (x: $0.x, y: $0.y) }),
              let first = records.first
        else { return .failedBeforePosting }

        // A down lands where the cursor is. If the user has moved it away from
        // the planned point, press nothing. Nor press on a window Windows
        // would refuse the matching release for.
        var modifiedPress: (any SelectionModifierDevice)?
        if case .buttonDown = primitive {
            guard let plannedPixel, let cursor = device.cursorPixelNear(plannedPixel),
                  Self.withinOnePixel(cursor, plannedPixel),
                  device.isTargetPermitted(cursor)
            else { return .failedBeforePosting }
            if request.extendsSelection {
                guard let modifier = device.selectionModifier, cursor == plannedPixel,
                      !swapped, primitive == .buttonDown(.primary), records.count == 1,
                      modifier.shiftIsCurrent(for: request) else { return .failedBeforePosting }
                modifiedPress = modifier
            }
        }

        // Last gate: still the same step, then the caller's predicate, then send.
        guard lock.withLock({
            activeRequest == request && nextPrimitiveIndex == index
                && (!isButtonDown(primitive) || (heldButtons.isEmpty && recoveryReservations.isEmpty))
        }) else { return .failedBeforePosting }
        // The caller's predicate is a one-shot admission for this primitive
        // (Core refuses a second call), so it is asked once and every record
        // of the primitive goes out in the same SendInput call: 0 accepted
        // failed before posting, all is complete, part is posted but
        // unconfirmed (a two-axis scroll with only one wheel record out).
        guard submissionIsCurrent() else { return .failedBeforePosting }
        let accepted: Int
        if let modifiedPress { accepted = modifiedPress.pressWithShift(for: request) ? 1 : 0 }
        else if records.count == 1 { accepted = device.send(first) ? 1 : 0 }
        else { accepted = device.sendBatch(records) }
        guard accepted > 0 else { return .failedBeforePosting }

        lock.withLock {
            nextPrimitiveIndex += 1
            switch primitive {
            case .buttonDown(let button):
                heldButtons[button] = HeldButton(request: request, swapped: swapped)
            case .buttonUp(let button):
                heldButtons.removeValue(forKey: button)
            default:
                break
            }
        }
        didSubmit()

        // Part of a two-axis scroll is out: a partial effect, never a success.
        guard accepted >= records.count else { return .postedButUnconfirmed }
        if let movePixel {
            guard let cursor = device.cursorPixelNear(movePixel), Self.withinOnePixel(cursor, movePixel) else {
                return .postedButUnconfirmed
            }
        }
        return .posted
    }

    // MARK: Recovery

    public func releaseForRecovery(
        _ button: PointerButton,
        expectedOwner: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult {
        guard let held = lock.withLock({ () -> HeldButton? in
            guard let held = heldButtons[button], held.request == expectedOwner,
                  recoveryReservations[button] == nil
            else { return nil }
            recoveryReservations[button] = expectedOwner
            return held
        }) else { return .failedBeforePosting }
        defer {
            lock.withLock {
                if recoveryReservations[button] == expectedOwner {
                    recoveryReservations.removeValue(forKey: button)
                }
            }
        }
        // No facts, no permission check and no authority: evidence or state
        // must never prevent a compensating release. The button acts at the
        // cursor wherever it is now.
        guard device.send(upRecord(button, swapped: held.swapped)) else { return .failedBeforePosting }
        lock.withLock {
            if heldButtons[button]?.request == expectedOwner {
                heldButtons.removeValue(forKey: button)
            }
        }
        return .posted
    }

    // MARK: Drag

    public func postDrag(
        _ primitive: PointerDragPrimitive,
        owner: PointerDragOwner,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        postDrag(primitive, owner: owner, submissionIsCurrent: { true }, didSubmit: didSubmit)
    }

    public func postDrag(
        _ primitive: PointerDragPrimitive,
        owner: PointerDragOwner,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        guard let early = environment(), ownerMatches(owner, early) else { return .failedBeforePosting }
        let reservation = UUID()
        guard lock.withLock({ () -> Bool in
            guard activeRequest == nil, !postInFlight, recoveryReservations.isEmpty,
                  dragInFlight == nil, dragReleaseReservation == nil
            else { return false }
            switch primitive {
            case .buttonDown:
                guard dragState == nil, heldButtons.isEmpty, releasedDragOwner != owner else { return false }
                dragState = DragState(owner: owner)
            case .move, .buttonUp:
                guard dragState?.owner == owner, dragState?.phase == .held,
                      Set(heldButtons.keys) == [owner.button]
                else { return false }
            }
            dragInFlight = reservation
            return true
        }) else { return .failedBeforePosting }

        var result = PointerPrimitiveOutputResult.failedBeforePosting
        defer {
            lock.withLock {
                if dragInFlight == reservation { dragInFlight = nil }
                if dragReleaseReservation == reservation { dragReleaseReservation = nil }
                // A failed primitive leaves a possibly held button uncertain so
                // only recovery may continue; with nothing held the drag is over.
                if dragState?.owner == owner, result != .posted {
                    if heldButtons[owner.button] != nil { dragState?.phase = .uncertain }
                    else { dragState = nil }
                }
            }
        }

        var movePixel: WindowsPhysicalPixel?
        let submitted: Bool = withDragSubmissionBarrier {
            // Facts are read fresh here, then the point converted, then the
            // predicate asked once, then send.
            guard let fresh = environment(), ownerMatches(owner, fresh) else { return false }
            if case .move(let target) = primitive {
                guard let resolved = pixelFor(target, fresh) else { return false }
                movePixel = resolved
            }
            var swapped = fresh.facts.buttonsSwapped
            if primitive != .buttonDown, let held = lock.withLock({ heldButtons[owner.button] }) {
                swapped = held.swapped
            }
            let planner = WindowsPointerInputPlanner(marker: marker, desktop: fresh.facts.desktop, buttonsSwapped: swapped)
            guard let records = planner.plan(primitive, button: owner.button, pixel: movePixel.map { (x: $0.x, y: $0.y) }),
                  records.count == 1, let record = records.first
            else { return false }
            // The drag's press lands at the cursor: same rule as a click. A
            // move and the release never ask.
            if primitive == .buttonDown {
                guard let cursor = device.cursorPixel(), device.isTargetPermitted(cursor)
                else { return false }
            }
            guard lock.withLock({
                guard dragInFlight == reservation, dragState?.owner == owner,
                      dragState?.phase != .uncertain
                else { return false }
                if primitive == .buttonUp {
                    // Reserve this up through its end so recovery cannot double it.
                    guard dragReleaseReservation == nil else { return false }
                    dragReleaseReservation = reservation
                }
                return true
            }) else { return false }
            guard submissionIsCurrent() else { return false }
            guard device.send(record) else { return false }
            lock.withLock {
                if primitive == .buttonDown {
                    heldButtons[owner.button] = HeldButton(request: nil, swapped: swapped)
                }
            }
            return true
        }
        guard submitted else { return result }
        didSubmit()

        var observed = true
        if let movePixel {
            observed = device.cursorPixelNear(movePixel).map { Self.withinOnePixel($0, movePixel) } ?? false
        }
        let fresh = environment()
        result = lock.withLock {
            guard observed, dragState?.owner == owner else { return .postedButUnconfirmed }
            if primitive == .buttonUp {
                confirmDragReleaseLocked(owner)
                return .posted
            }
            guard dragState?.phase != .uncertain, let fresh, ownerMatches(owner, fresh),
                  heldButtons[owner.button] != nil
            else { return .postedButUnconfirmed }
            dragState?.phase = .held
            return .posted
        }
        return result
    }

    public func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult {
        let reservation = UUID()
        guard let held = lock.withLock({ () -> HeldButton? in
            guard dragState?.owner == owner, let held = heldButtons[owner.button],
                  dragReleaseReservation == nil
            else { return nil }
            dragReleaseReservation = reservation
            dragState?.phase = .uncertain
            return held
        }) else {
            // A retry after a confirmed release acknowledges it and posts nothing,
            // so it can never touch a newer owner's hold.
            return lock.withLock { releasedDragOwner == owner ? .posted : .failedBeforePosting }
        }
        defer {
            lock.withLock {
                if dragReleaseReservation == reservation { dragReleaseReservation = nil }
            }
        }
        let submitted = withDragSubmissionBarrier { () -> Bool in
            guard lock.withLock({
                dragReleaseReservation == reservation && dragState?.owner == owner
                    && heldButtons[owner.button] != nil
            }) else { return false }
            return device.send(upRecord(owner.button, swapped: held.swapped))
        }
        guard submitted else { return .failedBeforePosting }
        return lock.withLock {
            guard dragState?.owner == owner else { return .postedButUnconfirmed }
            confirmDragReleaseLocked(owner)
            return .posted
        }
    }

    private func confirmDragReleaseLocked(_ owner: PointerDragOwner) {
        heldButtons.removeValue(forKey: owner.button)
        dragState = nil
        releasedDragOwner = owner
    }

    private func withDragSubmissionBarrier<T>(_ operation: () -> T) -> T {
        dragSubmissionBarrier.lock()
        defer { dragSubmissionBarrier.unlock() }
        return operation()
    }

    // MARK: Facts and conversion

    /// Output permission, fresh facts, generations and a trustworthy monitor
    /// list, or nil. Any nil makes output unavailable.
    private func environment() -> Environment? {
        guard device.isOutputPermitted(),
              let facts = device.facts(),
              let authority = authority(), authority.isReady,
              authority.monitors.map({ Self.sameGeometry($0, facts.monitors) }) ?? true,
              let snapshot = WindowsDisplayMapper.snapshot(
                  monitors: facts.monitors,
                  generation: authority.displayGeneration,
                  desktopContextGeneration: authority.desktopContextGeneration)
        else { return nil }
        return Environment(facts: facts, authority: authority, snapshot: snapshot)
    }

    private func makePlanner(_ facts: WindowsPointerFacts) -> WindowsPointerInputPlanner {
        WindowsPointerInputPlanner(marker: marker, desktop: facts.desktop, buttonsSwapped: facts.buttonsSwapped)
    }

    /// A Core point to a pixel through the monitor that contains it. A point in
    /// no display's frame (a gap beside a high-DPI monitor) has no pixel, not
    /// the fallback display's.
    private func pixelFor(_ point: DesktopPoint, _ env: Environment) -> WindowsPhysicalPixel? {
        guard point.isFinite,
              let display = env.snapshot.displays.first(where: { $0.frame.contains(point) }),
              let transform = WindowsDisplayMapper.transform(forDisplayID: display.id, monitors: env.facts.monitors)
        else { return nil }
        return transform.physicalPixel(forLogical: point)
    }

    private func currentPointerPixel(_ env: Environment) -> WindowsPhysicalPixel? {
        guard let cursor = device.cursorPixel(),
              WindowsDisplayMapper.displayID(containingPixel: cursor, monitors: env.facts.monitors) != nil
        else { return nil }
        return cursor
    }

    private enum TargetRequirement {
        case explicit(DesktopPoint)
        case currentPointer
    }

    private func targetRequirement(of plan: PointerEffectPlan) -> TargetRequirement {
        switch plan {
        case .moveOnly(let target), .moveAndPrimaryClick(let target),
             .moveAndClick(let target, _), .moveAndClickSequence(let target, _, _):
            .explicit(target)
        case .primaryClick, .click, .scrollOnly, .lineScrollOnly:
            .currentPointer
        }
    }

    private func generationsMatch(_ request: PointerEffectRequest, _ env: Environment) -> Bool {
        request.generations.capability == env.authority.capabilityGeneration
            && request.generations.display == env.authority.displayGeneration
            && request.generations.desktopContext == env.authority.desktopContextGeneration
    }

    private func requestMatches(_ request: PointerEffectRequest, _ env: Environment) -> Bool {
        guard generationsMatch(request, env) else { return false }
        switch targetRequirement(of: request.plan) {
        case .explicit(let target): return pixelFor(target, env) != nil
        case .currentPointer: return currentPointerPixel(env) != nil
        }
    }

    private func ownerMatches(_ owner: PointerDragOwner, _ env: Environment) -> Bool {
        owner.generations.capability == env.authority.capabilityGeneration
            && owner.generations.display == env.authority.displayGeneration
            && owner.generations.desktopContext == env.authority.desktopContextGeneration
    }

    private func isButtonDown(_ primitive: PointerEffectPrimitive) -> Bool {
        if case .buttonDown = primitive { return true }
        return false
    }

    /// The button-up record. Needs no desktop, so recovery works with no facts.
    private func upRecord(_ button: PointerButton, swapped: Bool) -> WindowsMouseInput {
        WindowsPointerInputPlanner(
            marker: marker,
            desktop: WindowsVirtualDesktop(left: 0, top: 0, width: 1, height: 1),
            buttonsSwapped: swapped
        ).button(button, isDown: false)
    }

    /// Whether two monitor lists convert points the same way: the same
    /// devices with the same pixel rectangle, scale, side and rotation. The
    /// work area is left out (a taskbar moving changes it, not the conversion).
    static func sameGeometry(_ a: [WindowsMonitorRecord], _ b: [WindowsMonitorRecord]) -> Bool {
        guard a.count == b.count else { return false }
        let byName: (WindowsMonitorRecord, WindowsMonitorRecord) -> Bool = { $0.deviceName < $1.deviceName }
        return zip(a.sorted(by: byName), b.sorted(by: byName)).allSatisfy { x, y in
            x.deviceName == y.deviceName && x.monitorRect == y.monitorRect && x.dpi == y.dpi
                && x.isPrimary == y.isPrimary && x.rotationDegrees == y.rotationDegrees
        }
    }

    /// Windows keeps whole pixels; one pixel of difference is rounding.
    static func withinOnePixel(_ a: WindowsPhysicalPixel, _ b: WindowsPhysicalPixel) -> Bool {
        abs(Int64(a.x) - Int64(b.x)) <= 1 && abs(Int64(a.y) - Int64(b.y)) <= 1
    }
}
