import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// Reads the keyboards on its own thread. Counterpart of the Windows
/// keyboard hook and the Mac's activation tap; every decision is in
/// `LinuxInputEngine`.
///
/// `start`, `stop`, `wake`, `revokeOutput` and `releaseEverything` may be
/// called from any thread. Status callbacks come on the input thread and must
/// not block.
public final class LinuxKeyboardInput: @unchecked Sendable {
    private enum Phase { case idle, running, stopping }

    private let runtime: LinuxKeyboardTarget
    private let windows: LinuxWindowProvider?
    private let pauseRoute: LinuxPauseRoute?
    private let pointerLocation: @Sendable () -> DesktopPoint?
    private let seam: LinuxInputSeam
    private let keyboard: LinuxKeyboardOutput
    private let pointer: LinuxPointerOutput
    private let gate: LinuxOutputGate
    private let guardian: LinuxStuckGuard
    private let onStatus: @Sendable (WindowsHookStatus) -> Void
    private let onEmergency: @Sendable () -> Void
    /// Pointer readings will be wanted: a tap may be starting, or a session is open.
    private let onPointerNeeded: @Sendable (Bool) -> Void
    /// Something keeps the grid closed (true), or no longer (false).
    private let onNote: @Sendable (LinuxNote, Bool) -> Void

    private let wakeUp = LinuxWakeUp()
    /// Held for a moment only, never during a call into Core or the kernel.
    private let lock = NSLock()
    // Under `lock`.
    private var phase = Phase.idle
    private var thread: Thread?
    private var finished: DispatchSemaphore?
    /// Of the run of this moment.
    private var rescue: LinuxRescue?
    private var stopRequest: (disconnecting: Bool, command: RuntimeEmergencyReleaseCommand?)?
    private var needsBaseline = false

    /// Keyboards that turned out to be mice as well. Input thread; kept from
    /// one run to the next.
    private var excluded: Set<String> = []
    /// Keyboards of an earlier run with a key that may still be stuck in the
    /// desktop. Kept, and tried again, until that is settled.
    private var unsettled: [LinuxInputDevice] = []

    /// Times the input thread has woken, for the idle check.
    public private(set) var wakeUps = 0
    /// How long after the key release that opened a session its keyboard was
    /// Arpino's alone, for the self-test.
    public private(set) var takeDelays: [UInt64] = []
    /// Devices whose event filter the kernel refused, for the self-test.
    public private(set) var refusedFilters = 0

    init(
        runtime: LinuxKeyboardTarget, pointerLocation: @escaping @Sendable () -> DesktopPoint?,
        keyboard: LinuxKeyboardOutput, pointer: LinuxPointerOutput, gate: LinuxOutputGate,
        guardian: LinuxStuckGuard, seam: LinuxInputSeam = .system,
        windows: LinuxWindowProvider? = nil, pauseRoute: LinuxPauseRoute? = nil,
        onPointerNeeded: @escaping @Sendable (Bool) -> Void,
        onNote: @escaping @Sendable (LinuxNote, Bool) -> Void,
        onEmergency: @escaping @Sendable () -> Void,
        onStatus: @escaping @Sendable (WindowsHookStatus) -> Void
    ) {
        self.runtime = runtime
        self.windows = windows
        self.pauseRoute = pauseRoute
        self.pointerLocation = pointerLocation
        self.keyboard = keyboard
        self.pointer = pointer
        self.gate = gate
        self.guardian = guardian
        self.seam = seam
        self.onPointerNeeded = onPointerNeeded
        self.onNote = onNote
        self.onEmergency = onEmergency
        self.onStatus = onStatus
    }

    // MARK: Any thread

