import ArpinoCore
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// The keyboard and pointer workers read an immutable snapshot, never the UI
/// thread's mutable assembly. Closing permission comes before any slow work.
private final class LinuxRuntimePermission: @unchecked Sendable {
    private let lock = NSLock()
    private var available = false
    private var output: LinuxPointerPermission?
    var canListen: Bool { lock.withLock { available } }
    var pointer: LinuxPointerPermission? { lock.withLock { output } }
    func publish(listen: Bool, pointer: LinuxPointerPermission? = nil) {
        lock.withLock { available = listen; output = listen ? pointer : nil }
    }
}

public struct LinuxGuideKeys: Equatable, Sendable {
    public let display: String
    public let quick: String
    public let click: String
}

public final class LinuxAppAssembly: @unchecked Sendable {
    private let services: WindowsAppServices
    private let targets: LinuxCoreTargets
    private let draw: LinuxCoreOverlay.Draw?
    private let shown: @Sendable (ArpinoCore.OverlayFrame?) -> Void
    private let connect: @Sendable (LinuxCoreInput, @escaping @Sendable () -> MerisiCore.DesktopPoint?) -> Void
    private let showGuidance: @Sendable (LinuxGuidanceSettings) -> Void
    private let permission = LinuxRuntimePermission()
    private let keys = LinuxPressedKeys()
    private let frontApps: LinuxFrontAppChanges
    private var policy = WindowsLifecyclePolicy()
    private var actions: WindowsPointerActionsChoice
    private var profile: LinuxProfile = .standard
    private var store: LinuxProfileStore?
    private var lastRead: Data?
    private var pending: (profile: LinuxProfile, bytes: Data?)?
    private var problem: String?
    private var directFree: Bool
    private var guidanceOverride: LinuxGuidanceSettings?
    private var debouncer = WindowsConfigurationReloadDebouncer()
    private var configuration: UInt64 = 1
    private var display: UInt64 = 1
    private var capability: UInt64 = 1
    private var theme: UInt64 = 1
    private var monitors: [WindowsMonitorRecord] = []
    private var hookRunning = false
    private var hookFailed = false
    private var userPaused = false
    private var editing = false
    private var awaitingRelease = false
    private var releaseGeneration: UInt64 = 0
    private var terminating = false
    private var slow = WindowsSlowDecisionPolicy()
    private var overlay: LinuxCoreOverlay?
    private let configureLoupe: @Sendable (Double?, Bool) -> Void
    private let closingNotice: @Sendable (String?) -> Void
    private var previousTray: WindowsTrayModel?
    private var kernel: ArpinoCore.SafetyKernel?
    private var input: LinuxCoreInput?
    private var runtime: ArpinoCore.AppRuntime? { input?.runtime }
    private var watchdog: WindowsRuntimeSafetyWatchdog?
    private var recovery: WindowsAutomaticListeningRecoveryCoordinator?
    private let closed = DispatchGroup()

    public init(
        services: WindowsAppServices, targets: LinuxCoreTargets,
        focusTarget: @escaping @Sendable (WindowsPhysicalPixel) -> Int32? = { _ in nil },
        draw: LinuxCoreOverlay.Draw? = nil,
        shown: @escaping @Sendable (ArpinoCore.OverlayFrame?) -> Void = { _ in },
        configureLoupe: @escaping @Sendable (Double?, Bool) -> Void = { _, _ in },
        closingNotice: @escaping @Sendable (String?) -> Void = { _ in },
        guidance: @escaping @Sendable (LinuxGuidanceSettings) -> Void = { _ in },
        connect: @escaping @Sendable (LinuxCoreInput, @escaping @Sendable () -> MerisiCore.DesktopPoint?) -> Void
    ) {
        self.services = services
        frontApps = LinuxFrontAppChanges(now: services.nowNanoseconds, target: focusTarget)
        self.targets = targets
        self.draw = draw
        self.shown = shown
        self.connect = connect
        self.showGuidance = guidance
        self.closingNotice = closingNotice
        self.configureLoupe = configureLoupe
        self.actions = WindowsPointerActionsChoice(services.pointerActions)
        self.directFree = services.directFreeModeEnabled
    }

