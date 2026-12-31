import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore

struct FakeGestureContext: WindowsHookGestureContext {
    var bindings: ActivationGestureBindings
}

final class FakeRuntime: WindowsHookRuntime {
    var context: FakeGestureContext?
    var keys: [String] = []
    var gestures: [ModifierActivationGesture] = []
    var disconnects = 0
    var consumes: (NormalizedInputEvent) -> Bool = { _ in false }
    var onGesture: () -> Void = {}
    var onKey: (NormalizedInputEvent) -> Void = { _ in }
    var onDisconnect: () -> Void = {}

    var activationGestureContext: FakeGestureContext? { context }
    var activationClockNanoseconds: UInt64 { 1 }
    func handleInput(
        _ event: NormalizedInputEvent, pointerLocation: @autoclosure () -> DesktopPoint?
    ) -> InputRouting {
        onKey(event)
        keys.append(event.physicalKey + (event.phase == .down ? (event.isRepeat ? " repeat" : " down") : " up"))
        return consumes(event) ? .consume : .passThrough
    }
    func handleModifierGesture(
        _ gesture: ModifierActivationGesture, context: FakeGestureContext,
        release: ModifierGestureRelease, pointerLocation: @autoclosure () -> DesktopPoint?
    ) -> Bool {
        gestures.append(gesture)
        onGesture()
        return true
    }
    func modifierStateChanged() {}
    func inputObservedWithoutRouting() {}
    func issueInputStartToken() -> Int? { 1 }
    func permitsInputStart(_ token: Int) -> Bool { true }
    func inputStreamDisconnected(
        failure: RuntimeSafetyFailure, emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?
    ) -> Bool {
        disconnects += 1
        onDisconnect()
        return true
    }
}

/// What the desktop believes, given everything that reached it. It treats
/// each device on its own and ignores a release it saw no press for, as
/// libinput does.
struct SimulatedDesktop {
    static let arpinoKeyboard: LinuxDeviceID = 999
    var down: [LinuxDeviceID: Set<UInt16>] = [:]
    var log: [String] = []
    var orphanReleases = 0

    var isNothingDown: Bool { down.values.allSatisfy(\.isEmpty) }

    mutating func receive(_ code: UInt16, isDown: Bool, from device: LinuxDeviceID) {
        if isDown {
            guard down[device, default: []].insert(code).inserted else { return }
            log.append("\(code) down")
        } else if down[device]?.remove(code) != nil {
            log.append("\(code) up")
        } else {
            orphanReleases += 1
        }
    }
}

/// What Arpino has open of one keyboard besides the descriptor it reads: a view
/// that gets exactly what the desktop gets. It outlives a taken away grab.
final class SimulatedOpening {
    fileprivate var waiting: [LinuxKeyEvent] = []
    fileprivate var isGone = false
    fileprivate(set) var view: LinuxDesktopView!
    fileprivate(set) var isUnsettled = false
    fileprivate(set) var settle: () -> Bool = { true }
}

/// A device that is no keyboard: a mouse, perhaps with keys on it. What is down
/// on it is so whether or not anyone reads its events.
struct SimulatedOther {
    var held: Set<UInt16> = []
    /// Its events can be read, and the kernel says what is down on it.
    var isReadable = true, isAskable = true
    /// Arpino tried to read it in vain, so it cannot know what came meanwhile.
    var wasRefused = false
    fileprivate var waiting: [LinuxPointerSighting] = []
}

/// The kernel's side: which keys are down, who holds each keyboard, and the
/// events waiting for Arpino. A grabbed keyboard's events reach only Arpino.
/// Each device has queues of its own.
final class SimulatedKernel: @unchecked Sendable {
    let lock = NSRecursiveLock()
    var time: UInt64 = 1_000_000_000
    /// For tests with the whole app, whose own clocks are real.
    var usesRealTime = false
    static func realTime() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
    /// The keyboards there are, and what is down on them.
    private(set) var physical: [LinuxDeviceID: Set<UInt16>] = [:]
    /// The same for everything else.
    var others: [LinuxDeviceID: SimulatedOther] = [SimulatedKernel.mouse: SimulatedOther()]
    static let mouse: LinuxDeviceID = 50
    /// The files of all of them. The kernel uses a name again at once.
    private(set) var nodes = ["event9": SimulatedKernel.mouse]
    private var changedNodes: [String]? = [], newNodes: Set<String> = []
    func node(of id: LinuxDeviceID) -> String? { nodes.first { $0.value == id }?.key }
    /// The folder of the files can be read.
    var isListable = true
    /// As udev does a moment after a device came: Arpino hears its name again.
    func touch(_ id: LinuxDeviceID) { lock.withLock { if let node = node(of: id) { changedNodes?.append(node) } } }
    /// The kernel drops the news of what came and went.
    func loseNames() { lock.withLock { changedNodes = nil } }

