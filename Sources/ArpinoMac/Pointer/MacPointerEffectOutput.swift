import AppKit
@preconcurrency import CoreGraphics
import Foundation
import ArpinoCore

/// Posts the clicks, moves, scrolls and drags that the kernel asks for, one event at a time.
///
/// Right before each event it asks once more whether everything is as planned: the permission, the displays and the
/// request. After the event it finds out whether the event has arrived (`MacPointerArrivals`).
///
/// A press that was posted can hold its button down for every app. So a release for recovery needs none of these
/// answers. macOS must only be willing to take it.
final class MacPointerEffectOutput: PointerEffectOutput, @unchecked Sendable {
    /// The request that the kernel carries out, from `begin` to `finish`.
    private struct ActiveRequest {
        let request: PointerEffectRequest
        let location: DesktopPoint
        /// Only for a click that can be one of several: the longest time between two presses that macOS still counts
        /// together, in nanoseconds.
        let clickInterval: UInt64?
        /// The number of its first click. It is above 1 if a mouse-button key of Free Mode has just clicked here.
        let firstClick: Int64
        /// The next step of the plan.
        var nextIndex = 0
        var lastPressTime: UInt64?
    }

    /// The next step of the active request, ready to be posted.
    private struct PreparedEvent {
        let event: CGEvent
        let request: PointerEffectRequest
        /// Its place in the plan.
        let index: Int
        let location: DesktopPoint
    }

    /// A press of a click that was posted. Until its release has arrived, the button may be down for every app.
    private struct ClickPress {
        let press: PostedPress
        let request: PointerEffectRequest
        /// A release is on its way. While it is, nobody else sends a second one.
        var isReleasing = false
    }

    private struct Drag {
        enum Phase {
            /// Its press has not arrived yet.
            case starting
            case held
            /// A step has failed, or recovery has begun. Only a release follows.
            case uncertain
        }

        let owner: PointerDragOwner
        /// Nil if the drag key drags.
        let buttonKeyPress: MacButtonKeyPress?
        let press: PostedPress
        var phase = Phase.starting
        /// How many of its events were posted. The first one is the press.
        var postedSteps = 0
        /// Where the last event of this drag was posted.
        var lastLocation: DesktopPoint?
        /// The app in which the person drags can keep the pointer in one place, and another program can take the moves.
        /// Then no move shows itself, and Arpino does not wait for the next one.
        var fixedPointer: DesktopPoint?

        /// The button may be down, so it needs a release.
        var isPressed: Bool { postedSteps > 0 }
        var hasMoved: Bool { postedSteps > 1 }
        /// The number of the click that its press begins.
        var clickNumber: Int64 { buttonKeyPress?.number ?? 1 }
    }

    /// A planned step of a drag that is on its way.
    private struct DragStep {
        let id = UUID()
        let owner: PointerDragOwner
        let press: PostedPress
        let primitive: PointerDragPrimitive
        let location: DesktopPoint
        /// The point from which a move counts its distance.
        let origin: DesktopPoint?
        /// The number of the click that the step belongs to. A release has 0 if it ends no click.
        let clickState: Int64
    }

    private let authority: @Sendable () -> MacPointerOutputAuthority
    private let currentPointerLocation: @Sendable () -> DesktopPoint?
    private let poster: MacPointerPoster
    private let arrivals: MacPointerArrivals
    /// Hears of each click and each drag before its first press, and then once more when macOS has the press. See
    /// `FrontAppChanges`. The first call can take a while, and the second one must return at once.
    private let pressWillFollow: PressNotice
    /// Whether macOS protects typing now. The kernel asks that for every step. A marker is no step of the kernel.
    private let typingIsProtected: @Sendable () -> Bool
    private let doubleClickInterval: @Sendable () -> TimeInterval
    private let monotonicNowNanoseconds: @Sendable () -> UInt64

    /// Held from the last quick checks of a drag step until its event is posted. So recovery can wait for a step that
    /// is just being posted. A release must not wait for anything longer. So nothing under this lock asks macOS or the
    /// caller's probe, and nothing waits for an event to arrive.
    private let dragPostingLock = NSLock()

