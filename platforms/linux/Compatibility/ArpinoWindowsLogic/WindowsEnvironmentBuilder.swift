import Foundation
import MerisiCore

// Builds Core's `RuntimeEnvironment` from an accepted configuration, one
// projection at a time. Mirrors `currentEnvironment` / `makeEnvironment`
// (MerisiAppDelegate.swift 1280-1368), `MacAppearanceRuntimeSnapshot.init`
// (MacAppearanceConfigurationController.swift 224-257) and `currentTheme`
// (MerisiAppDelegate.swift 1370-1390).
//
// Where the Mac falls back silently (`?? ActivationShortcut.default`,
// `?? .macOSDefault`, a nil matrix that the runtime later refuses), this
// builder returns a typed failure that names the projection, so the caller can
// keep the running configuration and say which part was refused.
//
// Mac-named constants kept on purpose, because Core offers no other name for a
// shared default and the Windows default configuration matches them:
// - `ActivationShortcut.default/.windowDefault/.quickDefault/.dialogDefault`
//   are the chords Core falls back to *inside* `activationShortcuts()` for a
//   binding written as a typed gesture; they are not substituted here.
// - `GridKeyMatrix.macOSDefault` is what Core uses for a nil matrix snapshot;
//   this builder never produces a nil snapshot.

/// Which projection of the configuration was refused.
public enum WindowsEnvironmentProjection: String, Equatable, Sendable, CaseIterable {
    case appearance
    case theme
    case activationShortcuts
    case inOverlayActions
    case gridKeyMatrix
    case freeModeKeys
    case freeModeMotion
    case nudge
}

public struct WindowsEnvironmentBuildFailure: Error, Equatable, Sendable {
    public let projection: WindowsEnvironmentProjection

    public init(projection: WindowsEnvironmentProjection) {
        self.projection = projection
    }
}

/// What Free Mode needs from the machine: a clock for its ticks and the
/// pointer's logical position. Core's runtime owns the rest.
public struct WindowsFreeModeMotionDependencies: Sendable {
    public var scheduler: any CancellableDeadlineScheduling
    public var pointerLocation: @Sendable () throws -> DesktopPoint?

    public init(
        scheduler: any CancellableDeadlineScheduling,
        pointerLocation: @escaping @Sendable () throws -> DesktopPoint?
    ) {
        self.scheduler = scheduler
        self.pointerLocation = pointerLocation
    }
}

public struct WindowsEnvironmentInputs {
    public var configuration: NormalizedConfiguration
    public var configurationGeneration: UInt64
    public var themeGeneration: UInt64
    public var displaySnapshot: DesktopSpaceSnapshot
    public var capability: CapabilitySnapshot
    public var systemAppearance: SystemAppearance
    public var lastKnownGoodTheme: VisualTheme?
    public var motion: WindowsFreeModeMotionDependencies

    public init(
        configuration: NormalizedConfiguration,
        configurationGeneration: UInt64,
        themeGeneration: UInt64,
        displaySnapshot: DesktopSpaceSnapshot,
        capability: CapabilitySnapshot,
        systemAppearance: SystemAppearance,
        lastKnownGoodTheme: VisualTheme?,
        motion: WindowsFreeModeMotionDependencies
    ) {
        self.configuration = configuration
        self.configurationGeneration = configurationGeneration
        self.themeGeneration = themeGeneration
        self.displaySnapshot = displaySnapshot
        self.capability = capability
        self.systemAppearance = systemAppearance
        self.lastKnownGoodTheme = lastKnownGoodTheme
        self.motion = motion
    }
}

public struct WindowsBuiltEnvironment {
    public internal(set) var environment: RuntimeEnvironment
    /// The pause hot-key chord of this configuration, for the native layer.
    public let pauseToggle: InputChord

    /// Match the Mac menu, including a user-configured Pause shortcut.
    public var freeShortcutConflicts: Bool {
        let shortcut = IdleInputPolicy.freeShortcut
        let bindings: [InputChord?] = [environment.activation, environment.windowActivation,
                                       environment.quickActivation, environment.dialogActivation, pauseToggle]
        return bindings.compactMap { $0 }.contains {
            $0.physicalKey == shortcut.physicalKey && $0.modifiers.subtracting([.function]) == shortcut.modifiers
        }
    }
}

