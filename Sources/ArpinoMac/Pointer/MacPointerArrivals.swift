import CoreGraphics
import Foundation
import os
import ArpinoCore

/// Finds out whether an event that Arpino has posted has arrived. macOS does not report that.
///
/// Its own tables show it, nearly always within a millisecond: which buttons the apps have got as down, and where the
/// pointer is. But the pointer is at its new place as soon as macOS has the move, even while another program still
/// holds that move up. When that program lets it go on, macOS sets the same place once more. So before Arpino asks an
/// app what lies under the pointer, it listens for the move itself (`MacEventListener`).
///
/// If the tables show nothing, the Mac is busy, or another program holds the event up or has taken it. The tables
/// cannot tell these apart. For a release and for a move of a drag, Arpino then sends one more move behind the event,
/// the marker, and listens for that. Once the marker has come, nothing is on its way any more, and what the tables show
/// is final.
struct MacPointerArrivals: Sendable {
    /// So long, Arpino only looks at the tables.
    static let quickLimitNanoseconds: UInt64 = 50_000_000
    /// How long an event may take. A Mac that is short of memory can need some tenths of a second.
    static let limitNanoseconds: UInt64 = 500_000_000

    /// One more move of the pointer. While Arpino holds a button, it is a part of the drag. So it has everything that
    /// the other moves of the drag have.
    struct Marker: Equatable, Sendable {
        let point: DesktopPoint
        var button: PointerButton?
        var clickState: Int64 = 0
        var modifiers: Set<KeyModifier> = []

        var type: CGEventType { button.map { MacPointerButtonEvents($0).dragged } ?? .mouseMoved }
    }

    private enum MarkerEnd { case hasCome, isMissing, isUnwanted }
    /// Posts a marker if it is still wanted, and says whether it was.
    typealias Gate = (_ post: () -> Void) -> Bool

    enum DragMoveEnd: Equatable {
        case arrived
        /// The move is over, and the pointer has not moved at all. An app holds it in its place, or another program has
        /// taken the move.
        case changedNothing
        /// The move can still be on its way.
        case unknown
    }

    let buttonIsDown: @Sendable (PointerButton) -> Bool
    let pointerLocation: @Sendable () -> DesktopPoint?
    /// Begins to listen for a move of this type. Nil if macOS lets nobody listen.
    let listen: @Sendable (CGEventType) -> (any PointerEventListener)?
    let postMarker: @Sendable (Marker, _ number: Int64) -> Void
    let nowNanoseconds: @Sendable () -> UInt64
    let pause: @Sendable (TimeInterval) -> Void

    static let live = MacPointerArrivals(
        buttonIsDown: { button in
            CGMouseButton(rawValue: UInt32(MacPointerButtonEvents(button).number)).map {
                CGEventSource.buttonState(.combinedSessionState, button: $0)
            } ?? false
        },
        pointerLocation: { macCurrentQuartzPointerLocation() },
        listen: { MacEventListener(for: $0) },
        postMarker: { marker, number in
            MacPointerEventFactory.event(marker, number: number).map(MacPointerPoster.live.postMarker)
        },
        nowNanoseconds: { DispatchTime.now().uptimeNanoseconds },
        pause: { Thread.sleep(forTimeInterval: $0) })

    // MARK: A press and its release

    /// Whether the button is seen down. A press that is late, or that another program has taken, does no harm to the
    /// release after it, so nobody needs to know more here.
    func pressHasArrived(_ press: PostedPress) -> Bool { wait(Self.quickLimitNanoseconds) { isDown(press) } }

    /// Whether anybody has seen the button of this press down.
    func pressWasSeen(_ press: PostedPress) -> Bool { press.hasArrived || isDown(press) }

