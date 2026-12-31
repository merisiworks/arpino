import Foundation

public enum PortableModifier: String, Hashable, Sendable {
    case meta
    case control
    case alt
    case shift
    case function
}

public struct InputChord: Equatable, Sendable {
    public let physicalKey: String
    public let modifiers: Set<PortableModifier>

    public init(physicalKey: String, modifiers: Set<PortableModifier>) {
        self.physicalKey = physicalKey
        self.modifiers = modifiers
    }
}

public struct IdleInputPolicy: Equatable, Sendable {
    /// The activation budget: how long a provisional session may wait for
    /// admission. A modifier tap accepted after its release (A60) must also
    /// open within this time of that release.
    public static let defaultProvisionalSessionLifetimeNanoseconds: UInt64 = 500_000_000
    public let generation: UInt64
    public let activation: InputChord
    public let windowActivation: InputChord?
    public let quickActivation: InputChord?
    public let dialogActivation: InputChord?
    /// Optional direct opening, kept distinct from all configured opening chords.
    public var freeActivation: InputChord?
    public static let freeShortcut = InputChord(physicalKey: "M", modifiers: [.control, .shift])
    /// Modes bound to a modifier gesture. Such a mode's chord never opens it.
    public let activationGestures: ActivationGestureBindings
    /// The legacy click layout keeps the action, cycle, and early-action keys
    /// below authoritative, independently of an opt-in dedicated drag key.
    /// Other click profiles use these bindings; Free keeps its own held keys.
    public let inOverlayActions: InOverlayActionBindings
    public let cancellationKey: String
    public let selectionKeys: Set<String>
    public let activeKeys: Set<String>
    public let displayCycleKeys: [String: DisplayCycleDirection]
    public let undoKey: String?
    public let earlyActionKey: String?
    /// Explicit nearby-button query. It never confirms or clicks.
    public let assistKey: String?
    public let actionCycleKey: String?
    public let buttonCycleKey: String?
    public let clickCountCycleKey: String?
    public let continuousToggleKey: String?
    /// A fresh in-session Grid repeat press. The runtime still decides whether
    /// an acknowledged, same-owner click is available to repeat.
    public let repeatLastActionKey: String?
    public let freeModeKey: String?
    public let gridModeKey: String?
    public let freeModeDirectionKeys: [String: FreeModeDirection]
    public let freeModeScrollDirectionKeys: [String: FreeModeScrollDirection]
    public let freeModeButtonKeys: [String: FreeModeButton]
    public let freeModeSpeedKeys: [String: FreeModeSpeedModifier]
    public let nudgeArrowKeys: [String: NudgeDirection]
    public let nudgeWASDKeys: [String: NudgeDirection]
    public let enableWASDWhileHoldingSpace: Bool
    public let provisionalSessionLifetimeNanoseconds: UInt64

