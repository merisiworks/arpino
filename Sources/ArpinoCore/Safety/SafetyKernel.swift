import Foundation

/// Decides about every key and every pointer action. The runtime says what should happen, and the kernel says whether
/// it may.
///
/// Its three promises:
/// - A key goes to the app in front, unless Arpino needs it now. Its release goes where its press went, as long as
///   Arpino listens.
/// - Every button that it pressed is released again, whatever fails in between.
/// - When in doubt it fails open: it ends the session and passes every key on (`forceFailOpen`).
///
/// One lock guards all state. A function whose name ends in `Locked` expects its caller to hold it. The kernel never
/// posts an event and never calls the runtime under that lock. Posting, cleanup and answers each have their own serial
/// queue.
///
/// This file holds the state, and what starts and ends everything. Each extension file has one subject.
public final class SafetyKernel: SafetyKernelControlling, @unchecked Sendable {
    // MARK: What it is connected to

    let monotonicNowNanoseconds: () -> UInt64
    let pointerEffectOutput: PointerEffectOutput
    /// Whether macOS lets the app read keys and post events now. It is the last known answer, so asking costs nothing.
    let hasPermission: @Sendable () -> Bool
    /// Whether macOS protects input now, for example for a password. It is asked before a session opens, with each key
    /// of an open mode, and before a step is posted.
    var protectedInputIsActive: (@Sendable () -> Bool)?
    /// Whether the keyboard has a key down. Nil until the app sets it at launch. Held keys are not checked until then.
    var keyIsDown: (@Sendable (String) -> Bool)?
    let refusalLog: (@Sendable (String) -> Void)?

    let pointerOutputQueue = DispatchQueue(label: "works.merisi.arpino.pointer-output")
    let pointerCleanupQueue = DispatchQueue(label: "works.merisi.arpino.pointer-cleanup", qos: .userInteractive)
    let pointerAcknowledgementQueue = DispatchQueue(label: "works.merisi.arpino.pointer-acknowledgement")
    let lock = NSLock()

    // MARK: The session

    var started = false
    var shuttingDown = false
    /// Nil while Arpino does not listen. Every key then goes to the app in front.
    var keyMap: KeyMap?
    var lastSessionNumber: UInt64 = 0
    /// The open session.
    var acceptedSession: SessionToken? {
        didSet {
            guard acceptedSession != oldValue else { return }
            // Every end and every start of a session comes here. So a click can only follow a release of its own
            // session.
            heldPressLedger.invalidateReleases()
            quickSearchSession = nil
            lastGuidedMoveRelease = nil
        }
    }
    /// The Quick Mode session in which the person types a name. Letters and digits are search text meanwhile.
    var quickSearchSession: SessionToken?
    /// True while Settings records a key. Every key then goes to the front app, and no session opens.
    var passesEveryKey = false

    // MARK: Keys

    /// Where the press of each key that is down has gone: to Arpino, or to the app in front. Its repeats and its
    /// release go there too, whatever opens, closes or changes in between.
    var keyRoutes: [String: KeyRouting] = [:]
    /// Counts key events. A check that reads keys without the lock sees here whether an event came in between. Then the
    /// check does not count.
    var keyEventSequence: UInt64 = 0
    var keyOrigins: [String: KeyOrigin] = [:]
    enum KeyOrigin: Equatable {
        /// The key was pressed in the session with this number, or after its end.
        case session(UInt64)
        /// The release is already known. The key is kept only until its key-up arrives.
        case settled
    }
    /// Which kinds of input came after which. A prepared step is compared with it.
    var routedInput = RoutedInputRevisions()

    // Held keys, by what their press meant. The release means the same, whatever the settings say by then.