    public var configurationDirectory: String? { store?.paths.directory }
    public var pauseShortcut: InputChord? { profile.settings.runtime.pauseShortcut.host }
    private func shortcutLabel(_ shortcut: ArpinoCore.ActivationShortcut?, instruction: Bool) -> String {
        guard let shortcut else { return "No shortcut" }
        switch shortcut {
        case .tap(let tap):
            let name = LinuxCoreDrawList.linuxWords(tap.modifier.name)
            return (tap.tap == .singleTap ? "Tap " : "Double-tap ") + name
        case .press(let chord):
            return (instruction ? "Press and release " : "") + LinuxCoreDrawList.linuxWords(chord.label)
        }
    }

    public var configuredFreeShortcut: String? {
        profile.settings.runtime.shortcuts.freeMode.map { shortcutLabel($0, instruction: false) }
    }

    public var guideBindings: LinuxGuideKeys? {
        guard input != nil else { return nil }
        let keys = profile.settings.runtime
        return LinuxGuideKeys(display: shortcutLabel(keys.shortcuts.grid, instruction: true),
                              quick: shortcutLabel(keys.shortcuts.quickMode, instruction: true),
                              click: LinuxCoreDrawList.linuxWords(keys.actionKeys.name(of: .click)))
    }

    public var diagnostics: WindowsAssemblyDiagnostics {
        .init(configurationGeneration: configuration, displayGeneration: display, desktopContextGeneration: 1,
              capabilityGeneration: capability, themeGeneration: theme, runtimePhase: runtime?.snapshot.phase.host,
              userPaused: userPaused, hookInstalled: hookRunning, slowDecisionCount: slow.recordedCount)
    }

    public func start() {
        guard input == nil, !terminating else { return }
        let services = self.services, permission = self.permission, keys = self.keys
        let targets = self.targets
        guard let packaged = services.packagedDefault(),
              (try? LinuxProfile(packaged, legacyDefault: packaged)) != nil else {
            services.quitProcess(1)
            return
        }
        store = try? LinuxProfileStore(root: services.appDataDirectory(), legacyDefault: packaged)
        do {
            guard let store else { throw LinuxSettingsError.unreadable }
            lastRead = try store.read()
            profile = try store.decode(lastRead)
            if let lastRead { store.remember(lastRead) }
        } catch {
            profile = store?.fallback() ?? .standard
            problem = warning(error)
            actions.enabled = false
            actions.restorePending = false
        }
        monitors = services.monitors()
        permission.publish(listen: available)
        let device = services.pointerDevice
        let location: @Sendable () -> ArpinoCore.DesktopPoint? = {
            guard let pixel = device.cursorPixel() else { return nil }
            return LinuxCoreGeometry.cursorPoint(pixel, in: services.monitors())
        }
        let output = LinuxCorePointer(device: device, authority: { permission.pointer }, frontApps: frontApps,
                                      modifiersAgree: { keys.matches($0) }, now: services.nowNanoseconds)
        let kernel = ArpinoCore.SafetyKernel(
            monotonicNowNanoseconds: services.nowNanoseconds, pointerEffectOutput: output,
            hasPermission: { permission.canListen },
            heartbeatTimeoutNanoseconds: RuntimeHeartbeatWatchdogTiming.production.timeoutNanoseconds)
        self.kernel = kernel
        kernel.setKeyStateProbe { keys.isDown($0) }
        let pace = WindowsSafetyPace()
        kernel.setRuntimeHeartbeatExposureObserver { pace.set($0) }
        let overlay = LinuxCoreOverlay(surfaces: services.overlaySurfaces, draw: draw, shown: shown)
        self.overlay = overlay
        let runtime = ArpinoCore.AppRuntime(
            safetyKernel: kernel, overlayPresenter: overlay,
            statusHandler: { [weak self] status in
                guard let self else { return }
                _ = services.onUIThread { self.statusChanged(status) }
            }, guidedTargetProvider: targets, quickModeProvider: targets, frontWindowProvider: targets,
            pointerLocation: location)
        let input = LinuxCoreInput(runtime: runtime, keys: keys, isFindingWindow: { targets.isObserving })
        self.input = input
        let first = environment()
        input.update(first.settings.shortcuts)
        runtime.start(environment: first)
        connect(input) { location()?.host }

        let enqueue: @Sendable (@escaping @Sendable () -> Void) -> Void = { work in _ = services.onUIThread(work) }
        let watchdog = WindowsRuntimeSafetyWatchdog(
            renew: { runtime.renewSafetyHeartbeat() },
            tripped: { kernel.runtimeHeartbeatWatchdogTick() == .tripped },
            deliver: { runtime.runtimeHeartbeatWatchdogDidTrip() },
            scheduler: services.watchdogScheduler ?? DispatchWindowsRuntimeSafetyWatchdogScheduler(enqueueMain: enqueue),
            enqueueMain: enqueue, onTripped: {
                permission.publish(listen: false)
                services.watchdogTripped()
            }, pace: pace)
        self.watchdog = watchdog
        guard watchdog.start() else { permission.publish(listen: false); services.quitProcess(1); return }
        recovery = WindowsAutomaticListeningRecoveryCoordinator(
            nowSeconds: { Double(services.nowNanoseconds()) / 1e9 },
            schedule: { seconds, work in services.schedule(UInt64(seconds * 1e9), work) },
            facts: { [weak self] in
                self?.recoveryFacts ?? .init(userPauseRequested: true, terminationStarted: true, runtimePhase: nil,
                    lastUnavailableReason: nil, pointerCleanupLedgerIsEmpty: false, heartbeatWatchdogTripped: true,
                    operationalAuthorityIsReady: false)
            }, attempt: { [weak self] in self?.recover() == true })
        startListening()
        render()
    }

