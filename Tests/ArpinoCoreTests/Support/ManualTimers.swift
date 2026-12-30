@testable import ArpinoCore

/// Timers that stand still. A test sees what is set and lets it happen.
final class ManualTimers: TimerScheduling, Sendable {
    private struct Timer {
        let number: Int
        let delay: UInt64
        /// Nil for a timer that was set with a delay instead of a moment.
        let deadline: RuntimeDeadline?
        /// Nil if nobody knows the moment, because the timer has only a delay and these timers have no clock.
        let due: UInt64?
        let action: @Sendable () -> Void
    }

    private struct State {
        var timers: [Timer] = []
        var nextNumber = 0
    }

    private final class Cancellation: RuntimeCancellation {
        private let state: Locked<State>
        private let number: Int

        init(of number: Int, in state: Locked<State>) {
            self.state = state
            self.number = number
        }

        func cancel() { state.update { state in state.timers.removeAll { $0.number == number } } }
    }

    private let now: (@Sendable () -> UInt64)?
    private let state = Locked(State())

    init(now: (@Sendable () -> UInt64)? = nil) { self.now = now }

    func schedule(afterNanoseconds: UInt64, action: @escaping @Sendable () -> Void) -> any RuntimeCancellation {
        set(delay: afterNanoseconds, deadline: nil, action: action)
    }

    func schedule(until deadline: RuntimeDeadline, action: @escaping @Sendable () -> Void) -> any RuntimeCancellation {
        set(delay: deadline.remainingNanoseconds(), deadline: deadline, action: action)
    }

    private func set(
        delay: UInt64, deadline: RuntimeDeadline?, action: @escaping @Sendable () -> Void
    ) -> any RuntimeCancellation {
        let due = deadline?.dueNanoseconds ?? now.map { $0() + delay }
        let number = state.update { state in
            state.nextNumber += 1
            state.timers.append(
                Timer(number: state.nextNumber, delay: delay, deadline: deadline, due: due, action: action))
            return state.nextNumber
        }
        return Cancellation(of: number, in: state)
    }

    // MARK: What is set, the oldest timer first

    var delays: [UInt64] { state.value.timers.map(\.delay) }
    /// What is left now until each moment. Nil for a timer that was set with a delay.
    var timeLeft: [UInt64?] { state.value.timers.map { $0.deadline?.remainingNanoseconds() } }
    /// The moment of the timer that is due first.
    var nextDue: UInt64? { state.value.timers.compactMap(\.due).min() }

    // MARK: Letting it happen

    /// Fires the oldest timer. False if none is set.
    @discardableResult
    func fireNext() -> Bool {
        guard let action = takeNext() else { return false }
        action()
        return true
    }

    /// Fires the timer that is due first. False if none is set.
    @discardableResult
    func fireNextDue() -> Bool {
        let timer = state.update { state -> Timer? in
            guard let index = state.timers.indices.min(by: {
                (state.timers[$0].due ?? 0) < (state.timers[$1].due ?? 0)
            })
            else { return nil }
            return state.timers.remove(at: index)
        }
        timer?.action()
        return timer != nil
    }

    /// The action of the oldest timer, which has just fired. A test can run it later than the timer should have, even
    /// after it was cancelled.
    func takeNext() -> (@Sendable () -> Void)? {
        state.update { $0.timers.isEmpty ? nil : $0.timers.removeFirst().action }
    }
}

/// All timers of one runtime. Nothing in it happens on another thread.
struct ManualRuntimeTimers: Sendable {
    let nudge: ManualTimers
    let steps: ManualTimers
    let limits: ManualTimers
    let heldKeys: ManualTimers

    init(now: (@Sendable () -> UInt64)? = nil) {
        nudge = ManualTimers(now: now)
        steps = ManualTimers(now: now)
        limits = ManualTimers(now: now)
        heldKeys = ManualTimers(now: now)
    }

    var forRuntime: RuntimeTimers {
        RuntimeTimers(nudge: nudge, steps: steps, limits: limits, heldKeys: heldKeys)
    }

    private var all: [ManualTimers] { [nudge, steps, limits, heldKeys] }

    /// What is still set, such as "steps 1, limits 1".
    var pending: String {
        zip(["nudge", "steps", "limits", "held keys"], all.map(\.delays.count))
            .filter { $0.1 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }

    /// The moment of the timer that is due first.
    var nextDue: UInt64? { all.compactMap(\.nextDue).min() }

    /// Fires the timer that is due first.
    func fireNextDue() {
        all.filter { $0.nextDue != nil }.min { $0.nextDue! < $1.nextDue! }?.fireNextDue()
    }
}
