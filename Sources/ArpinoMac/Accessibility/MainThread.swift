import Foundation

/// Asks the main thread something, from another thread. Only the main thread knows the windows of Arpino, and which
/// window is on top.
enum MainThread {
    /// Waits for the answer, but no longer than this many nanoseconds. Nil also if the main thread was busy for that
    /// long. On the main thread itself, the question runs at once.
    static func ask<Answer>(within nanoseconds: UInt64, _ question: @escaping () -> Answer?) -> Answer? {
        if Thread.isMainThread { return question() }
        var answer: Answer?
        let work = DispatchWorkItem { answer = question() }
        DispatchQueue.main.async(execute: work)
        guard work.wait(timeout: .now() + .nanoseconds(Int(clamping: nanoseconds))) == .success else {
            work.cancel()
            return nil
        }
        return answer
    }
}
