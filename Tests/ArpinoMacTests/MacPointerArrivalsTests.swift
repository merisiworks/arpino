import CoreGraphics
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// How Arpino finds out whether an event has arrived: from what macOS shows, or else from a marker behind the event.

private typealias Marker = MacPointerArrivals.Marker

/// What becomes of a marker. The times are in milliseconds.
private enum MarkerFate: Equatable, Sendable {
    case takes(Double)
    /// Another program takes it.
    case isTaken
    /// macOS lets nobody listen for it.
    case cannotBeHeard
    /// The drag that it belongs to is over.
    case isUnwanted
}

private let start = DesktopPoint(x: 100, y: 100), target = DesktopPoint(x: 400, y: 300)

/// What macOS shows at each moment. Its clock begins at 0 and goes on only while Arpino waits.
private struct ShownByMacOS {
    let pauses = Collector<Double>()
    let markers = Collector<Marker>()
    private let clock = Locked<UInt64>(0)
    private let fate: MarkerFate
    private let buttonIsDown: @Sendable (_ milliseconds: Double) -> Bool
    private let pointer: @Sendable (_ milliseconds: Double) -> DesktopPoint?

    init(_ fate: MarkerFate = .takes(0), buttonIsDown: @escaping @Sendable (Double) -> Bool = { _ in false },
         pointer: @escaping @Sendable (Double) -> DesktopPoint? = { _ in start }) {
        self.fate = fate
        self.buttonIsDown = buttonIsDown
        self.pointer = pointer
    }

    var milliseconds: Double { Double(clock.value) / 1_000_000 }

    var arrivals: MacPointerArrivals {
        MacPointerArrivals(
            buttonIsDown: { _ in buttonIsDown(milliseconds) },
            pointerLocation: { pointer(milliseconds) },
            listen: { type in
                if fate == .cannotBeHeard { return nil }
                return FakeListener(4_711) { limit in
                    var time = UInt64.max
                    if case .takes(let milliseconds) = fate, markers.values.last?.type == type {
                        time = UInt64(milliseconds * 1_000_000)
                    }
                    clock.update { $0 += min(time, limit) }
                    return time <= limit
                }
            },
            postMarker: { marker, number in
                #expect(number == 4_711)
                markers.append(marker)
            },
            nowNanoseconds: { clock.value },
            pause: { seconds in
                pauses.append(seconds)
                clock.update { $0 += UInt64(seconds * 1_000_000_000) }
            })
    }

    func endOfDrag(to target: DesktopPoint = target, from start: DesktopPoint? = start
    ) -> MacPointerArrivals.DragMoveEnd {
        arrivals.end(ofDragTo: target, from: start, marker: Marker(point: target, button: .primary)) { post in
            if fate != .isUnwanted { post() }
            return fate != .isUnwanted
        }
    }
}

private extension PostedPress {
    convenience init(_ button: PointerButton = .primary) { self.init(button, at: target) }
}

private extension MacPointerArrivals {
    func releaseHasArrived(_ press: PostedPress, after way: MacPointerWay = MacPointerWay()) -> Bool {
        releaseHasArrived(press, at: target, after: way)
    }
}

/// The usual case. The table is right after some tenths of a millisecond, so Arpino looks often at first.
@Test("An event is noticed without a pause, or almost at once if it takes a millisecond, and no marker follows",
      arguments: [0, 1] as [Double])
func arrivalIsNoticedAtOnce(milliseconds: Double) {
    let press = PostedPress()
    let pressing = ShownByMacOS(buttonIsDown: { $0 >= milliseconds })
    #expect(pressing.arrivals.pressHasArrived(press) && press.hasArrived)
    let releasing = ShownByMacOS(buttonIsDown: { $0 < milliseconds })
    #expect(releasing.arrivals.releaseHasArrived(press))
    let moving = ShownByMacOS(pointer: { $0 < milliseconds ? start : target })
    #expect(moving.arrivals.pointerArrives(at: target, from: start))
    let dragging = ShownByMacOS(pointer: { $0 < milliseconds ? start : target })
    #expect(dragging.endOfDrag() == .arrived)
    for shown in [pressing, releasing, moving, dragging] {
        #expect(shown.pauses.values.isEmpty == (milliseconds == 0) && shown.milliseconds < 2)
        #expect(shown.markers.values.isEmpty)
    }
}

