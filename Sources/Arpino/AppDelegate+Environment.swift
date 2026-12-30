import AppKit
import ArpinoCore
import ArpinoMac

// What the runtime works with: the displays, the settings and what macOS allows. The runtime keeps one such environment
// for as long as a mode is open. A new one closes the mode, because the places on screen belong to the old one.
extension AppDelegate {
    /// The environment for the settings in use. The switch for clicks gets the same displays and the same permission.
    func currentEnvironment() -> RuntimeEnvironment {
        let snapshot = displays.snapshot
        pointerActionsSwitch.update(
            displaySnapshot: snapshot, capabilityGeneration: capabilityGeneration, hasPermission: permissions.isGranted)
        return environment(with: settings, generation: settingsGeneration, displays: snapshot)
    }

    func environment(
        with settings: ArpinoSettings, generation: UInt64, displays: DisplaySnapshot
    ) -> RuntimeEnvironment {
        RuntimeEnvironment(
            configurationGeneration: generation,
            displaySnapshot: displays,
            capability: Capability(
                generation: capabilityGeneration, hasPermission: permissions.isGranted,
                clicksAreOn: pointerActionsSwitch.outputIsOpen),
            theme: theme(for: settings),
            settings: settings.runtime)
    }

    func theme(for settings: ArpinoSettings) -> VisualTheme {
        VisualTheme(settings.appearance, macOS: MacSystemAppearanceProvider.current())
    }

    // MARK: Changes

    /// Something that the runtime works with has changed. If that was in the way, Arpino listens again.
    ///
    /// - Parameter asksForRelease: See `AppRuntime.replaceEnvironment`.
    func environmentChanged(asksForRelease: Bool = true) {
        runtime?.replaceEnvironment(currentEnvironment(), asksForRelease: asksForRelease)
        listeningController?.lookAgain()
        refreshMenu()
    }

    /// Increase Contrast, Reduce Motion or Reduce Transparency has changed.
    @objc func accessibilityOptionsChanged() { environmentChanged() }

    /// The environment for a return after a stop. With its new generation, the output refuses all that was planned
    /// before.
    func environmentForReturn() -> RuntimeEnvironment {
        capabilityGeneration += 1
        return currentEnvironment()
    }
}
