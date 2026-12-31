import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import MerisiCore

/// The keyboard reader needs the runtime, which the assembly makes from these
/// services, so it is created at the first start. Safe from any thread.
public final class LinuxInputHolder: @unchecked Sendable {
    public let pauseRoute = LinuxPauseRoute()
    private let lock = NSLock()
    private var runtime: LinuxKeyboardTarget?
    private var pointerLocation: (@Sendable () -> DesktopPoint?)?
    private var input: LinuxKeyboardInput?
    private var make: ((LinuxKeyboardTarget, @escaping @Sendable () -> DesktopPoint?) -> LinuxKeyboardInput)!
    private let gate: LinuxOutputGate
    /// For when no input was ever started.
    private var removePointer: (@Sendable () -> Void)!

    init(gate: LinuxOutputGate) { self.gate = gate }

    /// Before anything else is called.
    func connect(
        removePointer: @escaping @Sendable () -> Void,
        make: @escaping (LinuxKeyboardTarget, @escaping @Sendable () -> DesktopPoint?) -> LinuxKeyboardInput
    ) {
        (self.removePointer, self.make) = (removePointer, make)
    }

    func attach(_ runtime: LinuxKeyboardTarget, _ pointerLocation: @escaping @Sendable () -> DesktopPoint?) {
        lock.withLock { (self.runtime, self.pointerLocation) = (runtime, pointerLocation) }
    }

    public func attachCore(_ input: LinuxCoreInput, location: @escaping @Sendable () -> DesktopPoint?) {
        attach(.current(input), location)
    }

    var settingsRuntime: LinuxKeyboardTarget? { lock.withLock { runtime } }
    public var current: LinuxKeyboardInput? { lock.withLock { input } }

    func start() -> Bool {
        let input = lock.withLock { () -> LinuxKeyboardInput? in
            if self.input == nil, let runtime, let pointerLocation { self.input = make(runtime, pointerLocation) }
            return self.input
        }
        return input?.start() ?? false
    }

    /// No press, move or scroll from now on, until listening starts again.
    public func revokeOutput() { gate.revoke() }

    /// Takes everything away at once, and stops reading.
    public func releaseEverything() {
        if let current { return current.releaseEverything() }
        gate.close()
        removePointer()
        gate.settle()
    }

    /// Runs `body` when nothing Arpino had begun to send can come out any more:
    /// normally before this returns.
    public func whenOutputEnded(_ body: @escaping @Sendable () -> Void) { gate.whenComplete(body) }
}

public struct LinuxNativeApp {
    public var services: WindowsAppServices
    public let input: LinuxInputHolder
    public let pointer: LinuxPointerOutput
    public let keyboard: LinuxKeyboardOutput
    public let windows: LinuxWindowProvider?
}