    /// Guards everything below.
    private let lock = NSLock()
    private var active: ActiveRequest?
    /// The moves of clicks and drags since the last press that was seen. Every move before a press is over when the
    /// press is seen, so the place of a press counts only until then.
    private var way = MacPointerWay()
    private var clickPress: ClickPress?
    /// How many steps of clicks, moves and scrolls are on their way.
    private var postsInFlight = 0
    private var drag: Drag?
    private var dragStepInFlight: UUID?
    private var dragReleaseInFlight: UUID?
    private var releasedDragOwner: PointerDragOwner?
    /// The last click of a mouse-button key of Free Mode. Nil if anything else came after it.
    private var lastButtonKeyClick: MacButtonKeyPress?

    typealias PressNotice = @Sendable (DesktopPoint) -> (@Sendable () -> Void)

    init(
        authority: @escaping @Sendable () -> MacPointerOutputAuthority,
        currentPointerLocation: @escaping @Sendable () -> DesktopPoint?,
        poster: MacPointerPoster,
        arrivals: MacPointerArrivals,
        pressWillFollow: @escaping PressNotice = { _ in {} },
        typingIsProtected: @escaping @Sendable () -> Bool = { false },
        doubleClickInterval: @escaping @Sendable () -> TimeInterval = { NSEvent.doubleClickInterval },
        monotonicNowNanoseconds: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
    ) {
        self.authority = authority
        self.currentPointerLocation = currentPointerLocation
        self.poster = poster
        self.arrivals = arrivals
        self.pressWillFollow = pressWillFollow
        self.typingIsProtected = typingIsProtected
        self.doubleClickInterval = doubleClickInterval
        self.monotonicNowNanoseconds = monotonicNowNanoseconds
    }

    var isAvailable: Bool {
        let snapshot = authority()
        guard snapshot.isReady else { return false }
        return lock.withLock {
            if let drag { return drag.phase == .held && snapshot.matches(drag.owner.generations) }
            guard dragStepInFlight == nil else { return false }
            guard let active else { return clickPress == nil }
            return isCurrent(active, authority: snapshot)
        }
    }

    // MARK: Clicks, moves and scrolls

    func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult {
        guard MacPointerOutputPolicy.permits(request) else { return .unavailable }
        var clickInterval: UInt64?
        switch request.plan {
        case .moveAndClick(_, _, let count) where count != .one:
            guard let interval = doubleClickNanoseconds() else { return .unavailable }
            clickInterval = interval
        case .click:
            clickInterval = doubleClickNanoseconds()
        case .moveOnly, .moveAndClick, .scrollOnly, .lineScrollOnly:
            break
        }
        let snapshot = authority()
        guard snapshot.isReady else { return .unavailable }
        guard snapshot.matches(request.generations) else { return .stale }
        // A scroll goes wherever the pointer is.
        guard let place = request.plan.place ?? currentPointerLocation() else { return .unavailable }
        guard let location = snapshot.wholePoint(for: place) else { return .stale }
        let hasBegun = lock.withLock {
            guard drag == nil, dragStepInFlight == nil, active == nil, clickPress == nil else { return false }
            var firstClick: Int64 = 1
            if case .click(_, let button) = request.plan, let clickInterval {
                firstClick = buttonKeyPressLocked(
                    button, at: location, interval: clickInterval, in: request.session).number
            }
            lastButtonKeyClick = nil
            active = ActiveRequest(
                request: request, location: location, clickInterval: clickInterval, firstClick: firstClick)
            return true
        }
        return hasBegun ? .ready : .unavailable
    }

    func finish(effectID: String) {
        lock.withLock {
            if active?.request.effectID == effectID { active = nil }
        }
    }

