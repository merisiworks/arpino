@preconcurrency import CoreGraphics
import Foundation
import Testing
@testable import ArpinoCore
@testable import ArpinoMac

/// Stands in for macOS behind the pointer output. It takes the events that Arpino posts. As on macOS, an event first
/// moves the pointer. Then it passes the other programs, one event after the other. Behind them, a move moves the
/// pointer once more, but a press and a release do not. Only then the buttons go down and up, and the apps get the
/// event. The app's own poster and the app's own waiting for arrivals work on it.
///
/// Its clock goes on only while Arpino waits for an event, so no test waits for real.
final class FakeMouse: Sendable {
    /// What becomes of an event that was posted.
    enum Fate: Equatable, Sendable {
        case arrives
        /// macOS itself is busy for so many milliseconds. The events after it wait behind it.
        case isLate(UInt64)
        /// Another program holds it up for so many milliseconds, and so the events after it, too.
        case isHeldUp(UInt64)
        /// Another program takes it.
        case isTaken
    }

    /// An event on its way.
    private struct Passage {
        let event: PostedPointerEvent
        /// A listener knows a move by this number.
        let number: Int64
        /// When it moves the pointer, and when it is behind all programs.
        let start: UInt64, end: UInt64
        let isTaken: Bool
        var hasStarted = false
    }

    private struct State {
        var posted: [PostedPointerEvent] = []
        var delivered: [PostedPointerEvent] = []
        var markers: [MacPointerArrivals.Marker] = []
        var listeners: [CGEventType] = []
        var fates: [Fate] = []
        var laterFate = Fate.arrives
        /// Where the test has decided about them.
        var place: SourceLocation?
        var onTheirWay: [Passage] = []
        var passed: [(type: CGEventType, number: Int64)] = []
        var pointer: DesktopPoint?
        var pointerIsFixed = false
        var hand: DesktopPoint?
        var buttonsDown: Set<Int64> = []
        var now: UInt64 = 1_000_000_000

        mutating func take(_ event: CGEvent) {
            posted.append(PostedPointerEvent(event))
            send(event, fates.isEmpty ? laterFate : fates.removeFirst())
        }

        mutating func send(_ event: CGEvent, _ fate: Fate) {
            var start = max(now, onTheirWay.last?.start ?? 0), end = onTheirWay.last?.end ?? 0
            var isTaken = false
            switch fate {
            case .arrives: break
            case .isLate(let milliseconds): start = max(start, now + milliseconds * 1_000_000)
            case .isHeldUp(let milliseconds): end = max(end, start + milliseconds * 1_000_000)
            case .isTaken: isTaken = true
            }
            onTheirWay.append(Passage(
                event: PostedPointerEvent(event), number: event.getIntegerValueField(.mouseEventNumber),
                start: start, end: max(start, end), isTaken: isTaken))
            deliver()
        }

        mutating func deliver() {
            for index in onTheirWay.indices where !onTheirWay[index].hasStarted && onTheirWay[index].start <= now {
                onTheirWay[index].hasStarted = true
                movePointer(with: onTheirWay[index].event)
            }
            while let first = onTheirWay.first, first.end <= now {
                onTheirWay.removeFirst()
                if !first.isTaken { arrive(first) }
            }
        }

        private mutating func movePointer(with event: PostedPointerEvent) {
            // While macOS does not say where the pointer is, an event does not change that.
            guard pointer != nil, !pointerIsFixed else { return }
            pointer = hand ?? DesktopPoint(x: event.location.x, y: event.location.y)
        }

        private mutating func arrive(_ passage: Passage) {
            let event = passage.event
            delivered.append(event)
            passed.append((event.type, passage.number))
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: buttonsDown.insert(event.buttonNumber)
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: buttonsDown.remove(event.buttonNumber)
            default: movePointer(with: event)
            }
        }

