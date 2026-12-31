import Foundation
import MerisiCore

// The Windows counterpart of `MerisiAppDelegate`: it owns the object graph and
// every sequencing decision. Windows is reached only through
// `WindowsAppServices`, so all of this runs, and is tested end to end, on any
// machine.
//
// Mac launch order (`applicationDidFinishLaunching`, MerisiAppDelegate.swift)
// and where each step lands here:
//  1. 125-130  keyboard-layout legend monitor      -> Not yet on Windows (W4.2).
//  2. 131-132  main menu and status menu           -> the tray, rendered at the end
//                                                     and after every change.
//  3. 138-155  configuration controller and the     -> `start()` loads the file
//              first accepted snapshot                 synchronously (the Mac reads it
//                                                     later, hence its MacOpeningTapHold).
//  4. 156-270  Guided, Quick, Modal and active-     -> optional host providers.
//              window providers, zoom, visual
//  5. 271-312  `AppRuntime(...)` with the status    -> `start()` step 5. Same kernel
//              handler (heartbeat gate, 276-304)       is created first (init 114-118).
//  6. 313-327  settings observers                   -> none.
//  7. 328-344  desktop-context coordinator          -> `desktopContextGeneration`.
//  8. 345      `currentEnvironment()`               -> `currentEnvironment()`.
//  9. 347-348  quick-search permission, then        -> `runtime.start(environment:)`.
//              `runtime.start(environment:)`
// 10. 349      configuration observation starts     -> the caller starts the directory
//                                                     watcher after `start()`.
// 11. 350-355  safety watchdog starts               -> `WindowsRuntimeSafetyWatchdog`.
// 12. 356-393  activation tap created (not started) -> `services.attachRuntime`.
// 13. 394-409  lifecycle monitor starts             -> the caller starts the system-event
//                                                     source after `start()`; its events
//                                                     arrive in `handle(systemEvent:)`.
// 14. 410-446  automatic recovery coordinator       -> `recovery`.
// 15. 448-471  permission monitor                   -> none: Windows has no permissions.
//                                                     Foreground integrity comes through
//                                                     the lifecycle policy instead.
// 16. 473-479  pause hot key                        -> Not yet on Windows (the chord is
//                                                     in `WindowsBuiltEnvironment`).
// 17. 481      display and appearance observers     -> `displaysChanged()` and
//                                                     `systemAppearanceChanged()`.
// 18. 482-492  start the tap only if the runtime is -> `startHookIfReady()`.
//              ready and authority permits posting
//
// Where a Windows rule differs from the Mac's, the comment says why.

/// What the keyboard hook reports (the native file maps its own status to
/// this one).
public enum WindowsHookStatus: Equatable, Sendable {
    case running
    case stopped
    case failedToInstall(code: UInt32)
    /// Windows removed the hook; the native layer got it back.
    case lostAndReinstalled
    /// Windows removed the hook and it could not be reinstalled.
    case lost
    case slowDecision(nanoseconds: UInt64)
}

/// Every Windows call the assembly makes, one closure each.
public struct WindowsAppServices: Sendable {
    public var pointerDevice: WindowsPointerDevice
    /// A host that can observe and revalidate the front window supplies this.
    public var guidedTargetProvider: (any GuidedTargetProviding)?
    public var selectionGuidanceMode: SelectionGuidanceMode = .default
    public var guidedAutomaticMove = true
    public var quickModeProvider: (any RuntimeQuickModeProviding)?
    public var activeWindowProvider: (any RuntimeActiveWindowProviding)?
    /// Supplying a preference makes the host preview-only until opt-in.
    public var pointerActions: WindowsPointerActionsPreference?
    public var directFreeModeEnabled = false
    public var showFreeShortcut: (@Sendable (WindowsFreeShortcutStatus) -> Void)?
    public var configurationProfile: PlatformProfile = .windows
    public var overlaySurfaces: WindowsOverlaySurfaces
    public var monitors: @Sendable () -> [WindowsMonitorRecord]
    public var fileSystem: WindowsConfigurationFileSystem
    /// `%APPDATA%`, or nil when it cannot be read.
    public var appDataDirectory: @Sendable () -> String?
    public var packagedDefault: @Sendable () -> Data?
    /// The one clock (rule 7): `GetTickCount64() * 1_000_000`.
    public var nowNanoseconds: @Sendable () -> UInt64
    /// Runs work on the UI thread, in order. False when it could not be queued.
    public var onUIThread: @Sendable (@escaping @Sendable () -> Void) -> Bool
    /// A one-shot timer whose work runs on the UI thread.
    public var schedule: @Sendable (_ afterNanoseconds: UInt64, _ work: @escaping @Sendable () -> Void) -> Void
    /// Free Mode ticks, auto-off and nudge holds. Dispatch timers in production.
    public var deadlineScheduler: any CancellableDeadlineScheduling & NudgeDeadlineScheduling
    /// nil builds the production Dispatch scheduler on top of `onUIThread`.
    public var watchdogScheduler: (any WindowsRuntimeSafetyWatchdogScheduling)?
    /// Hands over the runtime, and the pointer's logical position, before the
    /// first `startHook`: the hook needs the runtime the assembly creates.
    public var attachRuntime: @Sendable (AppRuntime, @escaping @Sendable () -> DesktopPoint?) -> Void
    /// Installs the hook; true when it is installed.
    public var startHook: @Sendable () -> Bool
    public var stopHook: @Sendable (_ disconnectingRuntime: Bool, _ emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?) -> Void
    public var resynchronizeHookModifiers: @Sendable () -> Void
    public var setHookProbing: @Sendable (Bool) -> Void
    public var renderTray: @Sendable (WindowsTrayModel) -> Void
    public var openFolder: @Sendable (String) -> Void
    public var quitProcess: @Sendable (Int32) -> Void
    public var systemAppearance: @Sendable () -> SystemAppearance
    /// The files under the folder `appDataDirectory` names. The default is the
    /// Windows layout; the Linux app passes its own.
    public var configurationPaths: @Sendable (_ root: String) -> WindowsConfigurationPaths?
    /// Tray sentences that name the host system.
    public var trayWording: WindowsTrayWording
    /// The heartbeat watchdog tripped: the UI thread is stalled. Runs on the
    /// watchdog's thread, so a host that must let go of the keyboard itself
    /// (Linux holds a device grab) can do it without the UI thread. Windows
    /// needs nothing here: the kernel already passes every key.
    public var watchdogTripped: @Sendable () -> Void