    func post(
        _ primitive: PointerEffectPrimitive,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable (_ start: DesktopPoint?) -> Void
    ) -> PointerPrimitiveOutputResult {
        let step = primitive.stepName
        guard beginPost() else { return refusedBeforePosting(step, at: .reservation) }
        defer { lock.withLock { postsInFlight -= 1 } }
        let snapshot = authority()
        guard snapshot.isReady, let prepared = lock.withLock({
            preparedEventLocked(for: primitive, authority: snapshot)
        }) else { return refusedBeforePosting(step, at: .authority) }
        let request = prepared.request

        var pressTime: UInt64?
        /// Where the pointer is before a move.
        var start: DesktopPoint?
        /// Hears the move, if it has to prove that it has arrived.
        var listener: (any PointerEventListener)?
        /// The press that this step releases.
        var released: PostedPress?
        var pressIsPosted: (@Sendable () -> Void)?
        // The release stays noted until it has arrived. So recovery sends no second one meanwhile.
        defer {
            if released != nil { endRelease(owner: request) }
        }
        // The last checks. What can take long comes first: macOS says whether it permits the event and which app gets a
        // press, and then the caller asks about the place. All checks after that are short. So hardly anything can
        // change between them and the event.
        let isPosted = poster.postPlanned(prepared.event) {
            guard poster.permitsPlannedEvents() else { return false }
            // Only a move can come before the first press.
            if primitive.isPress, prepared.index < 2 { pressIsPosted = pressWillFollow(prepared.location) }
            guard submissionProbe(prepared.location) else { return false }
            if primitive.isMove, request.placeIsChecked {
                listener = arrivals.listen(prepared.event.type)
                guard let listener else {
                    MacPointerStepLog.refusal("macOS does not let Arpino listen for the move")
                    return false
                }
                MacPointerEventFactory.setNumber(listener.number, of: prepared.event)
            }
            if primitive.isMove { start = currentPointerLocation() }
            guard submissionIsCurrent() else { return false }
            let fresh = authority()
            guard lock.withLock({ isStillNextLocked(primitive, prepared, authority: fresh) }) else { return false }
            guard lock.withLock({ isInTimeLocked(primitive, time: &pressTime) }) else {
                MacPointerStepLog.refusal("multi-click interval elapsed before submission")
                return false
            }
            if case .buttonUp(let button) = primitive {
                // Recovery may have released the button already. A second release could end a press that the person has
                // begun since.
                released = beginRelease(of: button, owner: request)
                if released == nil { MacPointerStepLog.refusal("planned up refused: release already settled") }
                return released != nil
            }
            return true
        }
        guard isPosted else { return refusedBeforePosting(step, at: .finalCheck) }

        let press = lock.withLock {
            noteSubmittedLocked(primitive, of: request, at: prepared.location, from: start, pressTime: pressTime)
        }
        didSubmit(start)
        pressIsPosted?()
        let hasArrived: Bool
        /// Whether the next step may follow all the same. It carries its own place, and macOS keeps the order.
        var mayGoOn = primitive.isPress
        switch primitive {
        case .move:
            if let listener {
                // An app can still hold the pointer where it was.
                hasArrived = listener.hears(within: MacPointerArrivals.limitNanoseconds)
                    && arrivals.pointerArrives(at: prepared.location, from: start, within: 0)
            } else if request.plan.button != nil {
                mayGoOn = true
                hasArrived = arrivals.pointerArrives(
                    at: prepared.location, from: start, within: MacPointerArrivals.quickLimitNanoseconds)
            } else {
                // Where the pointer is then, Free Mode opens, or the drag key picks something up.
                hasArrived = arrivals.pointerArrives(at: prepared.location, from: start)
            }
        case .buttonDown: hasArrived = press.map(arrivals.pressHasArrived) ?? false
        case .buttonUp:
            hasArrived = released.map { releaseHasArrived($0, at: prepared.location, owner: request) } ?? false
        // macOS shows nowhere that something scrolls.
        case .scroll, .lineScroll: hasArrived = true
        }
        if hasArrived {
            lock.withLock {
                if primitive.isMove { way.noteEndOfMove() }
                if primitive.isPress { way = MacPointerWay() }
            }
        }
        MacPointerStepLog.posted(step, hasArrived: hasArrived)
        return hasArrived || mayGoOn ? .posted : .postedButUnconfirmed
    }