    /// Whether the button is up after its release.
    ///
    /// - Parameters:
    ///   - place: Where the release was posted.
    ///   - way: The moves before it.
    func releaseHasArrived(_ press: PostedPress, at place: DesktopPoint, after way: MacPointerWay) -> Bool {
        let isUpAgain = {
            // In this order: a press that arrives between the two questions must not look like a release.
            let hasBeenDown = press.hasArrived
            return !isDown(press) && hasBeenDown
        }
        if wait(Self.quickLimitNanoseconds, until: isUpAgain) { return true }
        let end = nowNanoseconds() + Self.limitNanoseconds
        // A press that nobody has seen could still bring the button down. Behind the marker, it cannot any more. Only
        // the turn of the marker matters. So it goes to where the pointer is at this moment, and pulls no hand back.
        if let listener = listen(.mouseMoved), let pointer = pointerLocation() {
            // But if the pointer is still on its way to the release, the marker must not take it back from there.
            let isOnItsWay = way.isOnItsWay(from: pointer, at: nowNanoseconds())
            postMarker(Marker(point: isOnItsWay ? place : pointer), listener.number)
            if listener.hears(within: Self.limitNanoseconds) { return !isDown(press) }
        }
        return wait(until: end, isUpAgain)
    }

    private func isDown(_ press: PostedPress) -> Bool {
        guard buttonIsDown(press.button) else { return false }
        press.noteArrival()
        return true
    }

    // MARK: A move

    /// Whether the pointer gets to the target in this time. If it is at neither of the two places, the hand or an app
    /// moves it too, and there is nothing to wait for.
    func pointerArrives(
        at target: DesktopPoint, from start: DesktopPoint?, within nanoseconds: UInt64 = limitNanoseconds
    ) -> Bool {
        wait(nanoseconds) { hasLeft(start, for: target) }
    }

    /// Waits for the end of a move of a drag. The marker behind it is a move with the button down, so it must not come
    /// after the release. The gate knows whether the button is still held.
    func end(
        ofDragTo target: DesktopPoint, from start: DesktopPoint?, marker: Marker, gate: Gate
    ) -> DragMoveEnd {
        let isThere = { pointerLocation() == target }
        // If something else moves the pointer too, that does not tell whether the move is still to come. Only the
        // marker does.
        if pointerArrives(at: target, from: start, within: Self.quickLimitNanoseconds), isThere() { return .arrived }
        let end = nowNanoseconds() + Self.limitNanoseconds
        return switch send(marker, through: gate) {
        case .hasCome: hasLeft(start, for: target) ? .arrived : .changedNothing
        case .isMissing: wait(until: end, isThere) ? .arrived : .unknown
        case .isUnwanted: .unknown
        }
    }

    private func hasLeft(_ start: DesktopPoint?, for target: DesktopPoint) -> Bool {
        guard let place = pointerLocation() else { return false }
        return place == target || start != nil && place != start
    }

    // MARK: The marker

    /// Whether every event that Arpino has posted before this marker has arrived, or was taken by another program.
    func nothingIsOnItsWay(before marker: Marker, gate: Gate) -> Bool { send(marker, through: gate) == .hasCome }

    /// Sends a marker and waits for it. macOS can need a while before it lets Arpino listen. So the gate comes after
    /// that.
    private func send(_ marker: Marker, through gate: Gate) -> MarkerEnd {
        guard let listener = listen(marker.type) else { return .isMissing }
        guard gate({ postMarker(marker, listener.number) }) else { return .isUnwanted }
        return listener.hears(within: Self.limitNanoseconds) ? .hasCome : .isMissing
    }

    // MARK: Waiting

    private func wait(_ limit: UInt64, until hasArrived: () -> Bool) -> Bool {
        wait(until: nowNanoseconds() + limit, hasArrived)
    }

    private func wait(until end: UInt64, _ hasArrived: () -> Bool) -> Bool {
        var interval = 0.000_2
        while !hasArrived() {
            guard nowNanoseconds() < end else { return false }
            pause(interval)
            interval = min(interval * 1.5, 0.005)
        }
        return true
    }
}

/// A press that macOS has, and whether anybody has seen its button down since. The step that posted the press can wait
/// for it on one thread while a release for recovery waits on another.
final class PostedPress: Sendable {
    let button: PointerButton
    let place: DesktopPoint
    private let wasSeen = OSAllocatedUnfairLock(initialState: false)

    init(_ button: PointerButton, at place: DesktopPoint) {
        self.button = button
        self.place = place
    }

    var hasArrived: Bool { wasSeen.withLock { $0 } }
    func noteArrival() { wasSeen.withLock { $0 = true } }
}
