import ArpinoLinuxLogic
import ArpinoLinuxNative
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// Stands for the compositor's pointer: the harness moves it as Arpino's
/// (held back) mouse says.
final class FakeCursor: LinuxCursorSource, @unchecked Sendable {
    private let lock = NSLock()
    private var place: (x: Int32, y: Int32) = (1000, 700)
    private(set) var askedCount = 0
    private(set) var neededCount = 0
    var reactsToMoves = true
    /// How long the next answer takes, once, as when KWin has to load the script.
    var nextDelay: UInt32 = 0
    /// While set, an answer about a move is held back like a slow compositor's.
    private(set) var isAskedAboutMove = false
    var answersMoves = true

    func moved(to x: Int32, _ y: Int32) { lock.withLock { if reactsToMoves { place = (x, y) } } }
    func setNeeded(_ needed: Bool) { lock.withLock { if needed { neededCount += 1 } } }
    func position(within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        let delay = lock.withLock { () -> UInt32 in defer { nextDelay = 0 }; askedCount += 1; return nextDelay }
        if delay > 0 { usleep(delay) }
        return lock.withLock { place }
    }
    func position(reaching x: Int32, _ y: Int32, within limit: TimeInterval) -> (x: Int32, y: Int32)? {
        isAskedAboutMove = true
        while !answersMoves { usleep(200) }
        let end = nowNanoseconds() + UInt64(limit * 1e9)
        while nowNanoseconds() < end {
            let now = lock.withLock { place }
            if now.x == x, now.y == y { return now }
            usleep(200)
        }
        return lock.withLock { place }
    }
}

/// Remembers what the overlay would show, with times.
final class FakeOverlay: @unchecked Sendable {
    private let lock = NSLock()
    private var commands: [WindowsDrawCommand] = []
    private var inWindow = false
    var showsWindow: Bool { lock.withLock { inWindow && !commands.isEmpty } }
    func record(window: Bool) { lock.withLock { inWindow = window } }
    private var shows: [UInt64] = []
    private var hides: [UInt64] = []

    var isVisible: Bool { lock.withLock { !commands.isEmpty } }
    var current: [WindowsDrawCommand] { lock.withLock { commands } }
    func says(_ word: String) -> Bool {
        current.contains {
            if case .text(let text) = $0 { return text.string.contains(word) }
            return false
        }
    }
    var lastShow: UInt64 { lock.withLock { shows.last ?? 0 } }
    var firstShow: UInt64 { lock.withLock { shows.first ?? 0 } }
    var lastHide: UInt64 { lock.withLock { hides.last ?? 0 } }
    func history(from start: UInt64) -> String {
        lock.withLock {
            (shows.map { ($0, "show") } + hides.map { ($0, "hide") }).sorted { $0.0 < $1.0 }
                .map { "\($0.1) \((Double($0.0) - Double(start)) / 1e6)" }.joined(separator: ", ")
        }
    }
    func forgetTimes() { lock.withLock { shows = []; hides = [] } }

    func surfaces(_ uiThread: LinuxUIThread, _ monitors: @escaping @Sendable () -> [WindowsMonitorRecord]) -> WindowsOverlaySurfaces {
        WindowsOverlaySurfaces(
            onUIThread: { uiThread.post($0) }, monitors: monitors,
            show: { [self] _, _, list in
                lock.withLock { commands = list; shows.append(nowNanoseconds()) }
                return true
            },
            hideOthers: { _ in true },
            hideAll: { [self] in
                lock.withLock { if !commands.isEmpty { hides.append(nowNanoseconds()) }; commands = [] }
                return true
            }, supportsGridEffects: true)
    }
}

/// One event of Arpino's own mouse or keyboard, as the harness caught it.
struct Caught {
    let time: UInt64
    let text: String
    var absolute: (Int32, Int32)?
    var deviceRemoved = false
}

/// Takes every mouse and keyboard Arpino makes, also the ones it makes again
/// after a hang, before anything can be sent through them.
final class OwnDevices: @unchecked Sendable {
    static let pathPrefix = FakeKeyboard.pathPrefix + "-own"
    private let lock = NSLock()
    private var held: [(isMouse: Bool, reader: DeviceReader)] = []

