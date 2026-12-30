import Testing
@testable import ArpinoCore

/// Stands in for the app's pointer output and for macOS behind it. It knows where the pointer is and which buttons are
/// down, and it keeps every event. It obeys the rules of `PointerEffectOutput`. A test can stop an event at each of its
/// moments, and can decide what becomes of it.
final class FakePointer: PointerEffectOutput, Sendable {
    struct Event: Equatable, Sendable {
        let primitive: PointerEffectPrimitive
        /// The modifiers of the click or of the drag. The move to the place of a click has none.
        var modifiers: Set<KeyModifier> = []
        /// The kernel lets go of a button after something went wrong.
        var isCleanup = false

        /// Arpino lets go of the left button although no key asked for it.
        static let lastResort = Event(primitive: .buttonUp(.primary), isCleanup: true)
    }

    /// The moments of an event, in order. A cleanup has no checks, so it only passes the last two.
    enum Moment: CaseIterable, Sendable {
        /// The real output asks macOS several things here, so it can take a while.
        case preparing
        /// The kernel and the runtime have agreed for the last time.
        case checked
        /// macOS has the event, and the kernel does not know it yet.
        case posted
        /// The kernel knows it, and the output waits for the confirmation.
        case submitted
    }

    enum Outcome: Sendable {
        case arrives
        /// Nothing is posted.
        case isRefused
        /// The event is posted, but nothing confirms that it arrived.
        case isUnconfirmed(arrived: Bool)
    }

    fileprivate enum Holder: Equatable {
        case effect(PointerEffectRequest)
        case drag(PointerDragOwner)
    }

    fileprivate struct State {
        var location: DesktopPoint?
        var events: [Event] = []
        var requests: [PointerEffectRequest] = []
        var current: PointerEffectRequest?
        var holders: [PointerButton: Holder] = [:]
        var lastReleasedDrag: PointerDragOwner?
        var dragPlaces: [DesktopPoint?] = []
        var pressPlaces: [DesktopPoint?] = []
        /// Where the step of a drag begins that is on its way, and where the last one has ended.
        var dragStart: DesktopPoint?, dragEnd: DesktopPoint?
        var dragDistance = DesktopPoint(x: 0, y: 0)
        var isTakenBack = false
        var needlessCleanups = 0
        /// Meanwhile, the app's output takes no second release.
        var releaseIsOnItsWay = false
        var isOpen = true
        var isOutdated = false
        var outcome: @Sendable (Event) -> Outcome = { _ in .arrives }
        var watcher: @Sendable (Event, DesktopPoint?, PointerEffectRequest?) -> Void = { _, _, _ in }
    }

    private let state: Locked<State>
    private let moments = EventHooks<(moment: Moment, event: Event)>()
    /// A click, a move or a scroll is about to begin.
    let beforeBegin = Hook()
    /// All its events are posted, and the kernel has not finished it yet.
    let beforeFinish = Hook()
    /// A cleanup has asked for a release, and the kernel does not have the answer yet.
    let beforeCleanupAnswer = Hook()

    init(at location: DesktopPoint? = DesktopPoint(x: 100, y: 100)) { state = Locked(State(location: location)) }

    // MARK: What a test sees

    /// Where the pointer is. A test can put it elsewhere, as a person does with the mouse. Nil if macOS does not say.
    var location: DesktopPoint? {
        get { state.value.location }
        set { state.update { $0.location = newValue } }
    }
    /// Everything that arrived, in order.
    var events: [Event] { state.value.events }
    var primitives: [PointerEffectPrimitive] { events.map(\.primitive) }
    var moves: [DesktopPoint] { primitives.compactMap { if case .move(let point) = $0 { point } else { nil } } }
    var lineScrolls: [PointerLineScrollDelta] {
        primitives.compactMap { if case .lineScroll(let delta) = $0 { delta } else { nil } }
    }
    var pixelScrolls: [PointerPixelScrollDelta] {
        primitives.compactMap { if case .scroll(let delta) = $0 { delta } else { nil } }
    }
    var heldButtons: Set<PointerButton> { Set(state.value.holders.keys) }
    /// Every click, move and scroll that has passed its first checks, in order.
    var requests: [PointerEffectRequest] { state.value.requests }
    /// Where the kernel wanted the press of each drag. Nil for wherever the pointer was.
    var dragPlaces: [DesktopPoint?] { state.value.dragPlaces }
    /// Where each press went.
    var pressPlaces: [DesktopPoint?] { state.value.pressPlaces }
    /// How far the moves of all drags have gone together, as an app counts that reads only distances.
    var dragDistance: DesktopPoint { state.value.dragDistance }
    /// How often the kernel wanted to let go of a button for a click or a drag that did not hold it any more.
    var needlessCleanups: Int { state.value.needlessCleanups }

