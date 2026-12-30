import AppKit
import ArpinoCore
import ArpinoMac

// The settings file. New settings count as soon as no mode is open.
extension AppDelegate {
    /// Another program has changed the file, or the person has changed a setting in the app.
    func settingsChanged() {
        takeNewSettings()
        // The saved choice of Pointer Actions waits for a file without an error.
        pointerActions.restoreSavedChoice()
        refreshMenu()
    }

    /// A link to the settings file can lead to this disk, and nothing else says that the file is there now.
    @objc func diskCame() { settingsStore.reload() }

    /// An open mode keeps the settings that it was opened with, so this runs again after each status of the runtime.
    func takeNewSettings() {
        let new = settingsStore.settings
        guard new != settings, let runtime, runtime.adoptEnvironmentIfIdle(
            environment(with: new, generation: settingsGeneration + 1, displays: displays.snapshot)) else { return }
        settingsGeneration += 1
        use(new)
    }

    /// The parts of the app that do not get their settings from the runtime.
    func use(_ new: ArpinoSettings) {
        settings = new
        pauseKeys?.install(new.runtime.pauseShortcut)
    }
}
