import AppKit
import ArpinoCore
import ArpinoMac

// The Getting Started window: what it needs to know, and when it opens.
extension AppDelegate {
    func connectGettingStarted() {
        overlay.frameObserver = { [gettingStarted] in gettingStarted.overlayChanged($0) }
    }

    func showGettingStarted() {
        // Another app may have let go of the Pause keys in the meantime.
        pauseKeys?.install(settings.runtime.pauseShortcut)
        gettingStarted.show()
    }

    func refreshGettingStarted() {
        permissionHelp.permission = permissions.permission
        gettingStarted.refresh()
    }

    var gettingStartedFacts: GettingStartedState.Facts {
        var facts = GettingStartedState.Facts(settings: settings)
        facts.permission = permissions.permission
        facts.listening = listening
        facts.quitHasFailed = quitting?.failure != nil
        facts.secureTypingIsOn = MacSecureInputNotice.isActiveNow()
        facts.pointerActionsAreOn = pointerActions.areOn
        facts.canTurnOnPointerActions = pointerActions.canTurnOn
        facts.pauseKeys = pauseKeys?.working?.label
        facts.appWasReplaced = MacReplacedCopyNotice.bundleWasReplaced(
            running: runningVersion, bundleURL: Bundle.main.bundleURL)
        return facts
    }
}