    /// - Parameter node: the name of one that went, if it is used again.
    func plug(_ id: LinuxDeviceID, held: Set<UInt16> = [], isKeyboard: Bool = true, as node: String? = nil) {
        lock.withLock {
            let node = node ?? (0...).lazy.map { "event\(Int(id) + 100 * $0)" }.first { self.nodes[$0] == nil }!
            precondition(nodes[node] == nil && self.node(of: id) == nil)
            nodes[node] = id
            changedNodes?.append(node)
            newNodes.insert(node)
            if isKeyboard { physical[id] = held } else { others[id] = SimulatedOther(held: held) }
        }
    }
    var grabbed: Set<LinuxDeviceID> = []
    private var waiting: [LinuxDeviceID: [LinuxKeyEvent]] = [:]
    private var views: [LinuxDeviceID: [SimulatedOpening]] = [:]
    /// Keyboards of which the kernel dropped events.
    private var lossy: Set<LinuxDeviceID> = []
    /// Keyboards that cannot be opened.
    var unopenable: Set<LinuxDeviceID> = []
    /// Their file is there, but they go while Arpino asks what they are.
    var fleeting: Set<LinuxDeviceID> = []
    /// Nothing for Arpino.
    var strangers: Set<LinuxDeviceID> = []
    /// The kernel changes a key's state first and hands the event over a moment
    /// later, with the end of the frame. While false, that moment lasts. Who
    /// gets the event depends on the grab at the time it is handed over.
    var handsOver = true { didSet { finish() } }
    /// The same for these keyboards alone.
    var holdsBack: Set<LinuxDeviceID> = [] { didSet { finish() } }
    private func finish() {
        guard handsOver else { return }
        let ready = unfinished.filter { !holdsBack.contains($0.device) }
        unfinished.removeAll { !holdsBack.contains($0.device) }
        ready.forEach(deliver)
    }
    private var unfinished: [LinuxKeyEvent] = []
    var desktop = SimulatedDesktop()
    var grabResult: LinuxGrabResult = .grabbed
    /// Keyboards another program holds. It alone gets what happens on them.
    var busy: Set<LinuxDeviceID> = []
    /// Releases only that program saw. Neither the desktop nor Arpino can know
    /// of them until the key is used again.
    private(set) var stolen: [LinuxDeviceID: Set<UInt16>] = [:]
    var emitWorks = true
    /// Whether a release can be completed on the keyboard itself, and how
    /// often one was.
    var completionWorks = true
    private(set) var completed = 0
    /// A release that was completed although the desktop had no need of it.
    private(set) var wrongCompletions: [String] = []
    /// Exactly what Arpino's own keyboard sent; the desktop ignores repeats.
    var emitted: [LinuxKeyEmission] = []
    var grabCount = 0
    var ungrabCount = 0
    /// Runs inside the next question whether every key is up, just before the
    /// answer.
    var duringRestCheck: (() -> Void)?
    /// Runs inside the next grab call, just before it takes effect.
    var duringGrab: (() -> Void)?
    /// The same, just after.
    var afterGrab: (() -> Void)?
    /// Runs inside the next ungrab call. The desktop already gets the events
    /// then: the kernel clears the grab first and waits afterwards.
    var duringUngrab: (() -> Void)?
    var ungrabWorks = true
    /// Closed or revoked: the kernel has taken the keyboard back for good.
    var closed: Set<LinuxDeviceID> = []
    /// Each run opens a keyboard anew, and can only close what it opened.
    private var openings: [LinuxDeviceID: Int] = [:]
    private func isOpen(_ id: LinuxDeviceID) -> Bool { openings[id] != nil && !closed.contains(id) }
    func opening(of id: LinuxDeviceID) -> Int { lock.withLock { openings[id, default: 0] } }
    /// Each run has a keyboard of its own to send from.
    private(set) var output = 1
    private var removedOutputs: Set<Int> = []
    var outputIsRemoved: Bool { lock.withLock { removedOutputs.contains(output) } }
    /// Runs inside each send, before anything goes out, without the lock.
    var beforeEmit: (() -> Void)?
    /// The next event happens in the same microsecond as the last one.
    var nextIsTied = false
    /// Every event on any device, in the order it happened, and whether the
    /// desktop got it.
    struct Happening {
        var time: UInt64, device: LinuxDeviceID?, code: UInt16, value: Int32, toDesktop: Bool
        /// Another program has the keyboard.
        var isHidden = false
        /// Something was down at that moment on a device that is no keyboard.
        var isHeldElsewhere = false
    }
    private(set) var history: [Happening] = []

