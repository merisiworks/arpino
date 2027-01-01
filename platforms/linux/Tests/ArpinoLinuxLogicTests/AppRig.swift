import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore

/// The desktop's side of Arpino's own mouse: what arrived, and where the
/// pointer is. It also answers questions about the position. `onReading` runs
/// inside each, so a test can stop a click between its move and its press.
final class SimulatedMouse: LinuxCursorSource, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var place: (x: Int32, y: Int32) = (960, 540)
    private var axes: (x: Int32, y: Int32) = (0, 0)
    private var reading: (@Sendable () -> Void)?
    private var firstReading: (@Sendable () -> Void)?
    private var writing: (@Sendable () -> Void)?
    private var works = true
    private var isRemoved = false
    let layout: LinuxDisplayLayout

    init(layout: LinuxDisplayLayout) { self.layout = layout }

    var sent: [String] { lock.withLock { log } }
    var position: DesktopPoint { lock.withLock { DesktopPoint(x: Double(place.x), y: Double(place.y)) } }
    /// The actual device sample before KWin rounds the reported position.
    var lastMove: DesktopPoint {
        lock.withLock {
            DesktopPoint(x: Double(axes.x) * Double(layout.logicalWidth) / 65536,
                         y: Double(axes.y) * Double(layout.logicalHeight) / 65536)
        }
    }
    var clicks: Int { sent.filter { $0 == "down" }.count }
    /// A button the desktop still sees down.
    var isPressed: Bool {
        let events = sent
        return events.filter { $0 == "down" }.count > events.filter { $0 == "up" }.count
    }
    func setOnReading(_ action: (@Sendable () -> Void)?) { lock.withLock { reading = action } }
    /// Runs inside the next question, wherever Arpino is.
    func setOnNextReading(_ action: @escaping @Sendable () -> Void) { lock.withLock { firstReading = action } }
    func setBeforeWrite(_ action: (@Sendable () -> Void)?) { lock.withLock { writing = action } }
    func setWorks(_ value: Bool) { lock.withLock { works = value } }

    var port: LinuxPointerPort {
        LinuxPointerPort(
            write: { [self] frame in
                lock.withLock { writing }?()
                return lock.withLock {
                    guard works, !isRemoved else { return false }
                    for event in frame {
                        switch (event.type, event.code) {
                        case (3, 0): axes.x = event.value
                        case (3, 1): axes.y = event.value
                        case (1, LinuxKeyTable.leftShift): log.append(event.value == 1 ? "shift-down" : "shift-up")
                        case (1, _): log.append(event.value == 1 ? "down" : "up")
                        default: break
                        }
                    }
                    if frame.contains(where: { $0.type == 2 }) { log.append("wheel") }
                    if frame.contains(where: { $0.type == 3 && $0.code == 1 }) {
                        place = (
                            Int32((Double(axes.x) * Double(layout.logicalWidth) / 65536).rounded()),
                            Int32((Double(axes.y) * Double(layout.logicalHeight) / 65536).rounded()))
                        log.append("move")
                    }
                    return true
                }
            },
            // The kernel lets every button of a removed mouse go.
            remove: { [self] in
                lock.withLock {
                    if !isRemoved, log.filter({ $0 == "down" }).count > log.filter({ $0 == "up" }).count {
                        log.append("up")
                    }
                    if !isRemoved, log.filter({ $0 == "shift-down" }).count > log.filter({ $0 == "shift-up" }).count {
                        log.append("shift-up")
                    }
                    isRemoved = true
                }
            },
            isRemoved: { [self] in lock.withLock { isRemoved } },
            restore: { [self] in lock.withLock { isRemoved = false; return true } })
    }

    func setNeeded(_ needed: Bool) {}
    func position(within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        lock.withLock { () -> (@Sendable () -> Void)? in defer { firstReading = nil }; return firstReading }?()
        lock.withLock { log.isEmpty ? nil : reading }?()
        return lock.withLock { place }
    }
    func position(reaching x: Int32, _ y: Int32, within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        position(within: limit)
    }
}