    // MARK: What a test decides

    /// Runs the action once, when the next event that fits gets to this moment. With a `PausePoint`, the event stays
    /// there. If no event gets there, the test proves nothing, so it fails.
    func once(
        _ moment: Moment, of fits: @escaping @Sendable (Event) -> Bool = { _ in true },
        sourceLocation: SourceLocation = #_sourceLocation, _ action: @escaping @Sendable () -> Void
    ) {
        moments.once(at: { $0.moment == moment && fits($0.event) }, sourceLocation: sourceLocation, action)
    }

    /// Shows every event right before it is posted, with its place and the click, move or scroll that it belongs to. An
    /// event of a drag comes without the last, and a cleanup does not come at all.
    func watch(_ watcher: @escaping @Sendable (Event, DesktopPoint?, PointerEffectRequest?) -> Void) {
        state.update { $0.watcher = watcher }
    }

    /// Decides about every event from now on.
    func decide(_ outcome: @escaping @Sendable (Event) -> Outcome) { state.update { $0.outcome = outcome } }

    /// After each move of a drag, the app takes the pointer back to where it was, as many do for a knob or a 3D view.
    var isTakenBack: Bool {
        get { state.value.isTakenBack }
        set { state.update { $0.isTakenBack = newValue } }
    }

    /// Whether Pointer Actions is on.
    var isOpen: Bool {
        get { state.value.isOpen }
        set { state.update { $0.isOpen = newValue } }
    }

    /// The displays have changed, and the kernel does not know it yet. So every request is out of date.
    func displaysHaveChanged() { state.update { $0.isOutdated = true } }

    // MARK: What the kernel calls

    var isAvailable: Bool { isOpen }

    func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult {
        beforeBegin.pass()
        return state.update { state in
            if state.isOutdated { return .stale }
            guard state.isOpen, state.current == nil, state.holders.isEmpty else { return .unavailable }
            state.current = request
            return .ready
        }
    }

    func post(
        _ primitive: PointerEffectPrimitive, submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable (_ start: DesktopPoint?) -> Void
    ) -> PointerPrimitiveOutputResult {
        guard let current = state.value.current, let place = current.plan.place ?? location
        else { return .failedBeforePosting }
        let event = Event(primitive: primitive, modifiers: current.modifiers(of: primitive))
        pass(.preparing, event)
        guard submissionProbe(place), submissionIsCurrent(), let request = state.value.current
        else { return .failedBeforePosting }
        state.update { if $0.requests.last != request { $0.requests.append(request) } }
        let result = post(event, at: place, by: .effect(request), didSubmit: didSubmit)
        // A press goes to its own place, wherever the pointer is. So it may follow such a move, unless somebody is
        // asked about that place first.
        let pressMayFollow = primitive.isMove && request.plan.button != nil && !request.placeIsChecked
        return result == .postedButUnconfirmed && pressMayFollow ? .posted : result
    }

    func finish(effectID: String) {
        beforeFinish.pass()
        state.update { if $0.current?.effectID == effectID { $0.current = nil } }
    }

    func postDrag(
        _ primitive: PointerDragPrimitive, owner: PointerDragOwner, from start: DesktopPoint?,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool, holdIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        let effect: PointerEffectPrimitive = switch primitive {
        case .buttonDown: .buttonDown(owner.button)
        case .move(let point): .move(to: point)
        case .buttonUp: .buttonUp(owner.button)
        }
        let place: DesktopPoint? = if case .move(let target) = primitive { target } else { start ?? location }
        guard isOpen, let place else { return .failedBeforePosting }
        let event = Event(primitive: effect, modifiers: owner.modifiers)
        if effect.isPress { state.update { $0.dragPlaces.append(start) } }
        pass(.preparing, event)
        guard submissionProbe(place), submissionIsCurrent() else { return .failedBeforePosting }
        // The keys alone refuse this step.
        guard holdIsCurrent() else { return .withheld }
        state.update { $0.dragStart = start }
        return post(event, at: place, by: .drag(owner)) { _ in didSubmit() }
    }

