import CoreFoundation
import Darwin
import Dispatch

/// Hears `killall Arpino` and ⌃C in a terminal, so that the app can quit in the usual way. Otherwise macOS would end it
/// at once, and a mouse button that Arpino holds would stay down.
///
/// Each signal comes here only one time. The second one ends the app at once, also if it hangs.
public final class MacTerminationSignals {
    private let sources: [any DispatchSourceSignal]

    /// Runs `quit` on the main thread.
    public init(_ signals: [Int32] = [SIGTERM, SIGINT], quit: @escaping @MainActor @Sendable () -> Void) {
        sources = signals.map { number in
            // The source hears a signal although the process ignores it.
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInteractive))
            source.setEventHandler {
                signal(number, SIG_DFL)
                // Not on the main queue. AppKit waits inside `quit`, and the queue would stand still for that time. But
                // the work that ends the wait comes through it.
                let mainLoop = CFRunLoopGetMain()
                CFRunLoopPerformBlock(mainLoop, CFRunLoopMode.commonModes.rawValue) {
                    MainActor.assumeIsolated { quit() }
                }
                CFRunLoopWakeUp(mainLoop)
            }
            source.resume()
            return source
        }
    }

    deinit { sources.forEach { $0.cancel() } }
}
