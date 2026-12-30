import AppKit
import ArpinoCore
import ArpinoMac

// The commands of the menu, and those of the buttons in Getting Started.
extension AppDelegate {
    func perform(_ command: AppMenus.Command) {
        switch command {
        case .turnOnPointerActions: pointerActions.turnOn()
        case .turnOffPointerActions: pointerActions.turnOff()
        case .pause: listeningController?.pause()
        case .resume: listeningController?.resume()
        case .checkPermissions: checkPermissions()
        case .openSettings: settingsWindow.show()
        case .showSettingsFile:
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: SettingsFile.own.nearestItem)])
        case .openGettingStarted: showGettingStarted()
        case .openUserGuide: NSWorkspace.shared.open(UserGuide.address)
        case .quit: quit()
        }
        refreshMenu()
    }

    var pointerActionsSituation: PointerActionsController.Situation {
        .init(
            phase: runtime?.snapshot.phase, listenerRun: listener?.listeningRunID,
            settingsGeneration: settingsStore.isKnown ? settingsGeneration : nil)
    }
}
