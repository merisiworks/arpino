@testable import ArpinoCore
@testable import ArpinoMac
import Foundation
import Testing

// When the pointer output is open: only while Pointer Actions is on.

private extension MacPointerActionsSwitch {
    var isOpen: Bool { currentAuthority().isOpen }

    /// The app reports the displays and permissions of now.
    func refresh() { update(displaySnapshot: .oneDisplay, capabilityGeneration: 17, hasPermission: true) }
}

@Test("The output opens only after the person turned Pointer Actions on, and closes at once when it is turned off")
func outputIsOpenOnlyWhilePointerActionsAreOn() {
    let pointerActions = MacPointerActionsSwitch()
    pointerActions.refresh()
    #expect(!pointerActions.isOn && !pointerActions.isOpen)

    pointerActions.switchOn()
    #expect(!pointerActions.isOpen)
    pointerActions.refresh()
    #expect(pointerActions.isOn && pointerActions.isOpen)

    pointerActions.switchOff()
    #expect(!pointerActions.isOn && !pointerActions.isOpen && !pointerActions.currentAuthority().hasPermission)
}