    func tick() -> UInt64 {
        if nextIsTied, !usesRealTime { nextIsTied = false; return time }
        time = usesRealTime ? max(time + 1, Self.realTime()) : time + 1_000
        return time
    }
    var clock: UInt64 { usesRealTime ? Self.realTime() : lock.withLock { time } }

    func key(_ code: UInt16, _ value: Int32, on device: LinuxDeviceID) {
        lock.withLock {
            if value == 1 { physical[device, default: []].insert(code) }
            if value == 0 { physical[device, default: []].remove(code) }
            let event = LinuxKeyEvent(device: device, code: code, value: value, timeNanoseconds: tick())
            if handsOver { deliver(event) } else { unfinished.append(event) }
        }
    }

    private func deliver(_ event: LinuxKeyEvent) {
        let (device, code) = (event.device, event.code), isHidden = busy.contains(device)
        let toDesktop = !grabbed.contains(device) && !isHidden
        history.append(Happening(
            time: event.timeNanoseconds, device: device, code: code, value: event.value, toDesktop: toDesktop,
            isHidden: isHidden, isHeldElsewhere: others.values.contains { !$0.held.isEmpty }))
        if isHidden, event.value == 0 {
            stolen[device, default: []].insert(code)
        }
        guard !isHidden else { return }
        if toDesktop {
            stolen[device]?.remove(code)
            if event.value != 2 { desktop.receive(event.code, isDown: event.value == 1, from: device) }
            for view in views[device] ?? [] { view.waiting.append(event) }
        }
        guard isOpen(device) else { return }
        waiting[device, default: []].append(event)
    }

    /// On a device that is no keyboard. Nil: the kernel dropped what waited
    /// there, and this moment is the mark it leaves.
    func pointer(_ kind: WindowsPointerObservation.Kind?, on id: LinuxDeviceID? = nil) {
        lock.withLock {
            guard let id = id ?? others.keys.min(), others[id] != nil else { return }
            let time = tick()
            switch kind {
            case .button(let index, true): others[id]!.held.insert(Key.mouseLeft + UInt16(index))
            case .button(let index, false): others[id]!.held.remove(Key.mouseLeft + UInt16(index))
            case nil: others[id]!.waiting = []
            default: break
            }
            history.append(Happening(time: time, device: nil, code: 0, value: 1, toDesktop: true))
            others[id]!.waiting.append(LinuxPointerSighting(time: time, kind: kind))
        }
    }

    /// A button or a key on a mouse goes down, or up if it is down.
    func toggle(_ code: UInt16, on id: LinuxDeviceID) {
        lock.withLock {
            guard let isDown = others[id]?.held.contains(code) else { return }
            if let index = LinuxKeyTable.mouseButtonIndex(code) {
                return pointer(.button(index: index, isDown: !isDown), on: id)
            }
            if isDown { others[id]!.held.remove(code) } else { others[id]!.held.insert(code) }
            pointer(.scroll, on: id)
        }
    }

    /// SYN_DROPPED: what waits on this keyboard is lost.
    func loseEvents(of device: LinuxDeviceID) {
        lock.withLock {
            guard isOpen(device) else { return }
            waiting[device] = nil
            lossy.insert(device)
        }
    }

    func unplug(_ device: LinuxDeviceID) {
        lock.withLock {
            if let node = node(of: device) { nodes[node] = nil; changedNodes? += [node, node] }   // said twice
            guard others.removeValue(forKey: device) == nil else { return }
            desktop.down[device] = nil
            stolen[device] = nil
            busy.remove(device)
            physical[device] = nil
            unfinished.removeAll { $0.device == device }
            views[device]?.forEach { $0.isGone = true }
            views[device] = nil
            close(device)
        }
    }