        /// When the move with this number is behind all programs. Nil if that never happens.
        func arrival(of type: CGEventType, _ number: Int64) -> UInt64? {
            if passed.contains(where: { $0 == (type, number) }) { return now }
            return onTheirWay.first { $0.event.type == type && $0.number == number && !$0.isTaken }?.end
        }
    }

    private let state: Locked<State>

    init(pointer: DesktopPoint? = nativePointerTarget) { state = Locked(State(pointer: pointer)) }

    deinit { checkPlan() }

    /// If fewer events come than a test has planned, it does not prove what it says, so it fails.
    private func checkPlan() {
        let state = state.value
        guard !state.fates.isEmpty, let place = state.place else { return }
        Issue.record("The last \(state.fates.count) of these events never came", sourceLocation: place)
    }

    // MARK: What a test sees

    /// The events that macOS got, in order.
    var events: [PostedPointerEvent] { state.value.posted }
    var types: [CGEventType] { events.map(\.type) }
    func count(of type: CGEventType) -> Int { types.count { $0 == type } }
    /// The markers that Arpino has sent behind its events. They are no events of a click or a drag.
    var markers: [MacPointerArrivals.Marker] { state.value.markers }
    /// The events that have got to the apps, in order, with the markers.
    var delivered: [PostedPointerEvent] { state.value.delivered }
    /// The moves for which Arpino has listened, in order.
    var listeners: [CGEventType] { state.value.listeners }

    /// What macOS shows to every program.
    func isDown(_ button: PointerButton) -> Bool {
        state.value.buttonsDown.contains(MacPointerButtonEvents(button).number)
    }

    // MARK: What a test decides

    /// Nil if macOS does not say where the pointer is.
    var pointer: DesktopPoint? {
        get { state.value.pointer }
        set { state.update { $0.pointer = newValue } }
    }

    /// Whether an app keeps the pointer in its place, for example while the person turns a knob.
    var pointerIsFixed: Bool {
        get { state.value.pointerIsFixed }
        set { state.update { $0.pointerIsFixed = newValue } }
    }

    /// After each event that arrives, the person takes the pointer there at once.
    var hand: DesktopPoint? {
        get { state.value.hand }
        set { state.update { $0.hand = newValue } }
    }

    /// What becomes of the next events, and of all events after them.
    func next(_ fates: Fate..., later: Fate = .arrives, sourceLocation: SourceLocation = #_sourceLocation) {
        checkPlan()
        state.update { ($0.fates, $0.laterFate, $0.place) = (fates, later, sourceLocation) }
    }

    func wait(milliseconds: UInt64) { pass(milliseconds * 1_000_000) }

    /// Whether macOS lets Arpino listen for a move.
    let permitsListening = Locked(true)
    /// Whether a marker gets through. If not, another program takes it.
    let markersArrive = Locked(true)

    /// Whether macOS permits planned events, and releases for recovery.
    let permitsPlannedEvents = Locked(true), permitsRecovery = Locked(true)

    /// Arpino asks macOS for the permission of a planned event. The event is ready, and none of its last checks has
    /// run.
    let duringQuestion = Hook()
    /// A release for recovery is ready, and Arpino asks macOS for its permission.
    let beforeRecovery = Hook()
    /// An event has passed all checks, and macOS does not have it yet.
    let beforePosting = Hook()
    /// macOS has an event, and Arpino has not noted that yet.
    let afterPosting = Hook()
    /// Arpino begins to listen for a move. That can take a while.
    let beforeListening = Hook()
    /// Arpino looks whether the pointer has got to the place of a move.
    let duringWaitForMove = Hook()
    /// Arpino looks whether a button is down, or up again.
    let duringWaitForButton = Hook()

    // MARK: What Arpino gets

    var poster: MacPointerPoster {
        MacPointerPoster(
            permitsPlannedEvents: { [self] in
                duringQuestion.pass()
                return permitsPlannedEvents.value
            },
            permitsRecovery: { [self] in
                beforeRecovery.pass()
                return permitsRecovery.value
            },
            submit: { [self] event in
                beforePosting.pass()
                state.update { $0.take(event) }
                afterPosting.pass()
            })
    }

    var arrivals: MacPointerArrivals {
        MacPointerArrivals(
            buttonIsDown: { [self] button in
                duringWaitForButton.pass()
                return isDown(button)
            },
            pointerLocation: { [self] in
                duringWaitForMove.pass()
                return pointer
            },
            listen: { [self] type in listener(for: type) },
            postMarker: { [self] marker, number in post(marker, number) },
            nowNanoseconds: { [self] in nowNanoseconds },
            pause: { [self] seconds in pass(UInt64(seconds * 1_000_000_000)) })
    }

    var nowNanoseconds: UInt64 { state.value.now }

    private func listener(for type: CGEventType) -> (any PointerEventListener)? {
        beforeListening.pass()
        guard permitsListening.value else { return nil }
        let number = state.update { state in
            state.listeners.append(type)
            return Int64(state.listeners.count)
        }
        return FakeListener(number) { [self] limit in
            let state = state.value
            guard let arrival = state.arrival(of: type, number), arrival - state.now <= limit else {
                pass(limit)
                return false
            }
            pass(arrival - state.now)
            return true
        }
    }

    /// A marker is an event as the others. It waits behind them, and it takes the pointer along.
    private func post(_ marker: MacPointerArrivals.Marker, _ number: Int64) {
        guard let event = MacPointerEventFactory.event(marker, number: number) else { return }
        state.update {
            $0.markers.append(marker)
            $0.send(event, markersArrive.value ? .arrives : .isTaken)
        }
    }

    private func pass(_ nanoseconds: UInt64) {
        state.update {
            $0.now += nanoseconds
            $0.deliver()
        }
    }
}

/// Stands in for `MacEventListener`.
final class FakeListener: PointerEventListener {
    let number: Int64
    private let hears: (_ limit: UInt64) -> Bool

    init(_ number: Int64, hears: @escaping (_ limit: UInt64) -> Bool) {
        self.number = number
        self.hears = hears
    }

    func hears(within nanoseconds: UInt64) -> Bool { hears(nanoseconds) }
}

/// Stands in for the event monitors of AppKit. A test brings the movements itself.
final class FakeMouseMonitors: Sendable {
    @MainActor private var handlers: [UUID: @MainActor (Bool) -> Void] = [:]

    var monitors: MacMouseWatch.Monitors {
        MacMouseWatch.Monitors(
            add: { [self] handler in
                let id = UUID()
                handlers[id] = handler
                return [id]
            },
            remove: { [self] monitor in
                if let id = monitor as? UUID { handlers[id] = nil }
            })
    }

    // The watch works on the main queue in the order of the drags. These two wait for their turn there, so a test sees
    // the watch as it is after the last step of its drag. Never call them on the main thread.

    /// How many handlers hear the movements now.
    var count: Int { DispatchQueue.main.sync { handlers.count } }

    /// The pointer moves: because the person moves the mouse, or because an event of Arpino arrives.
    func pointerMoves(isFromArpino: Bool = false) {
        DispatchQueue.main.sync { handlers.values.forEach { $0(isFromArpino) } }
    }
}