    public init(
        pointerDevice: WindowsPointerDevice,
        overlaySurfaces: WindowsOverlaySurfaces,
        monitors: @escaping @Sendable () -> [WindowsMonitorRecord],
        fileSystem: WindowsConfigurationFileSystem,
        appDataDirectory: @escaping @Sendable () -> String?,
        packagedDefault: @escaping @Sendable () -> Data?,
        nowNanoseconds: @escaping @Sendable () -> UInt64,
        onUIThread: @escaping @Sendable (@escaping @Sendable () -> Void) -> Bool,
        schedule: @escaping @Sendable (UInt64, @escaping @Sendable () -> Void) -> Void,
        deadlineScheduler: any CancellableDeadlineScheduling & NudgeDeadlineScheduling,
        watchdogScheduler: (any WindowsRuntimeSafetyWatchdogScheduling)? = nil,
        attachRuntime: @escaping @Sendable (AppRuntime, @escaping @Sendable () -> DesktopPoint?) -> Void,
        startHook: @escaping @Sendable () -> Bool,
        stopHook: @escaping @Sendable (Bool, RuntimeEmergencyReleaseCommand?) -> Void,
        resynchronizeHookModifiers: @escaping @Sendable () -> Void,
        setHookProbing: @escaping @Sendable (Bool) -> Void,
        renderTray: @escaping @Sendable (WindowsTrayModel) -> Void,
        openFolder: @escaping @Sendable (String) -> Void,
        quitProcess: @escaping @Sendable (Int32) -> Void,
        systemAppearance: @escaping @Sendable () -> SystemAppearance,
        configurationPaths: @escaping @Sendable (String) -> WindowsConfigurationPaths? = {
            WindowsConfigurationPaths(appData: $0)
        },
        trayWording: WindowsTrayWording = .windows,
        watchdogTripped: @escaping @Sendable () -> Void = {}
    ) {
        self.pointerDevice = pointerDevice
        self.overlaySurfaces = overlaySurfaces
        self.monitors = monitors
        self.fileSystem = fileSystem
        self.appDataDirectory = appDataDirectory
        self.packagedDefault = packagedDefault
        self.nowNanoseconds = nowNanoseconds
        self.onUIThread = onUIThread
        self.schedule = schedule
        self.deadlineScheduler = deadlineScheduler
        self.watchdogScheduler = watchdogScheduler
        self.attachRuntime = attachRuntime
        self.startHook = startHook
        self.stopHook = stopHook
        self.resynchronizeHookModifiers = resynchronizeHookModifiers
        self.setHookProbing = setHookProbing
        self.renderTray = renderTray
        self.openFolder = openFolder
        self.quitProcess = quitProcess
        self.systemAppearance = systemAppearance
        self.configurationPaths = configurationPaths
        self.trayWording = trayWording
        self.watchdogTripped = watchdogTripped
    }
}

/// What the tests (and a diagnostics page, later) may read.
public struct WindowsAssemblyDiagnostics: Equatable, Sendable {
    public var configurationGeneration: UInt64
    public var displayGeneration: UInt64
    public var desktopContextGeneration: UInt64
    public var capabilityGeneration: UInt64
    public var themeGeneration: UInt64
    public var runtimePhase: RuntimePhase?
    public var userPaused: Bool
    public var hookInstalled: Bool
    /// Slow hook decisions (100 ms or more) recorded so far.
    public var slowDecisionCount: Int = 0

    package init(configurationGeneration: UInt64, displayGeneration: UInt64, desktopContextGeneration: UInt64,
                 capabilityGeneration: UInt64, themeGeneration: UInt64, runtimePhase: RuntimePhase?,
                 userPaused: Bool, hookInstalled: Bool, slowDecisionCount: Int = 0) {
        self.configurationGeneration = configurationGeneration
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.capabilityGeneration = capabilityGeneration
        self.themeGeneration = themeGeneration
        self.runtimePhase = runtimePhase
        self.userPaused = userPaused
        self.hookInstalled = hookInstalled
        self.slowDecisionCount = slowDecisionCount
    }
}

/// State the safety kernel and the pointer output read from other threads.
/// Everything else in the assembly belongs to the UI thread.
private final class WindowsAssemblyAuthorityBox: @unchecked Sendable {
    private let lock = NSLock()
    private var operational = OperationalAuthority(
        listenPermission: false, filterPermission: false, postPermission: false)
    private var generations = WindowsPointerAuthority(
        capabilityGeneration: 0, displayGeneration: 0, desktopContextGeneration: 0)
    private var effectsEnabled = false

    var authority: OperationalAuthority { lock.withLock { operational } }
    var pointerAuthority: WindowsPointerAuthority { lock.withLock { generations } }
    var permitsEffects: Bool { lock.withLock { effectsEnabled && operational.permitsPointerPosting } }

    func setEffectsEnabled(_ value: Bool) { lock.withLock { effectsEnabled = value } }
    func setAuthority(_ value: OperationalAuthority) { lock.withLock { operational = value } }
    func setGenerations(_ value: WindowsPointerAuthority) { lock.withLock { generations = value } }
}

/// The monitors as of the last environment build. The pointer's logical
/// position is asked for from the hook thread and from Free Mode's timer, and
/// neither may enumerate monitors (that is a Windows call that can wait).
private final class WindowsMonitorCache: @unchecked Sendable {
    private let lock = NSLock()
    private var monitors: [WindowsMonitorRecord] = []
    var value: [WindowsMonitorRecord] { lock.withLock { monitors } }
    func set(_ value: [WindowsMonitorRecord]) { lock.withLock { monitors = value } }
}

public struct WindowsFreeShortcutStatus: Equatable, Sendable {
    public let enabled: Bool
    public let canChange: Bool
    public let conflict: Bool

    package init(enabled: Bool, canChange: Bool, conflict: Bool) {
        self.enabled = enabled
        self.canChange = canChange
        self.conflict = conflict
    }
}

public final class WindowsAppAssembly: @unchecked Sendable {
    private let services: WindowsAppServices
    private let box = WindowsAssemblyAuthorityBox()
    private let monitorCache = WindowsMonitorCache()
    private let pace = WindowsSafetyPace()

    // Policy and facts (UI thread).
    private var policy = WindowsLifecyclePolicy()
    private var userPaused = false
    private var editingSettings = false
    private var directFreeMode: Bool
    private var freeShortcutConflict = false
    private var actions: WindowsPointerActionsChoice
    private var hookInstalled = true
    private var hookRunning = false
    private var probingRequested = false
    private var configurationProblem: String?
    private var started = false
    private var isTerminating = false
    private var terminationInFlight = false
    private var lastStatus: RuntimeStatus = .stopped
    private var lastRuntimeUnavailableReason: RuntimeUnavailableReason?
    private var lastRenderedTray: WindowsTrayModel?
    private var slowDecisions = WindowsSlowDecisionPolicy()
    private var lastPublishedAuthority: OperationalAuthority?

