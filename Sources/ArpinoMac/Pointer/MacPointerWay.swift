import ArpinoCore

/// The last moves that Arpino has posted. They tell whether the pointer is still on its way.
///
/// macOS shows the place of a move at once, and once more when the move has passed the event taps of other programs. So
/// while one of these is slow, the pointer seems to go back to earlier places. And while macOS is late itself, the
/// pointer is still where the last move began.
struct MacPointerWay {
    /// Where the moves go. A program that is slower than the steps of Free Mode falls further and further behind. So
    /// all places of a long way count until half a second after its last move. If the pointer is at one of them later,
    /// the hand or an app has probably taken it there.
    private var goals: Set<DesktopPoint> = []
    private var lastTime: UInt64 = 0
    /// Where the last move began, until the pointer has left that place.
    private var start: DesktopPoint?
    private var lastMoveIsOver = true

    mutating func noteMove(from start: DesktopPoint?, to goal: DesktopPoint, at time: UInt64) {
        add(goal, at: time)
        self.start = start
        lastMoveIsOver = false
    }

    mutating func noteEndOfMove() {
        start = nil
        lastMoveIsOver = true
    }

    /// The hand can have taken the pointer there a moment before. If that movement is held up too, macOS shows this
    /// place once more.
    mutating func notePress(at place: DesktopPoint, time: UInt64) { add(place, at: time) }

    private mutating func add(_ goal: DesktopPoint, at time: UInt64) {
        if !isRecent(at: time) { goals = [] }
        goals.insert(goal)
        lastTime = time
    }

    /// Whether Arpino has sent the pointer on from here, and macOS can still show it here. If nobody knows whether the
    /// last move is over, there is no limit, because it can still be on its way.
    func isOnItsWay(from place: DesktopPoint, at time: UInt64) -> Bool {
        place == start || goals.contains(place) && (!lastMoveIsOver || isRecent(at: time))
    }

    private func isRecent(at time: UInt64) -> Bool { time <= lastTime + MacPointerArrivals.limitNanoseconds }
}