public enum WindowsEnvironmentBuilder {
    // MARK: Capability

    /// How the host's facts become Core's `CapabilitySnapshot`.
    ///
    /// | field            | Windows source                                  | Mac source (`MacPermissionCenter.capabilitySnapshot`) |
    /// | ---------------- | ----------------------------------------------- | ------------------------------------------------------ |
    /// | `generation`     | the assembly's capability counter               | same                                                   |
    /// | `inputMonitoring`| `authority.listenPermission`                    | `authority.listenPermission`                           |
    /// | `activeFiltering`| `authority.filterPermission`                    | `authority.filterPermission`                           |
    /// | `pointerPosting` | `authority.permitsInputAdmission` (listen+filter)| `authority.postPermission`                             |
    /// | `pointerEffects` | `authority.permitsInputAdmission`               | the per-launch personal opt-in                         |
    ///
    /// Why `pointerPosting` ignores the authority's own post flag: Windows
    /// refuses posting only while an administrator window is in front (UIPI),
    /// which is transient and is enforced live (the kernel reads the same
    /// authority on every start and key, and the pointer device checks it before
    /// every record). Putting it in the capability would make the runtime
    /// unavailable, and a runtime that is unavailable can leave that state only
    /// through an explicit recovery. Locked, secure-desktop, suspended and
    /// terminating states clear listen and filter, so they still clear the
    /// whole capability.
    ///
    /// Whether the hook is installed is not part of the capability, as the
    /// state of the Mac tap is not: the runtime must be `ready` before the
    /// hook can be given its start token, so a capability that depended on the
    /// hook could never recover. The hook's state is a host fact for the tray.
    ///
    /// A host may require a separate opt-in to pointer actions. This must
    /// leave preview available. Windows retains its always-on default.
    public static func capability(
        generation: UInt64,
        authority: OperationalAuthority,
        pointerActionsEnabled: Bool = true
    ) -> CapabilitySnapshot {
        CapabilitySnapshot(
            generation: generation,
            inputMonitoring: authority.listenPermission,
            activeFiltering: authority.filterPermission,
            pointerPosting: authority.permitsInputAdmission,
            pointerEffects: authority.permitsInputAdmission && pointerActionsEnabled
        )
    }

    // MARK: Theme

    /// The theme the Mac compiles in `currentTheme`, without its silent
    /// fallback to the built-in theme.
    public static func theme(
        generation: UInt64,
        input: VisualThemeInput,
        systemAppearance: SystemAppearance,
        lastKnownGood: VisualTheme?
    ) -> VisualTheme? {
        VisualThemeCompiler.compile(
            generation: generation,
            input: input,
            systemAppearance: systemAppearance,
            lastKnownGood: lastKnownGood
        ).theme
    }

    // MARK: Environment