/// The release behind it needs the proof, not the press.
@Test("A press holds up the next event for 50 ms at most, and no marker follows it",
      arguments: [(40, true), (.infinity, false)] as [(Double, Bool)])
func pressIsNotAwaitedForLong(arrival: Double, isInTime: Bool) {
    let mac = ShownByMacOS(buttonIsDown: { $0 >= arrival })
    #expect(mac.arrivals.pressHasArrived(PostedPress(.secondary)) == isInTime)
    // The last pause may go a little over the limit, and no pause is longer than 5 ms.
    #expect(mac.milliseconds < 55 && mac.pauses.values.allSatisfy { $0 <= 0.005 } && mac.markers.values.isEmpty)
}

// MARK: - The release

@Test("The marker behind a release goes where the pointer is at that moment, and there is none if nobody knows that",
      arguments: [DesktopPoint(x: 98, y: 101), nil])
func markerGoesToThePointer(hand: DesktopPoint?) {
    let mac = ShownByMacOS(buttonIsDown: { $0 < 200 }, pointer: { $0 < 50 ? start : hand })
    var way = MacPointerWay()
    way.noteMove(from: start, to: target, at: 0)
    #expect(mac.arrivals.releaseHasArrived(PostedPress(), after: way) == (hand == nil))
    #expect(mac.markers.values == (hand.map { [Marker(point: $0)] } ?? []))
}

/// How the pointer came to the place at which macOS still shows it 50 ms after the release.
private enum PlaceBeforeTheRelease: CaseIterable {
    /// The last move began there, and nobody has seen the pointer leave.
    case startOfAMove
    /// The last move began there, and the pointer has left it since.
    case startOfAMoveThatIsOver
    /// A move went there, and the next one went on.
    case endOfAMove
    /// The same more than half a second ago.
    case endOfAnOldMove
}

@Test("If the pointer is still on its way to the release, the marker goes to the place of the release",
      arguments: PlaceBeforeTheRelease.allCases)
private func markerBehindALateRelease(place: PlaceBeforeTheRelease) {
    let mac = ShownByMacOS(.takes(300))
    var way = MacPointerWay()
    let elsewhere = DesktopPoint(x: 1, y: 1)
    switch place {
    case .startOfAMove, .startOfAMoveThatIsOver: way.noteMove(from: start, to: target, at: 0)
    case .endOfAMove, .endOfAnOldMove:
        way.noteMove(from: elsewhere, to: start, at: 0)
        way.noteMove(from: elsewhere, to: target, at: 0)
    }
    if place != .startOfAMove { way.noteEndOfMove() }
    if place == .endOfAnOldMove { mac.arrivals.pause(0.5) }
    let isOnItsWay = place == .startOfAMove || place == .endOfAMove
    #expect(mac.arrivals.releaseHasArrived(PostedPress(), after: way))
    #expect(mac.markers.values == [Marker(point: isOnItsWay ? target : start)])
}

/// When a button goes down and up again, in milliseconds after its release was posted.
private struct LateRelease: Sendable, CustomTestStringConvertible {
    let down: Double, up: Double, marker: MarkerFate
    let isConfirmed: Bool
    /// When Arpino knows it, but for the last pause.
    let time: Double

    var testDescription: String { "down \(down), up \(up), marker \(marker)" }
}

