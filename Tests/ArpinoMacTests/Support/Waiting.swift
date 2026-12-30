import Dispatch
import Foundation

// Helpers for tests in which something ends later or on another thread.

/// Waits on this thread for something that happens on another one. False if it has not happened after ten seconds.
func eventually(_ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(10)
    while !condition() {
        guard Date() < end else { return false }
        Thread.sleep(forTimeInterval: 0.001)
    }
    return true
}

/// Waits up to two seconds without blocking a thread.
func eventually(isolation: isolated (any Actor)? = #isolation, _ condition: () -> Bool) async -> Bool {
    for _ in 0..<1_000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return condition()
}

extension Collector where Value: Sendable {
    /// The only value. Nil if there is none after two seconds, or a second one.
    func only() async -> Value? {
        _ = await eventually { !values.isEmpty }
        return values.count == 1 ? values[0] : nil
    }
}