    public static func build(
        _ inputs: WindowsEnvironmentInputs
    ) -> Result<WindowsBuiltEnvironment, WindowsEnvironmentBuildFailure> {
        let configuration = inputs.configuration
        let generation = inputs.configurationGeneration

        guard case .success(let appearance) = configuration.appearanceInput() else {
            return .failure(.init(projection: .appearance))
        }
        guard let theme = theme(
            generation: inputs.themeGeneration,
            input: appearance,
            systemAppearance: inputs.systemAppearance,
            lastKnownGood: inputs.lastKnownGoodTheme
        ) else { return .failure(.init(projection: .theme)) }

        guard let shortcuts = configuration.activationShortcuts() else {
            return .failure(.init(projection: .activationShortcuts))
        }
        guard case .success(let inOverlayActions) = configuration.inOverlayActionBindings() else {
            return .failure(.init(projection: .inOverlayActions))
        }
        guard case .success(let matrix) = configuration.gridKeyMatrix() else {
            return .failure(.init(projection: .gridKeyMatrix))
        }
        guard case .success(let keyBindings) = configuration.freeModeKeyBindings() else {
            return .failure(.init(projection: .freeModeKeys))
        }
        guard let nudge = configuration.nudgeBehaviorSettings()?.runtimeConfiguration else {
            return .failure(.init(projection: .nudge))
        }
        guard let motion = freeModeMotion(configuration, inputs.motion) else {
            return .failure(.init(projection: .freeModeMotion))
        }

        var environment = RuntimeEnvironment(
            configurationGeneration: generation,
            displaySnapshot: inputs.displaySnapshot,
            overlayGeometryAuthority: .pointerSelectedDisplay(
                generation: inputs.displaySnapshot.generation
            ),
            capability: inputs.capability,
            theme: theme,
            freeModeConfiguration: RuntimeFreeModeConfigurationSnapshot(
                configurationGeneration: generation,
                configuration: motion,
                keyBindings: keyBindings
            ),
            gridKeyMatrix: RuntimeGridKeyMatrixSnapshot(
                configurationGeneration: generation, matrix: matrix
            ),
            activation: shortcuts.display,
            windowActivation: shortcuts.window,
            quickActivation: shortcuts.quick,
            dialogActivation: shortcuts.dialog,
            // Not yet on Windows: Dialog Mode. With no modal provider the
            // runtime would ignore the configuration anyway.
            modalConfiguration: nil,
            inOverlayActions: inOverlayActions,
            // Nil is the compiler's "repeat disabled" (ConfigurationCompiler
            // gridRepeatKey: a malformed leaf disables repeat, it never
            // installs another key).
            repeatLastActionKey: configuration.gridRepeatKey(),
            nudgeConfiguration: nudge
        )
        environment.activationGestures = shortcuts.gestures
        // False in the app since 2026-11-04 (MerisiAppDelegate 1366): the
        // window grid has no shortcut of its own.
        environment.windowGridHasOwnShortcut = false
        return .success(WindowsBuiltEnvironment(
            environment: environment,
            pauseToggle: configuration.pauseToggleShortcut()
        ))
    }

    /// `MacFreeModeRuntimeConfigurationFactory.makeForInstalledPreview`, with
    /// the Windows differences:
    /// - Scroll polarity stays `.inverted` on both axes. Core hands the
    ///   Quartz wheel sign to the pointer planner, which negates only the
    ///   horizontal axis for Windows (WindowsPointerInputPlanner.scroll), so
    ///   the same key scrolls the same visual way on both platforms.
    /// - The per-request pixel bound is the planner's own limit.
    /// - Whole-point targets stay on: the pointer location handed in is the
    ///   pixel's top-left corner in logical units, which is a whole number at
    ///   100% scale, as a Quartz location is a whole point on the Mac.
    static func freeModeMotion(
        _ configuration: NormalizedConfiguration,
        _ dependencies: WindowsFreeModeMotionDependencies
    ) -> RuntimeFreeModeMotionConfiguration? {
        guard let mapping = FreeModeScrollPixelMapping(
            pixelsPerLogicalUnit: 1,
            horizontalPolarity: .inverted,
            verticalPolarity: .inverted,
            maximumPixelsPerAxisPerRequest: WindowsPointerInputPlanner.scrollAxisLimit
        ) else { return nil }
        let scheduler = dependencies.scheduler
        let schedule: RuntimeFreeModeMotionConfiguration.Schedule = {
            delayNanoseconds, action in
            scheduler.scheduleCancellable(afterNanoseconds: delayNanoseconds, action: action)
        }
        return configuration.runtimeFreeModeMotionConfiguration(
            slowMultiplier: 0.25,
            motionMaximumElapsedSeconds: 0.05,
            scrollMaximumElapsedSeconds: 0.05,
            tickNanoseconds: 10_000_000,
            pointerLocation: dependencies.pointerLocation,
            schedule: schedule,
            pixelMapping: mapping,
            allowsContinuousPixelScroll: true,
            wholePointTargets: true
        )
    }
}