    public init(
        generation: UInt64,
        activation: InputChord,
        windowActivation: InputChord? = nil,
        quickActivation: InputChord? = nil,
        dialogActivation: InputChord? = nil,
        inOverlayActions: InOverlayActionBindings = .legacy,
        cancellationKey: String = "Escape",
        selectionKeys: Set<String> = [],
        activeKeys: Set<String> = [],
        displayCycleKeys: [String: DisplayCycleDirection] = [:],
        undoKey: String? = nil,
        earlyActionKey: String? = nil,
        assistKey: String? = nil,
        actionCycleKey: String? = nil,
        buttonCycleKey: String? = nil,
        clickCountCycleKey: String? = nil,
        continuousToggleKey: String? = nil,
        repeatLastActionKey: String? = nil,
        freeModeKey: String? = nil,
        gridModeKey: String? = nil,
        freeModeDirectionKeys: [String: FreeModeDirection] = [:],
        freeModeScrollDirectionKeys: [String: FreeModeScrollDirection] = [:],
        freeModeButtonKeys: [String: FreeModeButton] = [:],
        freeModeSpeedKeys: [String: FreeModeSpeedModifier] = [:],
        nudgeArrowKeys: [String: NudgeDirection] = [:],
        nudgeWASDKeys: [String: NudgeDirection] = [:],
        enableWASDWhileHoldingSpace: Bool = false,
        provisionalSessionLifetimeNanoseconds: UInt64 =
            IdleInputPolicy.defaultProvisionalSessionLifetimeNanoseconds,
        activationGestures: ActivationGestureBindings = .none
    ) {
        self.generation = generation
        self.activation = activation
        self.windowActivation = windowActivation
        self.quickActivation = quickActivation
        self.dialogActivation = dialogActivation
        self.activationGestures = activationGestures
        self.inOverlayActions = inOverlayActions
        self.cancellationKey = cancellationKey
        self.selectionKeys = selectionKeys
        self.activeKeys = activeKeys
        self.displayCycleKeys = displayCycleKeys
        self.undoKey = undoKey
        self.earlyActionKey = earlyActionKey
        self.assistKey = assistKey
        self.actionCycleKey = actionCycleKey
        self.buttonCycleKey = buttonCycleKey
        self.clickCountCycleKey = clickCountCycleKey
        self.continuousToggleKey = continuousToggleKey
        self.repeatLastActionKey = repeatLastActionKey
        self.freeModeKey = freeModeKey
        self.gridModeKey = gridModeKey
        self.freeModeDirectionKeys = freeModeDirectionKeys
        self.freeModeScrollDirectionKeys = freeModeScrollDirectionKeys
        self.freeModeButtonKeys = freeModeButtonKeys
        self.freeModeSpeedKeys = freeModeSpeedKeys
        self.nudgeArrowKeys = nudgeArrowKeys
        self.nudgeWASDKeys = nudgeWASDKeys
        self.enableWASDWhileHoldingSpace = enableWASDWhileHoldingSpace
        self.provisionalSessionLifetimeNanoseconds = provisionalSessionLifetimeNanoseconds
    }

    /// A custom key may not shadow any existing grid or action control.
    /// Tab is the one intentional overlap and remains Guided's choice-cycling key
    /// whenever a candidate proposal owns the frame.
    var effectiveGridRepeatKey: String? {
        guard let key = repeatLastActionKey, !key.isEmpty,
              !inOverlayActions.boundKeys.contains(key),
              !displayCycleKeys.keys.contains(key),
              !nudgeArrowKeys.keys.contains(key),
              !nudgeWASDKeys.keys.contains(key),
              (key == "Tab" ||
                (!activeKeys.contains(key) && key != cancellationKey))
        else { return nil }
        return key
    }
}

public enum InputPhase: Equatable, Sendable {
    case down
    case up
}

public enum InputEligibility: Equatable, Sendable {
    case eligibleSessionInput
    case merisiFeedback
}

public struct NormalizedInputEvent: Equatable, Sendable {
    public let physicalKey: String
    public let phase: InputPhase
    public let modifiers: Set<PortableModifier>
    public let eligibility: InputEligibility
    public let timestampNanoseconds: UInt64
    public let isRepeat: Bool

    public init(
        physicalKey: String,
        phase: InputPhase,
        modifiers: Set<PortableModifier>,
        eligibility: InputEligibility,
        timestampNanoseconds: UInt64,
        isRepeat: Bool = false
    ) {
        self.physicalKey = physicalKey
        self.phase = phase
        self.modifiers = modifiers
        self.eligibility = eligibility
        self.timestampNanoseconds = timestampNanoseconds
        self.isRepeat = isRepeat
    }
}

public enum InputRouting: Equatable, Sendable {
    case passThrough
    case consume
}

/// A non-prompting snapshot of the operating-system authority required at
/// input and pointer boundaries. The three permissions remain independent so
/// callers never infer posting authority from input readiness (or vice versa).
public struct OperationalAuthority: Equatable, Sendable {
    public let listenPermission: Bool
    public let filterPermission: Bool
    public let postPermission: Bool

    public init(
        listenPermission: Bool,
        filterPermission: Bool,
        postPermission: Bool
    ) {
        self.listenPermission = listenPermission
        self.filterPermission = filterPermission
        self.postPermission = postPermission
    }

    public var permitsInputAdmission: Bool {
        listenPermission && filterPermission
    }

    public var permitsPointerPosting: Bool {
        permitsInputAdmission && postPermission
    }

    public static let ready = OperationalAuthority(
        listenPermission: true,
        filterPermission: true,
        postPermission: true
    )
}

