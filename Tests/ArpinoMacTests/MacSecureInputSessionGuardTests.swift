import Foundation
@testable import ArpinoMac
import Testing

// While a password field hides the keyboard, no key can close an open session. The guard ends it.

/// Secure typing as a test sets it, and what the guard did.
private final class GuardedSession: Sendable {
    let pace = MacSafetyPace()
    let checks = Locked(0)
    let ends = Locked(0)
    let sessionGuard: MacSecureInputSessionGuard

    /// No session is open yet.
    init(secureTypingIsOn: Bool, intervalNanoseconds: Int) {
        pace.set(false)
        sessionGuard = MacSecureInputSessionGuard(
            isSecureInputActive: { [checks] in checks.increment(); return secureTypingIsOn },
            pace: pace, intervalNanoseconds: intervalNanoseconds,
            onSecureInput: { [ends] in ends.increment() })
    }
}

@Test("Secure typing is checked again and again while a session is open, and only then, and it alone ends the session",
      arguments: [true, false])
func secureTypingIsCheckedDuringASession(isOn: Bool) {
    let guarded = GuardedSession(secureTypingIsOn: isOn, intervalNanoseconds: 1_000_000)
    guarded.sessionGuard.start()
    defer { guarded.sessionGuard.stop() }
    Thread.sleep(forTimeInterval: 0.05)
    #expect(guarded.checks.value == 0)

    guarded.pace.set(true)
    #expect(eventually { guarded.checks.value >= 3 })
    guarded.pace.set(false)
    // The last check may be on its way.
    Thread.sleep(forTimeInterval: 0.02)
    let checks = guarded.checks.value
    Thread.sleep(forTimeInterval: 0.05)
    #expect(guarded.checks.value == checks)
    #expect(guarded.ends.value == (isOn ? checks : 0))
}

@Test("Secure typing that is on when a session opens ends the session at once")
func secureTypingEndsASessionAtOnce() {
    // The second check would come a minute later.
    let guarded = GuardedSession(secureTypingIsOn: true, intervalNanoseconds: 60_000_000_000)
    guarded.sessionGuard.start()
    guarded.pace.set(true)
    #expect(eventually { guarded.ends.value == 1 })

    guarded.pace.set(false)
    guarded.sessionGuard.stop()
    guarded.pace.set(true)
    Thread.sleep(forTimeInterval: 0.05)
    #expect(guarded.checks.value == 1)
}