    private var available: Bool { policy.operationalAuthority.runtimeSafetyFailure == nil && !terminating }

    private var guidance: LinuxGuidanceSettings {
        let keys = profile.settings.runtime
        return guidanceOverride ?? LinuxGuidanceSettings(enabled: keys.isGuided, automaticMove: keys.movesToOnlyControl)
    }

    private var freeConflict: Bool {
        let runtime = profile.settings.runtime, key = ArpinoCore.KeyChord(IdleInputPolicy.freeShortcut)
        return runtime.shortcuts.freeMode != nil || runtime.shortcuts.mode(for: .press(key)) != nil ||
            runtime.pauseShortcut == key
    }

    private func environment() -> ArpinoCore.RuntimeEnvironment {
        let appearance = services.systemAppearance()
        var values: [SettingsPlace: JSONValue] = [:]
        if directFree && !freeConflict { values["shortcuts.freeMode"] = "control+shift+M" }
        if let guidanceOverride {
            values["controls.guided"] = .boolean(guidanceOverride.enabled)
            values["controls.moveToOnlyControl"] = .boolean(guidanceOverride.automaticMove)
        }
        let settings = (try? profile.document.changed(by: .values(values)))?.settings ?? profile.settings
        return .init(
            configurationGeneration: configuration, displaySnapshot: LinuxCoreGeometry.displays(monitors, generation: display),
            capability: .init(generation: capability, hasPermission: available, clicksAreOn: actions.enabled),
            theme: .init(settings.appearance, macOS: .init(highContrast: appearance.highContrast,
                 reduceTransparency: appearance.reduceTransparency, reduceMotion: appearance.reduceMotion)),
            settings: settings.runtime)
    }

    private func publish() {
        let canPost = available && hookRunning && actions.enabled && !userPaused && !editing &&
            !actions.emergencyLocked && !awaitingRelease
        permission.publish(listen: available, pointer: canPost ? LinuxPointerPermission(
            configuration: configuration, display: display, capability: capability, monitors: monitors) : nil)
    }

    @discardableResult
    private func replace(recovering: Bool = false) -> Bool {
        guard let input, !terminating else { return false }
        permission.publish(listen: available)
        let next = environment()
        let token = recovering ? input.runtime.issueExplicitRecoveryToken() : nil
        let result = input.runtime.replaceEnvironment(next, explicitRecoveryToken: token)
        input.update(next.settings.shortcuts)
        publish()
        services.setHookProbing(input.isOpen)
        return result
    }

