import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation

/// Arpino's own mouse. The decisions are in `LinuxPointerSubmission`.
public final class LinuxPointerOutput: @unchecked Sendable {
    /// How long a move may take to show in a reading. See PLAN.md for the
    /// measurements behind it.
    static let confirmationLimit: TimeInterval = 0.1
    /// How long a reading may take when the script has to be loaded first.
    static let readingLimit: TimeInterval = 0.1

    let own: LinuxOwnDevice
    private let submission: LinuxPointerSubmission

    public init(
        cursor: any LinuxCursorSource, gate: LinuxOutputGate,
        layout: @escaping @Sendable () -> LinuxDisplayLayout?,
        physicalPath: String = LinuxDeviceClassifier.ownPathPrefix + "/pointer",
        prepare: LinuxOwnDevice.Prepare? = nil, deferCreation: Bool = false,
        makeShiftProbe: (@Sendable () -> (any LinuxSelectionShiftProbe)?)? = nil,
        onWrite: @escaping @Sendable (Bool) -> Void = { _ in },
        onBroken: @escaping @Sendable () -> Void = {}
    ) throws {
        let own = try LinuxOwnDevice("the Arpino mouse", prepare: prepare, deferCreation: deferCreation) {
            arpino_uinput_pointer("Arpino pointer", physicalPath, makeShiftProbe == nil ? 0 : 1)
        }
        self.own = own
        submission = LinuxPointerSubmission(
            port: LinuxPointerPort(
                write: { own.write($0) }, remove: { own.remove() }, isRemoved: { own.isRemoved },
                restore: { own.restore() }),
            gate: gate, cursor: cursor, layout: layout,
            readingLimit: Self.readingLimit, confirmationLimit: Self.confirmationLimit,
            makeShiftProbe: makeShiftProbe,
            onWrite: onWrite, onBroken: onBroken)
    }

    /// For the self-test: runs before each write, as a write that hangs would.
    public func setBeforeWrite(_ action: (@Sendable () -> Void)?) { own.setBeforeWrite(action) }

    /// "/dev/input/eventN", for the self-test.
    public var node: String? { own.node }

    public func device() -> WindowsPointerDevice { submission.device() }
    /// Lets every button go, whatever anyone else believes. Any thread.
    public func releaseButtons() { submission.releaseButtons() }
    /// Takes the mouse away, whoever is using it. Any thread.
    public func remove() { submission.remove() }
    func restore() -> Bool { submission.restore() }
}
