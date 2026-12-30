import Carbon.HIToolbox
import Foundation

/// Secure input: an app protects its typing, and macOS hides all keys from other apps. The menu calls it secure typing.
public enum MacSecureInputNotice {
    /// This names no app. macOS does tell one in the dictionary of the login session, but that is always the app in
    /// front, also if another one protects its typing.
    static let menuLine =
        "Secure typing is on, for example in a password field or in Terminal, so Arpino can't read keys."

    /// Asks macOS each time, because macOS does not announce a change.
    public static func isActiveNow() -> Bool { IsSecureEventInputEnabled() }
}

/// Ends an open session when secure input begins. It asks every 100 ms while a session is open, and never while none is
/// (`MacSafetyPace`).
///
/// Without this check an open grid could no longer be closed with Escape, because the key would not arrive. The kernel
/// refuses to open a session and to post a step during secure input. This check is for a session that is open when it
/// begins.
public final class MacSecureInputSessionGuard: @unchecked Sendable {
    private let isSecureInputActive: @Sendable () -> Bool
    private let pace: MacSafetyPace
    private let intervalNanoseconds: Int
    private let onSecureInput: @Sendable () -> Void
    private let queue = DispatchQueue(
        label: "works.merisi.arpino.secure-input-guard", qos: .userInitiated
    )
    private let lock = NSLock()
    private var timer: MacPacedTimer?

    public convenience init(
        onSecureInput: @escaping @Sendable () -> Void
    ) {
        self.init(
            isSecureInputActive: { MacSecureInputNotice.isActiveNow() },
            pace: .shared,
            intervalNanoseconds: 100_000_000,
            onSecureInput: onSecureInput
        )
    }

    init(
        isSecureInputActive: @escaping @Sendable () -> Bool,
        pace: MacSafetyPace,
        intervalNanoseconds: Int,
        onSecureInput: @escaping @Sendable () -> Void
    ) {
        self.isSecureInputActive = isSecureInputActive
        self.pace = pace
        self.intervalNanoseconds = intervalNanoseconds
        self.onSecureInput = onSecureInput
    }

    deinit { stop() }

    public func start() {
        let timer = MacPacedTimer(queue: queue, pace: pace, interval: intervalNanoseconds,
                                  idleInterval: nil) { [weak self] in self?.check() }
        replaceTimer(with: timer)
        timer.start()
    }

    public func stop() { replaceTimer(with: nil) }

    private func replaceTimer(with timer: MacPacedTimer?) {
        let former = lock.withLock {
            defer { self.timer = timer }
            return self.timer
        }
        former?.cancel()
    }

    /// One check. A step of the timer can still come after the session.
    func check() {
        guard pace.isEngaged, isSecureInputActive() else { return }
        onSecureInput()
    }
}
