import AppKit
import ArpinoCore
import ArpinoMac

// Arpino quits only after macOS has confirmed that every button is up. If that does not work in time, it stays open and
// says so. Then it waits for the settings file.
extension AppDelegate {
    func connectQuitting(to runtime: AppRuntime) {
        let alert = QuitAlert()
        quitting = MacQuitCoordinator(app: .init(
            terminate: { NSApplication.shared.terminate(nil) },
            releaseEverything: { [unowned self] completion in
                // The runtime comes first. Otherwise the end of the listener would count as a fault, also in the log.
                runtime.prepareForTermination { result in DispatchQueue.main.async { completion(result) } }
                loginSession?.stop()
                secureInputGuard?.stop()
                listener?.stop()
                watchdog?.stop()
            },
            finishWriting: { [unowned self] in
                settingsWindow.finish()
                settingsStore.finishWriting(then: $0)
            },
            ask: { alert.ask($0, then: $1) },
            closeQuestion: { alert.close() },
            after: Self.later,
            didChange: { [unowned self] in refreshMenu() },
            reply: { NSApplication.shared.reply(toApplicationShouldTerminate: $0) }))
        terminationSignals = MacTerminationSignals { [weak self] in self?.quit() }
    }

    /// The command of the menus, also with ⌘Q.
    func quit() {
        if let quitting { quitting.quit() } else { NSApplication.shared.terminate(nil) }
    }

    /// AppKit asks this after every Quit, also after one that comes from macOS, such as a log-out.
    func prepareToQuit() -> NSApplication.TerminateReply {
        overlay.hidePointerNotice()
        return quitting?.requestTermination() == false ? .terminateLater : .terminateNow
    }

    func stopEverything() {
        overlay.hidePointerNotice()
        loginSession?.stop()
        secureInputGuard?.stop()
        frontAppChanges.stop()
        permissions.stopMonitoring()
        listener?.stop()
        watchdog?.stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
