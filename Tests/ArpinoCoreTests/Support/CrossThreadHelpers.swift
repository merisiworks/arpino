import Foundation
import Testing

// Helpers for tests whose code runs on several threads. Their time limits only end a test that fails. They are long
// because the Mac may be busy.

/// A value that closures on several threads may read and change.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }

    /// Reads and changes the value in one step.
    @discardableResult
    func update<Result>(_ change: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLock { try change(&stored) }
    }
}

extension Locked where Value == Int {
    func increment() { update { $0 += 1 } }
}

/// A clock in nanoseconds that only the test moves.
extension Locked where Value == UInt64 {
    func advance(by nanoseconds: UInt64) { update { $0 += nanoseconds } }
}

extension Locked where Value: RangeReplaceableCollection {
    func append(_ element: Value.Element) { update { $0.append(element) } }
}

/// Keeps what a completion handler delivers, and lets a test wait for it.
final class Collector<Value>: @unchecked Sendable {
    private let condition = NSCondition()
    private var stored: [Value] = []

    var values: [Value] { condition.withLock { stored } }

    func append(_ value: Value) {
        condition.withLock {
            stored.append(value)
            condition.broadcast()
        }
    }

    /// True as soon as `count` values have arrived. Gives up after ten seconds.
    func waitForCount(_ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        return condition.withLock {
            while stored.count < count, condition.wait(until: deadline) {}
            return stored.count >= count
        }
    }

    /// The first value. Throws when none arrives within ten seconds.
    func first() throws -> Value {
        guard waitForCount(1) else { throw NothingArrived() }
        return condition.withLock { stored[0] }
    }
}

struct NothingArrived: Error {}

/// Runs `work` on another thread. Its result arrives in the collector.
func onAnotherThread<Value: Sendable>(_ work: @escaping @Sendable () -> Value) -> Collector<Value> {
    let result = Collector<Value>()
    DispatchQueue.global().async { result.append(work()) }
    return result
}

/// Stops a thread of the code under test, so that a test can change something at exactly that moment.
final class PausePoint: Sendable {
    private let reached = DispatchSemaphore(value: 0)
    private let resumed = DispatchSemaphore(value: 0)

    /// Stops the calling thread until `resume`. It goes on by itself after twenty seconds, so a failing test cannot
    /// hang.
    func stop() {
        reached.signal()
        _ = resumed.wait(timeout: .now() + .seconds(20))
    }

    /// True once a thread has stopped here. Gives up after ten seconds.
    func waitUntilReached() -> Bool { reached.wait(timeout: .now() + .seconds(10)) == .success }
    func resume() { resumed.signal() }
}

/// An action that a test puts at one place in the code under test. It runs once, when a thread gets there. If nobody
/// gets there before the next action or the end, the test proves nothing, so it fails. See `clear()`.
///
/// Many actions use the object that has their hook, and then the two keep each other alive. For these, the whole run
/// fails at its end.
final class Hook: Sendable {
    private struct State {
        var action: (@Sendable () -> Void)? { didSet { if action == nil { place = nil } } }
        var place: SourceLocation?
        var passesLeft = 0
        var runs = 0
    }

    private let state = Locked(State())

    deinit { checkAction() }

    private func checkAction() {
        if let place { Issue.record("No thread got to the place of this action", sourceLocation: place) }
    }

    /// How often an action has run here.
    var runs: Int { state.value.runs }

    /// Where the test has put the action that still waits for a thread. Nil without one.
    fileprivate var place: SourceLocation? { state.value.place }

    /// Runs `action` the next time a thread gets here, or a later time when `pass` is not 1.
    func once(
        atPass pass: Int = 1, sourceLocation: SourceLocation = #_sourceLocation,
        _ action: @escaping @Sendable () -> Void
    ) {
        checkAction()
        state.update { $0.action = action; $0.place = sourceLocation; $0.passesLeft = pass }
        UnusedActions.watch(self)
    }

    /// The action is not needed any more.
    func clear() { state.update { $0.action = nil } }

    /// Called at the place itself.
    func pass() {
        let action = state.update { state -> (@Sendable () -> Void)? in
            guard let action = state.action else { return nil }
            state.passesLeft -= 1
            guard state.passesLeft == 0 else { return nil }
            state.action = nil
            state.runs += 1
            return action
        }
        action?()
    }
}

/// Actions that a test puts at events of a fake. Each one runs once, at the first event that fits it.
final class EventHooks<Event>: Sendable {
    private struct Entry: Sendable {
        let fits: @Sendable (Event) -> Bool
        let hook = Hook()
    }

    private let entries = Locked<[Entry]>([])

    func once(
        at fits: @escaping @Sendable (Event) -> Bool, sourceLocation: SourceLocation = #_sourceLocation,
        _ action: @escaping @Sendable () -> Void
    ) {
        let entry = Entry(fits: fits)
        entry.hook.once(sourceLocation: sourceLocation, action)
        entries.append(entry)
    }

    /// Called at each event. If several actions fit it, only the first one of them runs.
    func pass(_ event: Event) {
        entries.update { entries in
            // A condition can count the events, so each of them hears of every event.
            entries.indices.filter { entries[$0].fits(event) }.first.map { entries.remove(at: $0).hook }
        }?.pass()
    }
}

/// Fails the run at the end of the process if a hook still has an action.
private enum UnusedActions {
    private struct Entry { weak var hook: Hook? }

    private static let hooks = Locked<[Entry]>([])
    private static let look: Void = {
        atexit {
            let places = UnusedActions.hooks.value.compactMap { $0.hook?.place }
            guard !places.isEmpty else { return }
            let lines = places.map { "error: No thread got to the place of \($0.fileID):\($0.line)\n" }
            FileHandle.standardError.write(Data(lines.joined().utf8))
            fflush(nil)
            _exit(1)
        }
    }()

    static func watch(_ hook: Hook) {
        _ = look
        hooks.update { $0 = $0.filter { $0.hook != nil && $0.hook !== hook } + [Entry(hook: hook)] }
    }
}