    /// Closing or revoking what Arpino has open of a keyboard.
    func close(_ id: LinuxDeviceID, opening: Int? = nil) {
        lock.withLock {
            guard opening == nil || opening == openings[id] else { return }
            closed.insert(id)
            grabbed.remove(id)
            waiting[id] = nil
            lossy.remove(id)
        }
    }

    /// Opened anew, for a new run: nothing waits. What is down now?
    func open(_ id: LinuxDeviceID) -> Set<UInt16> {
        lock.withLock {
            openings[id, default: 0] += 1
            closed.remove(id)
            lossy.remove(id)
            waiting[id] = nil
            let opening = SimulatedOpening()
            opening.view = LinuxDesktopView(
                read: { [unowned self, unowned opening] in
                    lock.withLock {
                        defer { opening.waiting = [] }
                        return LinuxKeyRead(events: opening.waiting, end: opening.isGone ? .gone : .complete)
                    }
                },
                held: { [unowned self, unowned opening] in
                    lock.withLock { opening.isGone ? nil : physical[id] ?? [] }
                },
                now: { [unowned self] in lock.withLock { tick() } },
                pause: { [unowned self] in lock.withLock { handsOver = true } })
            opening.settle = { [unowned self, unowned opening] in
                lock.withLock {
                    opening.isUnsettled = !opening.view.settle { code in
                        guard completionWorks else { return false }
                        completed += 1
                        if desktop.down[id]?.contains(code) != true || physical[id]?.contains(code) == true {
                            wrongCompletions.append("\(code) on \(id)")
                        }
                        // The kernel tells only of changes.
                        key(code, 1, on: id); key(code, 0, on: id)
                        return true
                    }
                    return !opening.isUnsettled
                }
            }
            views[id, default: []].append(opening)
            return physical[id] ?? []
        }
    }
    func current(_ id: LinuxDeviceID) -> SimulatedOpening? { lock.withLock { views[id]?.last } }

    /// A new keyboard to send from.
    func makeOutput() -> Int {
        lock.withLock {
            if removedOutputs.contains(output) { output += 1 }
            return output
        }
    }

    /// The kernel lets every key of a removed keyboard go.
    func removeOutput(_ which: Int? = nil) {
        lock.withLock {
            removedOutputs.insert(which ?? output)
            if outputIsRemoved { desktop.down[SimulatedDesktop.arpinoKeyboard] = nil }
        }
    }

    var somethingWaits: Bool {
        lock.withLock { waiting.values.contains { !$0.isEmpty } || !lossy.isEmpty || handsOver && unfinished.contains { !holdsBack.contains($0.device) } }
    }

    /// Arpino's side of opening, for the real table.
    func makeTable(
        isExcluded: @escaping (LinuxDeviceID) -> Bool = { _ in false },
        onOpen: @escaping (LinuxDeviceID, _ opening: Int) -> Void, unsettled: @escaping () -> [String] = { [] }
    ) -> LinuxDeviceTable {
        LinuxDeviceTable(port: LinuxDeviceTable.Port(
            changed: { [self] in lock.withLock { defer { (changedNodes, newNodes) = ([], []) }; return changedNodes.map { ($0, newNodes) } } },
            all: { [self] in lock.withLock { isListable ? nodes.keys.sorted() : nil } },
            exists: { [self] name in lock.withLock { nodes[name] != nil } },
            isThere: { [self] id in lock.withLock { others[id] != nil || physical[id] != nil && !closed.contains(id) } },
            open: { [self] name in
                lock.withLock {
                    let id = nodes[name]!
                    guard fleeting.remove(id) == nil else { unplug(id); return .unreadable }
                    guard !strangers.contains(id) else { return .nothing }
                    if let other = others[id] {
                        if !other.isReadable { others[id]!.wasRefused = true }
                        others[id]!.waiting = []
                        return other.isReadable && other.isAskable ? .other(id) : .unreadable
                    }
                    guard !unopenable.contains(id) else { return .unreadable }
                    let held = open(id)
                    onOpen(id, opening(of: id))
                    return .keyboard(id, held: held, isExcluded: isExcluded(id))
                }
            },
            close: { _ in },
            held: { [self] id in lock.withLock { others[id].flatMap { $0.isAskable ? $0.held : nil } } },
            unsettled: unsettled), retryInterval: 0)
    }