public enum SessionLaunchMode: Hashable, Sendable {
    case grid
    case quick
    case dialog
}

public struct ProvisionalSessionToken: Hashable, Sendable {
    public let id: String
    public let activationScope: OverlayScope
    public let launchMode: SessionLaunchMode
    public internal(set) var opensFreeMode = false
    public let policyGeneration: UInt64
    public let safetyEpoch: UInt64
    public let expiresAtNanoseconds: UInt64

    public init(
        id: String,
        policyGeneration: UInt64,
        safetyEpoch: UInt64,
        expiresAtNanoseconds: UInt64,
        activationScope: OverlayScope = .pointerSelectedDisplay,
        launchMode: SessionLaunchMode = .grid
    ) {
        self.id = id
        self.activationScope = activationScope
        self.launchMode = launchMode
        self.policyGeneration = policyGeneration
        self.safetyEpoch = safetyEpoch
        self.expiresAtNanoseconds = expiresAtNanoseconds
    }
}

public enum KernelInputIntent: Equatable, Sendable {
    case none
    case provisionalActivation(ProvisionalSessionToken)
    case activationRelease
    case dialogKey(String)
    case selectionKey(String)
    case selectionKeyRelease(String)
    case displayCycle(DisplayCycleDirection)
    case undo
    case cycleAction
    case cycleButton
    case cycleGuidedCandidate(reverse: Bool)
    case gridRepeatPressed(GridRepeatPress)
    case gridRepeatReleased(GridRepeatPress)
    case cycleClickCount
    case toggleContinuousPreview
    case enterFreeMode
    case returnToGridMode
    case freeModeDirection(FreeModeDirection, isHeld: Bool)
    case freeModeScrollDirection(FreeModeScrollDirection, isHeld: Bool)
    case freeModeButton(FreeModeButton, isHeld: Bool)
    case freeModeSpeed(FreeModeSpeedModifier, isHeld: Bool)
    case earlyActionPressed
    case earlyActionReleased
    /// A direct action key's fresh, unmodified grid press. The release
    /// carries the identical value recorded at press time.
    case dedicatedDragPressed(DedicatedDragPress)
    case dedicatedDragReleased(DedicatedDragPress)
    case directActionPressed(DirectActionPress)
    case directActionReleased(DirectActionPress)
    case assistQuery
    case nudge(NudgeDirection)
    case nudgeOriginRelease(String)
    case cancel
    /// A plain key with no meaning in an opaque Practice stage. The kernel
    /// consumed it, with its release, so it cannot reach the hidden app.
    case practiceContainedKey
}

/// The exact fresh key-down whose balanced key-up may confirm a Grid repeat.
/// It is input provenance only; it carries no target or posting authority.
public struct GridRepeatPress: Equatable, Sendable {
    public let identity = UUID()
    public let session: ProvisionalSessionToken
    public let physicalKey: String

    init(session: ProvisionalSessionToken, physicalKey: String) {
        self.session = session
        self.physicalKey = physicalKey
    }
}

/// Immutable origin of one direct action key press: the command and the one
/// explicit selection it overrides the preview with, the physical key whose
/// release completes it, and the accepted session that admitted it. A later
/// rebinding, preview change, or newly visible proposal never alters it.
public struct DirectActionPress: Equatable, Sendable {
    public let identity = UUID()
    public let command: InOverlayActionBindings.Command
    public let selection: PointerSelection
    public let physicalKey: String
    public let session: ProvisionalSessionToken
}

/// Single-use proof issued by the kernel for a current physical G command.
/// There is no public initializer; admission also requires the kernel's exact
/// pending value, fresh epoch/policy/heartbeat and current operating authority.
public struct GridModeHandoff: Equatable, Sendable {
    let id: UUID
    let source: ProvisionalSessionToken
    let destination: ProvisionalSessionToken
}

/// Protects the runtime's visible authority around the kernel's final check
/// and synchronous submission. Returning nil means no primitive was submitted.
public typealias PointerEffectSubmissionAuthorization = @Sendable (
    @Sendable () -> PointerPrimitiveOutputResult?
) -> PointerPrimitiveOutputResult?