    /// Starts reading, and returns once the keyboards are open or it failed.
    /// The order of the token checks is that of the Windows hook and the Mac tap.
    /// This is the only place that lets Arpino press and move again after a
    /// revocation, and only if nothing was revoked while it ran.
    public func start() -> Bool {
        let epoch = gate.epoch
        guard let token = runtime.issueInputStartToken() else { return false }
        let begun = DispatchSemaphore(value: 0), ended = DispatchSemaphore(value: 0)
        let claimed = lock.withLock { () -> Bool in
            guard phase == .idle else { return false }
            phase = .running
            finished = ended
            stopRequest = nil
            needsBaseline = false
            return true
        }
        guard claimed else {
            // The last run has not ended yet. The app must not believe that it
            // listens, so it hears of this, and tries again.
            onStatus(.failedToInstall(code: UInt32(EBUSY)))
            return false
        }
        // Each run has its own keyboard and mouse, so nothing that still
        // happens to those of an earlier one can reach it. What is sent before
        // the desktop has opened them would be lost, so that comes first.
        let created = keyboard.device.restore() && pointer.restore()
        var isUsable = false
        if created, let keys = keyboard.node, let mouse = pointer.node {
            isUsable = seam.isOpenedByDesktop([keys, mouse])
        }
        guard isUsable, token() else {
            if !created { releaseEverything() }
            lock.withLock { phase = .idle; finished = nil }
            ended.signal()
            // The app tries again after a while, and says so if that is no use.
            // The state comes first, then the note that explains it.
            if !isUsable { onStatus(.failedToInstall(code: UInt32(ETIMEDOUT))) }
            onNote(.virtualInputUnavailable, !created)
            onNote(.outputNotAccepted, created && !isUsable)
            return false
        }
        onNote(.virtualInputUnavailable, false)
        onNote(.outputNotAccepted, false)
        let result = StartResult()
        let thread = Thread { [self] in
            Thread.current.name = "arpino.input"
            run(token: token, epoch: epoch, result: result, begun: begun)
            lock.withLock { phase = .idle; self.thread = nil; rescue = nil; finished = nil }
            ended.signal()
        }
        thread.stackSize = 4 << 20
        lock.withLock { self.thread = thread }
        thread.start()
        begun.wait()
        return result.succeeded
    }

    private final class StartResult: @unchecked Sendable { var succeeded = false }

    /// Stops reading. Output stops at once; the thread gets half a second to
    /// let go in good order, then everything is taken away from here. Called
    /// on the input thread itself (from inside Core), it only asks, and the
    /// thread stops when the decision in progress is done.
    public func stop(disconnectingRuntime: Bool, emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?) {
        gate.revoke()
        onNote(.virtualInputUnavailable, false)
        onNote(.outputNotAccepted, false)
        let (ended, isOwnThread) = lock.withLock { () -> (DispatchSemaphore?, Bool) in
            guard phase == .running else { return (nil, false) }
            phase = .stopping
            stopRequest = (disconnectingRuntime, emergencyReleaseCommand)
            return (finished, Thread.current === thread)
        }
        guard let ended else { return }
        wakeUp.signal()
        if isOwnThread { return }
        if ended.wait(timeout: .now() + 0.5) == .success { return }
        releaseEverything()
        onStatus(.lost)
    }

    /// No press, move or scroll from now on, until the next `start`.
    public func revokeOutput() { gate.revoke() }

    /// Takes every keyboard, key and button away from Arpino at once, whatever
    /// any other thread is doing or holding. The input thread, once it can go
    /// on, finds nothing left and ends by itself.
    public func releaseEverything() {
        gate.close()
        if let rescue = currentRescue {
            rescue.fire()
        } else {
            _ = LinuxRescue.bounded { [keyboard] in keyboard.device.remove() }
            pointer.remove()
        }
        gate.settle()
    }

    var currentRescue: LinuxRescue? { lock.withLock { rescue } }

    /// Something other than a key may have ended or started a session.
    public func wake() { wakeUp.signal() }

    /// Keys may have changed unseen (after unlocking).
    public func resynchronize() {
        lock.withLock { needsBaseline = true }
        wakeUp.signal()
    }

    // MARK: The input thread