    // MARK: - Listener, session changes, and recovery

    private func startListening() {
        guard available, !userPaused, !editing, !hookRunning, runtime?.snapshot.phase == .ready else { return }
        hookRunning = services.startHook()
        hookFailed = !hookRunning
        if !hookRunning { _ = runtime?.inputStreamDisconnected() }
        publish()
    }

    private func stopListening() {
        let running = hookRunning
        hookRunning = false
        publish()
        if running { services.stopHook(false, nil) }
    }

    private var recoveryFacts: WindowsAutomaticListeningRecoveryFacts {
        let condition = runtime?.condition
        return .init(userPauseRequested: userPaused || editing, terminationStarted: terminating,
                     runtimePhase: condition?.phase.host, lastUnavailableReason: condition?.failure?.host,
                     pointerCleanupLedgerIsEmpty: condition?.releaseIsUnconfirmed == false,
                     heartbeatWatchdogTripped: condition?.failure == .runtimeHeartbeatStalled,
                     operationalAuthorityIsReady: available)
    }

    @discardableResult
    private func recover() -> Bool {
        guard let runtime, available, !userPaused, !editing else { return false }
        capability &+= 1
        let current = services.monitors()
        if current != monitors { monitors = current; display &+= 1 }
        _ = replace(recovering: true)
        runtime.setPaused(false)
        startListening()
        render()
        return hookRunning && runtime.snapshot.phase == .ready
    }

    public func hookStatusChanged(_ status: WindowsHookStatus) {
        guard input != nil, !terminating else { return }
        switch status {
        case .running:
            // startHook reports success synchronously. A queued running or
            // stopped notification from an older connection cannot undo it.
            if hookRunning { hookFailed = false }
        case .stopped: break
        case .slowDecision(let nanoseconds):
            guard slow.record(durationNanoseconds: nanoseconds, at: services.nowNanoseconds()) == .stopHook else { return }
            stopListening()
            lostHook()
        case .lost, .lostAndReinstalled, .failedToInstall:
            lostHook()
        }
        render()
    }

    private func lostHook() {
        hookRunning = false
        hookFailed = true
        publish()
        if available, !userPaused, !editing, let runtime, [.ready, .modeOpen].contains(runtime.snapshot.phase) {
            _ = runtime.inputStreamDisconnected()
        }
        revokeAfterFault()
        guard available && !userPaused && !editing else { return }
        recovery?.trigger(.hookFailed)
    }

    /// Recovery of an input device must never grant a second opt-in. Keep
    /// the saved preference for launch, and allow a fresh choice in the tray.
    private func revokeAfterFault() {
        guard actions.enabled else { return }
        actions.enabled = false
        actions.restorePending = false
        capability &+= 1
        publish()
        replace()
    }

    private func statusChanged(_ status: ArpinoCore.RuntimeStatus) {
        guard !terminating, let input else { return }
        let condition = input.runtime.condition
        if case .modeClosed(let reason) = status, condition.status == status, condition.phase == .ready,
           !editing, !userPaused, available {
            closingNotice(reason.linuxNotice)
            if let pixel = services.pointerDevice.cursorPixel() {
                overlay?.showNotice(reason.linuxNotice, near: pixel, theme: environment().theme, schedule: services.schedule)
            }
        } else if status != .ready {
            closingNotice(nil)
            overlay?.dismissNotice()
        }
        let wasWaiting = awaitingRelease
        awaitingRelease = condition.releaseIsUnconfirmed
        if condition.failure == .tapFailure || condition.failure == .runtimeHeartbeatStalled {
            revokeAfterFault()
        }
        if condition.failure == .runtimeHeartbeatStalled {
            recovery?.cancel()
            stopListening()
        }
        if awaitingRelease != wasWaiting {
            releaseGeneration &+= 1
            publish()
            if awaitingRelease {
                // Escape can report the outstanding button while its normal
                // release is still on the cleanup queue. Keep key custody
                // through the matching key-up, with all new output barred.
                let generation = releaseGeneration
                services.schedule(RuntimeHeartbeatWatchdogTiming.production.timeoutNanoseconds) { [weak self] in
                    self?.checkOutstandingRelease(generation)
                }
            } else {
                resumeAfterInterruption()
            }
        }
        services.setHookProbing(input.isOpen)
        if condition.phase != .modeOpen { adoptPending() }
        // A fast release may settle before the UI thread sees its warning.
        // Disabling Pointer Actions stopped the input thread in the meantime.
        // Reconcile with the live phase even if no warning was delivered.
        if condition.phase == .ready { startListening() }
        render()
    }