/// Kernel-minted eligible mapped-coordinate release. Only the exact live value can
/// admit a stateless Guided main-cell move; it grants no click authority or
/// attestation that an event originated from a human or physical hardware.
public struct GuidedMoveRelease: Equatable, Sendable {
    let identity: UUID
    let session: ProvisionalSessionToken
}

public struct KernelInputDecision: Equatable, Sendable {
    public let routing: InputRouting
    public let intent: KernelInputIntent
    /// Opaque current-session identity carried only to bind Free Mode intent
    /// handling to the session that admitted it.
    public let session: ProvisionalSessionToken?
    public let gridModeHandoff: GridModeHandoff?
    public let guidedMoveRelease: GuidedMoveRelease?
    /// Tab may still be Guided's candidate command. This separately
    /// carries its exact fresh repeat origin for the runtime's precedence check.
    public let gridRepeatPress: GridRepeatPress?
    /// A57. The kernel's identity for the hold a held-key down begins. The
    /// runtime applies that down only while this exact press is current.
    public let heldPress: HeldPress?
    /// A123. The kernel's routing revision once this input was routed. When
    /// this input commits an output (a confirmation, a cell key's release, a
    /// pointer-button press), the output carries it: a relevant key routed
    /// after it, even while the output waits for asynchronous work, counts at
    /// the output's final decision. Nil from anything but the kernel.
    public let routedAt: UInt64?

    public init(
        routing: InputRouting,
        intent: KernelInputIntent = .none,
        session: ProvisionalSessionToken? = nil,
        gridModeHandoff: GridModeHandoff? = nil,
        guidedMoveRelease: GuidedMoveRelease? = nil,
        gridRepeatPress: GridRepeatPress? = nil,
        heldPress: HeldPress? = nil,
        routedAt: UInt64? = nil
    ) {
        self.routing = routing
        self.intent = intent
        self.session = session
        self.gridModeHandoff = gridModeHandoff
        self.guidedMoveRelease = guidedMoveRelease
        self.gridRepeatPress = gridRepeatPress
        self.heldPress = heldPress
        self.routedAt = routedAt
    }

    func carrying(_ heldPress: HeldPress) -> KernelInputDecision {
        KernelInputDecision(routing: routing, intent: intent, session: session,
                            gridModeHandoff: gridModeHandoff, guidedMoveRelease: guidedMoveRelease,
                            gridRepeatPress: gridRepeatPress, heldPress: heldPress, routedAt: routedAt)
    }

    /// A123. This decision, stamped with the routing revision it was routed at.
    func routed(at revision: UInt64) -> KernelInputDecision {
        KernelInputDecision(routing: routing, intent: intent, session: session,
                            gridModeHandoff: gridModeHandoff, guidedMoveRelease: guidedMoveRelease,
                            gridRepeatPress: gridRepeatPress, heldPress: heldPress, routedAt: revision)
    }

    public static func == (
        lhs: KernelInputDecision,
        rhs: KernelInputDecision
    ) -> Bool {
        lhs.routing == rhs.routing && lhs.intent == rhs.intent
    }

    public static let passThrough = KernelInputDecision(routing: .passThrough)
}

/// F63. Why Free Mode closed, when it closed because a scroll direction met
/// a held mouse-button key or the dedicated drag key. The kernel decides it
/// (`SafetyKernel.pointerButtonMeetsScrollLocked`); the session's
/// retirement records it, and the runtime hands it on once, inside the
/// close's own status delivery (`RuntimeStatusDelivery`). It is an
/// explanation for the person only: it carries no authority, and nothing
/// that closes, releases or refuses output reads it.
public enum FreeModeKeyClash: Equatable, Sendable {
    /// A scroll direction and a held mouse-button key.
    case scrollAndClick
    /// A scroll direction and the dedicated drag key.
    case scrollAndDrag
}

public enum SafetyKernelShutdownResult: Equatable, Sendable {
    case safeToTerminate
    case unsafeToTerminate
}

public enum RuntimeHeartbeatWatchdogTickResult: Equatable, Sendable {
    case inactive
    case healthy
    case tripped
}

public struct RuntimeHeartbeatWatchdogTiming: Equatable, Sendable {
    public static let production = RuntimeHeartbeatWatchdogTiming(
        mainHeartbeatIntervalNanoseconds: 100_000_000,
        safetyTickIntervalNanoseconds: 50_000_000,
        timerLeewayNanoseconds: 5_000_000,
        timeoutNanoseconds: 300_000_000
    )