    // Generations (UI thread). Raised exactly where the Mac raises its own.
    private var configurationGeneration: UInt64 = 1
    private var displayGeneration: UInt64 = 1
    private var desktopContextGeneration: UInt64 = 1
    private var capabilityGeneration: UInt64 = 1
    private var themeGeneration: UInt64 = 1
    /// The monitors as read for one display generation (UI thread).
    private var monitorSnapshot: (generation: UInt64, monitors: [WindowsMonitorRecord])?

    // Configuration (UI thread).
    private var paths: WindowsConfigurationPaths?
    private var loader: WindowsConfigurationLoader?
    private var accepted: NormalizedConfiguration?
    private var pendingConfiguration: NormalizedConfiguration?
    private var debouncer = WindowsConfigurationReloadDebouncer()
    private var lastKnownGoodTheme: VisualTheme?
    /// What the last-known-good file was last written with.
    private var lastPersistedKnownGood: Data?
    private var lastSystemAppearance = SystemAppearance()

    // The graph.
    private var kernel: SafetyKernel?
    private var runtime: AppRuntime?
    private var watchdog: WindowsRuntimeSafetyWatchdog?
    private var recovery: WindowsAutomaticListeningRecoveryCoordinator?

    public init(services: WindowsAppServices) {
        self.services = services
        directFreeMode = services.directFreeModeEnabled
        actions = WindowsPointerActionsChoice(services.pointerActions)
        box.setEffectsEnabled(actions.enabled)
    }

    // MARK: Read-only views

    /// The folder to watch, once `start()` has run; nil when `%APPDATA%` is unknown.
    public var configurationDirectory: String? { paths?.directory }

    /// The host can offer the accepted chord to a desktop shortcut service.
    public var pauseShortcut: InputChord? { accepted?.pauseToggleShortcut() }

    /// Only the bindings the guide explains, from the configuration Core
    /// accepted. An invalid edit or a draft must never change the guide.
    public var guideBindings: (ActivationShortcuts, InOverlayActionBindings)? {
        guard let accepted, let opening = accepted.activationShortcuts(),
              case .success(let actions) = accepted.inOverlayActionBindings() else { return nil }
        return (opening, actions)
    }

    public var currentTrayModel: WindowsTrayModel {
        lastRenderedTray ?? WindowsTrayModel.make(
            status: lastStatus, facts: hostFacts, wording: services.trayWording)
    }

    public var diagnostics: WindowsAssemblyDiagnostics {
        WindowsAssemblyDiagnostics(
            configurationGeneration: configurationGeneration,
            displayGeneration: displayGeneration,
            desktopContextGeneration: desktopContextGeneration,
            capabilityGeneration: capabilityGeneration,
            themeGeneration: themeGeneration,
            runtimePhase: runtime?.snapshot.phase,
            userPaused: userPaused,
            hookInstalled: hookInstalled,
            slowDecisionCount: slowDecisions.recordedCount)
    }

    private var hostFacts: WindowsHostFacts {
        WindowsHostFacts(
            hookInstalled: hookInstalled,
            protectedContext: policy.protectedContext,
            configurationProblem: configurationProblem,
            userPaused: userPaused)
    }

    // MARK: Start (UI thread)

    public func start() {
        guard !started else { return }
        started = true
        publishOperationalAuthority()

        // 3. Configuration first: nothing starts on a configuration that
        // cannot be read, and the shipped default must always compile.
        guard let packaged = services.packagedDefault() else {
            failToStart("Arpino's built-in settings are missing. Reinstall Arpino.")
            return
        }
        let outcome: WindowsConfigurationLoadResult
        if let appData = services.appDataDirectory(),
           let paths = services.configurationPaths(appData) {
            self.paths = paths
            let loader = WindowsConfigurationLoader(
                paths: paths, fileSystem: services.fileSystem, packagedDefault: packaged,
                profile: services.configurationProfile)
            self.loader = loader
            outcome = loader.load()
        } else {
            // No settings folder: run on the shipped default and say so.
            let compiled = ConfigurationCompiler.compileCompleteDocument(
                ConfigurationDocument(data: packaged), requestedPlatform: services.configurationProfile)
            if let configuration = compiled.normalizedConfiguration {
                outcome = .running(WindowsConfigurationLoadOutcome(
                    configuration: configuration, source: .packagedDefault,
                    problem: .unreadable, persistLastKnownGood: nil))
            } else {
                outcome = .packagedDefaultInvalid(compiled.diagnostics)
            }
        }
        guard case .running(let loaded) = outcome else {
            failToStart("Arpino's built-in settings are damaged. Reinstall Arpino.")
            return
        }
        accepted = loaded.configuration
        configurationProblem = loaded.problem.map { Self.problemLine($0, source: loaded.source) }
        persistLastKnownGood(loaded)

        // Kernel (init 114-118: `MacInstalledSafetyKernelFactory.makeForInstalledApp`
        // passes the clock, the session-id source, the pointer output, the
        // live operational authority, then sets the heartbeat exposure
        // observer that paces the watchdog).
        var device = services.pointerDevice
        let nativePermission = device.isOutputPermitted
        let box = self.box
        // Output is also closed by the lifecycle policy: while Windows would
        // refuse or misdirect input, or while Arpino is quitting.
        device.isOutputPermitted = { nativePermission() && box.permitsEffects }
        let output = WindowsPointerOutputCore(
            device: device,
            authority: { box.pointerAuthority })
        let kernel = SafetyKernel(
            monotonicNowNanoseconds: services.nowNanoseconds,
            nextSessionID: { UUID().uuidString },
            pointerEffectOutput: output,
            operationalAuthority: { box.authority })
        let pace = self.pace
        kernel.setRuntimeHeartbeatExposureObserver { pace.set($0) }
        self.kernel = kernel

        // 5. The runtime. Windows has no window provider yet. Linux gets
        // active-window authority from KWin. All deadlines use one clock.
        let services = self.services
        let presenter = WindowsOverlayPresenterCore(surfaces: services.overlaySurfaces)
        let runtime = AppRuntime(
            safetyKernel: kernel,
            overlayPresenter: presenter,
            statusHandler: { [weak self] status in
                // Status is delivered under the runtime's own lock: only hop.
                guard let self else { return }
                _ = services.onUIThread { self.runtimeStatusDelivered(status) }
            },
            nudgeDeadlineScheduler: services.deadlineScheduler,
            freeModeAutoOffDeadlineScheduler: services.deadlineScheduler,
            nudgeNowNanoseconds: services.nowNanoseconds,
            guidedTargetProvider: services.guidedTargetProvider,
            quickModeProvider: services.quickModeProvider,
            modalNowNanoseconds: services.nowNanoseconds,
            activeWindowProvider: services.activeWindowProvider,
            selectionGuidanceMode: services.selectionGuidanceMode)
        runtime.setGuidedAutomaticMove(services.guidedAutomaticMove)
        self.runtime = runtime

        // 8. The first environment. A configuration that cannot be projected
        // never reaches the runtime.
        guard let built = currentEnvironment() else {
            failToStart(configurationProblem ?? "Arpino could not use its settings.")
            return
        }

        // 9. Start the runtime; its first status arrives through the hop.
        runtime.start(environment: built.environment)
        if runtime.snapshot.phase == .ready { lastStatus = .previewReady }

        // 11. Watchdog. It never needs the UI thread to fail open.
        let scheduler = services.watchdogScheduler
            ?? DispatchWindowsRuntimeSafetyWatchdogScheduler(
                enqueueMain: { work in _ = services.onUIThread(work) })
        let watchdog = WindowsRuntimeSafetyWatchdog(
            runtime: runtime, safetyKernel: kernel, scheduler: scheduler,
            enqueueMain: { work in _ = services.onUIThread(work) },
            onTripped: services.watchdogTripped,
            pace: pace)
        self.watchdog = watchdog
        _ = watchdog.start()

        // 12. The hook is created (by the native layer) from the runtime.
        services.attachRuntime(runtime, { [weak self] in self?.pointerLocation() })

        // 14. Automatic recovery.
        let recovery = WindowsAutomaticListeningRecoveryCoordinator(
            nowSeconds: { Double(services.nowNanoseconds()) / 1_000_000_000 },
            schedule: { delay, step in
                let nanoseconds = UInt64(max(0, delay) * 1_000_000_000)
                services.schedule(nanoseconds, step)
            },
            facts: { [weak self] in
                self?.automaticRecoveryFacts ?? WindowsAutomaticListeningRecoveryFacts(
                    userPauseRequested: true, terminationStarted: true, runtimePhase: nil,
                    lastUnavailableReason: nil, pointerCleanupLedgerIsEmpty: false,
                    heartbeatWatchdogTripped: true, operationalAuthorityIsReady: false)
            },
            attempt: { [weak self] in self?.attemptAutomaticListeningRecovery() ?? false })
        recovery.onGaveUp = { [weak self] in
            guard let self else { return }
            self.lastStatus = .unavailable(.tapFailure)
            self.renderTray()
        }
        self.recovery = recovery

        // 18. Listen only when the runtime is ready and Windows allows output.
        startHookIfReady(capability: built.environment.capability)
        renderTray()
    }