    func releaseForRecovery(
        _ button: PointerButton, expectedOwner: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult {
        defer { beforeCleanupAnswer.pass() }
        let release = Event(primitive: .buttonUp(button), modifiers: expectedOwner.modifiers, isCleanup: true)
        return post(release, by: .effect(expectedOwner))
    }

    func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult {
        defer { beforeCleanupAnswer.pass() }
        let release = Event(primitive: .buttonUp(owner.button), modifiers: owner.modifiers, isCleanup: true)
        return post(release, by: .drag(owner))
    }

    // MARK: One event

    /// A release for recovery comes without a place.
    private func post(
        _ event: Event, at place: DesktopPoint? = nil, by holder: Holder,
        didSubmit: (_ start: DesktopPoint?) -> Void = { _ in }
    ) -> PointerPrimitiveOutputResult {
        if !event.isCleanup {
            let state = state.value
            state.watcher(event, place, state.current)
            pass(.checked, event)
        } else if state.value.releaseIsOnItsWay {
            return .failedBeforePosting
        } else if !state.value.permits(event.primitive, by: holder) {
            state.update { $0.needlessCleanups += 1 }
        }
        // A drag that has let go of its button already owes nothing more.
        if case .drag(let owner) = holder, event.primitive.isRelease, state.value.lastReleasedDrag == owner {
            return .posted
        }
        guard state.value.permits(event.primitive, by: holder) else { return .failedBeforePosting }
        let isConfirmed: Bool, arrives: Bool
        switch state.value.outcome(event) {
        case .arrives: (isConfirmed, arrives) = (true, true)
        case .isRefused: return .failedBeforePosting
        case .isUnconfirmed(let arrived): (isConfirmed, arrives) = (false, arrived)
        }
        let start = location
        // Two queues of the kernel can let go of the same button at the same time. Only one of them does.
        let isRelease = event.primitive.isRelease
        let isPosted = state.update { state in
            guard state.permits(event.primitive, by: holder), !(isRelease && state.releaseIsOnItsWay)
            else { return false }
            if isRelease { state.releaseIsOnItsWay = true }
            if arrives { state.apply(event, at: place, by: holder) }
            return true
        }
        guard isPosted else { return .failedBeforePosting }
        defer { if isRelease { state.update { $0.releaseIsOnItsWay = false } } }
        pass(.posted, event)
        didSubmit(start)
        pass(.submitted, event)
        return isConfirmed ? .posted : .postedButUnconfirmed
    }

    private func pass(_ moment: Moment, _ event: Event) { moments.pass((moment, event)) }
}

private extension FakePointer.State {
    /// One button at a time is down, and only the one who holds it may move with it or let it go.
    func permits(_ primitive: PointerEffectPrimitive, by holder: FakePointer.Holder) -> Bool {
        let isDrag = if case .drag = holder { true } else { false }
        return switch primitive {
        case .buttonDown: holders.isEmpty && isDrag == (current == nil)
        case .buttonUp(let button): holders[button] == holder
        case .move(let point): point.isFinite && (isDrag ? holders.values.contains(holder) : holders.isEmpty)
        case .scroll(let delta): holders.isEmpty && PointerEffectPlan.scrollOnly(delta).isValid
        case .lineScroll(let delta): holders.isEmpty && PointerEffectPlan.lineScrollOnly(delta).isValid
        }
    }

    mutating func apply(_ event: FakePointer.Event, at place: DesktopPoint?, by holder: FakePointer.Holder) {
        events.append(event)
        switch event.primitive {
        case .move(let point):
            if case .drag = holder {
                let start = dragStart ?? dragEnd ?? point
                // macOS reports whole points.
                dragDistance = DesktopPoint(
                    x: dragDistance.x + point.x.rounded() - start.x.rounded(),
                    y: dragDistance.y + point.y.rounded() - start.y.rounded())
                dragEnd = point
                if isTakenBack { break }
            }
            location = point
        case .buttonDown(let button):
            holders[button] = holder
            pressPlaces.append(place)
            dragEnd = place
            // The pointer goes along with a press.
            location = place
        case .buttonUp(let button):
            holders[button] = nil
            if case .drag(let owner) = holder { lastReleasedDrag = owner }
        case .scroll, .lineScroll: break
        }
    }
}