    public let mainHeartbeatIntervalNanoseconds: UInt64
    public let safetyTickIntervalNanoseconds: UInt64
    public let timerLeewayNanoseconds: UInt64
    public let timeoutNanoseconds: UInt64
    /// How often both timers fire while no session is exposed. The kernel
    /// ignores the heartbeat then, so this is only a backstop: should the
    /// switch to full pace ever be missed, the late heartbeat trips the
    /// watchdog and input fails open, rather than a stall going unseen.
    public let idleIntervalNanoseconds: UInt64
    public let idleLeewayNanoseconds: UInt64

    public init(
        mainHeartbeatIntervalNanoseconds: UInt64,
        safetyTickIntervalNanoseconds: UInt64,
        timerLeewayNanoseconds: UInt64,
        timeoutNanoseconds: UInt64,
        idleIntervalNanoseconds: UInt64 = 2_000_000_000,
        idleLeewayNanoseconds: UInt64 = 500_000_000
    ) {
        self.idleIntervalNanoseconds = max(1, idleIntervalNanoseconds)
        self.idleLeewayNanoseconds = max(1, idleLeewayNanoseconds)
        self.mainHeartbeatIntervalNanoseconds = max(
            1,
            mainHeartbeatIntervalNanoseconds
        )
        self.safetyTickIntervalNanoseconds = max(
            1,
            safetyTickIntervalNanoseconds
        )
        self.timerLeewayNanoseconds = max(1, timerLeewayNanoseconds)
        self.timeoutNanoseconds = max(1, timeoutNanoseconds)
    }

    public var nominalDetectionCeilingNanoseconds: UInt64 {
        let afterTick = timeoutNanoseconds.addingReportingOverflow(
            safetyTickIntervalNanoseconds
        )
        guard !afterTick.overflow else { return .max }
        let afterLeeway = afterTick.partialValue.addingReportingOverflow(
            timerLeewayNanoseconds
        )
        return afterLeeway.overflow ? .max : afterLeeway.partialValue
    }
}