    private func failToStart(_ problem: String) {
        configurationProblem = problem
        lastStatus = .stopped
        renderTray()
    }

    private func startHookIfReady(capability: CapabilitySnapshot) {
        guard let runtime,
              runtime.snapshot.phase == .ready,
              box.authority.permitsPointerPosting,
              capability.previewAvailable
        else { return }
        _ = startHookNow()
    }

    // MARK: Environment

    /// Mac `currentEnvironment` (1280-1312). Publishes the generations the
    /// pointer output compares, in the same call that builds the environment,
    /// as `personalPointerPreviewAuthority.update` does at 1290.
    private func currentEnvironment() -> WindowsBuiltEnvironment? {
        guard let accepted else { return nil }
        return build(
            configuration: accepted,
            configurationGeneration: configurationGeneration,
            themeGeneration: themeGeneration,
            publishingAuthority: true)
    }

    private func build(
        configuration: NormalizedConfiguration,
        configurationGeneration: UInt64,
        themeGeneration: UInt64,
        publishingAuthority: Bool
    ) -> WindowsBuiltEnvironment? {
        // The monitors are read once per display generation and reused by every
        // later build under it. The pointer output refuses a fresh read that
        // differs from what was published, so a rebuild for another reason
        // (a theme change) must not publish a new layout under the old
        // generation: a request planned on the old layout would pass the check
        // and be converted with the new one. A new layout is first read after
        // `displaysChanged()` has raised the generation.
        let monitors: [WindowsMonitorRecord]
        if let held = monitorSnapshot, held.generation == displayGeneration, !held.monitors.isEmpty {
            monitors = held.monitors
        } else {
            monitors = services.monitors()
            monitorSnapshot = (displayGeneration, monitors)
        }
        monitorCache.set(monitors)
        // Same as `LiveDisplayCatalog.snapshot`: a desktop that cannot be read
        // is an empty snapshot, and the runtime then reports "no display".
        let snapshot = WindowsDisplayMapper.snapshot(
            monitors: monitors, generation: displayGeneration,
            desktopContextGeneration: desktopContextGeneration)
            ?? DesktopSpaceSnapshot(
                generation: displayGeneration, desktopContextGeneration: desktopContextGeneration,
                displays: [], selectedDisplayID: nil, fallbackDisplayID: nil)
        let capability = WindowsEnvironmentBuilder.capability(
            generation: capabilityGeneration, authority: policy.operationalAuthority,
            pointerActionsEnabled: actions.enabled)
        let appearance = services.systemAppearance()
        let device = services.pointerDevice
        let cache = monitorCache
        let motion = WindowsFreeModeMotionDependencies(
            scheduler: services.deadlineScheduler,
            pointerLocation: {
                Self.logicalPointerLocation(cursor: device.cursorPixel(), monitors: cache.value)
            })
        let result = WindowsEnvironmentBuilder.build(WindowsEnvironmentInputs(
            configuration: configuration,
            configurationGeneration: configurationGeneration,
            themeGeneration: themeGeneration,
            displaySnapshot: snapshot,
            capability: capability,
            systemAppearance: appearance,
            lastKnownGoodTheme: lastKnownGoodTheme,
            motion: motion))
        switch result {
        case .failure(let failure):
            configurationProblem =
                "Arpino could not use the \(failure.projection.rawValue) part of your settings."
            return nil
        case .success(var built):
            built.environment.directFreeModeEnabled = directFreeMode && !built.freeShortcutConflicts
            lastSystemAppearance = appearance
            lastKnownGoodTheme = built.environment.theme
            if publishingAuthority {
                freeShortcutConflict = built.freeShortcutConflicts
                box.setGenerations(WindowsPointerAuthority(
                    capabilityGeneration: capability.generation,
                    displayGeneration: snapshot.generation,
                    desktopContextGeneration: snapshot.desktopContextGeneration,
                    monitors: monitors))
            }
            return built
        }
    }