/// The real app assembly, Core and packaged settings on simulated keyboards
/// and a simulated mouse. Time is real. `keys` stands for the input thread.
final class AppRig: @unchecked Sendable {
    static let grid: [UInt16] = [Key.a, Key.s, Key.d]

    let kernel = SimulatedKernel()
    let mouse: SimulatedMouse
    let gate = LinuxOutputGate()
    let pointer: LinuxPointerSubmission
    private(set) var rescuer = LinuxRescue()
    private(set) var rounds: LinuxInputRounds!
    var engine: LinuxInputEngine { rounds.engine }
    private var prepare: (() -> Bool)?
    private(set) var assembly: WindowsAppAssembly!
    private(set) var linux: LinuxAppAssembly?
    private(set) var coreInput: LinuxCoreInput?
    private(set) var lastPreview: LinuxGuidePreview?
    private(set) var status: WindowsTrayModel?
    func onLinuxUI<T>(_ body: (LinuxAppAssembly) -> T) -> T { ui.sync { body(linux!) } }
    /// The test compositor always acknowledges this target question.
    static let focusTarget: Int32 = 41
    var outcome = LinuxInputOutcome.running
    /// Runs inside the next decision, on the input thread.
    var blockInCore: (@Sendable () -> Void)?
    private let ui = DispatchQueue(label: "test.ui"), keys = DispatchQueue(label: "test.keys")
    private var runtime: AppRuntime!
    private var location: (@Sendable () -> DesktopPoint?)!
    let windows: LinuxWindowProvider?
    let pauseRoute = LinuxPauseRoute()
    private var shown: [WindowsDrawCommand] = []
    private var screen: String?
    var drawing: [WindowsDrawCommand] { ui.sync { shown } }
    var drawingOutput: String? { ui.sync { shown.isEmpty ? nil : screen } }