    private func checkOutstandingRelease(_ generation: UInt64) {
        guard !terminating, awaitingRelease, generation == releaseGeneration,
              runtime?.condition.releaseIsUnconfirmed == true else { return }
        // The normal release did not settle. Removing the virtual devices
        // releases held buttons. Replacing the environment requests a retry
        // so the kernel can confirm that release before we listen again.
        recovery?.cancel()
        stopListening()
        if actions.enabled { revokeAfterFault() } else { replace() }
        render()
    }

    private func resumeAfterInterruption() {
        guard available, !userPaused, !editing, let condition = runtime?.condition,
              !condition.releaseIsUnconfirmed else { return }
        switch condition.failure {
        case .systemSessionUnavailable, .noPermission, .noDisplay:
            // A locked launch reports no permission until the session is usable.
            if !recover() { recovery?.trigger(.sessionResumed) }
        case .tapFailure:
            recovery?.trigger(.blockerCleared)
        case nil:
            startListening()
        case .permissionLost, .pointerReleaseUnconfirmed, .runtimeHeartbeatStalled:
            break
        }
    }

    public func handle(systemEvent: WindowsSystemEvent) {
        let operations = policy.handle(systemEvent)
        permission.publish(listen: available)
        guard !terminating else { return }
        var refreshed = false
        for operation in operations {
            switch operation {
            case .prepareForTermination: beginTermination()
            case .closeOutputAndEndSession:
                recovery?.cancel()
                if !userPaused { _ = runtime?.handleSafetyFailure(.systemSessionUnavailable) }
            case .stopHook: stopListening()
            case .resynchronizeModifiers:
                if hookRunning { services.resynchronizeHookModifiers() }
            case .startHook, .replaceEnvironment:
                guard !refreshed, available, !userPaused, !editing, input != nil else { continue }
                refreshed = true
                resumeAfterInterruption()
            case .refreshTray: break
            }
        }
        publish()
        render()
    }

    public func displaysChanged() {
        guard let runtime, !terminating else { return }
        display &+= 1
        monitors = services.monitors()
        let recovering = available && !userPaused && !editing && runtime.condition.failure == .noDisplay
        _ = replace(recovering: recovering)
        if runtime.snapshot.phase == .unavailable { stopListening() }
        else { startListening() }
        render()
    }

    /// KWin reports zero unless the new window was the intended target.
    public func frontAppChanged(target: Int32) {
        guard !terminating, !frontApps.isOwn(target) else { return }
        runtime?.applicationFocusChanged()
    }

    public func systemAppearanceChanged() {
        guard input != nil, !terminating else { return }
        theme &+= 1
        replace()
    }

    public func keyboardLegendChanged() {
        guard input != nil, !terminating else { return }
        services.resynchronizeHookModifiers()
        replace()
        render()
    }

    // MARK: - Configuration

    private func warning(_ error: Error) -> String {
        let reason = LinuxProfile.explanation(error).split(separator: "\n").first.map(String.init) ?? "Check the file."
        return "Check configuration. " + String(reason.prefix(190))
    }

    public func configurationDirectoryChanged(at now: UInt64) -> UInt64? {
        debouncer.directoryChanged(at: now)
        return debouncer.nextDeadline
    }

    @discardableResult public func poll(at now: UInt64) -> UInt64? {
        if debouncer.poll(at: now) { reloadConfiguration() }
        return debouncer.nextDeadline
    }

    public func reloadConfiguration() {
        guard let store, !terminating else { return }
        do {
            let bytes = try store.read()
            let candidate = try store.decode(bytes)
            problem = nil
            if bytes != lastRead || candidate.settings != profile.settings {
                pending = (candidate, bytes)
                adoptPending()
            } else {
                pending = nil
            }
        } catch {
            pending = nil
            problem = warning(error)
        }
        render()
    }