    func releaseForRecovery(
        _ button: PointerButton,
        expectedOwner: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult {
        guard let press = beginRelease(of: button, owner: expectedOwner) else { return .failedBeforePosting }
        defer { endRelease(owner: expectedOwner) }
        // The pointer goes along with the press, so it is perhaps not there yet.
        let location = arrivals.pressWasSeen(press) ? currentPointerLocation() ?? press.place : press.place
        guard let event = MacPointerEventFactory.event(
            .buttonUp(button), at: location, modifiers: expectedOwner.modifiers),
              poster.permitsRecovery() else { return .failedBeforePosting }
        poster.postRecovery(event)
        let hasArrived = releaseHasArrived(press, at: location, owner: expectedOwner)
        MacPointerStepLog.posted("recovery", hasArrived: hasArrived)
        return hasArrived ? .posted : .postedButUnconfirmed
    }

    // MARK: The steps of a post

    private func beginPost() -> Bool {
        lock.withLock {
            guard drag == nil, dragStepInFlight == nil else { return false }
            postsInFlight += 1
            return true
        }
    }

    private func preparedEventLocked(
        for primitive: PointerEffectPrimitive, authority snapshot: MacPointerOutputAuthority
    ) -> PreparedEvent? {
        guard let active, isNextLocked(primitive, of: active, authority: snapshot) else { return nil }
        guard let event = MacPointerEventFactory.event(
            primitive, at: active.location, clickState: clickState(for: primitive, of: active),
            modifiers: active.request.modifiers(of: primitive)) else { return nil }
        return PreparedEvent(
            event: event, request: active.request, index: active.nextIndex, location: active.location)
    }

    /// Whether this is the next step of the active request, and it may be posted.
    private func isNextLocked(
        _ primitive: PointerEffectPrimitive, of active: ActiveRequest, authority snapshot: MacPointerOutputAuthority
    ) -> Bool {
        let steps = active.request.plan.primitives
        guard snapshot.isReady, isCurrent(active, authority: snapshot),
              active.nextIndex < steps.count, steps[active.nextIndex] == primitive else { return false }
        return !primitive.isPress || clickPress == nil
    }

    private func isStillNextLocked(
        _ primitive: PointerEffectPrimitive, _ prepared: PreparedEvent, authority fresh: MacPointerOutputAuthority
    ) -> Bool {
        guard let active, isNextLocked(primitive, of: active, authority: fresh) else { return false }
        return active.request == prepared.request && active.nextIndex == prepared.index &&
            active.location == prepared.location
    }

    private func isCurrent(_ active: ActiveRequest, authority snapshot: MacPointerOutputAuthority) -> Bool {
        snapshot.matches(active.request.generations) && snapshot.hasDisplay(at: active.location)
    }

    /// Returns the press if this step was one.
    private func noteSubmittedLocked(
        _ primitive: PointerEffectPrimitive, of request: PointerEffectRequest, at location: DesktopPoint,
        from start: DesktopPoint?, pressTime: UInt64?
    ) -> PostedPress? {
        active?.nextIndex += 1
        if primitive.isMove { way.noteMove(from: start, to: location, at: monotonicNowNanoseconds()) }
        guard case .buttonDown(let button) = primitive else { return nil }
        let press = PostedPress(button, at: location)
        clickPress = ClickPress(press: press, request: request)
        if let pressTime { active?.lastPressTime = pressTime }
        return press
    }

    /// Waits for the release that was just posted. Once it has arrived, the button is not held any more.
    private func releaseHasArrived(
        _ press: PostedPress, at place: DesktopPoint, owner: PointerEffectRequest
    ) -> Bool {
        guard arrivals.releaseHasArrived(press, at: place, after: lock.withLock { way }) else { return false }
        lock.withLock {
            if clickPress?.request == owner { clickPress = nil }
        }
        return true
    }

    /// Notes a release that is about to be posted, and returns its press. Nil if the button is not held by this owner
    /// any more, or if a release is on its way already.
    private func beginRelease(of button: PointerButton, owner: PointerEffectRequest) -> PostedPress? {
        lock.withLock {
            guard let held = clickPress, held.press.button == button, held.request == owner, !held.isReleasing
            else { return nil }
            clickPress?.isReleasing = true
            return held.press
        }
    }

    private func endRelease(owner: PointerEffectRequest) {
        lock.withLock {
            if clickPress?.request == owner { clickPress?.isReleasing = false }
        }
    }

    // MARK: Double and triple clicks

    /// The interval that the person has set in System Settings. Nil if macOS gives no usable number.
    private func doubleClickNanoseconds() -> UInt64? {
        let nanoseconds = doubleClickInterval() * 1_000_000_000
        guard nanoseconds.isFinite, nanoseconds >= 1, nanoseconds < Double(UInt64.max) else { return nil }
        return UInt64(nanoseconds)
    }

    /// Whether macOS will count this press to the one before. If not, the press is refused. There is no second try,
    /// because that would come even later.
    private func isInTimeLocked(_ primitive: PointerEffectPrimitive, time: inout UInt64?) -> Bool {
        guard primitive.isPress, let interval = active?.clickInterval else { return true }
        let now = monotonicNowNanoseconds()
        if let last = active?.lastPressTime {
            guard now >= last, now - last <= interval else { return false }
        }
        time = now
        return true
    }

    /// The number of the click, for a press and its release: 1, then 2 and 3.
    private func clickState(for primitive: PointerEffectPrimitive, of active: ActiveRequest) -> Int64 {
        // The first step is the move. After it, each click is a press and a release.
        guard primitive.isPress || primitive.isRelease, case .moveAndClick(_, _, let count) = active.request.plan,
              (1...count.rawValue * 2).contains(active.nextIndex) else { return active.firstClick }
        return Int64((active.nextIndex - 1) / 2 + 1)
    }

    /// The same for a step of a drag. Only a press and moves can come before its release.
    private func clickState(for primitive: PointerDragPrimitive, of drag: Drag) -> Int64 {
        guard primitive == .buttonUp else { return drag.clickNumber }
        return drag.buttonKeyPress?.numberOfRelease(at: monotonicNowNanoseconds(), hasMoved: drag.hasMoved) ?? 0
    }

    private func buttonKeyPressLocked(
        _ button: PointerButton, at location: DesktopPoint, interval: UInt64, in session: SessionToken
    ) -> MacButtonKeyPress {
        MacButtonKeyPress(
            button, at: location, in: session, time: monotonicNowNanoseconds(), interval: interval,
            after: lastButtonKeyClick)
    }

    // MARK: Drags

    func postDrag(
        _ primitive: PointerDragPrimitive,
        owner: PointerDragOwner,
        from start: DesktopPoint?,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        holdIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        let name = primitive.stepName
        let snapshot = authority()
        guard let location = dragLocation(for: primitive, owner: owner, from: start, authority: snapshot) else {
            return refusedBeforePosting(name, at: .authority)
        }
        let clickInterval = primitive == .buttonDown && !owner.isPickup ? doubleClickNanoseconds() : nil
        guard let step = lock.withLock({
            beginDragStepLocked(
                primitive, owner: owner, from: start, to: location, clickInterval: clickInterval)
        }) else { return refusedBeforePosting(name, at: .reservation) }
        var result = PointerPrimitiveOutputResult.failedBeforePosting
        defer { lock.withLock { endDragStepLocked(step, result: result) } }

        guard let event = MacPointerEventFactory.event(
            step.primitive, button: owner.button, clickState: step.clickState, modifiers: owner.modifiers,
            at: location, from: step.origin)
        else { return refusedBeforePosting(name, at: .construction) }

        // As for a click, what can take long comes first. Recovery can already release the button meanwhile, and the
        // checks after that then refuse this step.
        guard poster.permitsPlannedEvents() else { return refusedBeforePosting(name, at: .finalCheck) }
        let pressIsPosted = primitive == .buttonDown ? pressWillFollow(location) : nil
        guard submissionProbe(location) else { return refusedBeforePosting(name, at: .finalCheck) }
        let pointer: DesktopPoint? = if case .move = primitive { currentPointerLocation() } else { nil }
        let submission = dragPostingLock.withLock {
            submit(
                step, event: event, from: pointer, submissionIsCurrent: submissionIsCurrent,
                holdIsCurrent: holdIsCurrent)
        }
        guard submission == .submitted else {
            result = lock.withLock {
                submission == .refusedByTheKeysAlone && isUntouchedLocked(step) ? .withheld : .failedBeforePosting
            }
            return result == .withheld ? result : refusedBeforePosting(name, at: .finalCheck)
        }
        didSubmit()
        pressIsPosted?()
        let hasArrived = switch primitive {
        case .buttonDown: arrivals.pressHasArrived(step.press)
        case .move: moveIsOver(step, from: pointer)
        case .buttonUp:
            arrivals.releaseHasArrived(step.press, at: step.location, after: lock.withLock { way })
        }
        MacPointerStepLog.posted(name, hasArrived: hasArrived)
        let fresh = authority()
        result = lock.withLock {
            if primitive == .buttonDown, hasArrived { way = MacPointerWay() }
            return (hasArrived || primitive == .buttonDown) && confirmLocked(step, authority: fresh)
                ? .posted : .postedButUnconfirmed
        }
        return result
    }

    func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult {
        let release = UUID()
        guard let press = lock.withLock({ claimDragLocked(of: owner, for: release) }) else {
            // If an earlier release has arrived, the button is up. A second one could end a press that somebody has
            // begun since.
            return lock.withLock { releasedDragOwner == owner ? .posted : .failedBeforePosting }
        }
        defer {
            lock.withLock {
                if dragReleaseInFlight == release { dragReleaseInFlight = nil }
            }
        }
        // No planned step of this drag passes its last check from now on. One that has passed it already may be posting
        // its event. Wait for that, but not until its move has arrived: the release goes to the same place.
        guard let held = dragPostingLock.withLock({ lock.withLock { drag } }) else { return .failedBeforePosting }
        let place = releasePlace(of: held, mayWait: false)
        guard let event = MacPointerEventFactory.event(
            .buttonUp, button: owner.button, clickState: 0, modifiers: owner.modifiers, at: place),
              poster.permitsRecovery() else { return .failedBeforePosting }
        let isSubmitted = dragPostingLock.withLock {
            guard lock.withLock({ isClaimedLocked(owner, for: release) }) else { return false }
            poster.postRecovery(event)
            return true
        }
        guard isSubmitted else { return .failedBeforePosting }
        let isReleased = arrivals.releaseHasArrived(press, at: place, after: lock.withLock { way }) && lock.withLock {
            guard drag?.owner == owner else { return false }
            noteReleasedLocked(owner)
            return true
        }
        MacPointerStepLog.posted("drag recovery", hasArrived: isReleased)
        return isReleased ? .posted : .postedButUnconfirmed
    }

    // MARK: The steps of a drag

    /// Where a step is posted: a move at its target, and a press at its place. The hand can have moved the pointer
    /// since then, but the caller has asked about that place.
    private func dragLocation(
        for primitive: PointerDragPrimitive, owner: PointerDragOwner, from start: DesktopPoint?,
        authority snapshot: MacPointerOutputAuthority
    ) -> DesktopPoint? {
        let location: DesktopPoint? = switch primitive {
        case .move(let target): target
        case .buttonDown: start ?? currentPointerLocation()
        case .buttonUp: plannedReleasePlace(for: owner)
        }
        guard let location, snapshot.isReady, snapshot.matches(owner.generations) else { return nil }
        return snapshot.wholePoint(for: location)
    }

    /// Where the planned release of a drag goes. A tap of a mouse-button key clicks at one point, also if the hand
    /// moves the pointer meanwhile.
    private func plannedReleasePlace(for owner: PointerDragOwner) -> DesktopPoint? {
        guard let drag = lock.withLock({ drag }), drag.owner == owner else { return nil }
        let endsAClick = clickState(for: .buttonUp, of: drag) > 0
        return endsAClick ? drag.press.place : releasePlace(of: drag, mayWait: true)
    }

    /// Where the button of a drag comes up: where the pointer is, once the events of the drag have taken it there. If
    /// that is not known, it is where they take it.
    ///
    /// - Parameter mayWait: Whether there is time to see the end of the last move.
    private func releasePlace(of drag: Drag, mayWait: Bool) -> DesktopPoint {
        // In this order: until the press was seen, macOS can show any place from before it.
        let pressWasSeen = arrivals.pressWasSeen(drag.press)
        // The pointer goes along with the press, so it is perhaps not there yet.
        guard drag.hasMoved || pressWasSeen else { return drag.press.place }
        let goal = drag.lastLocation ?? drag.press.place
        guard let pointer = currentPointerLocation(), pointer != goal else { return goal }
        let now = monotonicNowNanoseconds()
        let isOnItsWay = !pressWasSeen || lock.withLock { way.isOnItsWay(from: pointer, at: now) }
        guard isOnItsWay else { return pointer }
        guard mayWait, arrivals.nothingIsOnItsWay(before: marker(of: drag, at: goal), gate: gate(of: drag.owner))
        else { return goal }
        return currentPointerLocation() ?? goal
    }

    /// Nil if something else is on its way, or if the drag is not ready for this step. The press of a mouse-button key
    /// has a `clickInterval`.
    private func beginDragStepLocked(
        _ primitive: PointerDragPrimitive, owner: PointerDragOwner, from start: DesktopPoint?,
        to location: DesktopPoint, clickInterval: UInt64?
    ) -> DragStep? {
        guard active == nil, postsInFlight == 0, clickPress == nil,
              dragStepInFlight == nil, dragReleaseInFlight == nil else { return nil }
        if primitive == .buttonDown {
            guard drag == nil, releasedDragOwner != owner else { return nil }
            let buttonKeyPress = clickInterval.map {
                buttonKeyPressLocked(owner.button, at: location, interval: $0, in: owner.session)
            }
            drag = Drag(
                owner: owner, buttonKeyPress: buttonKeyPress, press: PostedPress(owner.button, at: location))
        } else {
            guard drag?.owner == owner, drag?.phase == .held else { return nil }
        }
        guard let drag else { return nil }
        let posted: PointerDragPrimitive = if case .move = primitive { .move(to: location) } else { primitive }
        let step = DragStep(
            owner: owner, press: drag.press, primitive: posted, location: location,
            origin: start ?? drag.lastLocation, clickState: clickState(for: primitive, of: drag))
        dragStepInFlight = step.id
        return step
    }

    /// A step that failed leaves the drag uncertain, and the kernel then releases its button for recovery. A withheld
    /// move changes nothing. A press that failed or was withheld has begun no drag.
    private func endDragStepLocked(_ step: DragStep, result: PointerPrimitiveOutputResult) {
        if dragStepInFlight == step.id { dragStepInFlight = nil }
        if dragReleaseInFlight == step.id { dragReleaseInFlight = nil }
        guard drag?.owner == step.owner, result != .posted else { return }
        if result == .withheld, drag?.phase == .held { return }
        if drag?.isPressed == true {
            drag?.phase = .uncertain
        } else {
            drag = nil
        }
    }

    /// Waits for a move of a drag. The next step of Free Mode begins where the pointer is, and the release goes there
    /// too. So the pointer must have come to its place before that.
    private func moveIsOver(_ step: DragStep, from start: DesktopPoint?) -> Bool {
        guard let drag = lock.withLock({ drag }), drag.owner == step.owner else { return false }
        // Nobody waits while the pointer stays in its place. But the app can let it go at any moment. So this move does
        // not count as over, and the release looks after it.
        if start != nil, drag.fixedPointer == start { return true }
        let end = arrivals.end(
            ofDragTo: step.location, from: start, marker: marker(of: drag, at: step.location),
            gate: gate(of: step.owner))
        lock.withLock {
            guard self.drag?.owner == step.owner else { return }
            switch end {
            case .arrived:
                way.noteEndOfMove()
                self.drag?.fixedPointer = nil
            case .changedNothing:
                // Nothing is on its way any more. The pointer stays where it is.
                way = MacPointerWay()
                self.drag?.fixedPointer = start
            case .unknown: break
            }
        }
        return end != .unknown
    }

    private func marker(of drag: Drag, at goal: DesktopPoint) -> MacPointerArrivals.Marker {
        .init(point: goal, button: drag.owner.button, clickState: drag.clickNumber, modifiers: drag.owner.modifiers)
    }

    /// Lets a marker through only while the drag holds its button, and while a move of this drag may be posted. After
    /// the release, only the person moves the pointer.
    private func gate(of owner: PointerDragOwner) -> MacPointerArrivals.Gate {
        { [self] post in
            // This asks macOS, so it comes before the lock.
            guard !typingIsProtected() else { return false }
            return dragPostingLock.withLock {
                let snapshot = authority()
                guard snapshot.isReady, snapshot.matches(owner.generations),
                      lock.withLock({ drag?.owner == owner && drag?.phase == .held }) else { return false }
                post()
                return true
            }
        }
    }

    private enum DragSubmission { case submitted, refused, refusedByTheKeysAlone }

    /// The last checks of a step, and then its event. Runs under `dragPostingLock`, so each check answers at once.
    private func submit(
        _ step: DragStep, event: CGEvent, from start: DesktopPoint?, submissionIsCurrent: () -> Bool,
        holdIsCurrent: () -> Bool
    ) -> DragSubmission {
        var isRefusedByTheKeysAlone = false
        let isPosted = poster.postPlanned(event) {
            guard submissionIsCurrent() else { return false }
            // The kernel notes the release first. So it knows why recovery is refused from here on.
            if step.primitive == .buttonUp { return holdIsCurrent() && beginDragRelease(step) }
            // The held keys are the only thing here that can change from no to yes, when a late key-up arrives in time.
            // All the rest only changes from yes to no. So the rest is asked again after the keys: a second yes says
            // that it was also a yes at the moment of the keys, and that everything permitted this step at one and the
            // same moment.
            guard isStillCurrent(step) else { return false }
            let keysPermit = holdIsCurrent()
            guard isStillCurrent(step) else { return false }
            isRefusedByTheKeysAlone = !keysPermit
            return keysPermit
        }
        guard isPosted else { return isRefusedByTheKeysAlone ? .refusedByTheKeysAlone : .refused }
        lock.withLock {
            drag?.postedSteps += 1
            drag?.lastLocation = step.location
            switch step.primitive {
            case .buttonDown:
                lastButtonKeyClick = nil
                way.notePress(at: step.location, time: monotonicNowNanoseconds())
            case .move: way.noteMove(from: start, to: step.location, at: monotonicNowNanoseconds())
            case .buttonUp: if step.clickState > 0 { lastButtonKeyClick = drag?.buttonKeyPress }
            }
        }
        return .submitted
    }

    /// Whether a press or a move may still be posted.
    private func isStillCurrent(_ step: DragStep) -> Bool {
        fits(step, authority()) && lock.withLock { isInFlightLocked(step) }
    }

    /// The same for the release at the end of a drag. It is noted at once, so that recovery sends no second one while
    /// this one is on its way.
    private func beginDragRelease(_ step: DragStep) -> Bool {
        fits(step, authority()) && lock.withLock {
            guard isInFlightLocked(step), dragReleaseInFlight == nil else { return false }
            dragReleaseInFlight = step.id
            return true
        }
    }

    private func fits(_ step: DragStep, _ snapshot: MacPointerOutputAuthority) -> Bool {
        snapshot.isReady && snapshot.matches(step.owner.generations) && snapshot.hasDisplay(at: step.location)
    }

    /// False once recovery has begun.
    private func isInFlightLocked(_ step: DragStep) -> Bool {
        dragStepInFlight == step.id && drag?.owner == step.owner && drag?.phase != .uncertain
    }

    /// Whether nothing else has happened to the drag during this step.
    private func isUntouchedLocked(_ step: DragStep) -> Bool {
        dragStepInFlight == step.id && drag?.owner == step.owner
            && drag?.phase == (step.primitive == .buttonDown ? .starting : .held)
    }

    /// What becomes of the drag after a step was posted. A press or a move counts only if recovery has not begun
    /// meanwhile and the output is still open.
    private func confirmLocked(_ step: DragStep, authority fresh: MacPointerOutputAuthority) -> Bool {
        guard drag?.owner == step.owner else { return false }
        if step.primitive == .buttonUp {
            noteReleasedLocked(step.owner)
            return true
        }
        guard drag?.phase != .uncertain, fresh.isReady, fresh.matches(step.owner.generations) else { return false }
        drag?.phase = .held
        return true
    }

    private func noteReleasedLocked(_ owner: PointerDragOwner) {
        drag = nil
        releasedDragOwner = owner
    }

    // MARK: The recovery of a drag

    /// Returns the press that recovery releases now.
    private func claimDragLocked(of owner: PointerDragOwner, for release: UUID) -> PostedPress? {
        guard let held = drag, held.owner == owner, held.isPressed, dragReleaseInFlight == nil else { return nil }
        dragReleaseInFlight = release
        drag?.phase = .uncertain
        return held.press
    }

    private func isClaimedLocked(_ owner: PointerDragOwner, for release: UUID) -> Bool {
        dragReleaseInFlight == release && drag?.owner == owner
    }

    // MARK: Refusals

    /// Each planned step that is not posted ends here, but for a withheld one. A Debug build logs where it was
    /// refused. Not to be called under the lock.
    private func refusedBeforePosting(
        _ step: String, at stage: MacPointerEarlyRefusal.Stage
    ) -> PointerPrimitiveOutputResult {
        #if DEBUG
        let refusal = MacPointerEarlyRefusal(step: step, stage: stage)
        lock.withLock { lastEarlyRefusal = refusal }
        MacPointerStepLog.refusal(refusal.description)
        #endif
        return .failedBeforePosting
    }

    #if DEBUG
    private var lastEarlyRefusal: MacPointerEarlyRefusal?
    var lastEarlyRefusalForTests: MacPointerEarlyRefusal? { lock.withLock { lastEarlyRefusal } }
    #endif
}