    init(devices: [LinuxDeviceID] = [Rig.board], windowSource: (any LinuxWindowSource)? = nil,
         pointerActions: WindowsPointerActionsPreference? = nil,
         quickConnect: LinuxQuickModeProvider.Connect? = nil,
         makeShiftProbe: (@Sendable () -> (any LinuxSelectionShiftProbe)?)? = nil,
         guidedConnect: LinuxQuickModeProvider.Connect? = nil,
         directFree: Bool = false, customConfiguration: Data? = nil,
         systemAppearance: SystemAppearance = .init(), layout: LinuxDisplayLayout? = nil,
         linuxRoot: String? = nil, lockedAtLaunch: Bool = false) throws {
        kernel.usesRealTime = true
        for device in devices { kernel.plug(device) }
        mouse = SimulatedMouse(layout: layout ?? LinuxDisplayLayout(outputs: [LinuxOutput(
            name: "TEST-1", modeWidth: 1920, modeHeight: 1080,
            logicalX: 0, logicalY: 0, logicalWidth: 1920, logicalHeight: 1080)])!)
        pointer = LinuxPointerSubmission(
            port: mouse.port, gate: gate, cursor: mouse, layout: { [mouse] in mouse.layout },
            readingLimit: 0.1, confirmationLimit: 0.1, makeShiftProbe: makeShiftProbe)
        let packaged = try customConfiguration ?? Data(contentsOf: Self.packagedDefault)
        let monitors = mouse.layout.monitors
        windows = windowSource.map { [mouse] in
            LinuxWindowProvider(source: $0, layout: { mouse.layout }, now: { SimulatedKernel.realTime() })
        }
        var device = pointer.device()
        if let windows { device.isTargetPermitted = { windows.permitsPress(at: $0) } }
        var services = WindowsAppServices(
            pointerDevice: device,
            overlaySurfaces: WindowsOverlaySurfaces(
                onUIThread: { [ui] work in ui.async(execute: work); return true }, monitors: { monitors },
                show: { [weak self] _, output, list in
                    self?.screen = output.deviceName
                    self?.shown = list
                    return true
                },
                hideOthers: { _ in true }, hideAll: { [weak self] in self?.shown = []; return true },
                supportsGridEffects: true),
            monitors: { monitors },
            fileSystem: WindowsConfigurationFileSystem(
                readFile: { _, _ in throw CocoaError(.fileNoSuchFile) }, fileSize: { _ in nil },
                exists: { _ in false }, isReparsePoint: { _ in false }, writeReplace: { _, _ in },
                listDirectory: { _ in [] }),
            appDataDirectory: { "/nowhere" }, packagedDefault: { packaged },
            nowNanoseconds: { SimulatedKernel.realTime() },
            onUIThread: { [ui] work in ui.async(execute: work); return true },
            schedule: { [ui] delay, work in
                ui.asyncAfter(deadline: .now() + .nanoseconds(Int(delay)), execute: work)
            },
            deadlineScheduler: DispatchNudgeDeadlineScheduler(),
            attachRuntime: { [unowned self] in (runtime, location) = ($0, $1) },
            startHook: { [unowned self] in keys.sync { start() } },
            stopHook: { [unowned self] disconnecting, command in
                gate.revoke()
                keys.sync {
                    rounds?.engine.stop(disconnectingRuntime: disconnecting, emergencyReleaseCommand: command)
                    // LinuxKeyboardInput releases outstanding buttons before
                    // removing the devices and returning from a normal stop.
                    pointer.releaseButtons()
                    rescuer.fire()
                }
            },
            resynchronizeHookModifiers: {}, setHookProbing: { _ in }, renderTray: { _ in },
            openFolder: { _ in }, quitProcess: { _ in }, systemAppearance: { systemAppearance })
        services.activeWindowProvider = windows
        if let windows, let quickConnect {
            services.quickModeProvider = LinuxQuickModeProvider(
                windows: windows, now: { SimulatedKernel.realTime() },
                supportsExtendedSelection: makeShiftProbe != nil, connect: quickConnect)
        }
        if let windows, let guidedConnect {
            services.guidedTargetProvider = LinuxGuidedTargetProvider(
                windows: windows, now: { SimulatedKernel.realTime() }, connect: guidedConnect)
        }
        services.pointerActions = pointerActions
        services.directFreeModeEnabled = directFree
        services.configurationProfile = .linux
        if let linuxRoot {
            services.appDataDirectory = { linuxRoot }
            services.renderTray = { [weak self] in self?.status = $0 }
            let targets = LinuxCoreTargets(windows: windows, monitors: services.monitors,
                                           now: services.nowNanoseconds, connect: quickConnect ?? guidedConnect ?? { _, _ in nil })
            linux = LinuxAppAssembly(services: services, targets: targets, focusTarget: { _ in AppRig.focusTarget },
                shown: { [weak self] in self?.lastPreview = LinuxGuidePreview($0) },
                connect: { [unowned self] in (coreInput, location) = ($0, $1) })
            onLinuxUI {
                if lockedAtLaunch { $0.handle(systemEvent: .sessionLocked) }
                $0.start()
            }
        } else {
            assembly = WindowsAppAssembly(services: services)
            onUI { $0.start() }
        }
    }