    private func adoptPending() {
        guard let input, let pending, !input.isOpen, !editing else { return }
        let old = profile, previous = guidanceOverride
        profile = pending.profile
        guidanceOverride = nil
        configuration &+= 1
        let next = environment()
        guard input.runtime.adoptEnvironmentIfIdle(next) else {
            profile = old
            configuration &-= 1
            guidanceOverride = previous
            return
        }
        input.update(next.settings.shortcuts)
        publish()
        services.resynchronizeHookModifiers()
        self.pending = nil
        lastRead = pending.bytes
        if let bytes = pending.bytes { store?.remember(bytes) }
    }

    public func setSelectionGuidanceMode(_ mode: SelectionGuidanceMode, automaticMove: Bool) {
        let choice = LinuxGuidanceSettings(enabled: mode == .guided, automaticMove: automaticMove)
        guard input != nil, !terminating, guidance != choice else { return }
        guidanceOverride = choice
        configuration &+= 1
        replace()
        render()
    }

    public func saveGuidanceChoice(_ choice: LinuxGuidanceSettings) -> Bool {
        guard let store else { return false }
        if profile.isLegacy { return choice.save(root: services.appDataDirectory()) }
        do {
            let next = try profile.document.changed(by: .values([
                "controls.guided": .boolean(choice.enabled), "controls.moveToOnlyControl": .boolean(choice.automaticMove)
            ]))
            try store.save(next, replacing: lastRead)
            reloadConfiguration()
            return true
        } catch { return false }
    }

    public func setInteractiveSettingsOpen(_ open: Bool) {
        guard editing != open, !terminating else { return }
        editing = open
        if open {
            overlay?.dismissNotice()
            recovery?.cancel()
            stopListening()
        } else {
            adoptPending()
            resumeAfterInterruption()
        }
        render()
    }

    private var freeStatus: WindowsFreeShortcutStatus {
        let conflicts = freeConflict
        return .init(enabled: directFree && !conflicts,
                     canChange: !conflicts && !editing && !userPaused && !terminating && hookRunning &&
                        runtime?.snapshot.phase == .ready && input?.isOpen == false, conflict: conflicts)
    }

    public func setDirectFreeModeEnabled(_ enabled: Bool) -> Bool {
        guard freeStatus.canChange, let input else { return false }
        let old = directFree
        directFree = enabled
        configuration &+= 1
        let next = environment()
        guard (next.settings.shortcuts.freeMode != nil) == enabled, input.runtime.adoptEnvironmentIfIdle(next) else {
            directFree = old
            configuration &-= 1
            return false
        }
        input.update(next.settings.shortcuts)
        services.resynchronizeHookModifiers()
        publish()
        render()
        return true
    }

    // MARK: - Pointer Actions and the tray

    private var canEnable: Bool {
        available && hookRunning && !userPaused && !editing && !actions.emergencyLocked && !actions.enabled &&
            problem == nil && runtime?.snapshot.phase == .ready && input?.isOpen == false &&
            runtime?.condition.releaseIsUnconfirmed == false
    }

    private func enable() -> Bool {
        guard canEnable else { return false }
        actions.enabled = true
        capability &+= 1
        guard replace(), runtime?.snapshot.phase == .ready else {
            actions.enabled = false
            publish()
            return false
        }
        return true
    }

    public func setPointerActionsEnabled(_ enabled: Bool) {
        guard input != nil, !terminating, actions.preference != nil else { return }
        defer { render() }
        if enabled {
            guard enable() else { return }
        } else if actions.enabled {
            actions.enabled = false
            capability &+= 1
            stopListening()
            replace()
            startListening()
        }
        actions.save(enabled)
    }

    public func handle(trayCommand: WindowsTrayItemID) {
        switch trayCommand {
        case .pauseOrResume: togglePause()
        case .emergencyRelease: emergencyReleaseAndPause()
        case .reloadConfiguration: reloadConfiguration()
        case .openConfigurationFolder:
            if let directory = configurationDirectory { services.openFolder(directory) }
        case .quit: beginTermination()
        }
    }

