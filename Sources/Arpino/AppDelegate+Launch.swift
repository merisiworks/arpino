import AppKit
import ArpinoCore
import ArpinoMac

// The launch, step by step. The listener starts last, when everything that can stop it is in place: with the first
// status of the runtime.
extension AppDelegate {
    func launch() {
        followKeyboardLayout()
        installMenus()
        let pageMotion = PageMotion()
        let runtime = makeRuntime(pageMotion: pageMotion)
        self.runtime = runtime
        connectGettingStarted()
        connectQuitting(to: runtime)
        settingsStore.onChange = { [unowned self] in settingsChanged() }
        // The file says which keys are the person's own. A read can take a while, for example if macOS asks about the
        // folder. Meanwhile the menu works, and no key does anything.
        settingsStore.reload { [unowned self] in
            if !isQuitting { start(runtime, pageMotion: pageMotion) }
        }
    }

    private func start(_ runtime: AppRuntime, pageMotion: PageMotion) {
        let pauseKeys = PauseKeys(after: Self.later, stop: { runtime.setPaused(true) }) { [weak self] hasStopped in
            self?.listeningController?.pauseKeysPressed(hasStopped: hasStopped)
            self?.refreshMenu()
        }
        self.pauseKeys = pauseKeys
        use(settingsStore.settings)
        startRuntime(runtime)
        makeListener(for: runtime, pageMotion: pageMotion, pauseKeys: pauseKeys)
        watchPermission(for: runtime)
        observeSystemChanges()
        gettingStarted.showAtLaunch()
    }

    private func followKeyboardLayout() {
        let monitor = MacKeyboardLegendMonitor { [weak self] in
            self?.pauseKeys?.keyboardLayoutChanged()
            self?.settingsWindow.keyboardLayoutChanged()
            self?.refreshMenu()
        }
        monitor.start()
        keyboardLayoutMonitor = monitor
    }

    // MARK: The runtime

    private func makeRuntime(pageMotion: PageMotion) -> AppRuntime {
        let asksChromiumApps = { @MainActor @Sendable [unowned self] in settings.asksChromiumApps }
        makeLoupe()
        return AppRuntime(
            safetyKernel: kernel,
            overlayPresenter: overlay,
            statusHandler: { [weak self] status in
                DispatchQueue.main.async { self?.runtimeStatusArrived(status) }
            },
            guidedTargetProvider: MacGuidedTargetProvider(pageMotion: pageMotion, asksChromiumApps: asksChromiumApps),
            quickModeProvider: MacQuickModeProvider(pageMotion: pageMotion, asksChromiumApps: asksChromiumApps),
            frontWindowProvider: MacFrontWindowProvider(),
            pointerLocation: macCurrentQuartzPointerLocation)
    }

    /// The enlarged view of a chosen cell. It needs a permission of its own, which the settings file never asks for.
    private func makeLoupe() {
        overlay.loupe = OverlayLoupe(
            magnification: { [unowned self] in
                settings.loupe.isOn && CGPreflightScreenCaptureAccess() ? settings.loupe.magnification : nil
            },
            capture: MacScreenRegionCapture())
    }

    private func startRuntime(_ runtime: AppRuntime) {
        runtime.start(environment: currentEnvironment())
        let secureInputGuard = MacSecureInputSessionGuard { [weak runtime] in runtime?.protectedInputDidBegin() }
        self.secureInputGuard = secureInputGuard
        secureInputGuard.start()
        let watchdog = MacRuntimeSafetyWatchdog(runtime: runtime, safetyKernel: kernel)
        self.watchdog = watchdog
        watchdog.start()
    }

    // MARK: The listener

    private func makeListener(for runtime: AppRuntime, pageMotion: PageMotion, pauseKeys: PauseKeys) {
        let listener = MacActivationTap(
            runtime: runtime,
            hasPermission: { [permissions] in permissions.isGranted },
            pageMotion: pageMotion,
            takesForPause: { pauseKeys.take($0) }
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.listenerChanged() }
        }
        self.listener = listener
        let loginSession = watchLoginSession(for: runtime, listener)
        listeningController = ListeningController(
            runtime: runtime, listener: listener, loginSession: loginSession,
            environment: { [unowned self] in environmentForReturn() }, after: Self.later)
    }

    private func watchLoginSession(
        for runtime: AppRuntime, _ listener: MacActivationTap
    ) -> MacRuntimeLifecycleSafetyMonitor {
        let loginSession = MacRuntimeLifecycleSafetyMonitor(
            runtime: runtime,
            stopInput: { [weak listener] in listener?.stop() },
            sessionIsBack: { [weak self] in
                DispatchQueue.main.async {
                    // Arpino can have read the displays while they slept, and then there were none.
                    self?.environmentChanged()
                    // While the Mac slept, the disk with the file can have been away.
                    self?.settingsStore.reload()
                }
            })
        self.loginSession = loginSession
        loginSession.start()
        return loginSession
    }

    private func watchPermission(for runtime: AppRuntime) {
        permissions.startMonitoring(
            pace: .shared, permissionChanges: DistributedNotificationCenter.default()
        ) { [weak self, weak runtime, weak listener, kernel] permission in
            kernel.permissionDidRefresh()
            if permission != .granted {
                // At once, on this thread.
                runtime?.handleSafetyFailure(.permissionLost)
                listener?.stop()
            }
            DispatchQueue.main.async { self?.permissionChanged() }
        }
    }

    private func observeSystemChanges() {
        displays.observe { [unowned self] in
            // The note near the pointer is on a display that may have gone.
            overlay.hidePointerNotice()
            environmentChanged()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(diskCame), name: NSWorkspace.didMountNotification, object: nil)
        // A click that still waits would land in the app that has just come to the front.
        frontAppChanges.start { [weak runtime] in runtime?.applicationFocusChanged() }
    }
}