@Test("A release is confirmed when the button is up again, or when the marker has come and the button is not down",
      arguments: [
    LateRelease(down: -1, up: 40, marker: .takes(0), isConfirmed: true, time: 40),
    LateRelease(down: -1, up: 200, marker: .takes(150), isConfirmed: true, time: 200),
    // macOS can still show the time before the press. Then the button goes down a moment later, for every app.
    LateRelease(down: 100, up: 250, marker: .takes(200), isConfirmed: true, time: 250),
    LateRelease(down: 480, up: 490, marker: .takes(440), isConfirmed: true, time: 490),
    // Another program has taken the press, or both events, or only the release.
    LateRelease(down: .infinity, up: .infinity, marker: .takes(0), isConfirmed: true, time: 50),
    LateRelease(down: -1, up: .infinity, marker: .takes(0), isConfirmed: false, time: 50),
    LateRelease(down: 100, up: .infinity, marker: .takes(50), isConfirmed: false, time: 100),
    // Without the marker, only a button that was seen down and is up again has been released.
    LateRelease(down: -1, up: 300, marker: .isTaken, isConfirmed: true, time: 550),
    LateRelease(down: .infinity, up: .infinity, marker: .isTaken, isConfirmed: false, time: 550),
    LateRelease(down: -1, up: .infinity, marker: .isTaken, isConfirmed: false, time: 550),
    LateRelease(down: 100, up: 250, marker: .cannotBeHeard, isConfirmed: true, time: 250),
    LateRelease(down: 100, up: 700, marker: .cannotBeHeard, isConfirmed: false, time: 550),
    LateRelease(down: .infinity, up: .infinity, marker: .cannotBeHeard, isConfirmed: false, time: 550),
])
private func lateRelease(_ release: LateRelease) {
    let mac = ShownByMacOS(release.marker, buttonIsDown: { release.down <= $0 && $0 < release.up })
    #expect(mac.arrivals.releaseHasArrived(PostedPress()) == release.isConfirmed)
    #expect((release.time..<release.time + 10).contains(mac.milliseconds))
    #expect(mac.markers.values.isEmpty == (release.time < 50 || release.marker == .cannotBeHeard))
}

/// The step that has posted the press can still wait for it while recovery already waits for the release.
@Test("A release knows a press that another thread has seen, however short it was")
func pressSeenByAnotherThread() {
    let press = PostedPress()
    let mac = ShownByMacOS(buttonIsDown: { milliseconds in
        if milliseconds > 20 { press.noteArrival() }
        return false
    })
    #expect(mac.arrivals.releaseHasArrived(press) && mac.milliseconds < 30)
}

@Test("A press that arrives while Arpino looks is no release")
func pressBetweenTwoQuestions() {
    let press = PostedPress(), looks = Locked(0)
    let mac = ShownByMacOS(.takes(60), buttonIsDown: { milliseconds in
        looks.increment()
        // The table says up. Before Arpino asks for anything else, the button goes down, and another thread sees it.
        if looks.value == 1 { press.noteArrival() }
        return looks.value > 1 && milliseconds < 100
    })
    #expect(mac.arrivals.releaseHasArrived(press) && mac.milliseconds >= 100)
}

@Test("A press was seen if its button is down now, or if anybody has seen it down before", arguments: [true, false])
func pressWasSeen(isDownNow: Bool) {
    let press = PostedPress(), mac = ShownByMacOS(buttonIsDown: { _ in isDownNow })
    #expect(mac.arrivals.pressWasSeen(press) == isDownNow && press.hasArrived == isDownNow)
    press.noteArrival()
    #expect(mac.arrivals.pressWasSeen(press))
}

// MARK: - A move

/// The person can move the mouse at the same moment.
private let hand = DesktopPoint(x: 98, y: 100)

@Test("A move has arrived when the pointer is at its target, or when it has left its start with the hand", arguments: [
    (target, 40, true, 40), (target, 400, true, 400), (hand, 40, true, 40), (target, 600, false, 500),
    (start, 0, false, 500),
] as [(DesktopPoint, Double, Bool, Double)])
func moveAlone(later: DesktopPoint, moment: Double, arrives: Bool, time: Double) {
    let mac = ShownByMacOS(pointer: { $0 < moment ? start : later })
    #expect(mac.arrivals.pointerArrives(at: target, from: start) == arrives)
    #expect((time..<time + 10).contains(mac.milliseconds) && mac.markers.values.isEmpty)
}

@Test("If macOS did not say where the pointer was, only the target itself counts",
      arguments: [target, DesktopPoint(x: 401, y: 300), nil])
func moveNeedsAReadablePointer(pointer: DesktopPoint?) {
    let mac = ShownByMacOS(pointer: { _ in pointer })
    #expect(mac.arrivals.pointerArrives(at: target, from: nil) == (pointer == target))
    #expect((mac.endOfDrag(from: nil) == .arrived) == (pointer == target))
}

/// A move of a drag from `start` to `target`.
private struct DragMove: Sendable, CustomTestStringConvertible {
    /// Where the pointer is from the first moment on, and from a later one.
    var before = start
    let after: DesktopPoint, moment: Double
    let marker: MarkerFate
    let end: MacPointerArrivals.DragMoveEnd
    /// When Arpino knows it, but for the last pause.
    let time: Double

