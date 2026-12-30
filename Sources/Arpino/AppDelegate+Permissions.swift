import AppKit
import ArpinoCore
import ArpinoMac

// Check Permissions…: asks macOS, opens System Settings at the right page, and shows a small window with the steps next
// to it. When the permission is there, listening starts without another command.
extension AppDelegate {
    func checkPermissions() {
        guard !isQuitting else { return }
        let outcome = permissions.requestAccessFromExplicitUserAction()
        // Where macOS shows its own message, that has a button for System Settings.
        if outcome == .needsSystemSettings { NSWorkspace.shared.open(PermissionPage.address) }
        if outcome != .alreadyGranted { permissionHelp.begin() }
        permissions.checkPermissionsSoon()
    }

    /// The person has changed something for Arpino in System Settings.
    func permissionChanged() {
        if permissionHelp.isActive, permissions.permission == .missing { permissions.askAgainWithoutPrompt() }
        capabilityGeneration += 1
        environmentChanged(asksForRelease: false)
    }
}
