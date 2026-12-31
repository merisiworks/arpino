import ArpinoLinuxLogic
import CArpinoLinux
import Foundation

/// A short-lived, focusless connection on the pointer worker. The UI
/// connection remains entirely on its own thread.
public final class LinuxSelectionMonitor: LinuxSelectionShiftProbe, @unchecked Sendable {
    private let probe: OpaquePointer
    private let lock = NSLock()

    public static func available() -> Bool { LinuxSelectionMonitor() != nil }

    public init?() {
        guard LinuxSelectionAccessibility.allowsShift(environment: ProcessInfo.processInfo.environment),
              let probe = arpino_shift_open() else { return nil }
        self.probe = probe
    }

    deinit { arpino_shift_close(probe) }

    public func isNeutral() -> Bool {
        lock.withLock { arpino_shift_check(probe, 0, 0) == 1 }
    }

    public func hasOnlyShift(waitForPress: Bool) -> Bool {
        lock.withLock { arpino_shift_check(probe, 1, waitForPress ? 1 : 0) == 1 }
    }
}