    public func togglePause() {
        guard let runtime, !terminating, !editing else { return }
        recovery?.cancel()
        if userPaused || [.paused, .unavailable].contains(runtime.snapshot.phase) {
            userPaused = false
            recover()
        } else {
            userPaused = true
            publish()
            runtime.setPaused(true)
            stopListening()
        }
        render()
    }

    public func emergencyReleaseAndPause() {
        guard let runtime, !terminating else { return }
        recovery?.cancel()
        userPaused = true
        actions.enabled = false
        actions.restorePending = false
        actions.emergencyLocked = true
        capability &+= 1
        publish()
        runtime.setPaused(true)
        kernel?.forceFailOpen()
        stopListening()
        replace()
        render()
    }

    private func render() {
        guard let runtime else { return }
        if actions.restorePending, canEnable {
            actions.restorePending = false
            _ = enable()
        }
        let listening = hookRunning && !userPaused && !editing && available
        let loupe = profile.settings.loupe
        configureLoupe(loupe.isOn ? loupe.magnification : nil, listening)
        actions.present(canEnable: canEnable, listening: listening)
        services.showFreeShortcut?(freeStatus)
        showGuidance(guidance)
        let facts = WindowsHostFacts(hookInstalled: !hookFailed, protectedContext: policy.protectedContext,
                                     configurationProblem: problem, userPaused: userPaused)
        let status: MerisiCore.RuntimeStatus = userPaused ? .paused : runtime.condition.status.host
        let model = WindowsTrayModel.make(status: status, facts: facts, wording: services.trayWording)
        if previousTray != model { previousTray = model; services.renderTray(model) }
    }

    public func beginTermination() {
        guard !terminating else { return }
        terminating = true
        configureLoupe(nil, false)
        overlay?.dismissNotice()
        recovery?.cancel()
        permission.publish(listen: false)
        stopListening()
        watchdog?.stop()
        guard let runtime else { services.quitProcess(0); return }
        closed.enter()
        let services = self.services, closed = self.closed
        runtime.prepareForTermination { [weak self] result in
            closed.leave()
            _ = services.onUIThread { [weak self] in
                if result == .safeToTerminate { services.quitProcess(0) }
                else { self?.render() }
            }
        }
    }

    public func ensureHookStopped(waitingForReleaseUpTo timeout: TimeInterval = 0) {
        if !terminating { beginTermination() }
        if timeout > 0 { _ = closed.wait(timeout: .now() + timeout) }
    }
}

private extension ArpinoCore.RuntimeCondition {
    // "missing" describes the current environment. The status records the
    // failure that stopped input, even after the environment is usable again.
    var failure: ArpinoCore.RuntimeUnavailableReason? {
        guard case .unavailable(let reason) = status else { return nil }
        return reason
    }
}

private extension ArpinoCore.RuntimePhase {
    var host: MerisiCore.RuntimePhase {
        switch self {
        case .modeOpen: .previewing
        case .ready: .ready
        case .paused: .paused
        case .unavailable: .unavailable
        case .quitting: .quitting
        case .stopped: .stopped
        }
    }
}

private extension ArpinoCore.RuntimeUnavailableReason {
    var host: MerisiCore.RuntimeUnavailableReason {
        switch self {
        case .noPermission, .permissionLost: .inputMonitoring
        case .tapFailure: .tapFailure
        case .noDisplay: .noDisplay
        case .runtimeHeartbeatStalled: .runtimeHeartbeatStalled
        case .systemSessionUnavailable: .systemSessionUnavailable
        case .pointerReleaseUnconfirmed: .pointerReleaseUnconfirmed
        }
    }
}

private extension ArpinoCore.RuntimeStatus {
    var host: MerisiCore.RuntimeStatus {
        switch self {
        case .ready: .previewReady
        case .modeOpen: .previewActive
        case .paused: .paused
        case .unavailable(let reason): .unavailable(reason.host)
        case .stopped: .stopped
        case .quitting: .quitting
        case .modeClosed: .previewReady
        }
    }
}