    var testDescription: String { "(\(after.x), \(after.y)) after \(moment), marker \(marker)" }
}

@Test("A move of a drag is over when the pointer is at its target, or when the marker has come", arguments: [
    DragMove(after: target, moment: 40, marker: .takes(0), end: .arrived, time: 40),
    DragMove(after: target, moment: 200, marker: .takes(150), end: .arrived, time: 200),
    // An app holds the pointer in its place, or another program has taken the move.
    DragMove(after: start, moment: 0, marker: .takes(0), end: .changedNothing, time: 50),
    // The hand moves the pointer. That does not tell whether the move is still to come. Only the marker does.
    DragMove(before: hand, after: DesktopPoint(x: 402, y: 300), moment: 150, marker: .takes(200), end: .arrived,
             time: 200),
    DragMove(before: hand, after: target, moment: 150, marker: .cannotBeHeard, end: .arrived, time: 150),
    // Without the marker, only the target itself counts.
    DragMove(after: target, moment: 300, marker: .isTaken, end: .arrived, time: 550),
    DragMove(after: target, moment: 300, marker: .cannotBeHeard, end: .arrived, time: 300),
    DragMove(after: start, moment: 0, marker: .isTaken, end: .unknown, time: 550),
    DragMove(before: hand, after: DesktopPoint(x: 402, y: 300), moment: 150, marker: .cannotBeHeard, end: .unknown,
             time: 550),
    // The drag has ended meanwhile, so nobody waits any longer.
    DragMove(after: target, moment: 200, marker: .isUnwanted, end: .unknown, time: 50),
])
private func moveOfADrag(_ move: DragMove) {
    let mac = ShownByMacOS(move.marker, pointer: { $0 < move.moment ? move.before : move.after })
    #expect(mac.endOfDrag() == move.end)
    // The hand has moved at once in some of them. So Arpino has sent the marker a little earlier.
    #expect((move.time - 50..<move.time + 10).contains(mac.milliseconds))
    let isSent = move.time >= 50 && move.marker != .cannotBeHeard && move.marker != .isUnwanted
    #expect(mac.markers.values == (isSent ? [Marker(point: target, button: .primary)] : []))
}

/// The arrow keys move by one point.
@Test("The smallest move counts as well", arguments: [(100, .changedNothing), (101, .arrived), (102, .arrived)]
      as [(Double, MacPointerArrivals.DragMoveEnd)])
func smallestMove(x: Double, end: MacPointerArrivals.DragMoveEnd) {
    let mac = ShownByMacOS(pointer: { _ in DesktopPoint(x: x, y: 100) }), next = DesktopPoint(x: 101, y: 100)
    #expect(mac.arrivals.pointerArrives(at: next, from: start) == (end == .arrived))
    #expect(mac.endOfDrag(to: next) == end)
    #expect(mac.markers.values.isEmpty == (x == 101))
}

@Test("A pointer between two points has not moved to the whole point beside it before it is exactly there")
func pointerBetweenTwoPoints() {
    let between = DesktopPoint(x: 100.4, y: 100.7)
    for (pointer, end) in [(between, .changedNothing), (start, .arrived)] as [(_, MacPointerArrivals.DragMoveEnd)] {
        #expect(ShownByMacOS(pointer: { _ in pointer }).endOfDrag(to: start, from: between) == end)
    }
}

@Test("A move to the place where the pointer is already needs no wait")
func moveToTheSamePlace() {
    let mac = ShownByMacOS(pointer: { _ in target })
    #expect(mac.arrivals.pointerArrives(at: target, from: target) && mac.endOfDrag(from: target) == .arrived)
    #expect(mac.milliseconds == 0)
}

/// macOS has names for three buttons only. Browsers take 3 and 4 as Back and Forward.
@Test("Every button has the number that macOS and the apps know it by")
func everyButtonHasItsNumber() {
    let buttons: [PointerButton: Int64] = [.primary: 0, .secondary: 1, .middle: 2, .back: 3, .forward: 4]
    #expect(Dictionary(uniqueKeysWithValues: PointerButton.allCases.map { ($0, MacPointerButtonEvents($0).number) })
        == buttons)
}
