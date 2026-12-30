import ArpinoCore
import os

/// Writes to the system log why Arpino stopped or started to listen, and why a mode closed by itself, so that it can be
/// explained later. It writes the name of the status and nothing about keys, windows or controls.
@MainActor
public enum MacLifecycleLog {
    private static let logger = Logger(subsystem: "works.merisi.arpino", category: "lifecycle")
    /// The last one that was written.
    private static var last: RuntimeStatus?

    public static func record(_ status: RuntimeStatus) {
        guard isNews(status, after: last) else { return }
        last = status
        logger.notice("status \(String(describing: status), privacy: .public)")
    }

    /// Each ordinary end of a mode brings `ready` too. It is news only if Arpino has not listened before.
    static func isNews(_ status: RuntimeStatus, after last: RuntimeStatus?) -> Bool {
        switch (status, last) {
        case (.ready, .ready), (.ready, .modeClosed), (.stopped, _), (.modeOpen, _), (.quitting, _): false
        case (.unavailable, _), (.paused, _), (.ready, _), (.modeClosed, _): true
        }
    }
}