    /// The confirm key or click key of the grid or of Quick Mode. Its click comes with its release.
    var heldClickKey: ClickKeyPress? { didSet { lettersNudge = false } }
    /// W, A, S and D nudge now, as the arrow keys always do.
    var lettersNudge = false
    /// The keys that have chosen something in the grid. Their release can finish the choice.
    var heldChoosingKeys: Set<String> = []
    /// The arrow keys and letters that nudge while they are held.
    var heldNudgeKeys: Set<String> = []
    // Every change below begins a new press or ends one. The last checks of a step read the presses without the lock.
    var heldDirectionKeys: [String: Direction] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: heldDirectionKeys)
            if heldDirectionKeys != oldValue { routedInput.record(.motion) }
        }
    }
    var heldScrollKeys: [String: Direction] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: heldScrollKeys)
            let vector = FreeModeVector(held: Set(heldScrollKeys.values))
            if vector != effectiveScrollVector {
                effectiveScrollVector = vector
                routedInput.record(.scroll)
            }
        }
    }
    var heldSpeedKeys: [String: FreeModeSpeedModifier] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: heldSpeedKeys)
            if heldSpeedKeys != oldValue {
                routedInput.record(.motion)
                routedInput.record(.scroll)
            }
        }
    }
    var heldButtonKeys: [String: PointerButton] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: heldButtonKeys)
            if heldButtonKeys.contains(where: { oldValue[$0.key] != $0.value }) { routedInput.record(.button) }
        }
    }
    /// The press of the drag key.
    var heldDragPress: DragKeyPress? {
        didSet {
            if let press = heldDragPress, press != oldValue {
                beginHeldPressLocked(press.control.key)
                routedInput.record(.button)
            }
            publishHeldPressesLocked()
        }
    }
    /// Where the held scroll keys point together. Nil when none is held or when they cancel each other.
    var effectiveScrollVector: FreeModeVector?
    /// Numbers the presses of held keys. Each key has the number of its press until it is up.
    var lastHeldPressRevision: UInt64 = 0
    var heldPressRevisions: [String: UInt64] = [:]
    let heldPressLedger = HeldPressLedger()

    // MARK: Free Mode and drags

    /// The keys of Free Mode count now: in Free Mode, and while they steer the item of the drag key.
    var freeModeInputActive = false
    /// Why Free Mode closed its last session, if a key clash was the reason. The runtime reads it once.
    var freeModeKeyClash: (session: SessionToken, clash: FreeModeKeyClash)?
    /// The session whose drag belongs to the drag key.
    var keyDragSession: SessionToken?
    /// Where the one move to the item of the drag key has ended. Only there may the button go down.
    var pickupLocation: DesktopPoint?
    var buttonKeyDrag: ButtonKeyDrag?
    var dragLifecycle: KernelDragLifecycle? {
        didSet {
            let hasMoved = dragLifecycle?.hasMoved == true
            if hasMoved != (oldValue?.hasMoved == true) { dragObserver?(hasMoved) }
        }
    }
    var dragObserver: (@Sendable (Bool) -> Void)?
    var dragStepInFlight: KernelDragStep?
    var mouseTakeoverObserver: (@Sendable (PointerDragOwner) -> Void)?

    // MARK: Clicks, moves and scrolls

    var pointerEffectLease: PointerEffectLease?
    /// The one effect that may run now.
    var armedPointerEffect: PointerEffectRequest?
    /// Every request needs a higher number than the one before in its session. So one that has ended can never run
    /// again.
    var highestArmedPointerRequestGeneration: UInt64 = 0
    /// The effects that have no answer yet, by their IDs.
    var pointerEffectRecords: [String: PointerEffectRecord] = [:]
    /// The release of a grid key that may move the pointer to a found control, once and only until the next key.
    var lastGuidedMoveRelease: GuidedMoveRelease?
    /// The number of the last request that the kernel has let press a button.
    var lastPressRequest: UInt64?
    /// A click has put its button down, and this mode closes with it. So the person already types into the app in
    /// front, also before the second press of a double click. Only Escape still means the mode.
    var sessionOfTheLastClick: SessionToken?

    // MARK: The button that is owed a release

    /// The button that is down, or may be.
    var pressedButton: PressedButton? {
        didSet { if oldValue != nil, pressedButton == nil { pointerReleaseDebtMaySettleLocked() } }
    }
    /// The kernel has let a button go down, and the output has not answered yet. That button can be down before it is
    /// recorded above.
    var pressIsOnItsWay = false {
        didSet { if oldValue, !pressIsOnItsWay { pointerReleaseDebtMaySettleLocked() } }
    }
    var pointerReleaseConfirmationObserver: (@Sendable () -> Void)?
    /// The kernel has let a step of any kind go on, and the output has not answered yet. While the last look for a step
    /// still runs, the step is not on its way: the end of its session stops it for good.
    var stepIsOnItsWay = false

    // MARK: The heartbeat of the runtime

    /// The runtime must report before this time.
    let heartbeatTimeoutNanoseconds: UInt64
    var runtimeHeartbeatDeadlineNanoseconds: UInt64 = 0
    /// True while a session is open. Only then must the runtime report.
    var runtimeHeartbeatExposureActive = false {
        didSet {
            if runtimeHeartbeatExposureActive != oldValue {
                runtimeHeartbeatExposureObserver?(runtimeHeartbeatExposureActive)
            }
        }
    }
    var runtimeHeartbeatExposureObserver: (@Sendable (Bool) -> Void)?
    var runtimeHeartbeatTripped = false
    var runtimeHeartbeatTripNotificationPending = false

    #if DEBUG
    var testHooks = TestHooks()
    #endif

    public init(
        monotonicNowNanoseconds: @escaping () -> UInt64,
        pointerEffectOutput: PointerEffectOutput = UnavailablePointerEffectOutput(),
        hasPermission: @escaping @Sendable () -> Bool,
        refusalLog: (@Sendable (String) -> Void)? = nil,
        heartbeatTimeoutNanoseconds: UInt64 = SafetyKernel.heartbeatLimitNanoseconds
    ) {
        // A host that takes exclusive custody of keyboards can require a
        // shorter deadline. No host can extend the safety limit.
        self.heartbeatTimeoutNanoseconds = max(1, min(heartbeatTimeoutNanoseconds, Self.heartbeatLimitNanoseconds))
        self.monotonicNowNanoseconds = monotonicNowNanoseconds
        self.pointerEffectOutput = pointerEffectOutput
        self.hasPermission = hasPermission
        self.refusalLog = refusalLog
    }

    // MARK: - Start and settings

    func start() {
        lock.withLock {
            guard !started, !shuttingDown else { return }
            started = true
            startRuntimeHeartbeatLocked()
        }
    }

    func setKeyMap(_ map: KeyMap?) {
        lock.withLock {
            if map != keyMap { forceFailOpenLocked() }
            keyMap = map
        }
    }

    func setPassesEveryKey(_ passes: Bool) {
        lock.withLock {
            passesEveryKey = passes
            guard passes else { return }
            forceFailOpenLocked()
            keyRoutes = keyRoutes.mapValues { _ in .passThrough }
        }
    }

    // MARK: - Fail open

    public func forceFailOpen() { lock.withLock { forceFailOpenLocked() } }

    /// Called each time that the answer of macOS about the permission has changed.
    public func permissionDidRefresh() {
        lock.withLock {
            // While the permission was away, macOS may have refused a release.
            if hasPermission() { releaseButtonLocked(again: true) } else { forceFailOpenLocked() }
        }
    }

    func inputStreamDisconnected() { lock.withLock { inputStreamDisconnectedLocked() } }

    /// The key stream broke, so no key-up may ever come for a key that is still believed held.
    func inputStreamDisconnectedLocked() {
        forceFailOpenLocked()
        keyRoutes.removeAll(keepingCapacity: true)
        keyOrigins.removeAll(keepingCapacity: true)
    }

    /// Ends what is open or on its way. Whatever stops Arpino comes here too: a pause, Settings, quitting, other
    /// settings, protected input, or a runtime that no longer reports. So an open session proves that nothing of this
    /// has happened since it began, and nothing else asks for it again.
    func forceFailOpenLocked() {
        // Until the kernel lets its button go down, a drag leaves nothing behind.
        if dragStepInFlight == nil || dragLifecycle?.phase == .starting { dragLifecycle = nil }
        dragLifecycle?.phase = .over
        acceptedSession = nil
        keyDragSession = nil
        heldDragPress = nil
        pickupLocation = nil
        pointerEffectLease = nil
        armedPointerEffect = nil
        heldClickKey = nil
        heldChoosingKeys.removeAll(keepingCapacity: true)
        heldNudgeKeys.removeAll(keepingCapacity: true)
        heldDirectionKeys.removeAll(keepingCapacity: true)
        heldScrollKeys.removeAll(keepingCapacity: true)
        heldButtonKeys.removeAll(keepingCapacity: true)
        heldSpeedKeys.removeAll(keepingCapacity: true)
        buttonKeyDrag = nil
        freeModeInputActive = false
        runtimeHeartbeatExposureActive = false
        // An effect or a drag can still wait for macOS with its button down. The release does not wait for that.
        releaseButtonLocked()
    }
}