/// Everything the assembly asks of the system, on Linux.
///
/// - Parameters:
///   - overlay: nil only in the self-test, which draws elsewhere.
///   - prepareOwnDevice: the self-test takes each device Arpino makes here,
///     before anything is sent through it.
///   - onEmergency: UI thread. The emergency keys were pressed; everything is
///     already released.
public func makeLinuxAppServices(
    uiThread: LinuxUIThread, layout: @escaping @Sendable () -> LinuxDisplayLayout?,
    overlay: WindowsOverlaySurfaces, cursor: any LinuxCursorSource,
    windowSource: (any LinuxWindowSource)? = nil, guidance: LinuxGuidanceSettings? = nil,
    seam: LinuxInputSeam = .system,
    ownPathPrefix: String = LinuxDeviceClassifier.ownPathPrefix,
    prepareOwnDevice: LinuxOwnDevice.Prepare? = nil,
    configurationRoot: @escaping @Sendable () -> String? = {
        LinuxConfigurationLocation.root(environment: ProcessInfo.processInfo.environment)
    },
    renderTray: @escaping @Sendable (WindowsTrayModel) -> Void,
    onEmergency: @escaping @Sendable () -> Void,
    onHookStatus: @escaping @Sendable (WindowsHookStatus) -> Void,
    onNote: @escaping @Sendable (LinuxNote, Bool) -> Void = { _, _ in }
) throws -> LinuxNativeApp {
    let gate = LinuxOutputGate(onPending: { isOn in uiThread.post { onNote(.outputPending, isOn) } })
    let input = LinuxInputHolder(gate: gate)
    let windows = windowSource.map {
        LinuxWindowProvider(source: $0, layout: layout, now: { nowNanoseconds() },
                            onEnd: { [weak input] in input?.current?.wake() })
    }
    // Runs on its own thread when Core, a write or anything else is stuck.
    let guardian = LinuxStuckGuard(now: { nowNanoseconds() })
    let supportsRange = windows != nil && prepareOwnDevice == nil && LinuxSelectionMonitor.available()
    let makeShift: (@Sendable () -> (any LinuxSelectionShiftProbe)?)?
    if supportsRange { makeShift = { LinuxSelectionMonitor() } } else { makeShift = nil }
    // Create the devices together at the first permitted listening attempt.
    // An unavailable /dev/uinput must leave the tray and access checks usable.
    let pointer = try LinuxPointerOutput(
        cursor: cursor, gate: gate, layout: layout, physicalPath: ownPathPrefix + "/pointer",
        prepare: prepareOwnDevice, deferCreation: true, makeShiftProbe: makeShift,
        onWrite: { isBeginning in
            if isBeginning { guardian.begin(.pointer) }
            guardian.arm(.pointer, isBeginning ? input.current?.currentRescue : nil)
        },
        onBroken: { input.releaseEverything() })
    let keyboard = try LinuxKeyboardOutput(
        physicalPath: ownPathPrefix + "/keyboard", prepare: prepareOwnDevice, deferCreation: true)
    input.connect(removePointer: { pointer.remove() }) { [pauseRoute = input.pauseRoute] runtime, location in
        LinuxKeyboardInput(
            runtime: runtime, pointerLocation: location, keyboard: keyboard, pointer: pointer, gate: gate,
            guardian: guardian, seam: seam, windows: windows, pauseRoute: pauseRoute,
            onPointerNeeded: { cursor.setNeeded($0) },
            onNote: { note, isOn in uiThread.post { onNote(note, isOn) } },
            onEmergency: { uiThread.post(onEmergency) },
            // The input thread never waits for the UI thread.
            onStatus: { status in uiThread.post { onHookStatus(status) } })
    }
    var device = pointer.device()
    if let windows { device.isTargetPermitted = { windows.permitsPress(at: $0) } }
    var services = WindowsAppServices(
        pointerDevice: device,
        overlaySurfaces: overlay,
        monitors: { layout()?.monitors ?? [] },
        fileSystem: makeLinuxConfigurationFileSystem(),
        appDataDirectory: configurationRoot,
        packagedDefault: { loadPackagedLinuxDefault() },
        nowNanoseconds: { nowNanoseconds() },
        onUIThread: { uiThread.post($0) },
        schedule: { delay, work in
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + .nanoseconds(Int(min(delay, UInt64(Int.max))))) { uiThread.post(work) }
        },
        deadlineScheduler: DispatchNudgeDeadlineScheduler(),
        watchdogScheduler: nil,
        attachRuntime: { input.attach(.legacy($0), $1) },
        startHook: { input.start() },
        stopHook: { disconnecting, command in
            input.revokeOutput()
            input.current?.stop(disconnectingRuntime: disconnecting, emergencyReleaseCommand: command)
        },
        resynchronizeHookModifiers: { input.current?.resynchronize() },
        // Sent when a session starts or ends: time to see whether the
        // keyboards should be held.
        setHookProbing: { _ in input.current?.wake() },
        renderTray: renderTray,
        openFolder: { path in
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            _ = arpino_open_folder(path)
        },
        quitProcess: { uiThread.quit(exitCode: $0) },
        systemAppearance: { currentLinuxAppearance() },
        configurationPaths: { LinuxConfigurationLocation.paths(root: $0) },
        trayWording: .linux,
        // The UI thread hangs. Let go from here, on the watchdog's thread.
        watchdogTripped: { input.releaseEverything() })
    services.activeWindowProvider = windows
    services.quickModeProvider = windows.map {
        makeLinuxQuickModeProvider(windows: $0, supportsExtendedSelection: supportsRange)
    }
    if let windows, let guidance {
        services.guidedTargetProvider = makeLinuxGuidedTargetProvider(windows: windows)
        services.selectionGuidanceMode = guidance.mode
        services.guidedAutomaticMove = guidance.automaticMove
    }
    services.configurationProfile = .linux
    return LinuxNativeApp(services: services, input: input, pointer: pointer, keyboard: keyboard, windows: windows)
}