    /// Arpino's side of reading, on the real event queue.
    func makeQueue(_ table: LinuxDeviceTable) -> LinuxEventQueue {
        LinuxEventQueue(
            readKeys: { [self] id in
                lock.withLock {
                    guard !closed.contains(id) else { return LinuxKeyRead(events: [], end: .gone) }
                    defer { waiting[id] = nil }
                    return LinuxKeyRead(events: waiting[id] ?? [], end: lossy.contains(id) ? .eventsLost : .complete)
                }
            },
            readPointers: { [self] in
                lock.withLock {
                    var found: [LinuxPointerSighting]? = []
                    for id in table.others {
                        guard let other = others[id], other.isReadable else {
                            others[id]?.wasRefused = true
                            table.doubt(id)
                            found = nil
                            continue
                        }
                        found? += other.waiting
                        others[id]!.waiting = []
                    }
                    return found
                }
            })
    }

    func port(
        reading queue: LinuxEventQueue, through gate: LinuxOutputGate, plannedIn epoch: UInt64
    ) -> LinuxKeyboardPort {
        LinuxKeyboardPort(
            grab: { [self] id in
                lock.withLock {
                    if let action = duringGrab { duringGrab = nil; action() }
                    guard !closed.contains(id) else { return .gone }
                    guard grabResult == .grabbed, !busy.contains(id) else {
                        return busy.contains(id) ? .busy : grabResult
                    }
                    grabCount += 1
                    grabbed.insert(id)
                    if let action = afterGrab { afterGrab = nil; action() }
                    return .grabbed
                }
            },
            ungrab: { [self] id in
                lock.withLock {
                    ungrabCount += 1
                    guard ungrabWorks, !closed.contains(id) else { return false }
                    grabbed.remove(id)
                    if let action = duringUngrab { duringUngrab = nil; action() }
                    return true
                }
            },
            drop: { [self] in close($0) },
            isAtRest: { [self] id in
                lock.withLock {
                    if let action = duringRestCheck { duringRestCheck = nil; action() }
                    return current(id)?.view.isAtRest() == true
                }
            },
            isHandled: { queue.drain($0) },
            isUntouched: { [self] id in
                lock.withLock { current(id)?.view.isUntouched { queue.ownsPresses($0, on: id) } == true }
            },
            settle: { [self] id in current(id)?.settle() ?? true },
            emit: { [self] key in
                gate.submit(key, plannedIn: epoch, removing: { self.removeOutput() }) {
                    self.beforeEmit?()
                    return self.lock.withLock {
                        guard self.emitWorks, !self.outputIsRemoved else { return false }
                        self.emitted.append(key)
                        self.desktop.receive(key.code, isDown: key.isDown, from: SimulatedDesktop.arpinoKeyboard)
                        return true
                    }
                }
            },
            removeOutput: { [self] in removeOutput() })
    }
}

/// The engine on simulated keyboards. `sessionActive` stands for Core having
/// a grid open.
final class Rig {
    let kernel = SimulatedKernel()
    let runtime = FakeRuntime()
    private(set) var custody: LinuxKeyCustody!
    private(set) var rounds: LinuxInputRounds!
    var engine: LinuxInputEngine { rounds.engine }
    var sessionActive = false
    var watching: Bool { rounds.isWatchingPointers }
    var outcome = LinuxInputOutcome.running
    /// When it was last asked, for the press of a tap, what is held elsewhere.
    private(set) var pressDecidedAt: UInt64 = 0
    /// Whether Core closes the grid when asked to.
    var closesWhenAsked = true
    /// What the tray says.
    var notes: Set<LinuxNote> = []
    let gate = LinuxOutputGate()
    private(set) var rescuer = LinuxRescue()
    private var prepare: (() -> Bool)?
    /// Keyboards of earlier runs with a key that may be stuck.
    private(set) var unsettled: [(id: LinuxDeviceID, opening: SimulatedOpening)] = []

    static let board: LinuxDeviceID = 1
    static let second: LinuxDeviceID = 2

    init(
        bindings: ActivationGestureBindings = .none, held: Set<UInt16> = [],
        devices: [LinuxDeviceID] = [Rig.board]
    ) {
        runtime.context = FakeGestureContext(bindings: bindings)
        for device in devices { kernel.plug(device, held: device == Rig.board ? held : []) }
        begin()
        runtime.consumes = { [unowned self] _ in sessionActive }
        // Core ends its session when it hears that listening ended.
        runtime.onDisconnect = { [unowned self] in sessionActive = false }
    }