    func take(_ node: String) -> Bool {
        let end = nowNanoseconds() + 3_000_000_000
        // udev gives the person access a moment after the node appears.
        while nowNanoseconds() < end {
            for (isMouse, path) in [(true, "/pointer"), (false, "/keyboard")] {
                guard let reader = DeviceReader(node: node, path: Self.pathPrefix + path) else { continue }
                guard reader.hold() else { return false }
                lock.withLock { held.append((isMouse, reader)) }
                return true
            }
            usleep(1000)
        }
        return false
    }
    var all: [(isMouse: Bool, reader: DeviceReader)] { lock.withLock { held } }
    /// "button 272" or "key 42", for each that is down in the kernel now.
    var down: [String] {
        all.flatMap { entry in entry.reader.held().map { (entry.isMouse ? "button" : "key") + " \($0)" } }.sorted()
    }
    func forget(_ reader: DeviceReader) { lock.withLock { held.removeAll { $0.reader === reader } } }
}

/// Stops one thread at a chosen place, once, for a while.
final class Block: @unchecked Sendable {
    private let lock = NSLock()
    private var microseconds: UInt32 = 0, isWaiting = false
    func arm(_ seconds: Double) { lock.withLock { microseconds = UInt32(seconds * 1e6) } }
    func pass() {
        let wait = lock.withLock { () -> UInt32 in defer { microseconds = 0 }; isWaiting = microseconds > 0; return microseconds }
        guard wait > 0 else { return }
        usleep(wait)
        lock.withLock { isWaiting = false }
    }
    /// The place was reached since `arm`.
    var wasPassed: Bool { lock.withLock { microseconds == 0 } }
    /// Somebody is held up there now.
    var isBusy: Bool { lock.withLock { isWaiting } }
}

/// Things the harness can make go wrong from outside.
final class Trouble: @unchecked Sendable {
    private let lock = NSLock()
    private var unopenable: String?, isRefusing = false
    /// The keyboard with this path cannot be opened.
    var path: String? { get { lock.withLock { unopenable } } set { lock.withLock { unopenable = newValue } } }
    /// The desktop does not open what Arpino makes.
    var refuses: Bool { get { lock.withLock { isRefusing } } set { lock.withLock { isRefusing = newValue } } }

    /// Taking a device away takes this much longer, once.
    let slowRemoval = Block()

    /// Right before a device is opened: for a moment this process may open no
    /// more files, so the real call fails as it would then.
    func beforeOpening(_ path: String) {
        guard path == self.path else { return }
        var limit = rlimit()
        getrlimit(__rlimit_resource_t(RLIMIT_NOFILE.rawValue), &limit)
        let usual = limit
        var none = rlimit(rlim_cur: 3, rlim_max: limit.rlim_max)
        setrlimit(__rlimit_resource_t(RLIMIT_NOFILE.rawValue), &none)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) {
            var limit = usual
            setrlimit(__rlimit_resource_t(RLIMIT_NOFILE.rawValue), &limit)
        }
    }
}

// The same kernel-device harness exercises the current app and the earlier
// host implementation used by the low-level fault injection tests.
protocol FixtureAssembly: AnyObject, Sendable {
    var diagnostics: WindowsAssemblyDiagnostics { get }
    func start()
    func hookStatusChanged(_ status: WindowsHookStatus)
    func emergencyReleaseAndPause()
    func setPointerActionsEnabled(_ enabled: Bool)
    func setDirectFreeModeEnabled(_ enabled: Bool) -> Bool
    func togglePause()
    func handle(systemEvent: WindowsSystemEvent)
    func handle(trayCommand: WindowsTrayItemID)
    func beginTermination()
    func ensureHookStopped(waitingForReleaseUpTo timeout: TimeInterval)
}

extension WindowsAppAssembly: FixtureAssembly {}
extension LinuxAppAssembly: FixtureAssembly {}

/// The whole app on fake keyboards. Its real virtual mouse and keyboard are
/// held by the harness, so nothing they send reaches the desktop.
final class Fixture {
    static let desk = LinuxOutput(
        name: "TEST-1", modeWidth: 3840, modeHeight: 2160,
        logicalX: 0, logicalY: 0, logicalWidth: 2649, logicalHeight: 1490)

    let uiThread = LinuxUIThread()
    let layout: LinuxDisplayLayout
    let cursor = FakeCursor()
    let overlay = FakeOverlay()
    let native: LinuxNativeApp
    let trouble = Trouble()
    private let assembly: any FixtureAssembly
    private(set) var statuses: [String] = []
    /// What the tray says besides the state.
    private var news: Set<LinuxNote> = []
    private let own = OwnDevices()
    private var log: [Caught] = []
    private let lock = NSLock()
    private var isReading = true
    private var loopExitCode: Int32?
    private let done = DispatchSemaphore(value: 0)
    private let folder: String

