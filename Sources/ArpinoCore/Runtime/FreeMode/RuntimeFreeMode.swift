import Foundation

/// Free Mode while it is open.
final class RuntimeFreeMode {
    var keys = FreeModeHeldKeys()
    /// Nil while clicks are off. The keys then change nothing but the overlay.
    let motion: RuntimeFreeModeMotion?
    var limit: FreeModeTimeLimit
    var limitTimer = CancellableWork()
    /// The mark. It stands where the pointer was at the start and, while a button key is down, where that button went
    /// down. After that it is gone, and also once the drag key or an arrow key is used, because it can cover what lies
    /// under the pointer.
    var origin: NormalizedGridPoint?
    /// Free Mode has opened there. The first press of a button takes this along, unless the person has steered away or
    /// has seen the mode before that.
    var chosen: ChosenTarget?
    let chosenTimer = CancellableWork()

    init(motion: RuntimeFreeModeMotion?, limit: FreeModeTimeLimit, origin: NormalizedGridPoint? = nil) {
        self.motion = motion
        self.limit = limit
        self.origin = origin
    }

    func stopTimers() {
        motion?.stopTick()
        limitTimer.cancel()
        chosenTimer.cancel()
    }

    func takeChosen() -> ChosenTarget? {
        defer { chosen = nil }
        return chosen
    }
}

/// What moves, scrolls and clicks in Free Mode.
final class RuntimeFreeModeMotion {
    /// The time from one step to the next.
    static let tickNanoseconds: UInt64 = 10_000_000

    var steps: FreeModeSteps
    /// Where an arrow key has sent the pointer, until it has arrived there.
    var goal: Goal?
    /// Steps of the arrow keys that came while the other keys still moved the pointer. Nobody knows yet whether that
    /// move is made, so these begin where the pointer is after it.
    var owedSteps: [ArrowStep] = []

    /// The wait for the next step. Nil while no key asks for one, or while the last one is still on its way.
    var tick: CancellableWork?
    /// When the last tick came. The next one counts from there, so the time that a step takes does not slow the pointer
    /// down.
    var lastTick: UInt64?
    /// The next tick is the first one after a step.
    var followsStep = false
    /// Grows with every change of the held keys. A step that was begun before is then not made.
    var keyChanges = 0
    /// The overlay is out of date. It waits for the step that is on its way, because that step belongs to the frame on
    /// screen.
    var needsFrame = false

    /// The key that clicks and closes Free Mode is down, or its click is not done yet.
    var clickAndExit: ClickAndExit?
    /// The presses of scroll keys whose lines have not been scrolled yet, oldest first.
    var owedLines: [OwedLines] = []

    struct Goal {
        /// Where the way there begins, or goes on.
        var start: DesktopPoint
        let place: DesktopPoint
    }

    struct ClickAndExit {
        let press: HeldPress
        let modifiers: Set<KeyModifier>
        let chosen: ChosenTarget?
        /// The key is up. The click follows.
        var isReleased = false
        /// Where the click goes: where the pointer was then. While an arrow key still sends the pointer somewhere, this
        /// is nil, and the click goes there.
        var place: DesktopPoint?
    }

    /// Every press of a scroll key scrolls some lines, however short it is. Its release takes nothing back.
    struct OwedLines {
        let direction: Direction
        /// The kernel's number for the press. A button key that comes later refuses the lines.
        let routedAt: UInt64?
    }

    init(steps: FreeModeSteps) { self.steps = steps }

    /// Free Mode clicks and closes as soon as it can.
    var clickWaits: Bool { clickAndExit?.isReleased == true }
    /// The pointer still has to go to an exact place.
    var hasGoal: Bool { goal != nil || !owedSteps.isEmpty }

    func stopTick() {
        tick?.cancel()
        tick = nil
    }

    /// A key went down or up. What was begun with the keys of before is not done any more.
    func keysChanged() {
        keyChanges += 1
        stopTick()
        lastTick = nil
    }

    /// A move has ended here.
    func arrived(at place: DesktopPoint) {
        steps.confirmMove()
        guard goal?.place == place else {
            // The goal can lie further away by now. The way there goes on from here.
            goal?.start = place
            return
        }
        goal = nil
        // A click whose key has come up meanwhile belongs here.
        if clickWaits, clickAndExit?.place == nil { clickAndExit?.place = place }
        // The status may cover the pointer now. It makes room only in a new frame.
        needsFrame = true
    }
}