    static let packagedDefault: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url.appendingPathComponent(
            "linux/Sources/ArpinoLinux/Resources/config-v1.linux.default.json")
    }()

    private func start() -> Bool {
        let epoch = gate.epoch
        guard pointer.restore(), coreInput?.runtime.issueInputStartToken() != nil ||
            runtime?.issueInputStartToken() != nil else { return false }
        let runtime = self.runtime, core = self.coreInput
        let table = kernel.makeTable(onOpen: { [unowned self] device, opening in
            rescuer.add { [kernel] in kernel.close(device, opening: opening) }
        })
        let queue = kernel.makeQueue(table), output = kernel.makeOutput()
        nonisolated(unsafe) let custody = LinuxKeyCustody(port: kernel.port(reading: queue, through: gate, plannedIn: epoch))
        let location = location!
        let session: any LinuxDeviceSession
        let take: @Sendable () -> DesktopPoint? = { [weak self] in self?.prepare?() == true ? location() : nil }
        if let core {
            session = core.session(now: { SimulatedKernel.realTime() }, takeAndLocate: take,
                                   heldButtons: { table.heldAtPress() }, onSlowDecision: { _ in })
        } else {
            session = WindowsHookSession(runtime: runtime!, nowNanoseconds: { SimulatedKernel.realTime() },
                                         pointerLocation: take, recheckPointer: location,
                                         sampleHeldButtons: { table.heldAtPress() })
        }
        rescuer = LinuxRescue { [gate] in
            gate.revoke(ending: epoch)
            custody.markReleased()
        }
        rescuer.add { [kernel] in kernel.removeOutput(output) }
        rescuer.add { [pointer] in pointer.remove() }
        rounds = LinuxInputRounds(queue: queue, table: table, now: { SimulatedKernel.realTime() }) { watchPointer in
            LinuxInputEngine(
                custody: custody, session: session, now: { SimulatedKernel.realTime() },
                sessionNeedsKeyboard: { [unowned self] in
                    if let block = blockInCore { blockInCore = nil; block() }
                    return core?.isOpen == true || runtime?.snapshot.phase == .previewing || windows?.isObserving == true
                },
                revokeOutput: { [gate] in gate.revoke() }, watchPointer: watchPointer,
                heldButtons: { table.heldButtons() },
                closeSession: {
                    core?.runtime.mouseButtonPressed()
                    runtime?.relinquishUncommittedTargeting()
                },
                interruptOnScroll: {
                    core?.runtime.pageScrolled()
                    runtime?.relinquishUncommittedTargeting(interruptibleOnly: true)
                },
                openings: runtime, pauseRoute: pauseRoute)
        }
        prepare = { [unowned self] in engine.prepareSession() }
        engine.restartGestures()
        outcome = .running
        outcome = rounds.lookAround()
        return gate.authorise(startedAt: epoch)
    }

    /// What the guard thread does.
    func rescue() { rescuer.fire() }

    func onUI(_ body: @escaping (WindowsAppAssembly) -> Void) { ui.sync { body(assembly) } }
    /// Runs on the input thread.
    func onKeys<T>(_ body: () -> T) -> T { keys.sync(execute: body) }

    var phase: RuntimePhase? {
        if linux != nil { return onLinuxUI { $0.diagnostics.runtimePhase } }
        return runtime?.snapshot.phase
    }

    /// Reads everything waiting.
    func read() {
        keys.sync {
            repeat {
                guard outcome == .running else { return }
                outcome = rounds.round(held: { [kernel] in kernel.physical[$0] })
                if outcome == .running { outcome = engine.reconcile() }
                usleep(200)
            } while !rounds.queue.isEmpty || kernel.somethingWaits
        }
    }
    func edge(_ code: UInt16, _ isDown: Bool, on device: LinuxDeviceID = Rig.board) {
        kernel.key(code, isDown ? 1 : 0, on: device)
        read()
        usleep(8_000)
    }
    func tap(_ code: UInt16, on device: LinuxDeviceID = Rig.board) {
        edge(code, true, on: device); edge(code, false, on: device)
    }
    func openGrid() -> Bool {
        tap(Key.rightCtrl)
        return eventually { self.phase == .previewing }
    }
    /// Everything but the release that clicks.
    func chooseAlmost() { tap(Key.a); tap(Key.s); edge(Key.d, true) }

    func eventually(_ seconds: Double = 3, _ done: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while !done() {
            if Date() > end { return false }
            usleep(1_000)
        }
        return true
    }
    /// Long enough for anything wrong to have happened.
    func settle() { usleep(250_000) }
}