    /// Mac `replaceEnvironmentIfOperationallyReady` (2087-2096).
    private func replaceEnvironmentIfOperationallyReady() {
        guard policy.operationalAuthority.permitsPointerPosting,
              let runtime, !isTerminating,
              let built = currentEnvironment()
        else { return }
        _ = runtime.replaceEnvironment(built.environment)
    }

    /// Publishes the authority the kernel and the pointer output read. When it
    /// changed, tells the kernel, as the Mac's permission monitor does after
    /// every refresh (MerisiAppDelegate 456): the kernel fails open and
    /// releases what it holds the moment posting is no longer permitted, on
    /// its own, without waiting for the runtime to notice.
    private func publishOperationalAuthority(beforeKernelRefresh: () -> Void = {}) {
        let authority = policy.operationalAuthority
        box.setAuthority(authority)
        beforeKernelRefresh()
        guard authority != lastPublishedAuthority else { return }
        lastPublishedAuthority = authority
        kernel?.operationalAuthorityDidRefresh()
    }

    /// The pointer's position in Core's logical space, at the pixel's top-left
    /// corner (a whole number at 100% scale, like a Quartz location).
    static func logicalPointerLocation(
        cursor: WindowsPhysicalPixel?, monitors: [WindowsMonitorRecord]
    ) -> DesktopPoint? {
        guard let cursor,
              let id = WindowsDisplayMapper.displayID(containingPixel: cursor, monitors: monitors),
              let monitor = monitors.first(where: {
                  WindowsDisplayMapper.displayID(deviceName: $0.deviceName) == id
              }), monitor.dpi > 0
        else { return nil }
        let scale = 96 / Double(monitor.dpi)
        return DesktopPoint(
            x: Double(monitor.monitorRect.left) + Double(Int64(cursor.x) - Int64(monitor.monitorRect.left)) * scale,
            y: Double(monitor.monitorRect.top) + Double(Int64(cursor.y) - Int64(monitor.monitorRect.top)) * scale)
    }

    /// Called on the hook thread: the cursor read and the cached monitors only.
    private func pointerLocation() -> DesktopPoint? {
        Self.logicalPointerLocation(
            cursor: services.pointerDevice.cursorPixel(), monitors: monitorCache.value)
    }

    // MARK: Runtime status (UI thread, after the hop)