    /// The session is made before the engine that has to prepare it.
    private final class SessionStart: @unchecked Sendable {
        var body: (() -> Bool)?
        func run() -> Bool { body?() ?? false }
    }

    private enum Opened {
        case nothing, unreadable
        case other(LinuxOtherDevice)
        case keyboard(LinuxInputDevice, held: Set<UInt16>)
    }

    private func openInput(_ node: String, id: LinuxDeviceID, rescue: LinuxRescue) -> Opened {
        guard node.hasPrefix("event") else { return .nothing }
        // Without an answer it is not known whose it is, so nothing is opened.
        guard let path = inputPhysicalPath(ofNode: node) else { return .unreadable }
        guard seam.mayOpen(path) else { return .nothing }
        let descriptor = arpino_input_open("/dev/input/" + node)
        var isKept = false
        defer { if descriptor >= 0, !isKept { close(descriptor) } }
        // If not even the kernel says what this is, it may be a keyboard.
        guard let found = describeInputDevice(descriptor) ?? describeInputDevice(ofNode: node) else { return .unreadable }
        guard let device = seam.describe(found) else { return .nothing }
        let role = LinuxDeviceClassifier.role(of: device)
        let isMissed = role.isEssential ? Opened.unreadable : .nothing
        guard descriptor >= 0, role != .ignored else { return isMissed }
        // Without the filter Arpino is woken more often, no more: every event
        // is looked at again when it is read.
        if arpino_input_filter(descriptor, role == .keyboard ? 0 : 1) < 0 { refusedFilters += 1 }
        isKept = true   // from here on the device itself closes it
        guard role == .keyboard else {
            guard let opened = LinuxOtherDevice(id: id, descriptor: descriptor, seam: seam), opened.held() != nil
            else { return isMissed }
            return .other(opened)
        }
        guard let opened = LinuxInputDevice(
            id: id, node: node, identity: "\(node) \(device.name) \(device.physicalPath)",
            descriptor: descriptor, seam: seam), let held = opened.startAfresh()
        else { return .unreadable }
        opened.register(with: rescue)
        return .keyboard(opened, held: held)
    }