public protocol SafetyKernelControlling: AnyObject, Sendable {
    func start()
    func installIdlePolicy(_ policy: IdleInputPolicy)
    func observeInput(_ event: NormalizedInputEvent) -> KernelInputDecision
    /// Commits routing custody for an asynchronously consumed window press.
    /// This does not accept the session or extend its provisional deadline.
    func commitProvisionalActivationConsumption(_ token: ProvisionalSessionToken) -> Bool
    /// Explicit entry. With a gesture release (a Display tap that swaps an
    /// open grid's scope), the session is bounded by that release (A66).
    func beginExplicitTargeting(_ mode: SessionLaunchMode,
                                gestureRelease: ModifierGestureRelease?) -> ProvisionalSessionToken?
    /// Typed modifier-gesture entry. The gesture's modifier events were passed
    /// through unchanged, so it grants no held-key origin or consumption.
    /// A66: the session expires no later than the release plus the activation
    /// budget, and acceptance rechecks the release display.
    func beginModifierGestureActivation(_ gesture: ModifierActivationGesture,
                                        release: ModifierGestureRelease) -> ProvisionalSessionToken?
    /// A66. The single clock of gesture admission: the kernel's own.
    func activationClockNanoseconds() -> UInt64
    /// A66. Whether a session could still be minted for this release now.
    /// Read before a gesture displaces an open grid.
    func modifierGestureReleaseIsCurrent(_ release: ModifierGestureRelease) -> Bool
    /// A89. Retires the pending session minted for a gesture once input has
    /// reached that gesture's listener after its release: the opening yields
    /// to that input. Returns the retired session, or nil when no pending
    /// gesture session exists or its release is still the latest input.
    /// Chord and menu sessions have no release and never yield.
    func retireSupersededGestureSession() -> ProvisionalSessionToken?
    /// A89. Whether this gesture session's opening yielded to later input:
    /// it was refused at acceptance, or retired, because input reached its
    /// listener after its release. A session still pending whose release has
    /// been superseded is retired here first.
    func gestureSessionYieldedToLaterInput(_ token: ProvisionalSessionToken) -> Bool
    func acceptProvisionalSession(_ token: ProvisionalSessionToken) -> Bool
    func acceptGridModeHandoff(_ handoff: GridModeHandoff) -> ProvisionalSessionToken?
    func bindPointerEffectLease(_ lease: PointerEffectLease) -> Bool
    func armPointerEffect(_ request: PointerEffectRequest) -> Bool
    func setFreeModeInputActive(_ isActive: Bool)
    /// Practice-only: while the exact accepted session's opaque stage owns
    /// input, plain unmapped key presses are consumed instead of reaching the
    /// obscured app. Ends with the session or any fail-open.
    func setPracticeInputContainment(for token: ProvisionalSessionToken) -> Bool
    func prepareFreeModeMotion(for token: ProvisionalSessionToken) -> Bool
    func beginNudgeInput(
        originKey: String,
        permitsWASD: Bool
    ) -> Bool
    func endNudgeInput()
    func endSession(_ token: ProvisionalSessionToken) -> Bool
    @discardableResult
    func performPointerEffect(
        _ request: PointerEffectRequest,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission
    /// The final predicate must be nonblocking and read only independent
    /// synchronized state; it must not reacquire runtime or kernel locks.
    @discardableResult
    func performPointerEffect(
        _ request: PointerEffectRequest,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission
    /// The two-phase form. `submissionProbe` holds the caller's live reads,
    /// which may block; the kernel runs it in the potentially blocking phase
    /// of each primitive's final check, with its own protected-input read
    /// and before any bounded check. `submissionIsCurrent` then reads only
    /// synchronized state and clocks, after the kernel's authority and
    /// cancellation checks and before the adapter's. A refusal in the probe
    /// must latch so the bounded check keeps refusing.
    @discardableResult
    func performPointerEffect(
        _ request: PointerEffectRequest,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionProbe: @escaping @Sendable () -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission
    func forceFailOpen()
    /// A protected input context (macOS secure input) began: retire exactly
    /// as `forceFailOpen`, and treat the stream as broken for every key still
    /// believed held, whose release the context may hide.
    func protectedInputDidBegin()
    /// Advances for every protected stream gap. The platform's modifier
    /// recognizer re-checks its held input against live state when it moves.
    var protectedInputGapSequence: UInt64 { get }
    /// True when every button the kernel posted is known to be released.
    var pointerButtonCleanupLedgerIsEmpty: Bool { get }
    /// True when the kernel owes no button release: every button it posted
    /// is known to be released and no press submission is still unresolved
    /// (one may already be posted and not yet recorded).
    var pointerReleaseDebtIsSettled: Bool { get }
    /// Called off the kernel lock each time the release debt settles: the
    /// last recorded release is confirmed, or the last unresolved press
    /// resolves (including a refusal that never posted) with nothing
    /// recorded.
    func setPointerReleaseConfirmationObserver(_ observer: (@Sendable () -> Void)?)
    @discardableResult
    func renewRuntimeHeartbeat() -> Bool
    @discardableResult
    func runtimeHeartbeatWatchdogTick() -> RuntimeHeartbeatWatchdogTickResult
    @discardableResult
    func recoverRuntimeHeartbeatAfterExplicitRestart() -> Bool
    @discardableResult
    func claimRuntimeHeartbeatWatchdogTrip() -> Bool
    func runtimeHeartbeatWatchdogIsTripped() -> Bool
    /// Quick Mode is, or is no longer, searching by name in this session.
    func setQuickSearchActive(_ active: Bool, for session: ProvisionalSessionToken)
    func pointerEffectWatchdogFired()
    func pointerEffectCapabilityDidRecover()
    func inputStreamDisconnected()
    func setInputAdmissionSuppressed(_ isSuppressed: Bool)
    func prepareForInteractiveSettings(
        completion: @escaping @Sendable (
            SafetyKernelInteractiveSettingsPreparationResult
        ) -> Void
    )
    func prepareForShutdown(
        completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void
    )
    func stop()
}

public extension SafetyKernelControlling {
    func beginExplicitTargeting(_ mode: SessionLaunchMode) -> ProvisionalSessionToken? {
        beginExplicitTargeting(mode, gestureRelease: nil)
    }
    func beginExplicitTargeting(_ mode: SessionLaunchMode,
                                gestureRelease: ModifierGestureRelease?) -> ProvisionalSessionToken? { nil }
    func beginModifierGestureActivation(_ gesture: ModifierActivationGesture,
                                        release: ModifierGestureRelease) -> ProvisionalSessionToken? { nil }
    func activationClockNanoseconds() -> UInt64 { 0 }
    func modifierGestureReleaseIsCurrent(_ release: ModifierGestureRelease) -> Bool { false }
    func retireSupersededGestureSession() -> ProvisionalSessionToken? { nil }
    func gestureSessionYieldedToLaterInput(_ token: ProvisionalSessionToken) -> Bool { false }
    func commitProvisionalActivationConsumption(_ token: ProvisionalSessionToken) -> Bool { false }
    func acceptGridModeHandoff(_ handoff: GridModeHandoff) -> ProvisionalSessionToken? { nil }

    @discardableResult
    func performPointerEffect(
        _ request: PointerEffectRequest,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        completion(PointerEffectAcknowledgement(
            request: request, outcome: .rejected(.capabilityUnavailable),
            certainty: .noOutputPosted
        ))
        return .accepted
    }

    /// A kernel without a separate probe phase runs the probe first, inside
    /// the same final predicate.
    @discardableResult
    func performPointerEffect(
        _ request: PointerEffectRequest,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionProbe: @escaping @Sendable () -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        performPointerEffect(
            request, submissionAuthorization: submissionAuthorization,
            submissionIsCurrent: { submissionProbe() && submissionIsCurrent() },
            completion: completion
        )
    }
    func bindPointerEffectLease(_ lease: PointerEffectLease) -> Bool { true }
    func armPointerEffect(_ request: PointerEffectRequest) -> Bool { true }
    func setFreeModeInputActive(_ isActive: Bool) {}
    func setPracticeInputContainment(for token: ProvisionalSessionToken) -> Bool { false }
    func prepareFreeModeMotion(for token: ProvisionalSessionToken) -> Bool { false }
    func beginNudgeInput(
        originKey: String,
        permitsWASD: Bool
    ) -> Bool { true }
    func endNudgeInput() {}
    func pointerEffectWatchdogFired() { forceFailOpen() }
    func protectedInputDidBegin() { forceFailOpen() }
    var protectedInputGapSequence: UInt64 { 0 }
    var pointerButtonCleanupLedgerIsEmpty: Bool { true }
    /// A kernel that does not track press submissions owes only its ledger.
    var pointerReleaseDebtIsSettled: Bool { pointerButtonCleanupLedgerIsEmpty }
    func setPointerReleaseConfirmationObserver(_ observer: (@Sendable () -> Void)?) {}
    func pointerEffectCapabilityDidRecover() {}
    func setInputAdmissionSuppressed(_ isSuppressed: Bool) {}

    func prepareForInteractiveSettings(
        completion: @escaping @Sendable (
            SafetyKernelInteractiveSettingsPreparationResult
        ) -> Void
    ) {
        completion(.cleanupUncertain)
    }

    @discardableResult
    func performPointerEffect(
        _ request: PointerEffectRequest,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        completion(PointerEffectAcknowledgement(
            request: request,
            outcome: .rejected(.capabilityUnavailable),
            certainty: .noOutputPosted
        ))
        return .accepted
    }
}


/// A57. One physical hold as the kernel recorded it: the key and the
/// revision minted when its routing state began. A later press of the same
/// key, or the hold's release or settlement, ends this press for good; no
/// live key read can make it current again.
public struct HeldPress: Hashable, Sendable {
    public let key: String
    public let revision: UInt64
}

/// Kernel-minted physical origin for the dedicated drag key. The same value
/// pairs the release and the one source-move continuation; callers cannot mint it.
public struct DedicatedDragPress: Equatable, Sendable {
    public let identity: UUID
    public let session: ProvisionalSessionToken
    public let control: DragControl
    init(session: ProvisionalSessionToken, control: DragControl) {
        identity = UUID()
        self.session = session
        self.control = control
    }
}

public extension SafetyKernelControlling {
    /// A kernel that routes no search keys has nothing to track.
    func setQuickSearchActive(_ active: Bool, for session: ProvisionalSessionToken) {}
}