    /// - Parameters:
    ///   - blocker: called for every key code on the input thread.
    ///   - core: called when Core asks for the time while it handles a key.
    init(
        layout: LinuxDisplayLayout? = nil, packagedDefault: Data? = nil, blocker: @escaping @Sendable () -> Void = {},
        windowSource: (any LinuxWindowSource)? = nil, pointerActions: WindowsPointerActionsPreference? = nil,
        profile: String? = nil, legacy: Bool = false, core: @escaping @Sendable () -> Void = {}
    ) throws {
        let layout = layout ?? LinuxDisplayLayout(outputs: [Self.desk])!
        self.layout = layout
        folder = NSTemporaryDirectory() + "arpino-selftest-\(getpid())-\(nowNanoseconds())"
        final class Box: @unchecked Sendable { weak var assembly: (any FixtureAssembly)?; var onStatus: (String) -> Void = { _ in }; var onNote: (LinuxNote, Bool) -> Void = { _, _ in } }
        let box = Box()
        let folder = folder
        var seam = FakeKeyboard.seam
        seam.keyCode = { blocker(); return FakeKeyboard.seam.keyCode($0) }
        seam.mayOpen = { [trouble] path in
            guard FakeKeyboard.seam.mayOpen(path) else { return false }
            trouble.beforeOpening(path)
            return true
        }
        let revoke = seam.revoke
        seam.revoke = { [trouble] descriptor in
            let result = revoke(descriptor)
            if Thread.current.name == "arpino.rescue" { trouble.slowRemoval.pass() }
            return result
        }
        let isOpened = seam.isOpenedByDesktop
        // Really asks KWin, which opens these devices although nothing they
        // send reaches it.
        seam.isOpenedByDesktop = { [trouble] nodes in !trouble.refuses && isOpened(nodes) }
        let monitors: @Sendable () -> [WindowsMonitorRecord] = { layout.monitors }
        var native = try makeLinuxAppServices(
            uiThread: uiThread, layout: { layout }, overlay: overlay.surfaces(uiThread, monitors),
            cursor: cursor, windowSource: windowSource, seam: seam, ownPathPrefix: OwnDevices.pathPrefix,
            prepareOwnDevice: { [own] in own.take($0) }, configurationRoot: { folder }, renderTray: { _ in },
            onEmergency: { box.assembly?.emergencyReleaseAndPause() },
            onHookStatus: { box.onStatus("\($0)"); box.assembly?.hookStatusChanged($0) },
            onNote: { box.onNote($0, $1) })
        native.services.openFolder = { _ in }
        native.services.pointerActions = pointerActions
        if let packagedDefault { native.services.packagedDefault = { packagedDefault } }
        native.services.nowNanoseconds = {
            if Thread.current.name == "arpino.input" { core() }
            return nowNanoseconds()
        }
        self.native = native

        if !legacy {
            let config = URL(fileURLWithPath: folder).appendingPathComponent("arpino")
            try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
            let exact = #"{"controls":{"guided":false}}"#
            let data = profile.map { Data($0.utf8) } ?? packagedDefault ?? Data(exact.utf8)
            try data.write(to: config.appendingPathComponent("config.json"))
            native.services.pointerActions = pointerActions ?? .init(savedOn: true, save: { _ in true }, show: { _ in })
            assembly = LinuxAppAssembly(services: native.services, targets: makeLinuxCoreTargets(native),
                shown: { [overlay] in overlay.record(window: $0?.geometry.scope == .window) },
                connect: { [input = native.input] in input.attachCore($0, location: $1) })
        } else {
            assembly = WindowsAppAssembly(services: native.services)
        }
        box.assembly = assembly
        box.onStatus = { [unowned self] status in lock.withLock { statuses.append(status) } }
        box.onNote = { [unowned self] note, isOn in
            lock.withLock { if isOn { news.insert(note) } else { news.remove(note) } }
        }
        let reader = Thread { [self] in readOutput() }
        reader.start()
        let ui = Thread { [self] in
            let code = uiThread.run()
            lock.withLock { loopExitCode = code }
            done.signal()
        }
        ui.stackSize = 8 << 20
        ui.start()
        let assembly = assembly
        uiThread.post { assembly.start() }
        try wait(5, "Arpino to be ready (\(String(describing: phase)), \(statuses))") { phase == .ready && statuses.contains("running") }
    }