    private func run(
        token: @escaping LinuxKeyboardTarget.StartCheck, epoch: UInt64, result: StartResult, begun: DispatchSemaphore
    ) {
        var devices: [LinuxInputDevice] = []
        func device(_ id: LinuxDeviceID) -> LinuxInputDevice? { devices.first { $0.id == id } }
        let (keyboard, pointer, guardian, gate) = (keyboard, pointer, guardian, gate)
        let (runtime, wakeUp, pointerLocation) = (runtime, wakeUp, pointerLocation)
        var others: [LinuxOtherDevice] = []
        var told: [LinuxNote] = []
        var rescue: LinuxRescue!
        // Watch for new devices before looking at those there are.
        let watch = arpino_watch_open("/dev/input", 1)
        defer { if watch >= 0 { close(watch) } }

        var nextID: LinuxDeviceID = 1
        let table = LinuxDeviceTable(port: LinuxDeviceTable.Port(
            changed: {
                let news = readWatch(watch)
                return news.result < 0 ? nil : (news.names, news.new)
            },
            all: inputEventNodes, exists: { access("/dev/input/" + $0, F_OK) == 0 },
            isThere: { id in
                (device(id)?.descriptor ?? others.first { $0.id == id }?.descriptor).map(arpino_input_is_there) == 1
            },
            open: { [self] node in
                defer { nextID += 1 }
                switch openInput(node, id: nextID, rescue: rescue) {
                case .nothing: return .nothing
                case .unreadable: return .unreadable
                case .other(let opened):
                    others.append(opened)
                    return .other(opened.id)
                case .keyboard(let opened, let held):
                    devices.append(opened)
                    return .keyboard(opened.id, held: held, isExcluded: excluded.contains(opened.identity))
                }
            },
            close: { id in others.removeAll { $0.id == id } },
            held: { id in others.first { $0.id == id }?.held() },
            unsettled: { [self] in
                unsettled.removeAll { $0.settle() }
                return unsettled.map { "a key of " + $0.node }
            }))
        let queue = LinuxEventQueue(
            readKeys: { device($0)?.read() ?? LinuxKeyRead(events: [], end: .gone) },
            readPointers: {
                var found: [LinuxPointerSighting]? = []
                for other in others {
                    if let events = other.read() { found? += events } else { table.doubt(other.id); found = nil }
                }
                return found
            })
        nonisolated(unsafe) let custody = LinuxKeyCustody(port: LinuxKeyboardPort(
            grab: { id in
                // The guard watches before there is anything to guard.
                guardian.arm(.keys, rescue)
                return device(id)?.grab() ?? .gone
            },
            ungrab: { device($0)?.ungrab() ?? true },
            // Giving back failed, so nothing less than the end of the run will do.
            drop: { _ in rescue.fire() },
            isAtRest: { device($0)?.isAtRest() == true }, isHandled: { queue.drain($0) },
            isUntouched: { device($0)?.isUntouched(reading: queue) == true },
            settle: { device($0)?.settle() ?? true },
            emit: { keyboard.send($0, plannedIn: epoch, through: gate) },
            removeOutput: { _ = LinuxRescue.bounded { keyboard.device.remove() } }))
        // Known before the first keyboard is opened, so that nothing is ever
        // held that `releaseEverything` does not know of.
        rescue = LinuxRescue {
            // Waits for nothing: the keyboards do not have to stay taken
            // because a write hangs.
            gate.close(ending: epoch)
            custody.markReleased()
            wakeUp.signal()
        }
        rescue.add { gate.settle() }
        for own in [keyboard.device.current, pointer.own.current].compactMap({ $0 }) {
            rescue.add { own.remove() }
        }
        lock.withLock { self.rescue = rescue }
        guardian.begin(.keys)

        let prepareSession = SessionStart()
        let session = runtime.session(
            nowNanoseconds: { nowNanoseconds() },
            pointerLocation: { prepareSession.run() ? pointerLocation() : nil },
            recheckPointer: pointerLocation,
            sampleHeldButtons: { table.heldAtPress() },
            onSlowDecision: { [onStatus] in onStatus(.slowDecision(nanoseconds: $0)) })
        let rounds = LinuxInputRounds(queue: queue, table: table, now: { nowNanoseconds() }) { watchPointer in
            LinuxInputEngine(
                custody: custody, session: session, now: { nowNanoseconds() },
                sessionNeedsKeyboard: { [windows] in
                    runtime.isOpen || windows?.isObserving == true
                },
                revokeOutput: { gate.revoke() }, watchPointer: watchPointer,
                heldButtons: { table.heldButtons() },
                closeSession: { runtime.close() },
                interruptOnScroll: { runtime.close(scrolling: true) },
                openings: runtime.legacy, pauseRoute: pauseRoute,
                onNote: { [onNote] note, isOn in
                    if isOn { told.append(note) } else { told.removeAll { $0 == note } }
                    onNote(note, isOn)
                })
        }
        let engine = rounds.engine!
        prepareSession.body = { [unowned engine] in engine.prepareSession() }

        defer {
            // Never leave with a keyboard held, whatever path led here.
            gate.revoke()
            custody.forceRelease()
            pointer.releaseButtons()
            rescue.fire()
            guardian.end(.keys)
            guardian.arm(.keys, nil)
            onPointerNeeded(false)
            queue.forget()
            prepareSession.body = nil
            unsettled += devices.filter(\.isUnsettled)
            // Closes the others, once the rescue is done with them too.
            (devices, others) = ([], [])
            // A key that may be stuck stays so, and stays said, until the next run.
            for note in told where note != .deviceUnreadable || unsettled.isEmpty { onNote(note, false) }
            rescue = nil
        }

        engine.restartGestures()
        if !unsettled.isEmpty { onNote(.deviceUnreadable, false) }  // the engine says it again if it is still so
        var outcome = rounds.lookAround()

        guard token() else {
            begun.signal()
            return
        }
        // With the emergency keys already held, listening starts only to be
        // paused at once in the usual way.
        if outcome != .emergency, watch < 0 || (devices.isEmpty && table.hasUnreadable) || outcome != .running
            || !gate.authorise(startedAt: epoch) {
            engine.streamWasLost()
            onStatus(.failedToInstall(code: UInt32(watch < 0 ? -watch : EACCES)))
            begun.signal()
            return
        }
        result.succeeded = true
        onStatus(.running)
        begun.signal()

        var pointerWasNeeded = false
        while outcome == .running {
            guardian.end(.keys)
            guardian.arm(.keys, custody.hasGrab ? rescue : nil)
            let pointerNeeded = rounds.isWatchingPointers || custody.hasGrab || runtime.isOpen
            if pointerNeeded != pointerWasNeeded {
                pointerWasNeeded = pointerNeeded
                onPointerNeeded(pointerNeeded)
            }

            var descriptors = [
                pollfd(fd: wakeUp.descriptor, events: Int16(POLLIN), revents: 0),
                pollfd(fd: watch, events: Int16(POLLIN), revents: 0),
            ]
            descriptors += devices.map { pollfd(fd: $0.descriptor, events: Int16(POLLIN), revents: 0) }
            if rounds.isWatchingPointers {
                descriptors += others.map { pollfd(fd: $0.descriptor, events: Int16(POLLIN), revents: 0) }
            }
            let error = arpino_poll(&descriptors, Int32(descriptors.count), rounds.nextRound ?? .max)
            if error < 0 {
                outcome = .failed(code: -error)
                break
            }
            wakeUps += 1
            guardian.begin(.keys)
            if descriptors[0].revents != 0 { wakeUp.clear() }

            let (stop, baseline) = lock.withLock { () -> ((Bool, RuntimeEmergencyReleaseCommand?)?, Bool) in
                defer { needsBaseline = false }
                return (stopRequest, needsBaseline)
            }
            if let stop {
                engine.stop(disconnectingRuntime: stop.0, emergencyReleaseCommand: stop.1)
                gate.whenComplete { [onStatus] in onStatus(.stopped) }
                return
            }

            outcome = rounds.round(
                held: { device($0)?.held() },
                beforeEach: {
                    guardian.begin(.keys)  // each decision gets the full time
                    // Core may ask for a stop from inside a decision.
                    return lock.withLock { stopRequest == nil }
                })
            takeDelays = rounds.takeDelays
            for id in rounds.mice { excluded.formUnion(devices.filter { $0.id == id }.map(\.identity)) }

            if baseline { rounds.startAfresh() }
            if outcome == .running { outcome = engine.reconcile() }
            // Let go from another thread: this run is over.
            if custody.wasForceReleased, outcome == .running { outcome = .failed(code: 0) }
        }

        pointer.releaseButtons()
        if outcome == .emergency {
            // Everything is let go and no key is read any more. The app now
            // pauses, and as part of that stops this run in the usual way.
            guardian.end(.keys)
            guardian.arm(.keys, nil)
            onEmergency()
            let end = nowNanoseconds() + 3_000_000_000
            while true {
                if let stop = lock.withLock({ stopRequest }) {
                    engine.stop(disconnectingRuntime: stop.disconnecting, emergencyReleaseCommand: stop.command)
                    gate.whenComplete { [onStatus] in onStatus(.stopped) }
                    return
                }
                let now = nowNanoseconds()
                guard now < end else { break }  // the UI thread does not answer
                var wait = pollfd(fd: wakeUp.descriptor, events: Int16(POLLIN), revents: 0)
                _ = poll(&wait, 1, Int32((end - now) / 1_000_000) + 1)
                wakeUp.clear()
            }
        }
        engine.streamWasLost()
        onStatus(.lost)
    }
}
