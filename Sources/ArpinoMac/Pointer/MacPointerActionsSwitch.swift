import Foundation
import ArpinoCore

/// Whether Pointer Actions is on, and which displays and generations the output may work with. It is off when Arpino
/// starts, and only `PointerActionsController` turns it on or off.
///
/// After a change of the displays, of the permission or of Pointer Actions, the app updates this switch first and then
/// `AppRuntime`. So the output refuses everything that was planned before. New settings go only to the runtime, and the
/// kernel refuses what was planned with older ones.
public final class MacPointerActionsSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false
    private var authority = MacPointerOutputAuthority(
        isOpen: false,
        capabilityGeneration: 0,
        displaySnapshot: DisplaySnapshot(generation: 0, displays: []),
        hasPermission: false
    )

    public init() {}

    var isOn: Bool {
        lock.withLock { enabled }
    }

    /// Does not open the output. The next `update` does.
    func switchOn() {
        lock.withLock { enabled = true }
    }

    /// Closes the output at once.
    func switchOff() {
        lock.withLock {
            enabled = false
            authority = MacPointerOutputAuthority(
                isOpen: false,
                capabilityGeneration: authority.capabilityGeneration,
                displaySnapshot: authority.displaySnapshot,
                hasPermission: false
            )
        }
    }

    public func update(
        displaySnapshot: DisplaySnapshot,
        capabilityGeneration: UInt64,
        hasPermission: Bool
    ) {
        lock.withLock {
            authority = MacPointerOutputAuthority(
                isOpen: enabled,
                capabilityGeneration: capabilityGeneration,
                displaySnapshot: displaySnapshot,
                hasPermission: hasPermission
            )
        }
    }

    /// Whether clicks are real, by the last `update`. The runtime needs this for its environment.
    public var outputIsOpen: Bool { currentAuthority().isOpen }

    func currentAuthority() -> MacPointerOutputAuthority {
        lock.withLock { authority }
    }
}
