import OSLog
import ArpinoCore

/// The step log of the pointer output, for a contributor who asks why a click was refused. Only Debug builds write it,
/// and `CONTRIBUTING.md` shows how to follow it. A step that has arrived goes to the `debug` level, which macOS does
/// not store. A refusal, and a step that does not arrive in time, go to `notice`. A message holds the kind of step and
/// a fixed reason, never a position, a key, a window or an app.
enum MacPointerStepLog {
    #if DEBUG
    private static let logger = Logger(subsystem: "works.merisi.arpino", category: "pointer")
    #endif

    /// One step that was handed to macOS, such as "down" or "drag move".
    static func posted(_ step: String, hasArrived: Bool) {
        #if DEBUG
        if hasArrived {
            logger.debug("\(step, privacy: .public) posted")
        } else {
            logger.notice("\(step, privacy: .public) posted, but it has not arrived in time")
        }
        #endif
    }

    /// Why a step was refused.
    static func refusal(_ reason: @autoclosure () -> String) {
        #if DEBUG
        let reason = reason()
        logger.notice("\(reason, privacy: .public)")
        #endif
    }

    /// The kernel's way into this log. The kernel is in the Core module, which does not use the macOS log itself.
    static var kernelRefusal: (@Sendable (String) -> Void)? {
        #if DEBUG
        return { refusal($0) }
        #else
        return nil
        #endif
    }
}

extension PointerEffectPrimitive {
    /// What the step log calls this step.
    var stepName: String {
        switch self {
        case .move: "move"
        case .buttonDown: "down"
        case .buttonUp: "up"
        case .scroll: "scroll"
        case .lineScroll: "line"
        }
    }
}

extension PointerDragPrimitive {
    /// What the step log calls this step.
    var stepName: String {
        switch self {
        case .buttonDown: "drag down"
        case .move: "drag move"
        case .buttonUp: "drag up"
        }
    }
}