    /// A new run of the input thread, as after Resume. The run before it
    /// ended as every run does, with nothing more read.
    func begin() {
        custody?.forceRelease()
        for id in custody?.devices ?? [] {
            if let opening = kernel.current(id), opening.isUnsettled { unsettled.append((id, opening)) }
        }
        gate.revoke()
        (sessionActive, outcome, notes) = (false, .running, [])
        let epoch = gate.epoch, output = kernel.makeOutput()
        let table = kernel.makeTable(
            isExcluded: { [unowned self] in excluded.contains($0) },
            onOpen: { [unowned self] device, opening in
                rescuer.add { [kernel] in kernel.close(device, opening: opening) }
            },
            unsettled: { [unowned self] in
                unsettled.removeAll { $0.opening.settle() }
                return unsettled.map { "a key of \($0.id)" }
            })
        let queue = kernel.makeQueue(table)
        nonisolated(unsafe) let custody = LinuxKeyCustody(port: kernel.port(reading: queue, through: gate, plannedIn: epoch))
        self.custody = custody
        nonisolated(unsafe) weak let rig = self
        rescuer = LinuxRescue { [gate] in
            gate.revoke(ending: epoch)
            custody.markReleased()
        }
        rescuer.add { [kernel] in kernel.removeOutput(output) }
        let session = WindowsHookSession(
            runtime: runtime, nowNanoseconds: { [kernel] in kernel.time },
            pointerLocation: { rig?.prepare?() == true ? DesktopPoint(x: 5, y: 5) : nil },
            sampleHeldButtons: { [unowned self] in
                pressDecidedAt = kernel.time
                return table.heldAtPress()
            })
        rounds = LinuxInputRounds(queue: queue, table: table, now: { [kernel] in kernel.time }) { watchPointer in
            LinuxInputEngine(
                custody: custody, session: session, now: { [kernel] in kernel.time },
                sessionNeedsKeyboard: { [unowned self] in sessionActive },
                revokeOutput: { [gate] in gate.revoke() }, watchPointer: watchPointer,
                heldButtons: { table.heldButtons() },
                closeSession: { [unowned self] in if closesWhenAsked { sessionActive = false } },
                onNote: { [unowned self] in if $1 { notes.insert($0) } else { notes.remove($0) } })
        }
        prepare = { [unowned self] in engine.prepareSession() }
        engine.restartGestures()
        gate.authorise(startedAt: epoch)
        note(rounds.lookAround())
    }

    /// A keyboard is plugged in.
    func attach(_ device: LinuxDeviceID, isExcluded: Bool = false) {
        if isExcluded { excluded.insert(device) }
        kernel.plug(device)
        note(rounds.lookAround())
    }
    private var excluded: Set<LinuxDeviceID> = []

    private func note(_ result: LinuxInputOutcome) { if result != .running { outcome = result } }

    /// Reads everything waiting, as the input thread does, until its run ends.
    func read() {
        repeat {
            guard outcome == .running, !custody.wasForceReleased else { return }
            kernel.lock.withLock { kernel.time += 1_000_000 }
            note(rounds.round(held: { [kernel] in kernel.physical[$0] }))
            if outcome == .running { note(engine.reconcile()) }
        } while !rounds.queue.isEmpty || kernel.somethingWaits
    }

    func down(_ code: UInt16, on device: LinuxDeviceID = Rig.board) { kernel.key(code, 1, on: device); read() }
    func up(_ code: UInt16, on device: LinuxDeviceID = Rig.board) { kernel.key(code, 0, on: device); read() }
    func tap(_ code: UInt16, on device: LinuxDeviceID = Rig.board) { down(code, on: device); up(code, on: device) }

    /// What the guard thread does.
    func rescue() { rescuer.fire() }

    /// The kernel dropped events of this keyboard.
    func dropEvents(on device: LinuxDeviceID = Rig.board) { kernel.loseEvents(of: device); read() }

    /// Core opens a session the only way it can, or ends it.
    func setSession(_ active: Bool) {
        sessionActive = active ? engine.prepareSession() : false
        note(engine.reconcile())
    }
}

enum Key {
    static let esc: UInt16 = 1, a: UInt16 = 30, s: UInt16 = 31, d: UInt16 = 32
    static let leftShift: UInt16 = 42, leftCtrl: UInt16 = 29, rightCtrl: UInt16 = 97
    static let leftMeta: UInt16 = 125, capsLock: UInt16 = 58, volumeUp: UInt16 = 115
    static let mouseLeft: UInt16 = 0x110, m: UInt16 = 50, space: UInt16 = 57
}