    private func readOutput() {
        var x: Int32 = -1, y: Int32 = -1
        while lock.withLock({ isReading }) {
            let devices = own.all
            var waits = devices.map { pollfd(fd: $0.reader.descriptor, events: Int16(POLLIN), revents: 0) }
            _ = poll(&waits, nfds_t(waits.count), 50)
            var fresh: [Caught] = []
            for (isMouse, reader) in devices {
                for event in reader.drain() {
                    let edge = event.value == 1 ? "down" : event.value == 0 ? "up" : "repeat"
                    switch (event.type, event.code) {
                    case (EventType.key, _):
                        fresh.append(Caught(time: event.ns, text: "\(isMouse ? "button" : "key") \(event.code) \(edge)"))
                    case (EventType.absolute, 0) where isMouse: x = event.value
                    case (EventType.absolute, 1) where isMouse: y = event.value
                    case (EventType.relative, _): fresh.append(Caught(time: event.ns, text: "wheel \(event.code) \(event.value)"))
                    case (EventType.synchronize, 0) where isMouse && x >= 0 && y >= 0:
                        let logicalX = Double(x) * Double(layout.logicalWidth) / 65536
                        let logicalY = Double(y) * Double(layout.logicalHeight) / 65536
                        let scale = layout.entries[0].scale
                        cursor.moved(to: Int32(logicalX.rounded()), Int32(logicalY.rounded()))
                        let text = "at \(Int(logicalX * scale)),\(Int(logicalY * scale))"
                        if (lock.withLock({ log } ) + fresh).last(where: { $0.text.hasPrefix("at") })?.text != text {
                            fresh.append(Caught(time: event.ns, text: text, absolute: (x, y)))
                        }
                    default: break
                    }
                }
                guard reader.isGone else { continue }
                own.forget(reader)
                fresh.append(Caught(time: nowNanoseconds(), text: isMouse ? "mouse removed" : "keyboard removed",
                                    deviceRemoved: true))
                if isMouse { (x, y) = (-1, -1) }
            }
            if !fresh.isEmpty { lock.withLock { log += fresh.sorted { $0.time < $1.time } } }
        }
    }

    /// "button 272" or "key 42", for each that Arpino holds down, as the
    /// kernel has it.
    var down: [String] { own.down }
    var exitCode: Int32? { lock.withLock { loopExitCode } }
    var notes: Set<LinuxNote> { lock.withLock { news } }
    var phase: RuntimePhase? { assembly.diagnostics.runtimePhase }
    /// For the message of a check that failed.
    var state: String {
        "\(phase.map { "\($0)" } ?? "none"), grid \(overlay.isVisible ? "shown" : "hidden"), said \(lock.withLock { statuses }), notes \(notes), captured \(caught.suffix(6).map(\.text))"
    }
    var caught: [Caught] { lock.withLock { log } }
    // Device removal comes from the reader, sometimes after the next
    // keyboard is ready. Retain it for diagnostics without counting it as
    // input emitted by Arpino during ordinary typing or preview.
    var sent: [String] { caught.compactMap { $0.deviceRemoved ? nil : $0.text } }
    func clearCaught() { lock.withLock { log = [] }; overlay.forgetTimes() }
    func count(_ status: String) -> Int { lock.withLock { statuses.filter { $0.contains(status) }.count } }

    func openGrid(_ keyboard: FakeKeyboard) throws {
        keyboard.tap(97)
        try wait(2, "the grid to open (\(String(describing: phase)), \(statuses))") { overlay.isVisible && phase == .previewing }
    }

    func waitClosed() throws {
        try wait(3, "the session to close (\(String(describing: phase)))") { !overlay.isVisible && phase != .previewing }
    }

    func onUI(_ body: @escaping (any FixtureAssembly) -> Void) {
        let assembly = assembly, finished = DispatchSemaphore(value: 0)
        uiThread.post { body(assembly); finished.signal() }
        _ = finished.wait(timeout: .now() + 5)
    }

    func end() {
        native.input.releaseEverything()
        if exitCode == nil {
            onUI { $0.ensureHookStopped(waitingForReleaseUpTo: 1) }
            uiThread.quit(exitCode: 0)
        }
        _ = done.wait(timeout: .now() + 3)
        lock.withLock { isReading = false }
        usleep(100_000)
        try? FileManager.default.removeItem(atPath: folder)
    }
}