    /// Mac statusHandler body (276-304).
    private func runtimeStatusDelivered(_ delivered: RuntimeStatus) {
        guard let kernel else { return }
        guard WindowsRuntimeHeartbeatStatusDeliveryGate.shouldDeliver(delivered, safetyKernel: kernel)
        else { return }
        var status = delivered
        // Started while the lock screen or a secure desktop was up: the
        // environment was built with listening refused, so Core says
        // `.inputMonitoring`. It is the same interruption as a lock that came
        // later, and only that reason lets automatic recovery start listening
        // when the normal desktop returns.
        if status == .unavailable(.inputMonitoring) {
            switch policy.protectedContext {
            case .sessionLocked?, .secureDesktop?: status = .unavailable(.systemSessionUnavailable)
            default: break
            }
        }
        if case .unavailable(let reason) = status {
            lastRuntimeUnavailableReason = reason
            if reason == .runtimeHeartbeatStalled || reason == .pointerReleaseUnconfirmed || reason == .tapFailure {
                revokePointerActions()
            }
        } else if status == .previewReady {
            lastRuntimeUnavailableReason = nil
        }
        lastStatus = status
        // The lost-hook probe runs only while a session is open: an idle
        // Arpino must not wake a timer (idle cost).
        setProbing(status == .previewActive)
        renderTray()
        if status.shouldRetryPendingConfiguration { adoptPendingConfigurationIfIdle() }
        if status == .unavailable(.runtimeHeartbeatStalled) {
            stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: nil)
        }
    }

    private func setProbing(_ enabled: Bool) {
        guard probingRequested != enabled else { return }
        probingRequested = enabled
        services.setHookProbing(enabled)
    }

    // MARK: Tray

    private func renderTray() {
        if actions.restorePending, canEnablePointerActions, enablePointerActions() {
            actions.restorePending = false
        }
        if actions.preference != nil {
            // A warning can coexist with a live listener. As on the Mac, editing
            // temporarily suspends the keyboard without changing the tray mark.
            let listening = started && !isTerminating && !userPaused && policy.protectedContext == nil
                && (editingSettings || (hookRunning && hookInstalled))
            actions.present(canEnable: canEnablePointerActions, listening: listening)
        }
        services.showFreeShortcut?(freeShortcutStatus)
        let model = WindowsTrayModel.make(
            status: lastStatus, facts: hostFacts, wording: services.trayWording)
        guard model != lastRenderedTray else { return }
        lastRenderedTray = model
        services.renderTray(model)
    }

    // MARK: Hook

    @discardableResult
    private func startHookNow() -> Bool {
        guard !editingSettings else { return false }
        if hookRunning { return true }
        let installed = services.startHook()
        hookRunning = installed
        hookInstalled = installed
        return installed
    }

    private func stopHookNow(
        disconnectingRuntime: Bool, emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?
    ) {
        // Always forwarded: stopping is idempotent, and a stop that was not
        // needed is harmless where a missed one is not.
        services.stopHook(disconnectingRuntime, emergencyReleaseCommand)
        hookRunning = false
        setProbing(false)
    }

    /// The native layer reports through this. UI thread: the native file hops.
    public func hookStatusChanged(_ status: WindowsHookStatus) {
        guard started else { return }
        switch status {
        case .running:
            hookRunning = true
            hookInstalled = true
            renderTray()
        case .stopped:
            hookRunning = false
        case .failedToInstall, .lost:
            hookRunning = false
            hookInstalled = false
            hookFaulted()
        case .lostAndReinstalled:
            // Back, but the runtime was already told the stream broke.
            hookInstalled = true
            hookFaulted()
        case .slowDecision(let nanoseconds):
            // The session only reports; whether it is a fault is decided
            // here. Every slow decision is recorded, but one a little over
            // 100 ms must not take the keyboard away. A decision of 250 ms or
            // more, or three within 10 seconds, is the fault: let go of the
            // keyboard, then recover through the same bounded ladder as a
            // lost hook.
            let outcome = slowDecisions.record(
                durationNanoseconds: nanoseconds, at: services.nowNanoseconds())
            guard outcome == .stopHook else { return }
            stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: nil)
            hookInstalled = false
            hookFaulted()
        }
    }

    /// Mac `onTapFault` (373-392): the safety effects of a hook fault do not
    /// wait for status delivery. The real hook has already told the runtime;
    /// this tells it only if nobody did.
    private func hookFaulted() {
        guard let runtime, !isTerminating else { renderTray(); return }
        revokePointerActions()
        if runtime.snapshot.phase == .ready || runtime.snapshot.phase == .previewing {
            _ = runtime.inputStreamDisconnected(failure: .tapFailure, emergencyReleaseCommand: nil)
        }
        if runtime.snapshot.phase == .unavailable { lastRuntimeUnavailableReason = .tapFailure }
        renderTray()
        if !userPaused { recovery?.trigger(.hookFailed) }
    }

    // MARK: System events (UI thread)

    public func handle(systemEvent: WindowsSystemEvent) {
        let actions = policy.handle(systemEvent)
        // The kernel and the pointer output read this on other threads: it is
        // current before anything below runs.
        publishOperationalAuthority()
        guard started, runtime != nil else {
            renderTray()
            return
        }
        var recovered = false
        var retriedReleases = false
        for action in actions {
            switch action {
            case .closeOutputAndEndSession:
                endSessionForBlockingContext()
            case .stopHook:
                stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: nil)
            case .startHook, .replaceEnvironment:
                // Coming back. The lock notification can arrive after Windows
                // switched to the lock desktop, so the release sent then may
                // have been refused, and the pending record blocks recovery.
                // Retry it first, before any recovery fact is read. Even a
                // deliberate Pause wants the button up.
                if !retriedReleases {
                    retriedReleases = true
                    kernel?.pointerEffectCapabilityDidRecover()
                }
                // The hook cannot start until the runtime is ready again, so
                // both actions are one recovery, done once and in the Mac's
                // order (token, environment, resume, then the hook).
                if !recovered {
                    recovered = true
                    resumeAfterBlockingContext()
                }
            case .resynchronizeModifiers:
                if hookRunning { services.resynchronizeHookModifiers() }
            case .refreshTray:
                renderTray()
            case .prepareForTermination:
                beginTermination()
            }
        }
        renderTray()
    }

    /// The Mac monitor's `onInterruption` (87-91): output closed (done by the
    /// published authority), then the runtime fails open.
    ///
    /// Difference: an administrator window in front is not a lost session.
    /// The hook is healthy and the kernel refuses to start anything on its
    /// own, so the runtime stays ready (the tray says why) and only an open
    /// session is ended, softly, through an environment replacement with a new
    /// capability generation. A hard failure would leave the runtime
    /// unavailable, which only an explicit recovery can end.
    private func endSessionForBlockingContext() {
        guard let runtime else { return }
        if policy.protectedContext == .elevatedForegroundWindow {
            guard runtime.snapshot.phase == .previewing || runtime.snapshot.phase == .ready
            else { return }
            capabilityGeneration &+= 1
            if runtime.snapshot.phase == .previewing, let built = currentEnvironment() {
                _ = runtime.replaceEnvironment(built.environment)
            }
            return
        }
        _ = runtime.handleSafetyFailure(.systemSessionUnavailable)
    }

    /// The blocking context ended. A deliberate Pause stands.
    private func resumeAfterBlockingContext() {
        guard let runtime, !isTerminating, !userPaused else { return }
        switch runtime.snapshot.phase {
        case .unavailable:
            if automaticRecoveryFacts.permitsRecovery, attemptAutomaticListeningRecovery() { return }
            recovery?.trigger(.sessionResumed)
        case .ready:
            // Planned effects from before the interruption must not complete
            // after it: a new capability generation makes them stale.
            capabilityGeneration &+= 1
            replaceEnvironmentIfOperationallyReady()
            if !hookRunning, runtime.snapshot.phase == .ready,
               let built = currentEnvironment() {
                startHookIfReady(capability: built.environment.capability)
            }
        default:
            break
        }
    }

    // MARK: Displays

    /// Mac `displayConfigurationChanged` (1960-1964) followed by the desktop
    /// context coordinator's `invalidateDesktopContext` (MacDesktopContext
    /// ChangeMonitor 90-94): both generations rise, then the environment is
    /// replaced if Windows allows output.
    /// Not yet on Windows: a virtual-desktop switch also raises the desktop
    /// context generation on the Mac (active Space).
    public func displaysChanged() {
        guard started, !isTerminating else { return }
        displayGeneration &+= 1
        desktopContextGeneration &+= 1
        replaceEnvironmentIfOperationallyReady()
    }

    /// Mac `accessibilityAppearanceChanged` (1966-1977).
    public func systemAppearanceChanged() {
        guard started, !isTerminating else { return }
        guard services.systemAppearance() != lastSystemAppearance else { return }
        let next = themeGeneration.addingReportingOverflow(1)
        guard !next.overflow else { return }
        themeGeneration = next.partialValue
        replaceEnvironmentIfOperationallyReady()
    }

    /// A key label just changed. Never leave an old hint pointing at a
    /// different letter. An actual drag still needs its release.
    public func keyboardLegendChanged() {
        guard started, !isTerminating else { return }
        runtime?.relinquishUncommittedTargeting()
    }

    // MARK: Configuration

    /// A directory-change fact from the watcher (already on the UI thread).
    /// Returns when to call `poll(at:)`, as an absolute time on the one clock.
    @discardableResult
    public func configurationDirectoryChanged(at now: UInt64) -> UInt64? {
        debouncer.directoryChanged(at: now)
        return debouncer.nextDeadline
    }

    /// Called by the caller's timer. Returns the next time to poll, if a later
    /// change is still settling.
    @discardableResult
    public func poll(at now: UInt64) -> UInt64? {
        if debouncer.poll(at: now) { reloadConfiguration() }
        return debouncer.nextDeadline
    }

    /// Core retires the old selection before the new preferences take effect.
    public func setSelectionGuidanceMode(_ mode: SelectionGuidanceMode, automaticMove: Bool) {
        runtime?.setSelectionGuidanceMode(mode)
        runtime?.setGuidedAutomaticMove(automaticMove)
    }

    /// Reads the file now (tray "Reload configuration" and the debounced poll).
    public func reloadConfiguration() {
        guard started, !isTerminating, let loader else { return }
        guard case .running(let loaded) = loader.load() else {
            configurationProblem = "Arpino's built-in settings are damaged. Reinstall Arpino."
            renderTray()
            return
        }
        // A rejected or unreadable file keeps what is running; the loader's
        // fallback is never adopted on a reload, because it may be older.
        if let problem = loaded.problem {
            configurationProblem = Self.problemLine(problem, source: loaded.source)
            pendingConfiguration = nil
            renderTray()
            return
        }
        persistLastKnownGood(loaded)
        if loaded.configuration.canonicalJSON() == accepted?.canonicalJSON() {
            configurationProblem = nil
            pendingConfiguration = nil
            renderTray()
            return
        }
        pendingConfiguration = loaded.configuration
        adoptPendingConfigurationIfIdle()
    }

    /// Mac `adoptPendingAppearanceIfIdle` (1409-1473): `adoptEnvironmentIfIdle`
    /// never interrupts a session. A rejection keeps the candidate until the
    /// next idle status.
    private func adoptPendingConfigurationIfIdle() {
        guard let candidate = pendingConfiguration, let runtime, !isTerminating else { return }
        let nextConfiguration = configurationGeneration.addingReportingOverflow(1)
        let nextTheme = themeGeneration.addingReportingOverflow(1)
        guard !nextConfiguration.overflow, !nextTheme.overflow else { return }
        guard let built = build(
            configuration: candidate,
            configurationGeneration: nextConfiguration.partialValue,
            themeGeneration: nextTheme.partialValue,
            publishingAuthority: false)
        else {
            // `build` named the projection; the running configuration stays.
            pendingConfiguration = nil
            renderTray()
            return
        }
        switch runtime.adoptEnvironmentIfIdle(built.environment) {
        case .adopted:
            accepted = candidate
            freeShortcutConflict = built.freeShortcutConflicts
            // The Linux tray also supplies the Getting Started shortcut labels.
            if services.configurationProfile == .linux { lastRenderedTray = nil }
            pendingConfiguration = nil
            configurationGeneration = nextConfiguration.partialValue
            themeGeneration = nextTheme.partialValue
            configurationProblem = nil
            switch runtime.snapshot.phase {
            case .ready: lastStatus = .previewReady
            case .paused: lastStatus = .paused
            default: break
            }
            renderTray()
        case .rejected(let reason):
            switch reason {
            case .previewing, .interactiveSettings, .unavailable, .environmentUnavailable:
                break // kept; tried again at the next idle status
            case .stopped, .quitting, .nonAdvancingConfigurationGeneration:
                pendingConfiguration = nil
            }
        }
    }

    private func persistLastKnownGood(_ loaded: WindowsConfigurationLoadOutcome) {
        guard let instruction = loaded.persistLastKnownGood, let loader else { return }
        // The folder watcher sees this write as another change, so writing the
        // same content again on every reload would reload forever.
        guard instruction.data != lastPersistedKnownGood else { return }
        // A failed copy only means the next bad file falls back further.
        if (try? loader.persist(instruction)) != nil {
            lastPersistedKnownGood = instruction.data
        }
    }

    static func problemLine(
        _ problem: WindowsConfigurationProblem, source: WindowsConfigurationSource
    ) -> String {
        let outcome = source == .packagedDefault
            ? "Arpino is using its built-in settings."
            : "Arpino kept your previous settings."
        switch problem {
        case .tooLarge: return "The settings file is too large. \(outcome)"
        case .reparsePoint: return "The settings file is a link, which Arpino does not follow. \(outcome)"
        case .unreadable: return "Arpino could not read the settings file. \(outcome)"
        case .rejected: return "The settings file has a mistake. \(outcome)"
        }
    }

    // MARK: Tray commands (UI thread)

    public func handle(trayCommand: WindowsTrayItemID) {
        switch trayCommand {
        case .pauseOrResume: togglePause()
        case .emergencyRelease: emergencyReleaseAndPause()
        case .reloadConfiguration: reloadConfiguration()
        case .openConfigurationFolder:
            if let directory = paths?.directory { services.openFolder(directory) }
        case .quit: beginTermination()
        }
    }

    /// Mac `togglePause` (1682-1704).
    public func togglePause() {
        recovery?.cancel()
        guard started, !isTerminating, let runtime else { return }
        switch runtime.snapshot.phase.previewToggleAction {
        case .resumeOrRecheck:
            guard runtime.snapshot.phase != .stopped else { return }
            userPaused = false
            _ = performExplicitRecoveryAttempt()
        case .pauseAndStop:
            userPaused = true
            runtime.setPaused(true)
            // `stopAfterExplicitPracticePause` (MacActivationTap 458-465) stops
            // without disconnecting only for a paused Practice lesson; every
            // other pause is a plain `stop()`, which also clears the kernel's
            // held-key custody. There is no Practice on Windows.
            stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: nil)
        case .ignore:
            break
        }
        renderTray()
    }

    /// Mac `emergencyReleaseAndPause` (1706-1725).
    public func emergencyReleaseAndPause() {
        recovery?.cancel()
        guard started, !isTerminating, let runtime, runtime.snapshot.phase != .quitting else { return }
        userPaused = true
        revokePointerActions(emergency: true)
        let command = runtime.emergencyReleaseAndPause()
        kernel?.forceFailOpen()
        stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: command)
        if let built = currentEnvironment() {
            _ = runtime.replaceEnvironment(built.environment, emergencyReleaseCommand: command)
        }
        renderTray()
    }

    // MARK: Optional Free Mode shortcut (UI thread)

    private var freeShortcutStatus: WindowsFreeShortcutStatus {
        WindowsFreeShortcutStatus(
            enabled: directFreeMode && !freeShortcutConflict,
            canChange: !freeShortcutConflict && !editingSettings && !isTerminating && !userPaused &&
                hookRunning && runtime?.snapshot.phase == .ready,
            conflict: freeShortcutConflict)
    }

    public func setDirectFreeModeEnabled(_ enabled: Bool) -> Bool {
        guard freeShortcutStatus.canChange, runtime?.setDirectFreeModeEnabledIfIdle(enabled) == true else {
            return false
        }
        directFreeMode = enabled
        renderTray()
        return true
    }

    // MARK: Pointer Actions (opt-in hosts only, UI thread)

    private var canEnablePointerActions: Bool {
        actions.preference != nil && !actions.emergencyLocked && !actions.enabled &&
            started && !isTerminating && !userPaused && !editingSettings && hookRunning && hookInstalled &&
            policy.operationalAuthority.permitsPointerPosting && runtime?.snapshot.phase == .ready
    }

    /// A separate settings process can outlive Core's lease across a lock
    /// or sleep. Keep shortcut recording private through any such recovery.
    /// The UI calls this after acquiring the lease and after releasing it.
    public func setInteractiveSettingsOpen(_ open: Bool) {
        guard editingSettings != open, !isTerminating else { return }
        editingSettings = open
        if open {
            stopHookNow(disconnectingRuntime: false, emergencyReleaseCommand: nil)
        } else {
            adoptPendingConfigurationIfIdle()
            if !userPaused, runtime?.snapshot.phase == .ready, let built = currentEnvironment() {
                startHookIfReady(capability: built.environment.capability)
            }
        }
        renderTray()
    }

    /// Apply the new environment before letting any new pointer plan start.
    /// No key from a session that was a preview can confirm a real click.
    private func enablePointerActions() -> Bool {
        guard canEnablePointerActions, let runtime else { return false }
        actions.enabled = true
        capabilityGeneration &+= 1
        guard let built = currentEnvironment(), built.environment.capability.pointerEffects,
              runtime.replaceEnvironment(built.environment), runtime.snapshot.phase == .ready else {
            actions.enabled = false
            return false
        }
        box.setEffectsEnabled(true)
        return true
    }

    private func revokePointerActions(emergency: Bool = false) {
        guard actions.preference != nil else { return }
        if emergency {
            actions.emergencyLocked = true
            actions.restorePending = false
        }
        guard actions.enabled else { return }
        box.setEffectsEnabled(false)
        actions.enabled = false
        actions.restorePending = false
        capabilityGeneration &+= 1
    }

    public func setPointerActionsEnabled(_ enabled: Bool) {
        guard actions.preference != nil, started, !isTerminating, let runtime else { return }
        defer { renderTray() }
        if enabled {
            guard enablePointerActions() else { return }
        } else if actions.enabled {
            revokePointerActions()
            // End the native write epoch as well. A press that was already
            // planned cannot get through a later off/on cycle.
            let listening = hookRunning
            if listening { stopHookNow(disconnectingRuntime: false, emergencyReleaseCommand: nil) }
            if let built = currentEnvironment(), runtime.replaceEnvironment(built.environment), listening {
                startHookIfReady(capability: built.environment.capability)
            }
        }
        actions.save(enabled)
    }

    // MARK: Explicit and automatic recovery

    private var automaticRecoveryFacts: WindowsAutomaticListeningRecoveryFacts {
        WindowsAutomaticListeningRecoveryFacts(
            userPauseRequested: userPaused,
            terminationStarted: isTerminating,
            runtimePhase: runtime?.snapshot.phase,
            lastUnavailableReason: lastRuntimeUnavailableReason,
            pointerCleanupLedgerIsEmpty: kernel?.pointerButtonCleanupLedgerIsEmpty ?? false,
            heartbeatWatchdogTripped: kernel?.runtimeHeartbeatWatchdogIsTripped() ?? true,
            operationalAuthorityIsReady: policy.operationalAuthority.runtimeSafetyFailure == nil)
    }

    /// Mac `attemptAutomaticListeningRecovery` (2001-2005).
    private func attemptAutomaticListeningRecovery() -> Bool {
        defer { renderTray() }
        guard performExplicitRecoveryAttempt() != nil else { return false }
        return runtime?.snapshot.phase == .ready
    }

    /// Mac `performExplicitRecoveryAttempt` (2007-2036). The Mac runs it
    /// inside the lifecycle monitor's session gate; here the gate is "Windows
    /// is not showing the lock screen or a security prompt".
    private func performExplicitRecoveryAttempt() -> RuntimeExplicitRecoveryToken? {
        guard !isTerminating, let runtime else { return nil }
        switch policy.protectedContext {
        case .sessionLocked?, .secureDesktop?: return nil
        default: break
        }
        stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: nil)
        guard let token = runtime.issueExplicitRecoveryToken() else { return nil }
        refreshCapabilitiesAndRestart(explicitRecoveryToken: token)
        return token
    }

    /// Mac `refreshCapabilitiesAndRestart` + `applyCachedAuthorityChange`
    /// (2038-2085).
    private func refreshCapabilitiesAndRestart(explicitRecoveryToken: RuntimeExplicitRecoveryToken) {
        guard let runtime, !isTerminating, runtime.snapshot.phase != .stopped else { return }
        capabilityGeneration &+= 1
        // Authority is read once. A failure while the person asked for
        // recovery keeps the runtime failed open, as on the Mac.
        guard policy.operationalAuthority.runtimeSafetyFailure == nil else { return }
        guard let built = currentEnvironment() else { return }
        let applied = runtime.replaceEnvironment(
            built.environment, explicitRecoveryToken: explicitRecoveryToken)
        guard applied else { return }
        if built.environment.capability.previewAvailable { runtime.setPaused(false) }
        if built.environment.capability.previewAvailable, runtime.snapshot.phase == .ready {
            _ = startHookNow()
        }
    }

    // MARK: Quit

    /// Mac termination (`quitApplication` 2098-2103, `MacApplicationTerminationCoordinator`
    /// via `prepareRuntime` 791-804): stop the hook first, then the runtime
    /// releases what it holds and hides the overlays, and only then the
    /// process exits. If a button cannot be confirmed released the process
    /// stays, as the Mac's termination reply refuses.
    public func beginTermination() {
        guard !terminationInFlight else { return }
        terminationInFlight = true
        isTerminating = true
        recovery?.cancel()
        lastStatus = .quitting
        _ = policy.handle(.endSession)
        // Close output first. Refreshing the kernel can queue button cleanup
        // immediately, so stop the input hook before that notification or any
        // tray work. The hook's own disconnect can already release the drag.
        publishOperationalAuthority {
            stopHookNow(disconnectingRuntime: true, emergencyReleaseCommand: nil)
        }
        watchdog?.stop()
        renderTray()
        guard let runtime else {
            terminationInFlight = false
            services.quitProcess(0)
            return
        }
        let services = self.services
        runtime.prepareForTermination { [weak self] result in
            guard let self else { return }
            _ = services.onUIThread { self.terminationFinished(result) }
        }
    }

    private func terminationFinished(_ result: SafetyKernelShutdownResult) {
        terminationInFlight = false
        switch result {
        case .safeToTerminate:
            services.quitProcess(0)
        case .unsafeToTerminate:
            lastStatus = .unavailable(.pointerReleaseUnconfirmed)
            renderTray()
        }
    }

    /// For the end of the message loop: whatever happened, the hook is gone.
    ///
    /// When the loop ended without a normal quit (nobody ran `beginTermination`),
    /// a held button would otherwise stay down: the kernel releases on its own
    /// queue and the process is about to exit. With `waitingForReleaseUpTo` set
    /// this runs the runtime's termination and waits, bounded, for the release
    /// to finish. The completion arrives on Core's own queue, not the UI thread
    /// (which is no longer running), so waiting here cannot deadlock.
    public func ensureHookStopped(waitingForReleaseUpTo timeout: TimeInterval = 0) {
        services.stopHook(true, nil)
        hookRunning = false
        watchdog?.stop()
        guard timeout > 0, let runtime, !isTerminating else { return }
        isTerminating = true
        terminationInFlight = true
        _ = policy.handle(.endSession)
        publishOperationalAuthority()
        let finished = DispatchSemaphore(value: 0)
        runtime.prepareForTermination { _ in finished.signal() }
        _ = finished.wait(timeout: .now() + timeout)
    }
}
