import Foundation

public struct CapabilitySnapshot: Equatable, Sendable {
    public let generation: UInt64
    public let inputMonitoring: Bool
    public let activeFiltering: Bool
    public let pointerPosting: Bool
    public let pointerEffects: Bool

    public init(
        generation: UInt64,
        inputMonitoring: Bool,
        activeFiltering: Bool,
        pointerPosting: Bool,
        pointerEffects: Bool = false
    ) {
        self.generation = generation
        self.inputMonitoring = inputMonitoring
        self.activeFiltering = activeFiltering
        self.pointerPosting = pointerPosting
        self.pointerEffects = pointerEffects
    }

    public var previewAvailable: Bool {
        inputMonitoring && activeFiltering && pointerPosting
    }
}

/// One immutable motion, scroll and held-key configuration belonging to one
/// accepted configuration generation. Identity includes the exact injected
/// closures; value-equal policies must not make different providers
/// interchangeable. Nil key bindings mark a refused projection.
public struct RuntimeFreeModeConfigurationSnapshot: Equatable, Sendable {
    public let configurationGeneration: UInt64
    let configuration: RuntimeFreeModeMotionConfiguration?
    /// The one validated direction, speed and scroll result the runtime installs.
    public let keyBindings: FreeModeKeyBindings?
    private let identity = UUID()

    public init(
        configurationGeneration: UInt64,
        configuration: RuntimeFreeModeMotionConfiguration?,
        keyBindings: FreeModeKeyBindings?
    ) {
        self.configurationGeneration = configurationGeneration
        self.configuration = configuration
        self.keyBindings = keyBindings
    }

    /// Direction-only composition keeps the packaged speed and scroll keys,
    /// revalidated with the directions. A nil map stays refused; it never
    /// falls back to the default.
    public init(
        configurationGeneration: UInt64,
        configuration: RuntimeFreeModeMotionConfiguration?,
        directionBindings: FreeModeDirectionBindings? = .macOSDefault
    ) {
        self.init(
            configurationGeneration: configurationGeneration,
            configuration: configuration,
            keyBindings: directionBindings.flatMap(FreeModeKeyBindings.withDefaultSpeeds)
        )
    }

    public var directionBindings: FreeModeDirectionBindings? {
        keyBindings?.directions
    }

    public var speedBindings: FreeModeSpeedBindings? {
        keyBindings?.speeds
    }

    public var scrollBindings: FreeModeScrollBindings? {
        keyBindings?.scroll
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.identity == rhs.identity
    }
}

public struct RuntimeEnvironment: Equatable, Sendable {
    public let configurationGeneration: UInt64
    public let displaySnapshot: DesktopSpaceSnapshot
    public let overlayGeometryAuthority: OverlayGeometryAuthority
    public let capability: CapabilitySnapshot
    public let theme: VisualTheme
    public let freeModeConfiguration: RuntimeFreeModeConfigurationSnapshot?
    /// Nil only for explicit legacy injection, which keeps the packaged
    /// matrix. A composed snapshot is never dropped or replaced by it.
    public let gridKeyMatrixSnapshot: RuntimeGridKeyMatrixSnapshot?
    public let activation: InputChord
    public let windowActivation: InputChord
    public let quickActivation: InputChord
    public let dialogActivation: InputChord
    public let modalConfiguration: RuntimeModalConfiguration?
    /// Installed on the kernel policy and on each new session's engine.
    /// `.legacy` keeps the preview Space/Z/X/V meanings exactly.
    public let inOverlayActions: InOverlayActionBindings
    public let repeatLastActionKey: String?
    /// Adopted Nudge values for new sessions. Nil keeps the initializer's
    /// injected value.
    public let nudgeConfiguration: NudgeConfiguration?
    /// Modes opened by a modifier gesture instead of their chord. Part of the
    /// environment, so a change is a configuration change that resets the
    /// recognizer and installs a new kernel policy generation.
    public var activationGestures: ActivationGestureBindings = .none
    public var directFreeModeEnabled = false
    /// False in the app since 2026-11-04: the window grid has no shortcut of
    /// its own and is reached by tapping the Display key again in an open grid.
    public var windowGridHasOwnShortcut = true
    var activeWindowGridActionsAvailable = false

    public init(
        configurationGeneration: UInt64,
        displaySnapshot: DesktopSpaceSnapshot,
        capability: CapabilitySnapshot,
        theme: VisualTheme,
        freeModeConfiguration: RuntimeFreeModeConfigurationSnapshot? = nil,
        gridKeyMatrix: RuntimeGridKeyMatrixSnapshot? = nil,
        activation: InputChord = ActivationShortcut.default,
        windowActivation: InputChord = ActivationShortcut.windowDefault,
        quickActivation: InputChord = ActivationShortcut.quickDefault,
        dialogActivation: InputChord = ActivationShortcut.dialogDefault,
        modalConfiguration: RuntimeModalConfiguration? = nil,
        inOverlayActions: InOverlayActionBindings = .legacy,
        repeatLastActionKey: String? = "Tab",
        nudgeConfiguration: NudgeConfiguration? = nil
    ) {
        self.init(
            configurationGeneration: configurationGeneration,
            displaySnapshot: displaySnapshot,
            overlayGeometryAuthority: .pointerSelectedDisplay(
                generation: displaySnapshot.generation
            ),
            capability: capability,
            theme: theme,
            freeModeConfiguration: freeModeConfiguration,
            gridKeyMatrix: gridKeyMatrix,
            activation: activation,
            windowActivation: windowActivation,
            quickActivation: quickActivation, dialogActivation: dialogActivation, modalConfiguration: modalConfiguration,
            inOverlayActions: inOverlayActions,
            repeatLastActionKey: repeatLastActionKey,
            nudgeConfiguration: nudgeConfiguration
        )
    }

    public init(
        configurationGeneration: UInt64,
        displaySnapshot: DesktopSpaceSnapshot,
        overlayGeometryAuthority: OverlayGeometryAuthority,
        capability: CapabilitySnapshot,
        theme: VisualTheme,
        freeModeConfiguration: RuntimeFreeModeConfigurationSnapshot? = nil,
        gridKeyMatrix: RuntimeGridKeyMatrixSnapshot? = nil,
        activation: InputChord = ActivationShortcut.default,
        windowActivation: InputChord = ActivationShortcut.windowDefault,
        quickActivation: InputChord = ActivationShortcut.quickDefault,
        dialogActivation: InputChord = ActivationShortcut.dialogDefault,
        modalConfiguration: RuntimeModalConfiguration? = nil,
        inOverlayActions: InOverlayActionBindings = .legacy,
        repeatLastActionKey: String? = "Tab",
        nudgeConfiguration: NudgeConfiguration? = nil
    ) {
        self.configurationGeneration = configurationGeneration
        self.displaySnapshot = displaySnapshot
        self.overlayGeometryAuthority = overlayGeometryAuthority
        self.capability = capability
        self.theme = theme
        self.freeModeConfiguration = freeModeConfiguration
        self.gridKeyMatrixSnapshot = gridKeyMatrix
        self.activation = activation
        self.windowActivation = windowActivation
        self.quickActivation = quickActivation
        self.dialogActivation = dialogActivation
        self.modalConfiguration = modalConfiguration
        self.inOverlayActions = inOverlayActions
        self.repeatLastActionKey = repeatLastActionKey
        self.nudgeConfiguration = nudgeConfiguration
    }

    /// The selection matrix every session, policy and frame of this
    /// environment uses. Nil only for a refused projection.
    public var gridKeyMatrix: GridKeyMatrix? {
        guard let gridKeyMatrixSnapshot else { return .macOSDefault }
        return gridKeyMatrixSnapshot.matrix
    }

    fileprivate func withGeometry(_ authority: OverlayGeometryAuthority) -> RuntimeEnvironment {
        var result = RuntimeEnvironment(configurationGeneration: configurationGeneration,
            displaySnapshot: displaySnapshot, overlayGeometryAuthority: authority,
            capability: capability, theme: theme, freeModeConfiguration: freeModeConfiguration,
            gridKeyMatrix: gridKeyMatrixSnapshot,
            activation: activation, windowActivation: windowActivation,
            quickActivation: quickActivation, dialogActivation: dialogActivation, modalConfiguration: modalConfiguration, inOverlayActions: inOverlayActions,
            repeatLastActionKey: repeatLastActionKey,
            nudgeConfiguration: nudgeConfiguration)
        result.activationGestures = activationGestures
        result.directFreeModeEnabled = directFreeModeEnabled
        result.windowGridHasOwnShortcut = windowGridHasOwnShortcut
        result.activeWindowGridActionsAvailable = true
        return result
    }

    fileprivate func revokingPointerEffects(capabilityGeneration: UInt64) -> RuntimeEnvironment {
        var result = RuntimeEnvironment(configurationGeneration: configurationGeneration,
            displaySnapshot: displaySnapshot, overlayGeometryAuthority: overlayGeometryAuthority,
            capability: CapabilitySnapshot(generation: capabilityGeneration,
                inputMonitoring: capability.inputMonitoring, activeFiltering: capability.activeFiltering,
                pointerPosting: capability.pointerPosting, pointerEffects: false),
            theme: theme, freeModeConfiguration: freeModeConfiguration,
            gridKeyMatrix: gridKeyMatrixSnapshot,
            activation: activation, windowActivation: windowActivation,
            quickActivation: quickActivation, dialogActivation: dialogActivation, modalConfiguration: modalConfiguration, inOverlayActions: inOverlayActions,
            repeatLastActionKey: repeatLastActionKey,
            nudgeConfiguration: nudgeConfiguration)
        result.activationGestures = activationGestures
        result.directFreeModeEnabled = directFreeModeEnabled
        result.windowGridHasOwnShortcut = windowGridHasOwnShortcut
        result.activeWindowGridActionsAvailable = activeWindowGridActionsAvailable
        return result
    }

}

/// Identifies one actual Emergency command's synchronous cleanup. It grants
/// no input or pointer authority and cannot exempt another lifecycle change.
public struct RuntimeEmergencyReleaseCommand: Equatable, Sendable {
    fileprivate let id = UUID()
    fileprivate init() {}
}

/// Why a Redraw Overlay request was not admitted. Every case is a no-op: no
/// interaction is created or resumed and no presentation state changes.
public enum RuntimeOverlayRedrawUnavailableReason: Equatable, Sendable {
    /// No ordinary preview frame is owned (ready, paused, stopped, quitting,
    /// unavailable, Settings, or presentation ownership already lost).
    case noOverlay
    /// The current frame has not been visibly acknowledged yet.
    case awaitingVisibility
    /// Practice stages and Dialog frames keep their own presentation paths.
    case unsupportedOwner
    /// The active-window context behind the frame is no longer current.
    case contextChanged
    /// A pointer effect, confirmation, guided query or drag step is pending.
    case actionInFlight
    /// A redraw of this exact frame is already pending.
    case redrawInFlight
    /// The presenter could not redraw the exact retained frame.
    case presenterUnavailable
}

/// Typed terminal result of the Redraw Overlay recovery intent. `redrawn` is
/// presentation evidence only; it never acknowledges visibility, arms or
/// confirms a gesture, or authorizes cleanup, focus, input or pointer output.
public enum RuntimeOverlayRedrawResult: Equatable, Sendable {
    case redrawn(generation: UInt64)
    /// The frame was replaced, hidden, paused or lost before completion.
    case superseded(generation: UInt64)
    case unavailable(RuntimeOverlayRedrawUnavailableReason)
}

public enum RuntimeOverlayRedrawAvailability: Equatable, Sendable {
    case available(generation: UInt64)
    case unavailable(RuntimeOverlayRedrawUnavailableReason)
}

public enum RuntimeUnavailableReason: Equatable, Sendable {
    case activeWindow(RuntimeWindowFailure)
    case inputMonitoring
    case activeFiltering
    case pointerPosting
    case noDisplay
    case accessibilityPermissionLost
    case inputMonitoringPermissionLost
    case pointerPostingPermissionLost
    case tapFailure
    case runtimeHeartbeatStalled
    case systemSessionUnavailable
    /// Bounded recovery could not confirm a posted button release. The kernel
    /// keeps pointer authority closed, so activation passes through.
    case pointerReleaseUnconfirmed
    /// A117. Quick Mode closed after a pick because its control moved or
    /// changed, or the page scrolled, before the click could be made, and
    /// no button was pressed. Arpino is ready; this is only the reason.
    case quickControlChanged
    case freeModeDisplayMismatch
    /// A shortcut or mode key won before a click's first down.
    case clickCancelledByKey
}

public enum RuntimeSafetyFailure: Equatable, Sendable {
    case accessibilityPermissionLost
    case inputMonitoringPermissionLost
    case pointerPostingPermissionLost
    case tapFailure
    case systemSessionUnavailable
}

public extension OperationalAuthority {
    var runtimeSafetyFailure: RuntimeSafetyFailure? {
        if !listenPermission {
            return .inputMonitoringPermissionLost
        }
        if !filterPermission {
            return .accessibilityPermissionLost
        }
        if !postPermission {
            return .pointerPostingPermissionLost
        }
        return nil
    }
}

public enum RuntimeStatus: Equatable, Sendable {
    case previewReady
    case previewActive
    case paused
    case unavailable(RuntimeUnavailableReason)
    case stopped
    case quitting

    /// Some cancelled actions explain the cancellation in place of Ready.
    /// Hosts still need to retry settings saved during the session. The
    /// normal idle check decides whether they can actually be applied.
    public var shouldRetryPendingConfiguration: Bool {
        switch self {
        case .previewReady, .paused, .unavailable(.activeWindow),
             .unavailable(.quickControlChanged), .unavailable(.clickCancelledByKey),
             .unavailable(.freeModeDisplayMismatch):
            true
        case .previewActive, .stopped, .quitting, .unavailable:
            false
        }
    }
}

/// One status as the runtime delivers it. F69/A125: the explanation for a
/// Free Mode close travels inside the delivery that may show it, so a status
/// still on its way from before the close can never take it.
public struct RuntimeStatusDelivery: Equatable, Sendable {
    public let status: RuntimeStatus
    /// F63. Set on exactly one delivery per key clash that closed Free
    /// Mode: the first Ready, or the release warning that stands in for
    /// it, prepared after the close and still current when published.
    public let freeModeKeyClash: FreeModeKeyClash?

    public init(status: RuntimeStatus, freeModeKeyClash: FreeModeKeyClash? = nil) {
        self.status = status
        self.freeModeKeyClash = freeModeKeyClash
    }

    /// The statuses that can carry a clash: Ready, and the release warning
    /// shown in its place while a release is owed.
    public static func canExplainFreeModeClose(_ status: RuntimeStatus) -> Bool {
        status == .previewReady || status == .unavailable(.pointerReleaseUnconfirmed)
    }
}

public enum RuntimePhase: Equatable, Sendable {
    case stopped
    case ready
    case previewing
    case paused
    case interactiveSettings
    case unavailable
    case quitting

    public var previewToggleAction: PreviewToggleAction {
        switch self {
        case .paused, .unavailable, .stopped:
            .resumeOrRecheck
        case .ready, .previewing:
            .pauseAndStop
        case .interactiveSettings, .quitting:
            .ignore
        }
    }
}

/// Result of an idle-only environment adoption attempt.
///
/// Configuration refreshes use this boundary so an accepted snapshot cannot
/// interrupt an active preview session. The existing `replaceEnvironment`
/// operation intentionally retains its explicit-recovery and fail-open
/// semantics for lifecycle and capability changes; this operation is a
/// narrower, session-preserving path.
public enum RuntimeEnvironmentAdoptionResult: Equatable, Sendable {
    case adopted(configurationGeneration: UInt64, phase: RuntimePhase)
    case rejected(RuntimeEnvironmentAdoptionRejection)
}

public enum RuntimeEnvironmentAdoptionRejection: Equatable, Sendable {
    case stopped
    case previewing
    case interactiveSettings
    case quitting
    case unavailable
    case environmentUnavailable
    case nonAdvancingConfigurationGeneration
}

public enum PreviewToggleAction: Equatable, Sendable {
    case resumeOrRecheck
    case pauseAndStop
    case ignore
}

public struct RuntimeSnapshot: Equatable, Sendable {
    public let phase: RuntimePhase
    public let activePresentationGeneration: UInt64?
    public let visiblyPresentedGeneration: UInt64?

    public init(
        phase: RuntimePhase,
        activePresentationGeneration: UInt64? = nil,
        visiblyPresentedGeneration: UInt64? = nil
    ) {
        self.phase = phase
        self.activePresentationGeneration = activePresentationGeneration
        self.visiblyPresentedGeneration = visiblyPresentedGeneration
    }
}

/// Core's immutable facts for one reserved initial drag owner. This is a
/// review context, not a pointer request or permission to post native input.
public struct RuntimeReviewDragContext: Equatable, Sendable {
    public let button: PointerButton
    public let session: ProvisionalSessionToken
    public let generations: PointerEffectGenerations
    public let displaySnapshot: DesktopSpaceSnapshot

    fileprivate init(
        button: PointerButton, session: ProvisionalSessionToken,
        generations: PointerEffectGenerations, displaySnapshot: DesktopSpaceSnapshot
    ) {
        self.button = button
        self.session = session
        self.generations = generations
        self.displaySnapshot = displaySnapshot
    }
}

public enum RuntimeReviewDragFeedbackState: Equatable, Sendable {
    case inactive, pendingBegin, acknowledgedHeld, releasePending, cleared, cleanupUnconfirmed
}

/// An informational identity, never a session, effect, or cleanup capability.
public final class RuntimeReviewDragFeedbackBinding: @unchecked Sendable, Equatable {
    public let context: RuntimeReviewDragContext
    private let witness: RuntimeReviewDragSessionWitness
    private let lock = NSLock()
    private var withdrawn = false
    fileprivate init(context: RuntimeReviewDragContext, witness: RuntimeReviewDragSessionWitness) {
        self.context = context; self.witness = witness
    }
    public static func == (lhs: RuntimeReviewDragFeedbackBinding, rhs: RuntimeReviewDragFeedbackBinding) -> Bool { lhs === rhs }
    public var permitsHeldFeedback: Bool { lock.withLock { !withdrawn } && witness.isCurrent }
    fileprivate var sessionIsCurrent: Bool { witness.isCurrent }
    fileprivate func withdrawHeldFeedback() { lock.withLock { withdrawn = true } }
}

public struct RuntimeReviewDragFeedbackSnapshot: Equatable, Sendable {
    public let binding: RuntimeReviewDragFeedbackBinding
    public let revision: UInt64
    public let state: RuntimeReviewDragFeedbackState
    public let beginRequest: PointerDragRequest?
    public let owner: PointerDragOwner?
    public let frameAuthority: OverlayFrameAuthority?
    public var button: PointerButton { binding.context.button }
}

public struct RuntimeReviewDragFeedbackObserver: Sendable {
    public typealias Work = @Sendable () -> Void
    public typealias Receive = @Sendable (RuntimeReviewDragFeedbackSource) -> Void
    let enqueue: @Sendable (@escaping Work) -> Void
    let receive: Receive
    var initialRevision: UInt64 = 0
    public init(enqueue: @escaping @Sendable (@escaping Work) -> Void, receive: @escaping Receive) {
        self.enqueue = enqueue; self.receive = receive
    }
    public init(receive: @escaping Receive) {
        let queue = DispatchQueue(label: "merisi.review.feedback.runtime")
        self.init(enqueue: { queue.async(execute: $0) }, receive: receive)
    }
}

/// Optional read-only observation. No native authority or provider refresh is
/// reachable through this interface. Disabled composition constructs no source.
public protocol RuntimeReviewDragFeedbackReading: AnyObject, Sendable {
    var snapshot: RuntimeReviewDragFeedbackSnapshot? { get }
    func isCurrent(_ value: RuntimeReviewDragFeedbackSnapshot) -> Bool
}

public final class RuntimeReviewDragFeedbackSource: RuntimeReviewDragFeedbackReading, @unchecked Sendable {
    private let lock = NSLock()
    private var observer: RuntimeReviewDragFeedbackObserver?
    private var latest: RuntimeReviewDragFeedbackSnapshot?
    private var revision: UInt64
    private var dirty = false
    private var workerActive = false
    private var disposed = false
    private let presentationAuthority: OverlayPresentationGenerationAuthority
    private let presentationProducer: OverlayPresentationGenerationAuthority.Producer
    private var frameReservation: OverlayPresentationGenerationAuthority.Reservation?

    fileprivate init(observer: RuntimeReviewDragFeedbackObserver,
                     presentationAuthority: OverlayPresentationGenerationAuthority,
                     presentationProducer: OverlayPresentationGenerationAuthority.Producer) {
        self.observer = observer
        self.presentationAuthority = presentationAuthority
        self.presentationProducer = presentationProducer
        revision = observer.initialRevision
    }
    public var snapshot: RuntimeReviewDragFeedbackSnapshot? { lock.withLock { latest } }
    public var isDisposed: Bool { lock.withLock { disposed } }

    /// Cached observation only: no runtime, kernel, clock or native call.
    public func isCurrent(_ value: RuntimeReviewDragFeedbackSnapshot) -> Bool {
        lock.withLock {
            guard !disposed, latest == value else { return false }
            switch value.state {
            case .inactive, .cleared, .cleanupUnconfirmed: return true
            case .pendingBegin, .acknowledgedHeld, .releasePending:
                guard value.binding.sessionIsCurrent, let frameReservation,
                      frameReservation.generation == value.frameAuthority?.presentationGeneration,
                      presentationAuthority.isCurrent(frameReservation, for: presentationProducer) else { return false }
                return value.state != .acknowledgedHeld || value.binding.permitsHeldFeedback
            }
        }
    }

    fileprivate func setFrameReservation(_ reservation: OverlayPresentationGenerationAuthority.Reservation?) {
        lock.withLock { frameReservation = reservation }
    }

    /// Ends observation, not the drag. Retain the last historical value for
    /// conservative terminal status, but it can never be current after closure.
    /// One final wakeup withdraws visible feedback, then detaches the observer.
    public func dispose() {
        lock.withLock {
            guard !disposed else { return }
            disposed = true; dirty = true
        }
        deliverPending()
    }

    /// Coalesces cached review-context changes onto the same optional worker.
    /// This is only a wakeup, never an acknowledgement or authority refresh.
    public func requestRefresh() {
        lock.withLock { if !disposed { dirty = true } }
        deliverPending()
    }

    fileprivate func record(binding: RuntimeReviewDragFeedbackBinding, state: RuntimeReviewDragFeedbackState,
                            request: PointerDragRequest? = nil, owner: PointerDragOwner? = nil,
                            frameAuthority: OverlayFrameAuthority?) {
        let retired = lock.withLock { () -> RuntimeReviewDragFeedbackSnapshot? in
            guard !disposed else { return nil }
            let old = latest
            let previous = old?.binding === binding ? old : nil
            // A generic teardown or late terminal delivery cannot rewrite an
            // uncertain lifecycle. Only a different explicit binding replaces it.
            guard previous?.state != .cleanupUnconfirmed else { return nil }
            guard revision < .max else { disposed = true; dirty = true; return nil }
            revision += 1
            dirty = true
            latest = RuntimeReviewDragFeedbackSnapshot(binding: binding, revision: revision, state: state,
                beginRequest: request ?? previous?.beginRequest, owner: owner ?? previous?.owner,
                frameAuthority: frameAuthority)
            return old
        }
        withExtendedLifetime(retired) {}
    }

    /// Call only after releasing runtime/review-state locks. Enqueue providers
    /// must retain work rather than execute it inline (as the system one does).
    fileprivate func deliverPending() {
        let enqueue = lock.withLock { () -> (@Sendable (@escaping RuntimeReviewDragFeedbackObserver.Work) -> Void)? in
            guard !workerActive, dirty, let observer else { return nil }
            workerActive = true
            return observer.enqueue
        }
        enqueue? { [weak self] in self?.deliver() }
    }

    private func deliver() {
        while true {
            let work = lock.withLock { () -> (RuntimeReviewDragFeedbackObserver.Receive?, RuntimeReviewDragFeedbackObserver?) in
                guard dirty, let observer else {
                    workerActive = false
                    return (nil, nil)
                }
                dirty = false
                if disposed { self.observer = nil }
                return (observer.receive, disposed ? observer : nil)
            }
            guard let receive = work.0 else { return }
            receive(self)
            withExtendedLifetime(work.1) {}
        }
    }
}

/// Non-reconstructible, one-shot preparation. Binding transfers its lifetime
/// to a binding; cancelling or abandoning the original after transfer is inert.
public final class RuntimeReviewDragPreparation: @unchecked Sendable {
    public let context: RuntimeReviewDragContext
    fileprivate let state: RuntimeReviewDragState

    fileprivate init(state: RuntimeReviewDragState) {
        self.state = state
        context = state.context
    }

    public var isCurrent: Bool { state.isCurrent(prepared: true) }
    public func cancel() { state.cancelPreparation() }
    deinit { state.cancelPreparation() }
}

/// Retains the exact prepared context through the matching routed gesture.
/// Cancellation is owner-local and never transfers to a replacement session.
public final class RuntimeReviewDragBinding: @unchecked Sendable {
    public let context: RuntimeReviewDragContext
    public var feedbackBinding: RuntimeReviewDragFeedbackBinding? { state.feedbackBinding }
    private let state: RuntimeReviewDragState

    fileprivate init(state: RuntimeReviewDragState) {
        self.state = state
        context = state.context
    }

    public var isCurrent: Bool { state.isCurrent(prepared: false) }
    public func cancel() { state.cancelBinding() }
    deinit { state.cancelBinding() }
}

fileprivate final class RuntimeReviewDragState: @unchecked Sendable {
    enum Phase { case prepared, bound, consumed, revoked }
    let context: RuntimeReviewDragContext
    let environment: RuntimeEnvironment
    let safetyGeneration: UInt64
    let command: UUID
    let sourceReservation: OverlayPresentationGenerationAuthority.Reservation
    let reservation: OverlayPresentationGenerationAuthority.Reservation
    let witness: RuntimeReviewDragSessionWitness
    let feedbackBinding: RuntimeReviewDragFeedbackBinding?
    private let lock = NSLock()
    private var phase: Phase = .prepared
    // Revocation removes authority, but does not erase responsibility for a
    // consumed gesture that may still own a submitted button-down.
    private var consumedCleanupPending = false
    private let checkCurrent: @Sendable (RuntimeReviewDragState) -> Bool
    private let cancelConsumed: @Sendable (RuntimeReviewDragState) -> Void

    init(
        context: RuntimeReviewDragContext, environment: RuntimeEnvironment,
        safetyGeneration: UInt64, command: UUID,
        sourceReservation: OverlayPresentationGenerationAuthority.Reservation,
        reservation: OverlayPresentationGenerationAuthority.Reservation,
        witness: RuntimeReviewDragSessionWitness,
        feedbackBinding: RuntimeReviewDragFeedbackBinding?,
        checkCurrent: @escaping @Sendable (RuntimeReviewDragState) -> Bool,
        cancelConsumed: @escaping @Sendable (RuntimeReviewDragState) -> Void
    ) {
        self.context = context
        self.environment = environment
        self.safetyGeneration = safetyGeneration
        self.command = command
        self.sourceReservation = sourceReservation
        self.reservation = reservation
        self.witness = witness
        self.feedbackBinding = feedbackBinding
        self.checkCurrent = checkCurrent
        self.cancelConsumed = cancelConsumed
    }

    var currentPhase: Phase { lock.withLock { phase } }
    var permitsSubmission: Bool {
        lock.withLock { phase == .consumed } && witness.isCurrent
    }

    func isCurrent(prepared: Bool) -> Bool {
        // No runtime call is made while this cell is locked.
        guard checkCurrent(self) else { invalidate(); return false }
        return lock.withLock {
            prepared ? phase == .prepared : (phase == .bound || phase == .consumed)
        }
    }

    func bind() -> Bool {
        lock.withLock {
            guard phase == .prepared, witness.isCurrent else { return false }
            phase = .bound
            return true
        }
    }

    func consume() -> Bool {
        lock.withLock {
            guard phase == .bound, witness.consume(context) else { return false }
            phase = .consumed
            consumedCleanupPending = true
            return true
        }
    }

    func invalidate() {
        lock.withLock { phase = .revoked }
        feedbackBinding?.withdrawHeldFeedback()
        witness.invalidate()
    }
    func cancelPreparation() {
        let revoked = lock.withLock {
            guard phase == .prepared else { return false }
            phase = .revoked
            return true
        }
        if revoked { feedbackBinding?.withdrawHeldFeedback(); witness.invalidate() }
    }
    func cancelBinding() {
        let result = lock.withLock {
            let cleanup = consumedCleanupPending
            consumedCleanupPending = false
            let revoked = phase == .bound || phase == .consumed
            if revoked { phase = .revoked }
            return (cleanupConsumed: cleanup, invalidateWitness: revoked)
        }
        if result.invalidateWitness { feedbackBinding?.withdrawHeldFeedback(); witness.invalidate() }
        if result.cleanupConsumed { cancelConsumed(self) }
    }
}

public struct RuntimeExplicitRecoveryToken: Equatable, Sendable {
    fileprivate let safetyGeneration: UInt64
}

/// An opaque proof that the runtime was ready when an input-tap start was
/// requested. Terminal safety transitions and Pause invalidate the proof.
public struct RuntimeInputStartToken: Equatable, Sendable {
    fileprivate let safetyGeneration: UInt64
}

/// A58. Opaque identity of one release wait: the unconfirmed release shown
/// in place of Ready, in one safety generation. A listener restart owed to
/// an explicit Resume is tied to it (see `AppRuntime.releaseSettlementProgress`).
/// Pause, Emergency Release, a fault, an interrupted stream and Quit all
/// advance the safety generation, which supersedes it.
public struct RuntimeReleaseSettlementWait: Equatable, Sendable {
    fileprivate let safetyGeneration: UInt64
}

/// A67. Where an owed listener restart stands, read once under the runtime
/// lock: two separate reads can straddle a release confirmation and lose it.
public enum RuntimeReleaseSettlementProgress: Equatable, Sendable {
    /// The runtime shows a release wait with nothing in between: the same
    /// wait, or a later one in the same safety generation.
    case waiting(RuntimeReleaseSettlementWait)
    /// Ready, with nothing in between since the wait (or, with no wait
    /// given, Ready now).
    case ready
    /// Anything else: Pause, Emergency Release, a fault, a lost stream, a
    /// stall or Quit came first. Nothing more is owed.
    case superseded
}

/// Opaque identity a modifier gesture was recognized under. A gesture whose
/// taps straddle any change of this identity can never be admitted.
public struct ActivationGestureContext: Equatable, Sendable {
    public let bindings: ActivationGestureBindings
    fileprivate let configurationGeneration: UInt64
    fileprivate let capabilityGeneration: UInt64
    fileprivate let displayGeneration: UInt64
    fileprivate let desktopContextGeneration: UInt64
    fileprivate let safetyGeneration: UInt64
    fileprivate let focusEpoch: UInt64
    fileprivate let environmentEpoch: UInt64
    fileprivate let previewOwner: ProvisionalSessionToken?
    fileprivate let pendingWindowOwner: ProvisionalSessionToken?
    fileprivate let armedPracticeID: UUID?
}

/// Runtime-minted revision for one status-menu Quick command. It grants no
/// session, input origin or target; it only proves no focus, safety
/// (Pause/Resume, input start), configuration, capability, display or desktop
/// change happened since the menu was opened. Independent of gestures.
public struct RuntimeQuickApplicationCommandContext: Equatable, Sendable {
    fileprivate let configurationGeneration: UInt64
    fileprivate let capabilityGeneration: UInt64
    fileprivate let displayGeneration: UInt64
    fileprivate let desktopContextGeneration: UInt64
    fileprivate let safetyGeneration: UInt64
    fileprivate let focusEpoch: UInt64
    fileprivate let environmentEpoch: UInt64
}

/// A recognized shortcut whose edges all pass to the desktop. This is a
/// revision of the binding only. The release still needs fresh admission.
public struct RuntimeOpeningShortcut: Equatable, Sendable {
    fileprivate let chord: InputChord
    fileprivate let revision: RuntimeQuickApplicationCommandContext
    fileprivate let owner: ObjectIdentifier
    fileprivate let freeRevision: UInt64
}

public protocol RuntimeDeadlineCancellation: AnyObject, Sendable {
    func cancel()
}

public protocol NudgeDeadlineScheduling: AnyObject, Sendable {
    func schedule(
        afterNanoseconds: UInt64,
        action: @escaping @Sendable () -> Void
    )
}

/// Free Mode owns physical cancellation of every pending inactivity callback.
/// It is deliberately distinct from the legacy Nudge scheduling contract.
public protocol CancellableDeadlineScheduling: AnyObject, Sendable {
    @discardableResult
    func scheduleCancellable(
        afterNanoseconds: UInt64,
        action: @escaping @Sendable () -> Void
    ) -> any RuntimeDeadlineCancellation
}

/// A94. A due time on its owner's monotonic clock, carried to a timer as
/// that instant rather than as a wait measured before the timer was made.
public struct RuntimeDeadline: Sendable {
    /// The due time on the owner's clock.
    public let dueNanoseconds: UInt64
    private let clock: @Sendable () -> UInt64

    public init(dueNanoseconds: UInt64, clock: @escaping @Sendable () -> UInt64) {
        self.dueNanoseconds = dueNanoseconds
        self.clock = clock
    }

    /// What is left of the due time on the owner's clock, read now; zero
    /// once it has passed.
    public func remainingNanoseconds() -> UInt64 {
        let now = clock()
        return dueNanoseconds > now ? dueNanoseconds - now : 0
    }
}

/// A94. A timer for an absolute due time. The held-input check, which wakes
/// for an owner's release cutoff, takes only a scheduler of this kind.
public protocol AbsoluteDeadlineScheduling: AnyObject, Sendable {
    @discardableResult
    func scheduleCancellable(
        until deadline: RuntimeDeadline,
        action: @escaping @Sendable () -> Void
    ) -> any RuntimeDeadlineCancellation
}

private final class DispatchNudgeDeadlineCancellation:
    RuntimeDeadlineCancellation,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?

    init(timer: DispatchSourceTimer) {
        self.timer = timer
    }

    func cancel() {
        let timer = lock.withLock {
            let timer = self.timer
            self.timer = nil
            return timer
        }
        timer?.setEventHandler {}
        timer?.cancel()
    }

    func claimFire() -> Bool {
        let timer: DispatchSourceTimer? = lock.withLock {
            guard let activeTimer = self.timer else { return nil }
            self.timer = nil
            return activeTimer
        }
        guard let timer else { return false }
        timer.setEventHandler {}
        timer.cancel()
        return true
    }
}

public final class DispatchNudgeDeadlineScheduler:
    NudgeDeadlineScheduling,
    CancellableDeadlineScheduling,
    AbsoluteDeadlineScheduling,
    @unchecked Sendable
{
    private let queue = DispatchQueue(
        label: "works.merisi.arpino.nudge-deadline"
    )
#if DEBUG
    private let hookLock = NSLock()
    private var beforeArmingHook: (@Sendable () -> Void)?
    /// A94. Runs inside the scheduler after its last delay calculation,
    /// once the timer and its handler are made and before it is armed.
    func setBeforeArmingHookForTests(_ hook: (@Sendable () -> Void)?) {
        hookLock.withLock { beforeArmingHook = hook }
    }
#endif

    public init() {}

    public func schedule(
        afterNanoseconds: UInt64,
        action: @escaping @Sendable () -> Void
    ) {
        _ = scheduleCancellable(
            afterNanoseconds: afterNanoseconds,
            action: action
        )
    }

    /// A94. Converts the deadline at one anchor: this timer's own clock is
    /// read first and the deadline's clock last, so the time between the two
    /// reads can only bring the wake forward. The wake is then an absolute
    /// time: making the timer, setting its handler or any wait before it is
    /// armed adds nothing, and a wake already past fires once it is armed.
    public func scheduleCancellable(
        until deadline: RuntimeDeadline,
        action: @escaping @Sendable () -> Void
    ) -> any RuntimeDeadlineCancellation {
        let anchor = DispatchTime.now()
        let remaining = deadline.remainingNanoseconds()
        return arm(at: anchor + .nanoseconds(Int(min(remaining, UInt64(Int.max)))), action: action)
    }

    /// The wait counts from entry, so setup never adds to it either.
    public func scheduleCancellable(
        afterNanoseconds: UInt64,
        action: @escaping @Sendable () -> Void
    ) -> any RuntimeDeadlineCancellation {
        let anchor = DispatchTime.now()
        return arm(at: anchor + .nanoseconds(Int(min(afterNanoseconds, UInt64(Int.max)))), action: action)
    }

    private func arm(
        at wake: DispatchTime,
        action: @escaping @Sendable () -> Void
    ) -> any RuntimeDeadlineCancellation {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let cancellation = DispatchNudgeDeadlineCancellation(timer: timer)
        timer.setEventHandler {
            guard cancellation.claimFire() else { return }
            action()
        }
#if DEBUG
        hookLock.withLock { beforeArmingHook }?()
#endif
        timer.schedule(deadline: wake)
        timer.resume()
        return cancellation
    }
}

public protocol PresentationOwnershipLossScheduling: AnyObject, Sendable {
    func enqueue(_ action: @escaping @Sendable () -> Void)
}

public final class DispatchPresentationOwnershipLossScheduler:
    PresentationOwnershipLossScheduling,
    @unchecked Sendable
{
    private let queue = DispatchQueue(
        label: "works.merisi.arpino.presentation-ownership-loss"
    )

    public init() {}

    public func enqueue(_ action: @escaping @Sendable () -> Void) {
        queue.async(execute: action)
    }
}

private struct RuntimeNudgeHold: Equatable {
    let session: ProvisionalSessionToken
    let hold: NudgeHoldToken
    let origin: NudgeHoldOrigin
    /// Captured under the runtime lock with the owning session. Scheduling
    /// may happen after a presentation callback replaces the environment.
    let delayNanoseconds: UInt64
}

private struct RuntimeNudgeAdmission {
    let hold: RuntimeNudgeHold
    let reservation: OverlayPresentationGenerationAuthority.Reservation?
    let wasVisible: Bool
}

private struct RuntimeFreeModeAutoOffDeadline: Equatable {
    let session: ProvisionalSessionToken
    let deadline: FreeModeAutoOffDeadline
}

private struct RuntimeFreeModeAutoOffTimer: Equatable {
    let session: ProvisionalSessionToken
    let id: UUID
}

/// The required relationship between Core's normalized visual scroll axis and
/// the signed Core Graphics wheel field for that axis. Core Graphics documents
/// wheel1 as vertical and wheel2 as horizontal, but does not define product
/// interaction direction for their signs; simulation callers must choose it.
public enum FreeModeScrollAxisPolarity: Equatable, Sendable {
    case same
    case inverted

    fileprivate var multiplier: Double {
        switch self {
        case .same: 1
        case .inverted: -1
        }
    }
}

/// Explicit, bounded semantic-to-Core-Graphics pixel-wheel conversion policy.
/// No default mapping exists, so runtime integration cannot silently assume
/// platform direction semantics. This policy only produces typed Core data; it
/// neither constructs nor posts native events.
public struct FreeModeScrollPixelMapping: Equatable, Sendable {
    public let pixelsPerLogicalUnit: Double
    public let horizontalPolarity: FreeModeScrollAxisPolarity
    public let verticalPolarity: FreeModeScrollAxisPolarity
    public let maximumPixelsPerAxisPerRequest: Int32

    public init?(
        pixelsPerLogicalUnit: Double,
        horizontalPolarity: FreeModeScrollAxisPolarity,
        verticalPolarity: FreeModeScrollAxisPolarity,
        maximumPixelsPerAxisPerRequest: Int32
    ) {
        guard pixelsPerLogicalUnit.isFinite,
              pixelsPerLogicalUnit > 0,
              pixelsPerLogicalUnit <= 100,
              (1...100).contains(maximumPixelsPerAxisPerRequest)
        else { return nil }

        self.pixelsPerLogicalUnit = pixelsPerLogicalUnit
        self.horizontalPolarity = horizontalPolarity
        self.verticalPolarity = verticalPolarity
        self.maximumPixelsPerAxisPerRequest =
            maximumPixelsPerAxisPerRequest
    }
}

enum FreeModeScrollPixelQuantization: Equatable, Sendable {
    case output(PointerPixelScrollDelta)
    case insufficient
    case invalid
}

/// Deterministic truncation with a strictly subpixel remainder per axis.
/// `reset()` discards both remainders so interrupted or stale work can never
/// become a later catch-up burst.
struct FreeModeScrollPixelQuantizer: Sendable {
    private let mapping: FreeModeScrollPixelMapping
    private var horizontalRemainder = 0.0
    private var verticalRemainder = 0.0
    private var horizontalCorrection = 0.0
    private var verticalCorrection = 0.0

    init(mapping: FreeModeScrollPixelMapping) {
        self.mapping = mapping
    }

    mutating func reset() {
        horizontalRemainder = 0
        verticalRemainder = 0
        horizontalCorrection = 0
        verticalCorrection = 0
    }

    mutating func quantize(
        _ semantic: FreeModeScrollDelta
    ) -> FreeModeScrollPixelQuantization {
        // Compensated addition preserves fractional subdivisions such as ten
        // 0.1-pixel samples without rounding them down to zero whole pixels.
        let horizontalIncrement = semantic.x * mapping.pixelsPerLogicalUnit
            * mapping.horizontalPolarity.multiplier - horizontalCorrection
        let verticalIncrement = semantic.y * mapping.pixelsPerLogicalUnit
            * mapping.verticalPolarity.multiplier - verticalCorrection
        let horizontal = horizontalRemainder + horizontalIncrement
        let vertical = verticalRemainder + verticalIncrement
        guard horizontal.isFinite, vertical.isFinite
        else { return invalidate() }

        let boundedHorizontal = wholePixelBoundary(horizontal, increment: horizontalIncrement)
        let boundedVertical = wholePixelBoundary(vertical, increment: verticalIncrement)
        let wholeHorizontal = boundedHorizontal.rounded(.towardZero)
        let wholeVertical = boundedVertical.rounded(.towardZero)
        let maximum = Double(mapping.maximumPixelsPerAxisPerRequest)
        guard abs(wholeHorizontal) <= maximum,
              abs(wholeVertical) <= maximum,
              let pixelHorizontal = Int32(exactly: wholeHorizontal),
              let pixelVertical = Int32(exactly: wholeVertical)
        else { return invalidate() }

        horizontalCorrection = boundedHorizontal == horizontal
            ? (horizontal - horizontalRemainder) - horizontalIncrement : 0
        verticalCorrection = boundedVertical == vertical
            ? (vertical - verticalRemainder) - verticalIncrement : 0
        horizontalRemainder = boundedHorizontal - wholeHorizontal
        verticalRemainder = boundedVertical - wholeVertical
        let output = PointerPixelScrollDelta(
            horizontal: pixelHorizontal,
            vertical: pixelVertical
        )
        return output.isZero ? .insufficient : .output(output)
    }

    private mutating func invalidate() -> FreeModeScrollPixelQuantization {
        reset()
        return .invalid
    }

    /// Explicit floating arithmetic boundary: values within four ULPs of a
    /// nonzero whole pixel snap to that pixel, on either side and on both axes.
    /// The scale is the larger of one pixel, the sum, and its latest increment.
    /// This absorbs conversion/multiplication roundoff (e.g. 11ms + 19ms) without
    /// rounding ordinary fractional movement or manufacturing output near zero.
    private func wholePixelBoundary(_ value: Double, increment: Double) -> Double {
        let nearest = value.rounded()
        let tolerance = 4 * max(1, abs(value), abs(increment)).ulp
        return nearest != 0 && abs(value - nearest) <= tolerance ? nearest : value
    }
}

/// Scroll arithmetic for the existing guarded Free Mode continuation path.
/// Configuration supplies no output capability or session authority.
public struct RuntimeFreeModeScrollConfiguration: Sendable {
    /// Provides the bounded discrete step used for one initial accepted scroll
    /// press; held input remains on the independent pixel-scroll timer path.
    public let lineStep: Int
    public let scrollPolicy: FreeModeScrollPolicy
    public let pixelMapping: FreeModeScrollPixelMapping
    /// Personal line-scroll trials may deliberately stop after the bounded
    /// discrete press rather than entering the pixel-continuation path.
    public let allowsContinuousPixelScroll: Bool

    public init?(
        lineStep: Int,
        scrollPolicy: FreeModeScrollPolicy,
        pixelMapping: FreeModeScrollPixelMapping,
        allowsContinuousPixelScroll: Bool = true
    ) {
        guard FreeModeLineScrollPolicy.accepts(step: lineStep) else { return nil }
        self.lineStep = lineStep
        self.scrollPolicy = scrollPolicy
        self.pixelMapping = pixelMapping
        self.allowsContinuousPixelScroll = allowsContinuousPixelScroll
    }

    func lineScrollDelta(
        for direction: FreeModeScrollDirection
    ) -> PointerLineScrollDelta {
        let step = Int32(lineStep)
        return switch direction {
        case .up:
            PointerLineScrollDelta(horizontal: 0,
                vertical: -step * Int32(pixelMapping.verticalPolarity.multiplier))
        case .down:
            PointerLineScrollDelta(horizontal: 0,
                vertical: step * Int32(pixelMapping.verticalPolarity.multiplier))
        case .left:
            PointerLineScrollDelta(
                horizontal: -step * Int32(pixelMapping.horizontalPolarity.multiplier),
                vertical: 0)
        case .right:
            PointerLineScrollDelta(
                horizontal: step * Int32(pixelMapping.horizontalPolarity.multiplier),
                vertical: 0)
        }
    }
}

/// Explicit dependencies; configuration never grants output capability.
/// Callers may wrap deadline scheduling;
/// throwing adapters let provider/scheduler failure end the session safely.
public struct RuntimeFreeModeMotionConfiguration: Sendable {
    public typealias Schedule = @Sendable (
        UInt64, @escaping @Sendable () -> Void
    ) throws -> any RuntimeDeadlineCancellation

    let policy: FreeModeMotionPolicy
    let steadyPolicy: FreeModeMotionPolicy
    let tickNanoseconds: UInt64
    let pointerLocation: (@Sendable () throws -> DesktopPoint?)?
    let schedule: Schedule?
    let scrollConfiguration: RuntimeFreeModeScrollConfiguration?
    let wholePointTargets: Bool

    public init?(
        policy: FreeModeMotionPolicy,
        tickNanoseconds: UInt64,
        pointerLocation: (@Sendable () throws -> DesktopPoint?)?,
        schedule: Schedule?,
        scrollConfiguration: RuntimeFreeModeScrollConfiguration? = nil,
        wholePointTargets: Bool = false
    ) {
        guard (1...250_000_000).contains(tickNanoseconds),
              let steadyPolicy = FreeModeMotionPolicy(
                baseLogicalUnitsPerSecond: policy.baseLogicalUnitsPerSecond,
                easeInMilliseconds: 0,
                slowMultiplier: policy.slowMultiplier,
                maximumElapsedSeconds: policy.maximumElapsedSeconds
              ) else { return nil }
        self.policy = policy
        self.steadyPolicy = steadyPolicy
        self.wholePointTargets = wholePointTargets
        self.tickNanoseconds = tickNanoseconds
        self.pointerLocation = pointerLocation
        self.schedule = schedule
        self.scrollConfiguration = scrollConfiguration
    }
}

/// Shared current inactivity authority for the stream's posting boundary.
/// Only genuine input renewal updates it; invalidation is sticky. Reading it
/// never acquires the runtime, presentation, or kernel lock.
private final class RuntimeFreeModeAutoOffAuthority: @unchecked Sendable {
    private let lock = NSLock()
    private var deadline: UInt64?
    private var valid = true

    init(deadline: UInt64?) { self.deadline = deadline }

    func renew(deadline: UInt64?) {
        lock.withLock { if valid { self.deadline = deadline } }
    }

    func permits(at now: UInt64) -> Bool {
        lock.withLock { valid && (deadline.map { now < $0 } ?? true) }
    }

    func invalidate() { lock.withLock { valid = false } }
}

private struct RuntimeFreeModeScrollState {
    var planner: FreeModeScrollPlanner
    var quantizer: FreeModeScrollPixelQuantizer
    var lastSampleNanoseconds: UInt64?
    var visibleElapsedNanoseconds: UInt64 = 0

    init(configuration: RuntimeFreeModeScrollConfiguration) {
        planner = FreeModeScrollPlanner(policy: configuration.scrollPolicy)
        quantizer = FreeModeScrollPixelQuantizer(
            mapping: configuration.pixelMapping
        )
    }

    mutating func reset() {
        planner.reset()
        quantizer.reset()
        lastSampleNanoseconds = nil
        visibleElapsedNanoseconds = 0
    }
}

private enum RuntimeFreeModeContinuationKind {
    case motion
    case scroll
}

private final class RuntimeFreeModeMotion {
    let configuration: RuntimeFreeModeMotionConfiguration
    var planner: FreeModeMotionPlanner
    private var steadyPlanner: FreeModeMotionPlanner
    private let policy: FreeModeMotionPolicy
    private var rampSeconds = 0.0
    var scrollState: RuntimeFreeModeScrollState?
    let motionEnabled: Bool
    let autoOffAuthority: RuntimeFreeModeAutoOffAuthority
    var timer: UUID?
    var deadline: UInt64?
    var registeringTimer = false
    var cancellation: (any RuntimeDeadlineCancellation)?
    var sampling: UUID?
    var command = UUID()
    var presentationPending = false
    var gridHandoff: GridModeHandoff?
    var pendingClick: RuntimeFreeModePendingClick?
    // The separate confirmation key cannot own a drag. Keep its physical
    // press until its matching release can authorize one terminal click.
    var clickAndExitPress: HeldPress?
    var drag: RuntimeFreeModeDrag?
    /// The first line step each scroll press owes, oldest first. A press
    /// that arrives while another effect or frame is unconfirmed waits here
    /// instead of losing its step; see `RuntimeFreeModePendingLineScroll`.
    var pendingLineScrolls: [RuntimeFreeModePendingLineScroll] = []
    var lastSampleNanoseconds: UInt64?
    private var visibleMotionElapsedNanoseconds: UInt64 = 0
    private var motionNeedsBaseline = true
    var wholePointRemainder = FreeModeMotionDelta.zero
    var expectedWholePoint: DesktopPoint?
    var pendingWholePointMove: (effectID: String, target: DesktopPoint, remainder: FreeModeMotionDelta)?
    // Set by a tick, consumed when its provider/effect and presentation have
    // settled. Ordinary input reconciliation must not discard elapsed time.
    var rebaseAfterWork = false
    // Count ordinary work toward the interval, never queue a second tick.
    // Interrupted, late and drag work still rebase from completion.
    var tickStartedAt: UInt64?
    var nextCombinedTick: RuntimeFreeModeContinuationKind = .scroll

    init(
        configuration: RuntimeFreeModeMotionConfiguration,
        autoOffDeadline: UInt64?
    ) {
        self.configuration = configuration
        policy = configuration.policy
        planner = FreeModeMotionPlanner(policy: configuration.policy)
        steadyPlanner = FreeModeMotionPlanner(policy: configuration.steadyPolicy)
        scrollState = configuration.scrollConfiguration.map {
            RuntimeFreeModeScrollState(configuration: $0)
        }
        motionEnabled = configuration.pointerLocation != nil
        autoOffAuthority = RuntimeFreeModeAutoOffAuthority(deadline: autoOffDeadline)
    }

    func cancelTimer() {
        timer = nil
        deadline = nil
        cancellation?.cancel()
        cancellation = nil
    }

    var hasScroll: Bool { scrollState != nil }

    func scrollOwnsTick(_ snapshot: FreeModeSnapshot) -> Bool {
        guard snapshot.scrollDirection != nil, hasScroll,
              configuration.scrollConfiguration?.allowsContinuousPixelScroll == true
        else { return false }
        guard motionEnabled, snapshot.direction != nil else { return true }
        switch nextCombinedTick {
        case .scroll:
            nextCombinedTick = .motion
            return true
        case .motion:
            nextCombinedTick = .scroll
            return false
        }
    }

    func resetScroll() {
        scrollState?.reset()
    }

    func resetMotion() {
        planner.reset()
        steadyPlanner.reset()
        rampSeconds = 0
        lastSampleNanoseconds = nil
        visibleMotionElapsedNanoseconds = 0
        motionNeedsBaseline = true
        wholePointRemainder = .zero
        expectedWholePoint = nil
        pendingWholePointMove = nil
    }

    /// The old direction is still held. Keep its ease-in age and carry,
    /// but never price elapsed time before a speed change at the new rate.
    func changeSpeed(to snapshot: FreeModeSnapshot) {
        planner.changeSpeed(to: snapshot)
        lastSampleNanoseconds = nil
        visibleMotionElapsedNanoseconds = 0
        scrollState?.lastSampleNanoseconds = nil
        scrollState?.visibleElapsedNanoseconds = 0
    }

    func observePointer(_ point: DesktopPoint) {
        if let expectedWholePoint, expectedWholePoint != point {
            wholePointRemainder = .zero
            self.expectedWholePoint = nil
        }
    }

    func confirmWholePointMove(effectID: String) {
        guard let pendingWholePointMove, pendingWholePointMove.effectID == effectID else { return }
        expectedWholePoint = pendingWholePointMove.target
        wholePointRemainder = pendingWholePointMove.remainder
        self.pendingWholePointMove = nil
    }

    /// Preserve the eligible part of each interval, then suspend its clock
    /// until the replacement frame is visible. Multiple pending frames never
    /// accrue invisible time. The 250ms sum bound is the largest planner cap.
    func pauseForPresentation(atNanoseconds now: UInt64) {
        if let previous = lastSampleNanoseconds {
            visibleMotionElapsedNanoseconds = now >= previous
                ? min(250_000_000, visibleMotionElapsedNanoseconds + min(250_000_000, now - previous)) : 0
            lastSampleNanoseconds = nil
        }
        if var scrollState, let previous = scrollState.lastSampleNanoseconds {
            scrollState.visibleElapsedNanoseconds = now >= previous
                ? min(250_000_000, scrollState.visibleElapsedNanoseconds + min(250_000_000, now - previous)) : 0
            scrollState.lastSampleNanoseconds = nil
            self.scrollState = scrollState
        }
    }

    func prepareInterval(_ snapshot: FreeModeSnapshot, atNanoseconds now: UInt64) {
        if hasScroll, snapshot.scrollDirection != nil,
           scrollState?.lastSampleNanoseconds == nil || rebaseAfterWork {
            // No displacement is retained for time spent behind another effect.
            // Successful completion preserves only the subpixel remainder.
            scrollState?.lastSampleNanoseconds = now
            if rebaseAfterWork { scrollState?.visibleElapsedNanoseconds = 0 }
        }
        if motionEnabled, snapshot.direction != nil,
           lastSampleNanoseconds == nil || (rebaseAfterWork && lastSampleNanoseconds != now) {
            _ = sampleMotion(snapshot, atNanoseconds: now)
            if rebaseAfterWork { visibleMotionElapsedNanoseconds = 0 }
        }
        rebaseAfterWork = false
    }

    func sampleMotion(_ snapshot: FreeModeSnapshot, atNanoseconds now: UInt64) -> FreeModeMotionDelta {
        guard let previous = lastSampleNanoseconds else {
            lastSampleNanoseconds = now
            if motionNeedsBaseline {
                _ = planner.sample(snapshot, atSeconds: 0)
                motionNeedsBaseline = false
            }
            return .zero
        }
        guard now > previous else {
            resetMotion()
            return .zero
        }
        lastSampleNanoseconds = now
        let elapsedNanoseconds = min(250_000_000, min(250_000_000, now - previous) + visibleMotionElapsedNanoseconds)
        visibleMotionElapsedNanoseconds = 0
        let elapsed = min(Double(elapsedNanoseconds) / 1_000_000_000, policy.maximumElapsedSeconds)
        if rampSeconds < policy.easeInMilliseconds / 1000 {
            // Only the <=2-second ease-in uses a cumulative local clock.
            // Absolute uptime and capped-away pauses never enter this clock.
            rampSeconds += elapsed
            return planner.sample(snapshot, atSeconds: rampSeconds)
        }
        // Once eased in, each interval is independently [0, elapsed]. This
        // keeps timing bounded even during an indefinitely renewed session.
        steadyPlanner.reset()
        _ = steadyPlanner.sample(snapshot, atSeconds: 0)
        return steadyPlanner.sample(snapshot, atSeconds: elapsed)
    }

    func sampleScroll(
        _ snapshot: FreeModeSnapshot,
        atNanoseconds now: UInt64
    ) -> FreeModeScrollPixelQuantization {
        guard var scrollState else { return .invalid }
        guard let previous = scrollState.lastSampleNanoseconds, now > previous else {
            resetScroll()
            return .insufficient
        }
        // Subtract in the integer clock domain before converting. Re-seeding
        // the pure planner gives every interval identical arithmetic at any
        // absolute uptime; runtime owns the stream's direction/lifecycle reset.
        let elapsedNanoseconds = min(250_000_000, min(250_000_000, now - previous) + scrollState.visibleElapsedNanoseconds)
        scrollState.visibleElapsedNanoseconds = 0
        let elapsed = Double(elapsedNanoseconds) / 1_000_000_000
        scrollState.planner.reset()
        _ = scrollState.planner.sample(snapshot, atSeconds: 0)
        let semantic = scrollState.planner.sample(
            snapshot, atSeconds: elapsed,
            speedMultiplier: policy.multiplier(for: snapshot.speedClass),
            mapping: configuration.scrollConfiguration?.pixelMapping
        )
        scrollState.lastSampleNanoseconds = now
        guard semantic != .zero else {
            scrollState.quantizer.reset()
            self.scrollState = scrollState
            return .insufficient
        }
        let result = scrollState.quantizer.quantize(semantic)
        self.scrollState = scrollState
        return result
    }
}

/// One observed fresh scroll press owes exactly one line step. It is posted
/// after every earlier owed step, once a frame made after its press is
/// visible and no other effect is in flight; another key or a busy output
/// only delays it. Its key's release cancels it if it has not been posted
/// (releasing stops at once), and so do the end of its session, a change of
/// environment or safety generation, a return to Grid mode and a
/// pointer-button press. A direction can owe one step at a time, since a
/// new step needs a release first, so at most four are ever owed.
///
/// A96. The step is owed to one exact press. That press is checked when the
/// step leaves this queue and again at its final check, through the
/// kernel's account of current presses: a press that has ended (a seen or
/// reconciled release, a replacement) or that a check has read as up owes
/// nothing more, wherever its step is.
private struct RuntimeFreeModePendingLineScroll {
    let direction: FreeModeScrollDirection
    /// Nil only for a kernel without the held-input seam.
    let press: HeldPress?
    let session: ProvisionalSessionToken
    let environment: RuntimeEnvironment
    let safetyGeneration: UInt64
    /// Every frame made after the press has at least this generation.
    let notBeforeGeneration: UInt64
}

private struct RuntimeFreeModePointerSample {
    let motion: RuntimeFreeModeMotion
    let command: UUID
    let environment: RuntimeEnvironment
    let generation: UInt64
    let delta: FreeModeMotionDelta
}

private enum RuntimeFreeModeTickWork {
    case scroll(PointerEffectRequest)
    case motion(RuntimeFreeModePointerSample)
}

private struct RuntimeFreeModePendingClick {
    let button: PointerButton
    let session: ProvisionalSessionToken
    let environment: RuntimeEnvironment
    let safetyGeneration: UInt64
    let command: UUID
    let presentationGeneration: UInt64
    /// A123. The routing revision of the key-up that made this click.
    let committedAt: UInt64?
}

private final class RuntimeFreeModeDrag {
    let button: PointerButton
    let review: RuntimeReviewDragState?
    var owner: PointerDragOwner?
    var pending: RuntimeFreeModeDragSubmission?
    var releaseRequested = false
    var endsSession = false
    /// A123. The routing revision of the press that began this drag, which
    /// its down is judged from.
    let committedAt: UInt64?

    init(button: PointerButton, review: RuntimeReviewDragState? = nil, committedAt: UInt64? = nil) {
        self.button = button
        self.review = review
        self.committedAt = committedAt
    }
}

private struct RuntimeFreeModeDragSubmission: Sendable {
    let request: PointerDragRequest
    let reviewWitness: RuntimeReviewDragSessionWitness?
    let continuationPermit: RuntimeReviewContinuationPermit?
    // Owner identity stays fixed across frames; submission authority does not.
    let reservation: OverlayPresentationGenerationAuthority.Reservation
    let validity: PointerEffectSubmissionValidity
    /// A56 and A59. The holds a down or move depends on, checked by the
    /// kernel's final check only; never by its post-submission check.
    /// A87 and A112. A tick's move also carries, in `heldInput`, the
    /// movement it was made for; the kernel judges it against the routed
    /// keys at the final check, before any key's handler runs.
    let heldInput: RuntimeHeldInputAuthorization?

    /// A move its holds alone refused: no output was posted and the kernel
    /// kept the button held. A95: this is the kernel's acknowledgement, which
    /// in turn consults the adapter's answer; the runtime keeps no copy.
    func wasWithheldForHold(_ acknowledgement: PointerDragAcknowledgement) -> Bool {
        guard case .move(let owner, _) = request.operation, acknowledgement.request == request else { return false }
        return acknowledgement.outcome == .withheld(owner) && acknowledgement.certainty == .noOutputPosted
    }
}

/// One bounded proximity step for a Grid destination. Native acceptance
/// remains separate from this source-level geometric contract.
enum DedicatedDragStartupPrimer {
    static func point(from source: DesktopPoint, toward target: DesktopPoint) -> DesktopPoint? {
        guard source.isFinite, target.isFinite else { return nil }
        let dx = target.x - source.x, dy = target.y - source.y
        let scale = max(abs(dx), abs(dy))
        guard scale.isFinite, scale > 1 else { return nil }
        return DesktopPoint(x: source.x + dx / scale, y: source.y + dy / scale)
    }
}

/// A finite source-local excursion before waiting for destination input.
/// Whole points keep the path inside its owned frame after native rounding.
enum DedicatedDragEagerPickup {
    static func points(from source: DesktopPoint, in frame: DesktopRect) -> [DesktopPoint]? {
        guard source.isFinite, frame.contains(source) else { return nil }
        let origin = DesktopPoint(x: source.x.rounded(.toNearestOrAwayFromZero),
                                  y: source.y.rounded(.toNearestOrAwayFromZero))
        guard frame.contains(origin) else { return nil }
        let horizontal = origin.x - frame.x <= frame.maxX - origin.x ? 1.0 : -1.0
        let vertical = origin.y - frame.y <= frame.maxY - origin.y ? 1.0 : -1.0
        for (dx, dy) in [(horizontal, 0.0), (-horizontal, 0.0), (0.0, vertical), (0.0, -vertical)] {
            let points = [2.0, 4.0, 8.0].map { DesktopPoint(x: origin.x + dx * $0, y: origin.y + dy * $0) }
            guard points.enumerated().allSatisfy({ index, point in
                let distance = [2.0, 4.0, 8.0][index]
                return frame.contains(point) && WholePointPointerTarget.resolve(point, in: frame) == point &&
                    point.x - origin.x == dx * distance && point.y - origin.y == dy * distance
            }) else { continue }
            return points
        }
        return nil
    }
}

private final class RuntimeDedicatedDrag {
    enum Phase { case choosingSource, sourceReady, movingSource, pickingUp, held, movingDestination, dropping }
    enum GesturePurpose { case enter, pickup, drop }
    struct Gesture {
        let press: DedicatedDragPress
        let purpose: GesturePurpose
        let generation: UInt64
    }
    let control: DragControl
    var phase: Phase = .choosingSource
    var gesture: Gesture?
    var holdOrigin: DedicatedDragPress?
    var sourcePress: DedicatedDragPress?
    var target: DesktopPoint?
    var lastPoint: DesktopPoint?
    /// Set by the first acknowledged nonzero move of this held drag.
    var startupMoved = false
    var startupPoints: [DesktopPoint] = []
    var startupIndex = 0
    var primer: DesktopPoint?
    /// One unit short of the current destination. Sources with a drag
    /// threshold can begin their session on the long hop itself; this step
    /// then still moves within the destination before the item can drop.
    var arrival: DesktopPoint?
    var isFree = false
    var releaseRequested = false
    /// A Toggle drop on a partial row or cell moves to its visible center first.
    var dropAtTarget = false
    init(control: DragControl) { self.control = control }
    /// A72 and A119. Until its first Held frame the drag owns the frame and
    /// the output, and Free key changes stay in the kernel's record.
    var awaitsFirstHeldFrame: Bool {
        switch phase {
        case .choosingSource, .sourceReady, .movingSource, .pickingUp: return true
        case .held, .movingDestination, .dropping: return false
        }
    }
    /// Phase names and Escape-release warnings are drag state; only the key
    /// teaching for the next step is an optional hint.
    var status: [OverlayStatusFragment] {
        let key = InOverlayActionBindings.displayName(forPhysicalKey: control.key)
        let cancel = OverlayStatusFragment.instruction("Escape to cancel")
        switch phase {
        case .choosingSource: return [.state("Choose an exact drag source"), cancel]
        case .sourceReady: return [.state("Source ready"), .instruction("\(control.gesture == .hold ? "Hold" : "Tap") \(key) to pick up"), cancel]
        case .movingSource: return [.state("Moving to drag source"), cancel]
        case .pickingUp: return [.state("Picking up"), .state("Escape releases here")]
        case .held:
            // Releasing the currently held key drops the item; that active
            // consequence remains visible even when key teaching is hidden.
            let drop = control.gesture == .hold
                ? OverlayStatusFragment.state("Release \(key) to drop here")
                : OverlayStatusFragment.instruction("Tap \(key) to drop here")
            return [.state("Held"), drop, .instruction(isFree ? "\(KeyLegends.glyph(forKey: "G")) for grid" : "Select destination or \(KeyLegends.glyph(forKey: "M")) for Free"), .state("Escape releases here, not undo")]
        case .movingDestination where !dropAtTarget:
            return [.state("Moving held item"), .state("Selection does not drop"), .state("Escape releases here")]
        case .movingDestination, .dropping: return [.state("Dropping"), .state("Waiting for confirmed release")]
        }
    }
}

private final class ActivePreviewSession {
    var dedicatedDrag: RuntimeDedicatedDrag?
    var dedicatedPhysicalOrigin: DedicatedDragPress?
    /// Physical ingress owns this hold, including before a delayed handler runs.
    var directActionOrigin: DirectActionPress?
    var configuredConfirmationHeld = false
    var token: ProvisionalSessionToken
    var reviewContinuationPermit: RuntimeReviewContinuationPermit?
    let interactionEngine: InteractionEngine
    let geometry: ResolvedOverlayGeometry
    var windowAuthority: (any RuntimeWindowSessionAuthorizing)?
    var windowWork: PendingWindowActivation?
    var hasCurrentGridAuthority: Bool {
        geometry.scope == .pointerSelectedDisplay ||
            (geometry.scope == .activeWindow && windowAuthority?.isCurrent == true)
    }
    // A131. Pair the two routed edges before either handler can wait.
    // Only a down accepted by the engine can own the resolved coordinate.
    var coordinatePresses: [String: UUID] = [:]
    var resolvedCoordinatePress: UUID?
    var resolvedTarget: ResolvedInteractionTarget? {
        didSet { resolvedCoordinatePress = nil }
    }
    var resolvedPointerIntent: PointerActionIntent?
    /// A123. The release that committed `resolvedTarget`, once released,
    /// with the routing revision the click's request carries.
    var resolvedTriggerRelease: RuntimeTriggerRelease?
    var resolvedTriggerReleased: Bool { resolvedTriggerRelease != nil }
    var lastCommittedGridClick: RuntimeGridRepeatDescriptor?
    /// Captured at physical admission, before the decision-handler barrier.
    /// A delayed handler may propose only while this exact press is live.
    var gridRepeatOrigin: GridRepeatPress?
    var gridRepeatProposal: RuntimeGridRepeatProposal?
    /// Present only while a guided selection owns this resolved target. It
    /// blocks the exact-grid release/presentation click path.
    var guidance: RuntimeGuidance?
    var smartCell: RuntimeSmartCell?
    var modal: RuntimeModal?
    var quickMode: RuntimeQuickMode?
    var pendingPointerEffect: PointerEffectRequest?
    var pointerEffectSubmissionValidity:
        PointerEffectSubmissionValidity?
    var pendingNudgeHold: RuntimeNudgeHold?
    var activeNudgeHold: RuntimeNudgeHold?
    var freeModeEngine: FreeModeEngine?
    var freeModeAutoOffEngine: FreeModeAutoOffEngine?
    var freeModeAutoOffDeadline: RuntimeFreeModeAutoOffDeadline?
    var freeModeAutoOffTimer: RuntimeFreeModeAutoOffTimer?
    var freeModeAutoOffCancellation: (any RuntimeDeadlineCancellation)?
    var freeModeMotion: RuntimeFreeModeMotion?
    let freeModeActivationOrigin: NormalizedGridPoint?

    init(
        token: ProvisionalSessionToken,
        interactionEngine: InteractionEngine,
        geometry: ResolvedOverlayGeometry,
        freeModeActivationOrigin: NormalizedGridPoint? = nil
    ) {
        self.token = token
        self.interactionEngine = interactionEngine
        self.geometry = geometry
        self.freeModeActivationOrigin = freeModeActivationOrigin
    }
}

private final class RuntimeModal {
    let identity: UInt64
    let configuration: RuntimeModalConfiguration
    var engine: ModalInteractionEngine
    var frameGeneration: UInt64?
    var framePreview: ModalPreviewRequest?
    var readyFrame = false
    var inputRevision: UInt64 = 0
    var confirmationPressObserved = false
    var readyFrameVisible = false
    var deadlineWork: (any RuntimeDeadlineCancellation)?
    var deadline: UInt64?
    var windowProof: (any RuntimeWindowSubmissionAuthorizing)?
    var intent: ModalPrimaryActionIntent?
    init(identity: UInt64, configuration: RuntimeModalConfiguration) {
        self.identity = identity; self.configuration = configuration
        engine = ModalInteractionEngine(policy: configuration.policy)
    }
}

private struct RuntimeModalInputAdmission {
    let revision: UInt64
    let identity: UInt64
    let token: ProvisionalSessionToken
    let fence: ModalInputFence?
}

private final class RuntimeQuickMode {
    let generation: UInt64
    var catalogIdentity: UUID?
    var typing: QuickModeTypingState?
    var labels: [OverlayQuickHint] = []
    /// Planned with `labels` and fixed for the catalog; nil keeps the status
    /// inside the window.
    var statusShelf: QuickModeStatusShelf?
    var status: [OverlayStatusFragment] = []
    var area: DesktopRect?
    var choosingArea = false
    var continuous = false
    var extendsSelection = false
    var discoveryFinished = false
    var catalogWasVisible = false
    var previewFence: QuickModeFence?
    var frameGeneration: UInt64?
    var armedGeneration: UInt64?
    var gestureRevision: UInt64 = 0
    var armedRevision: UInt64?
    /// The action captured by the armed press. Its release may complete only
    /// with this value and only for the same direct press, if any.
    var armedAction: RuntimeArmedAction?
    var confirmationNonce: UUID?
    /// Quick's own preview selection, cycled only by bound cycle keys. It
    /// starts as the legacy primary single click and never reaches grid.
    var selection = PointerSelection.default
    /// Set only by a settled, label-free discovery refusal. It lets one exact
    /// confirm-key press and release end Quick and request a fresh Window grid.
    var gridHandoffOffered = false
    /// Armed only by the confirm key, never a direct key; revoked with every gesture.
    var armedGridHandoff = false

    init(generation: UInt64) { self.generation = generation }

    func revokeGesture() {
        armedGeneration = nil
        armedRevision = nil
        armedAction = nil
        armedGridHandoff = false
        if gestureRevision < .max { gestureRevision += 1 }
    }
}

/// One armed confirmation: the planned action fixed at press time, and the
/// direct press it came from (nil for the confirmation key).
private struct RuntimeArmedAction: Equatable {
    let action: PointerAction
    let direct: DirectActionPress?
}

/// A modal-to-grid return gets a fresh focused-container query, not a cached
/// Dialog authority. The exception is bound to its newly issued grid token.
private enum WindowActivationPurpose: Sendable {
    case ordinary
    case modalGridReturn(ProvisionalSessionToken)

    func queryScope(for token: ProvisionalSessionToken) -> RuntimeFocusedContainerScope? {
        switch self {
        case .ordinary:
            return token.launchMode == .dialog ? .dialog : .window
        case .modalGridReturn(let expected):
            guard token == expected, token.launchMode == .grid,
                  token.activationScope == .activeWindow else { return nil }
            return .dialog
        }
    }
}

/// Resource cancellation is immediate even when an adapter returns its handle
/// after cancellation or after a synchronous completion. It never grants input.
private final class PendingWindowActivation: @unchecked Sendable {
    let token: ProvisionalSessionToken
    let environment: RuntimeEnvironment
    let focusedContainerScope: RuntimeFocusedContainerScope
    let quickCommandContext: RuntimeQuickApplicationCommandContext?
    private let lock = NSLock()
    private var current = true
    private var cancellations: [any RuntimeDeadlineCancellation] = []
    init(token: ProvisionalSessionToken, environment: RuntimeEnvironment,
         focusedContainerScope: RuntimeFocusedContainerScope,
         quickCommandContext: RuntimeQuickApplicationCommandContext? = nil) {
        self.token = token; self.environment = environment
        self.focusedContainerScope = focusedContainerScope
        self.quickCommandContext = quickCommandContext
    }
    var isCurrent: Bool { lock.withLock { current } }
    func install(_ cancellation: any RuntimeDeadlineCancellation) {
        let cancel = lock.withLock {
            if current { cancellations.append(cancellation); return false }
            return true
        }
        if cancel { cancellation.cancel() }
    }
    func cancel() {
        let work = lock.withLock {
            current = false
            let work = cancellations; cancellations.removeAll(); return work
        }
        for cancellation in work { cancellation.cancel() }
    }
}

private struct RuntimeSmartCell {
    let query: GuidedTargetQuery
    let triggerKey: String
    var generation: UInt64?
    var release: GuidedMoveRelease?
    /// A123. The routing revision of that release, which commits the cell's
    /// automatic move.
    var releaseRoutedAt: UInt64?
}

private struct RuntimeGuidance {
    enum Phase: Equatable {
        /// The final grid key is still down; nothing is queried yet.
        case awaitingTriggerRelease
        case searching
        case proposed(GuidedTargetProposal)
        /// A fresh Space release is being revalidated.
        case confirming(GuidedTargetProposal)
        /// No proposal; only an explicit exact-grid Space, retry or cancel.
        case settled(OverlayGuidanceState)
    }

    let query: GuidedTargetQuery
    var phase: Phase
    /// Only a complete native Smart catalog has choices. Their tokens are
    /// per-attempt identities, never durable across a later scan.
    var choices: [GuidedTargetProposal]? = nil
    var selectedChoiceIndex: Int = 0
    /// The frame that shows this phase. Only its visible presentation can be
    /// confirmed.
    var frameGeneration: UInt64?
    /// Set only by a new Space press while that exact frame was visible.
    var armedGeneration: UInt64?
    /// Each physical guided Space press and modifier transition changes the
    /// gesture identity. A delayed decision cannot arm or release its successor.
    var gestureRevision: UInt64 = 0
    var armedGestureRevision: UInt64?
    /// The direct press that armed this gesture, or nil for confirmation.
    /// A release completes only the same kind of press that armed it.
    var armedDirectPress: DirectActionPress?
    var gestureRevisionExhausted = false
    var automaticMoveRelease: GuidedMoveRelease?

    mutating func revokeGesture() {
        armedGeneration = nil
        armedGestureRevision = nil
        armedDirectPress = nil
        if gestureRevision < .max { gestureRevision += 1 }
        else { gestureRevisionExhausted = true }
    }

    var attempt: UInt64 { query.attempt }
}

/// A123. A released trigger: the routing revision of the release that
/// committed the target, nil where no routed input released it.
private struct RuntimeTriggerRelease: Equatable {
    let routedAt: UInt64?
}

private struct EarlyActionAdmission {
    let coordinatePress: UUID?
    let session: ProvisionalSessionToken?
    let continuousObserved: Bool
    let continuousSession: ProvisionalSessionToken?
    let continuousReservation: OverlayPresentationGenerationAuthority.Reservation?
    let continuousWasVisible: Bool
    let repeatKeyWasInGuidance: Bool
    let nudge: RuntimeNudgeAdmission?
    let guidedAttempt: UInt64?
    let dragGeneration: UInt64?
    let exactTargetGeneration: UInt64?
    let eligibleGeneration: UInt64?
    let gestureRevision: UInt64?
    let quickEligibleGeneration: UInt64?
    let quickGestureRevision: UInt64?
    let quickFence: QuickModeFence?
    let quickGeneration: UInt64?
    let quickVisibleFrame: UInt64?
    /// The visible frame of a settled, label-free Quick refusal offering the grid.
    let quickGridHandoffGeneration: UInt64?
    /// A123. The kernel's routing revision for this input. An output this
    /// input commits carries it into its request.
    let routedAt: UInt64?
}

private struct RuntimeGridRepeatDescriptor: Equatable {
    let target: NormalizedGridPoint
    let action: PointerAction
    let configuration: UInt64
    let display: UInt64
    let desktopContext: UInt64
    let capability: UInt64

    func matches(_ environment: RuntimeEnvironment) -> Bool {
        configuration == environment.configurationGeneration &&
            display == environment.displaySnapshot.generation &&
            desktopContext == environment.displaySnapshot.desktopContextGeneration &&
            capability == environment.capability.generation
    }
}

private struct RuntimeGridRepeatProposal {
    let press: GridRepeatPress
    let descriptor: RuntimeGridRepeatDescriptor
    let reservation: OverlayPresentationGenerationAuthority.Reservation
    var requestEffectID: String?
}

private final class PointerEffectSubmissionValidity: @unchecked Sendable {
    private let lock = NSLock()
    private var valid = true
    private let autoOffAuthority: RuntimeFreeModeAutoOffAuthority?
    private let reviewDrag: RuntimeReviewDragState?
    let scrollCancellation: RuntimeFreeModeScrollCancellation?
    /// Separate from scroll so only a semantic movement change revokes it.
    let moveCancellation: RuntimeFreeModeScrollCancellation?
    let windowAuthority: (any RuntimeWindowSessionAuthorizing)?
    private var windowProof: (any RuntimeWindowSubmissionAuthorizing)?
    private var windowPreparationStarted = false
    private let guidedSubmissionCheck: (@Sendable () -> Bool)?
    private let guidedSubmissionProbe: (@Sendable () -> Bool)?
    /// A56 and A59. The presses this output depends on, if any.
    let heldInput: RuntimeHeldInputAuthorization?
    /// A117. Set the first time the target's own context (its window
    /// fences or its control proof) refused a submission. Never cleared.
    private var contextRefused = false
    /// A117. The adapter's answer to each primitive the kernel put through
    /// this submission's authorization, in plan order (one call each).
    private var authorizedResults: [PointerPrimitiveOutputResult?] = []

    var requiresContextSubmissionCheck: Bool {
        guidedSubmissionCheck != nil || guidedSubmissionProbe != nil || windowAuthority != nil || heldInput != nil
    }

    init(
        autoOffAuthority: RuntimeFreeModeAutoOffAuthority? = nil,
        reviewDrag: RuntimeReviewDragState? = nil,
        scrollCancellation: RuntimeFreeModeScrollCancellation? = nil,
        moveCancellation: RuntimeFreeModeScrollCancellation? = nil,
        guidedSubmissionCheck: (@Sendable () -> Bool)? = nil,
        guidedSubmissionProbe: (@Sendable () -> Bool)? = nil,
        windowAuthority: (any RuntimeWindowSessionAuthorizing)? = nil,
        heldInput: RuntimeHeldInputAuthorization? = nil
    ) {
        self.autoOffAuthority = autoOffAuthority
        self.reviewDrag = reviewDrag
        self.scrollCancellation = scrollCancellation
        self.moveCancellation = moveCancellation
        self.guidedSubmissionCheck = guidedSubmissionCheck
        self.guidedSubmissionProbe = guidedSubmissionProbe
        self.windowAuthority = windowAuthority
        self.heldInput = heldInput
    }

    /// The target's live reads (a named Quick control's secure-input
    /// checks, and the keys a held output depends on). They can block, so
    /// the kernel runs them in the potentially blocking phase of the final
    /// check, before any bounded check. Each refusal latches, so
    /// `permitsContextSubmission` keeps refusing.
    func probesContextSubmission() -> Bool {
        heldInput?.probe()
        return guidedSubmissionProbe?() ?? true
    }

    /// Bounded: synchronized state and clocks only, no native reads and no
    /// runtime locks. The window fences are read first and the target's own
    /// check last, so nothing sits between that check's answer and the
    /// submission. A hold that no longer stands withholds continued movement
    /// or scrolling through its cancellation, which the kernel's next and
    /// last bounded step honors without failing anything; it refuses any
    /// other output.
    func permitsContextSubmission() -> Bool {
        let proof = lock.withLock { windowProof }
        guard windowAuthority == nil || (windowAuthority?.isCurrent == true && proof?.isCurrent == true)
        else { return refuseContext() }
        if let heldInput, !heldInput.admits() {
            guard heldInput.withholds, let cancellation = scrollCancellation ?? moveCancellation
            else { return false }
            cancellation.cancel()
        }
        guard guidedSubmissionCheck?() ?? true else { return refuseContext() }
        return true
    }

    /// A117. Only the refusal path writes; an admitted check is unchanged.
    private func refuseContext() -> Bool {
        lock.withLock { contextRefused = true }
        return false
    }

    /// A117. The target's own context refused at least once.
    var refusedByContext: Bool { lock.withLock { contextRefused } }

    /// A117. Records what one authorized primitive did. The kernel calls a
    /// submission's authorization once per primitive, in plan order, and
    /// stops at the first that is not posted.
    func noteAuthorizedSubmission(_ result: PointerPrimitiveOutputResult?) {
        lock.withLock { authorizedResults.append(result) }
    }

    /// A117. Whether a button may have gone down for this plan. Anything
    /// that does not match the plan counts as a possible press.
    func mayHavePressed(_ plan: PointerEffectPlan) -> Bool {
        let results = lock.withLock { authorizedResults }
        guard results.count <= plan.primitives.count else { return true }
        for (primitive, result) in zip(plan.primitives, results) {
            guard case .buttonDown = primitive else { continue }
            switch result {
            case nil, .failedBeforePosting?, .withheld?: continue
            case .posted?, .postedButUnconfirmed?: return true
            }
        }
        return false
    }

    enum WindowPreparation { case unnecessary, start, waiting }
    func claimWindowPreparation() -> WindowPreparation {
        lock.withLock {
            guard windowAuthority != nil, windowProof == nil else { return .unnecessary }
            guard !windowPreparationStarted else { return .waiting }
            windowPreparationStarted = true
            return .start
        }
    }
    func installWindowProof(_ proof: (any RuntimeWindowSubmissionAuthorizing)?) -> Bool {
        guard let proof, proof.isCurrent, windowAuthority?.isCurrent == true else { return false }
        return lock.withLock {
            guard valid, windowProof == nil else { return false }
            windowProof = proof
            return true
        }
    }

    var isValid: Bool {
        lock.withLock { valid } && (reviewDrag?.permitsSubmission ?? true)
            && (windowAuthority?.isCurrent ?? true)
    }

    func permits(at now: UInt64) -> Bool {
        isValid && (autoOffAuthority?.permits(at: now) ?? true)
    }

    func invalidate() {
        let proof = lock.withLock {
            valid = false
            return windowProof
        }
        proof?.invalidate()
    }
}

private final class RuntimeStatusDeliveryToken: @unchecked Sendable {}

private struct PendingRuntimeStatus: @unchecked Sendable {
    let token: RuntimeStatusDeliveryToken
    let status: RuntimeStatus
}

private enum InteractiveSettingsPriorIntent: Equatable {
    case ready
    case paused
}

private struct PendingInteractiveSettingsAcquisition {
    let lease: RuntimeInteractiveSettingsLease
    var completions: [
        @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
    ]
}

public final class AppRuntime: @unchecked Sendable {
    private struct PracticeInputAdmission {
        let session: RuntimePracticeSession
        let stamp: PracticeAttemptStamp
        let reservation: OverlayPresentationGenerationAuthority.Reservation
        let wasVisible: Bool
        let modalFence: PracticeModalInputFence?

        init(session: RuntimePracticeSession, stamp: PracticeAttemptStamp,
             reservation: OverlayPresentationGenerationAuthority.Reservation,
             wasVisible: Bool, modalFence: PracticeModalInputFence? = nil) {
            self.session = session
            self.stamp = stamp
            self.reservation = reservation
            self.wasVisible = wasVisible
            self.modalFence = modalFence
        }
    }
    private let safetyKernel: SafetyKernelControlling
    private let overlayPresenter: OverlayPresenting
    private let presentationGenerationAuthority:
        OverlayPresentationGenerationAuthority
    private let presentationProducer:
        OverlayPresentationGenerationAuthority.Producer
    private let nextPointerEffectID: @Sendable () -> String
    /// Every delivered status passes here, in publication order. Built from
    /// `statusDeliveryHandler`, or from `statusHandler` alone.
    private let deliverStatus: @Sendable (RuntimeStatusDelivery) -> Void
    public let reviewDragFeedbackSource: RuntimeReviewDragFeedbackSource?
    private let nudgeConfiguration: NudgeConfiguration
    private let freeModeAutoOffConfiguration: FreeModeAutoOffConfiguration
    private let freeModeMotionConfiguration: RuntimeFreeModeMotionConfiguration?
    private let nudgeDeadlineScheduler: any NudgeDeadlineScheduling
    private let freeModeAutoOffDeadlineScheduler:
        any CancellableDeadlineScheduling
    /// A56. Runs the bounded check of held keys independently of movement.
    /// A94. A timer for an absolute due time: the check wakes for an
    /// owner's release cutoff.
    private let heldInputCheckScheduler: any AbsoluteDeadlineScheduling
    /// A56. The one pending held-key check, by session, with the kernel
    /// clock time it is due (A71), and how many checks in a row found every
    /// read racing a key edge.
    private var heldInputCheck: (session: ProvisionalSessionToken, id: UUID, dueNanoseconds: UInt64)?
    /// A81. The wake installed for a check: the pending one's own, or, until
    /// that one is installed, the earlier check's wake it replaces.
    private var heldInputCheckWake: (session: ProvisionalSessionToken, id: UUID,
                                     cancellation: any RuntimeDeadlineCancellation)?
    private var heldInputCheckDeferrals = 0
#if DEBUG
    /// A81. Test seam: runs, with no lock held, after a check's due time is
    /// claimed and before its wake is installed.
    private var heldInputCheckInstallHook: (@Sendable () -> Void)?
    func setHeldInputCheckInstallHookForTests(_ hook: (@Sendable () -> Void)?) {
        lock.withLock { heldInputCheckInstallHook = hook }
    }
#endif
    /// A56. The stationary check interval, the same as the heartbeat
    /// watchdog's safety tick, and the deferrals that end a session.
    static let heldInputCheckIntervalNanoseconds: UInt64 = 50_000_000
    static let heldInputCheckMaximumDeferrals = 3
    private let presentationOwnershipLossScheduler:
        any PresentationOwnershipLossScheduling
    private let nudgeNowNanoseconds: @Sendable () -> UInt64
    private let inputDecisionBarrier: (@Sendable () -> Void)?
    /// Orders a continued terminal receipt after the protected initial
    /// submission has released its presentation claim.
    private let continuousPointerCompletionQueue = DispatchQueue(
        label: "merisi.runtime.continuous-grid-completion")
    private let modeChangeTransitionBarrier: (@Sendable () -> Void)?
    private let guidedTargetProvider: (any GuidedTargetProviding)?
    private let modalProvider: (any RuntimeModalProviding)?
    private var quickSearchPermission: @Sendable () -> Bool = { true }
    private var freeShortcutRevision: UInt64 = 0
    private let modalNowNanoseconds: @Sendable () -> UInt64
    private var nextModalSession: UInt64 = 0
    private var modalStatusGeneration: UInt64 = 0
    /// Gesture-only application-activation epoch; carries no app identity.
    private var activationGestureFocusEpoch: UInt64 = 0
    private var activationGestureFocusExhausted = false
    private var activationGestureEnvironmentEpoch: UInt64 = 0
    private var activationGestureEnvironmentExhausted = false
    private var modalHeldKeys: Set<String> = []
    private var lastModalFailure: ModalFailure?
    public var dialogFailure: ModalFailure? { lock.withLock { lastModalFailure } }
    private let quickModeProvider: (any RuntimeQuickModeProviding)?
    private let supportsExtendedSelection: Bool
    private let guidanceCancellationScheduler:
        any PresentationOwnershipLossScheduling
    private let lock = NSLock()
    private let statusDeliveryLock = NSRecursiveLock()

    private var baseEnvironment: RuntimeEnvironment?
    private var environment: RuntimeEnvironment? {
        get {
            guard let baseEnvironment else { return nil }
            guard let authority = activePreviewSession?.windowAuthority else { return baseEnvironment }
            return baseEnvironment.withGeometry(authority.geometryAuthority)
        }
        set { baseEnvironment = newValue }
    }
    /// Configuration reaches the environment only through idle adoption or a
    /// replacement that first ends the live session, so a session keeps the
    /// Nudge values it started with.
    private var activeNudgeConfiguration: NudgeConfiguration {
        baseEnvironment?.nudgeConfiguration ?? nudgeConfiguration
    }
    private let activeWindowProvider: (any RuntimeActiveWindowProviding)?
    private var pendingWindowActivation: PendingWindowActivation?
    private var runtimeSnapshot = RuntimeSnapshot(phase: .stopped)
    private var activePreviewSession: ActivePreviewSession?
    private var armedPractice: RuntimeArmedPractice?
    private var armedPracticeID: UUID?
    private var activePracticeSession: RuntimePracticeSession?
    private var pausedPractice: RuntimePausedPractice?
    private var lastPracticeCompletion: RuntimePracticeCompletion?
    private var pendingPracticeCompletion: UUID?
    private struct PendingEmergencyPracticeCompletion {
        let command: RuntimeEmergencyReleaseCommand
        let completion: RuntimePracticeCompletion
        let hideGeneration: UInt64
        var environment: RuntimeEnvironment
        var safetyGeneration: UInt64
        var inputDisconnected = false
        var pointerActionsRevoked = false
        var hideConfirmed = false
    }
    /// Retired by normal lifecycle invalidation. Only this command's one tap
    /// stop and exact Pointer Actions revocation can transfer its ownership.
    private var pendingEmergencyPracticeCompletion: PendingEmergencyPracticeCompletion?
    private var pendingPracticeNotice: RuntimePracticeNotice?
    /// F63. Why the latest preview session closed, if a key clash closed it.
    /// Set only when a session is retired (`clearActivePreviewSessionLocked`),
    /// with the status delivery that was current then. F69/A125: only a
    /// later Ready or release-warning delivery, current when published,
    /// takes it (`publishStatus`); any other status prepared first drops it
    /// (`prepareStatusDeliveryLocked`).
    private var pendingFreeModeKeyClash: (
        clash: FreeModeKeyClash, before: RuntimeStatusDeliveryToken
    )?
    private var nextPracticeLessonGeneration: UInt64 = 0
    private var nextPracticeStageGeneration: UInt64 = 0
    private var reviewDragPreparation: RuntimeReviewDragState?
    private var reviewFeedbackFrameAuthority: OverlayFrameAuthority?
    private var ownedPresentationReservation:
        OverlayPresentationGenerationAuthority.Reservation?
    private struct PendingOverlayRedraw: Sendable {
        let id: UUID
        let session: ProvisionalSessionToken
        let generation: UInt64
        /// Set only by the guarded synchronous native commit.
        var committed = false
    }
    /// One recovery redraw per visible frame. A slot for any other session or
    /// generation is stale and never blocks a request for the current frame.
    private var pendingOverlayRedraw: PendingOverlayRedraw?
#if DEBUG
    /// Deterministic authority interleaving for the connected cycle test.
    var guidanceCycleBeforeClaimForTesting: (@Sendable () -> Void)?
    /// Deterministic cross-producer interleaving for Practice replacement tests.
    var practiceBeforeReplacementClaimForTesting: (@Sendable () -> Void)?
    /// Tap-disable diagnostic causality. The sequence counts every input-stream
    /// disconnection; at most one capture-thread expectation and its record
    /// exist at a time. None of these change disconnection behavior.
    private var tapDisableDisconnectSequence: UInt64 = 0
    private var nextTapDisableCausalityNonce: UInt64 = 0
    private var tapDisableCausalityExpectation: AppRuntimeTapDisableCausalityTicket?
    private var tapDisableCausalityRecord: AppRuntimeTapDisableDisconnectRecord?
#endif
    private var presentationOwnershipLossObservation:
        OverlayPresentationGenerationAuthority.OwnershipLossObservation?
    private var nextPointerRequestGeneration: UInt64 = 0
    private var selectionGuidanceMode: SelectionGuidanceMode
    /// Whether Guided moves the pointer to the one verified control in a
    /// chosen main-grid cell. Off still highlights it for confirmation.
    private var guidedAutomaticMove = true
    private var nextGuidanceAttempt: UInt64 = 0
    private var nextQuickSessionGeneration: UInt64 = 0
    private var motionEffectNamespace: UUID?
    // These single slots survive session invalidation until the old external
    // call actually returns. Replacement sessions cannot create a backlog.
    private var motionProviderInFlight: UUID?
    private var motionEffectInFlight: PointerEffectRequest?
    // Retained across session replacement until the exact callback drains.
    private var dragEffectInFlight: PointerDragRequest?
    private var safetyGeneration: UInt64 = 0
    private var safetyGenerationExhausted = false
    /// Set when the shared gate reported an unconfirmed release instead of
    /// Ready. The kernel's release confirmation restores readiness only while
    /// that report is still the current status in the same safety
    /// generation: any later status (Pause, Quit, recovery, another failure)
    /// supersedes it. Every prepared status replaces it.
    private var awaitedReleaseConfirmation: (
        generation: UInt64, status: RuntimeStatusDeliveryToken
    )?
    /// A69. Set when a Pause or a fault was published while the kernel still
    /// owed a release: the status keeps its own reason, and the release
    /// shows as pending beside it (`statusShowsPendingRelease`) until the
    /// kernel confirms it. The confirmation then publishes the same status
    /// again without it, and changes nothing else. Every prepared status
    /// replaces it.
    private var releasePendingNotice: (
        status: RuntimeStatusDeliveryToken, phase: RuntimePhase
    )?
    private var interactiveSettingsLease:
        RuntimeInteractiveSettingsLease?
    private var interactiveSettingsPriorIntent:
        InteractiveSettingsPriorIntent?
    private var pendingInteractiveSettingsAcquisition:
        PendingInteractiveSettingsAcquisition?
    private var currentStatusDeliveryToken = RuntimeStatusDeliveryToken()
    /// The status that `currentStatusDeliveryToken` carries.
    private var currentPreparedStatus: RuntimeStatus = .stopped

    public convenience init(
        safetyKernel: SafetyKernelControlling,
        overlayPresenter: OverlayPresenting,
        nextPointerEffectID: @escaping @Sendable () -> String = {
            UUID().uuidString
        },
        statusHandler: @escaping @Sendable (RuntimeStatus) -> Void = { _ in },
        statusDeliveryHandler: (@Sendable (RuntimeStatusDelivery) -> Void)? = nil,
        reviewDragFeedbackObserver: RuntimeReviewDragFeedbackObserver? = nil,
        nudgeConfiguration: NudgeConfiguration = .macOSDefault,
        freeModeAutoOffConfiguration: FreeModeAutoOffConfiguration =
            .macOSDefault,
        freeModeMotionConfiguration: RuntimeFreeModeMotionConfiguration? = nil,
        nudgeDeadlineScheduler: any NudgeDeadlineScheduling =
            DispatchNudgeDeadlineScheduler(),
        freeModeAutoOffDeadlineScheduler:
            any CancellableDeadlineScheduling =
                DispatchNudgeDeadlineScheduler(),
        presentationOwnershipLossScheduler:
            any PresentationOwnershipLossScheduling =
                DispatchPresentationOwnershipLossScheduler(),
        nudgeNowNanoseconds: @escaping @Sendable () -> UInt64 = {
            DispatchTime.now().uptimeNanoseconds
        },
        inputDecisionBarrier: (@Sendable () -> Void)? = nil,
        modeChangeTransitionBarrier: (@Sendable () -> Void)? = nil,
        guidedTargetProvider: (any GuidedTargetProviding)? = nil,
        quickModeProvider: (any RuntimeQuickModeProviding)? = nil,
        modalProvider: (any RuntimeModalProviding)? = nil,
        modalNowNanoseconds: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        activeWindowProvider: (any RuntimeActiveWindowProviding)? = nil,
        selectionGuidanceMode: SelectionGuidanceMode = .default,
        guidanceCancellationScheduler:
            any PresentationOwnershipLossScheduling =
                DispatchPresentationOwnershipLossScheduler(),
        heldInputCheckScheduler: any AbsoluteDeadlineScheduling = DispatchNudgeDeadlineScheduler()
    ) {
        self.init(
            safetyKernel: safetyKernel,
            overlayPresenter: overlayPresenter,
            presentationGenerationAuthority:
                OverlayPresentationGenerationAuthority(),
            nextPointerEffectID: nextPointerEffectID,
            statusHandler: statusHandler,
            statusDeliveryHandler: statusDeliveryHandler,
            reviewDragFeedbackObserver: reviewDragFeedbackObserver,
            nudgeConfiguration: nudgeConfiguration,
            freeModeAutoOffConfiguration: freeModeAutoOffConfiguration,
            freeModeMotionConfiguration: freeModeMotionConfiguration,
            nudgeDeadlineScheduler: nudgeDeadlineScheduler,
            freeModeAutoOffDeadlineScheduler:
                freeModeAutoOffDeadlineScheduler,
            presentationOwnershipLossScheduler:
                presentationOwnershipLossScheduler,
            nudgeNowNanoseconds: nudgeNowNanoseconds,
            inputDecisionBarrier: inputDecisionBarrier,
            modeChangeTransitionBarrier: modeChangeTransitionBarrier,
            guidedTargetProvider: guidedTargetProvider,
            quickModeProvider: quickModeProvider,
            modalProvider: modalProvider, modalNowNanoseconds: modalNowNanoseconds,
            activeWindowProvider: activeWindowProvider,
            selectionGuidanceMode: selectionGuidanceMode,
            guidanceCancellationScheduler: guidanceCancellationScheduler,
            heldInputCheckScheduler: heldInputCheckScheduler
        )
    }

    public init(
        safetyKernel: SafetyKernelControlling,
        overlayPresenter: OverlayPresenting,
        presentationGenerationAuthority:
            OverlayPresentationGenerationAuthority,
        nextPointerEffectID: @escaping @Sendable () -> String = {
            UUID().uuidString
        },
        statusHandler: @escaping @Sendable (RuntimeStatus) -> Void = { _ in },
        statusDeliveryHandler: (@Sendable (RuntimeStatusDelivery) -> Void)? = nil,
        reviewDragFeedbackObserver: RuntimeReviewDragFeedbackObserver? = nil,
        nudgeConfiguration: NudgeConfiguration = .macOSDefault,
        freeModeAutoOffConfiguration: FreeModeAutoOffConfiguration =
            .macOSDefault,
        freeModeMotionConfiguration: RuntimeFreeModeMotionConfiguration? = nil,
        nudgeDeadlineScheduler: any NudgeDeadlineScheduling =
            DispatchNudgeDeadlineScheduler(),
        freeModeAutoOffDeadlineScheduler:
            any CancellableDeadlineScheduling =
                DispatchNudgeDeadlineScheduler(),
        presentationOwnershipLossScheduler:
            any PresentationOwnershipLossScheduling =
                DispatchPresentationOwnershipLossScheduler(),
        nudgeNowNanoseconds: @escaping @Sendable () -> UInt64 = {
            DispatchTime.now().uptimeNanoseconds
        },
        inputDecisionBarrier: (@Sendable () -> Void)? = nil,
        modeChangeTransitionBarrier: (@Sendable () -> Void)? = nil,
        guidedTargetProvider: (any GuidedTargetProviding)? = nil,
        quickModeProvider: (any RuntimeQuickModeProviding)? = nil,
        modalProvider: (any RuntimeModalProviding)? = nil,
        modalNowNanoseconds: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
        activeWindowProvider: (any RuntimeActiveWindowProviding)? = nil,
        selectionGuidanceMode: SelectionGuidanceMode = .default,
        guidanceCancellationScheduler:
            any PresentationOwnershipLossScheduling =
                DispatchPresentationOwnershipLossScheduler(),
        heldInputCheckScheduler: any AbsoluteDeadlineScheduling = DispatchNudgeDeadlineScheduler()
    ) {
        self.heldInputCheckScheduler = heldInputCheckScheduler
        self.activeWindowProvider = activeWindowProvider
        self.safetyKernel = safetyKernel
        self.overlayPresenter = overlayPresenter
        self.presentationGenerationAuthority =
            presentationGenerationAuthority
        presentationProducer = presentationGenerationAuthority.makeProducer()
        self.nextPointerEffectID = nextPointerEffectID
        // F69/A125. With a delivery handler, it alone receives each status
        // together with the explanation bound to it.
        deliverStatus = statusDeliveryHandler ?? { statusHandler($0.status) }
        let feedbackProducer = presentationProducer
        reviewDragFeedbackSource = reviewDragFeedbackObserver.map {
            RuntimeReviewDragFeedbackSource(observer: $0, presentationAuthority: presentationGenerationAuthority,
                                            presentationProducer: feedbackProducer)
        }
        self.nudgeConfiguration = nudgeConfiguration
        self.freeModeAutoOffConfiguration = freeModeAutoOffConfiguration
        self.freeModeMotionConfiguration = freeModeMotionConfiguration
        self.nudgeDeadlineScheduler = nudgeDeadlineScheduler
        self.freeModeAutoOffDeadlineScheduler =
            freeModeAutoOffDeadlineScheduler
        self.presentationOwnershipLossScheduler =
            presentationOwnershipLossScheduler
        self.nudgeNowNanoseconds = nudgeNowNanoseconds
        self.inputDecisionBarrier = inputDecisionBarrier
        self.modeChangeTransitionBarrier = modeChangeTransitionBarrier
        self.guidedTargetProvider = guidedTargetProvider
        self.quickModeProvider = quickModeProvider
        self.supportsExtendedSelection = quickModeProvider?.supportsExtendedSelection ?? false
        self.modalProvider = modalProvider
        self.modalNowNanoseconds = modalNowNanoseconds
        self.selectionGuidanceMode = selectionGuidanceMode
        self.guidanceCancellationScheduler = guidanceCancellationScheduler
        presentationOwnershipLossObservation =
            presentationGenerationAuthority.observeOwnershipLoss(
                for: presentationProducer
            ) { [weak self] reservation in
                self?.enqueuePresentationOwnershipLoss(reservation)
            }
        (safetyKernel as? any RuntimePointerDragControlling)?
            .setObservationDragRetirementObserver { [weak self] owner in
                self?.pointerObservationRetiredDrag(owner)
            }
    }

    deinit {
        var practiceHideGeneration: UInt64?
        let guidedCancellation = lock.withLock { () -> UInt64? in
            if let activePracticeSession {
                _ = safetyKernel.endSession(activePracticeSession.token)
                safetyKernel.forceFailOpen()
                self.activePracticeSession = nil
                armedPractice = nil
                pausedPractice = nil
                pendingPracticeCompletion = nil
                pendingEmergencyPracticeCompletion = nil
                practiceHideGeneration = releaseOwnedPresentationLocked()
            }
            let guidedAttempt = activePreviewSession?.guidance?.attempt
            if activePreviewSession?.freeModeMotion?.drag != nil
                || guidedAttempt != nil || activePreviewSession?.windowAuthority != nil
                || pendingWindowActivation != nil {
                if let activePreviewSession {
                    _ = safetyKernel.endSession(activePreviewSession.token)
                    // Deinit cancels this attempt directly after the lock;
                    // do not enqueue a second asynchronous cancellation.
                    activePreviewSession.guidance = nil
                }
                clearActivePreviewSessionLocked()
            }
            activePreviewSession?.freeModeMotion?.cancelTimer()
            activePreviewSession?.freeModeAutoOffCancellation?.cancel()
            activePreviewSession?.freeModeAutoOffCancellation = nil
            return guidedAttempt
        }
        if let practiceHideGeneration {
            overlayPresenter.hide(generation: practiceHideGeneration)
        }
        if let guidedCancellation { guidedTargetProvider?.cancel(attempt: guidedCancellation) }
        presentationOwnershipLossObservation?.cancel()
        reviewDragFeedbackSource?.dispose()
    }

    public var snapshot: RuntimeSnapshot {
        lock.withLock { runtimeSnapshot }
    }

    /// True while Practice owns the preview, including a stage awaiting its
    /// first visible acknowledgment or a redraw awaiting acknowledgment.
    /// Saved app progress and visibly acknowledged snapshots are not ownership.
    public var isPracticePreviewOwned: Bool {
        lock.withLock {
            runtimeSnapshot.phase == .previewing && activePracticeSession != nil
        }
    }

    /// A visible, accepted Practice stage is the only source of a live
    /// snapshot. Arming or requesting presentation cannot start scoring.
    public var practiceSnapshot: PracticeSnapshot? {
        lock.withLock {
            guard let session = activePracticeSession,
                  session.visiblyAcknowledged else { return nil }
            return session.engine?.snapshot
        }
    }

    public var practiceCompletion: RuntimePracticeCompletion? {
        lock.withLock { lastPracticeCompletion }
    }

    /// Consumes only a completion already confirmed by the exact hide callback.
    public func takePracticeCompletion() -> RuntimePracticeCompletion? {
        lock.withLock {
            defer { lastPracticeCompletion = nil }
            return lastPracticeCompletion
        }
    }

    /// Consumes the latest Practice-only explanation, if any. It is delivered
    /// alongside an ordinary status and carries no authority.
    public func takePracticeNotice() -> RuntimePracticeNotice? {
        lock.withLock {
            defer { pendingPracticeNotice = nil }
            return pendingPracticeNotice
        }
    }

    public func practiceAvailability(for lessonID: PracticeLessonID) -> RuntimePracticeAvailability {
        lock.withLock { practiceAvailabilityLocked(for: lessonID, environment: environment) }
    }

    /// Drag and Drop teaches the saved drag key and its gesture. With no
    /// drag key configured it is unavailable; no other key stands in for it.
    private func practiceAvailabilityLocked(
        for lessonID: PracticeLessonID, environment: RuntimeEnvironment?
    ) -> RuntimePracticeAvailability {
        switch lessonID {
        case .modalPreviewConfirm:
            guard let modal = environment?.modalConfiguration,
                  modal.generation == environment?.configurationGeneration,
                  !Self.practiceUncontainedConfirmationKeys.contains(
                    modal.policy.confirmationKey),
                  PracticeModalPreview.supportsConfirmationKey(
                    modal.policy.confirmationKey)
            else { return .modalInteractionUnavailable }
            return .available
        case .dragDrop:
            return environment?.inOverlayActions.dragControl == nil
                ? .dragControlUnavailable : .available
        default: return .available
        }
    }

    /// A paused Practice checkpoint remains available while its own Settings
    /// lease is open. Configuration or capability replacement invalidates it.
    public var pausedPracticeLessonID: PracticeLessonID? {
        lock.withLock {
            let pausedOwner = runtimeSnapshot.phase == .paused ||
                (runtimeSnapshot.phase == .interactiveSettings &&
                 interactiveSettingsPriorIntent == .paused)
            guard pausedOwner, let pausedPractice,
                  pausedPractice.environment == environment
            else { return nil }
            return pausedPractice.request.lessonID
        }
    }

    /// Explicitly drops an unfinished paused run, including Reset Progress.
    @discardableResult
    public func abandonPausedPractice() -> Bool {
        lock.withLock {
            let abandoned = pausedPractice != nil || pendingEmergencyPracticeCompletion != nil
            pausedPractice = nil
            pendingEmergencyPracticeCompletion = nil
            return abandoned
        }
    }

    /// The future Settings owner supplies validated lesson input. This only
    /// arms the next existing physical activation; it grants no input authority.
    @discardableResult
    public func armPractice(_ request: RuntimePracticeRequest) -> Bool {
        lock.withLock {
            guard runtimeSnapshot.phase == .ready,
                  activePreviewSession == nil,
                  activePracticeSession == nil,
                  pausedPractice == nil,
                  armedPractice == nil,
                  !safetyGenerationExhausted,
                  let environment,
                  environment.capability.previewAvailable,
                  (request.lessonID != .freeMovement ||
                   practiceMovementConfiguration(for: environment) != nil),
                  (request.lessonID != .scroll ||
                   practiceScrollConfiguration(for: environment) != nil),
                  practiceAvailabilityLocked(
                    for: request.lessonID, environment: environment) == .available,
                  let lesson = PracticeLesson.descriptor(for: request.lessonID),
                  lesson.prerequisites.isSubset(of: request.progress.completedLessonIDs),
                  request.scoringVersion >= 0,
                  request.lessonID != .modalPreviewConfirm || request.modalLessonAvailable,
                  request.mode != .challenge ||
                    (request.progress.isChallengeUnlocked(for: request.lessonID)
                     && !lesson.isRecoveryLesson)
            else { return false }
            armedPractice = .fresh(request)
            armedPracticeID = UUID()
            lastPracticeCompletion = nil
            pendingPracticeCompletion = nil
            pendingEmergencyPracticeCompletion = nil
            pendingPracticeNotice = nil
            return true
        }
    }

    /// Pause never resumes by itself. A fresh kernel activation and a newly
    /// acknowledged stage are required after this explicit request.
    @discardableResult
    public func resumePractice() -> Bool {
        lock.withLock {
            guard runtimeSnapshot.phase == .ready,
                  activePracticeSession == nil,
                  armedPractice == nil,
                  let pausedPractice,
                  pausedPractice.environment == environment
            else { return false }
            armedPractice = .resuming(pausedPractice)
            armedPracticeID = UUID()
            self.pausedPractice = nil
            return true
        }
    }

    /// Reserves the actual future owner tuple without claiming a frame,
    /// creating a request, sampling the pointer, or performing output.
    public func prepareReviewDrag(button: PointerButton) -> RuntimeReviewDragPreparation? {
        guard let kernel = safetyKernel as? any RuntimePointerDragControlling,
              let witness = kernel.reviewDragSessionWitness() else { return nil }
        let now = nudgeNowNanoseconds()
        let state: RuntimeReviewDragState? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  session.token == witness.session, witness.isCurrent,
                  let environment, environment.capability.pointerEffects,
                  let motion = session.freeModeMotion, motion.motionEnabled,
                  motion.autoOffAuthority.permits(at: now),
                  reviewDragPreparation == nil || reviewDragPreparation?.currentPhase == .revoked,
                  reviewDragSessionIsQuietLocked(session),
                  let current = ownedPresentationReservation,
                  runtimeSnapshot.activePresentationGeneration == current.generation,
                  runtimeSnapshot.visiblyPresentedGeneration == current.generation,
                  presentationGenerationAuthority.isCurrent(current, for: presentationProducer),
                  witness.lease.configurationGeneration == environment.configurationGeneration,
                  witness.lease.displayGeneration == environment.displaySnapshot.generation,
                  witness.lease.desktopContextGeneration == environment.displaySnapshot.desktopContextGeneration,
                  witness.lease.capabilityGeneration == environment.capability.generation,
                  nextPointerRequestGeneration < .max,
                  let reservation = presentationGenerationAuthority.reservePresentation()
            else { return nil }
            nextPointerRequestGeneration += 1
            let context = RuntimeReviewDragContext(
                button: button, session: witness.session,
                generations: PointerEffectGenerations(
                    configuration: environment.configurationGeneration,
                    display: environment.displaySnapshot.generation,
                    desktopContext: environment.displaySnapshot.desktopContextGeneration,
                    capability: environment.capability.generation,
                    presentation: reservation.generation,
                    request: nextPointerRequestGeneration
                ), displaySnapshot: environment.displaySnapshot
            )
            let state = RuntimeReviewDragState(
                context: context, environment: environment,
                safetyGeneration: safetyGeneration, command: motion.command,
                sourceReservation: current, reservation: reservation, witness: witness,
                feedbackBinding: reviewDragFeedbackSource == nil ? nil : RuntimeReviewDragFeedbackBinding(context: context, witness: witness),
                checkCurrent: { [weak self] state in
                    self?.reviewDragStateIsCurrent(state) ?? false
                }, cancelConsumed: { [weak self] state in
                    self?.cancelConsumedReviewDrag(state)
                }
            )
            reviewDragPreparation = state
            return state
        }
        guard let state,
              kernel.reserveReviewDrag(state.context, witness: witness),
              kernel.refreshReviewDragWitness(witness) else {
            state?.invalidate()
            return nil
        }
        // Installing the kernel fence is a separate lock-only step. Recheck
        // runtime freshness before exposing any of its reserved facts.
        let finalNow = nudgeNowNanoseconds()
        return lock.withLock {
            guard reviewDragStateIsCurrentLocked(state, nowNanoseconds: finalNow) else {
                state.invalidate()
                return nil
            }
            return RuntimeReviewDragPreparation(state: state)
        }
    }

    /// Binding only transfers this exact preparation once. It has no caller
    /// callback and leaves the current visible presentation unchanged.
    public func bindReviewDrag(
        _ preparation: RuntimeReviewDragPreparation
    ) -> RuntimeReviewDragBinding? {
        let state = preparation.state
        guard lock.withLock({
            reviewDragPreparation === state && state.currentPhase == .prepared
        }) else { return nil }
        // The kernel clock and cached authority provider may be injected.
        // Refresh outside our lock, then atomically recheck and transfer.
        guard let kernel = safetyKernel as? any RuntimePointerDragControlling,
              kernel.refreshReviewDragWitness(state.witness) else {
            state.invalidate()
            return nil
        }
        let now = nudgeNowNanoseconds()
        return lock.withLock {
            guard reviewDragPreparation === state else { return nil }
            // A duplicate bind must not revoke the successful first binding.
            guard state.currentPhase == .prepared else { return nil }
            guard reviewDragStateIsCurrentLocked(state, nowNanoseconds: now) else {
                state.invalidate()
                return nil
            }
            guard state.bind() else { return nil }
            return RuntimeReviewDragBinding(state: state)
        }
    }

    private func reviewDragSessionIsQuietLocked(_ session: ActivePreviewSession) -> Bool {
        guard let motion = session.freeModeMotion,
              let snapshot = session.freeModeEngine?.snapshot else { return false }
        return snapshot.isActive && snapshot.heldDirections.isEmpty &&
            snapshot.heldScrollDirections.isEmpty && snapshot.heldSpeedModifiers.isEmpty &&
            snapshot.pendingButton == nil && motion.drag == nil &&
            motion.gridHandoff == nil && motion.pendingClick == nil &&
            motion.pendingLineScrolls.isEmpty && !motion.presentationPending &&
            motion.sampling == nil && motionProviderInFlight == nil &&
            motionEffectInFlight == nil && dragEffectInFlight == nil &&
            session.pendingPointerEffect == nil
    }

    private func reviewDragStateIsCurrent(_ state: RuntimeReviewDragState) -> Bool {
        guard let kernel = safetyKernel as? any RuntimePointerDragControlling,
              kernel.refreshReviewDragWitness(state.witness) else { return false }
        // Auto-off belongs to the runtime clock, independently of the kernel
        // heartbeat. Sample it after external refresh work, outside our lock.
        let now = nudgeNowNanoseconds()
        return lock.withLock { reviewDragStateIsCurrentLocked(state, nowNanoseconds: now) }
    }

    private func reviewDragStateIsCurrentLocked(
        _ state: RuntimeReviewDragState, nowNanoseconds: UInt64
    ) -> Bool {
        guard reviewDragPreparation === state,
              state.currentPhase != .revoked, state.witness.isCurrent,
              runtimeSnapshot.phase == .previewing,
              let session = activePreviewSession, session.token == state.context.session,
              environment == state.environment, safetyGeneration == state.safetyGeneration,
              let motion = session.freeModeMotion,
              motion.autoOffAuthority.permits(at: nowNanoseconds),
              let current = ownedPresentationReservation,
              runtimeSnapshot.activePresentationGeneration == current.generation,
              presentationGenerationAuthority.isCurrent(current, for: presentationProducer)
        else { return false }
        if state.currentPhase == .consumed {
            return motion.drag?.review === state
        }
        return current == state.sourceReservation &&
            runtimeSnapshot.visiblyPresentedGeneration == current.generation &&
            motion.command == state.command && reviewDragSessionIsQuietLocked(session) &&
            nextPointerRequestGeneration == state.context.generations.request &&
            presentationGenerationAuthority.isLatest(
                state.reservation, replacing: current, for: presentationProducer
            )
    }

    private func cancelConsumedReviewDrag(_ state: RuntimeReviewDragState) {
        let session: ProvisionalSessionToken? = lock.withLock {
            guard reviewDragPreparation === state,
                  activePreviewSession?.freeModeMotion?.drag?.review === state
            else { return nil }
            return activePreviewSession?.token
        }
        if let session { cancelPreview(session: session) }
    }

    /// Requests the single runtime-owned lease required before an interactive
    /// settings surface may receive keyboard focus. Preview cleanup and
    /// presentation hiding complete before the callback can report success.
    public func acquireInteractiveSettings(
        completion: @escaping @Sendable (
            RuntimeInteractiveSettingsLeaseResult
        ) -> Void
    ) {
        enum Action {
            case deliver(RuntimeInteractiveSettingsLeaseResult)
            case prepare(
                lease: RuntimeInteractiveSettingsLease,
                presentationGeneration: UInt64?
            )
            case waiting
        }

        let action: Action = lock.withLock {
            if var pending = pendingInteractiveSettingsAcquisition {
                pending.completions.append(completion)
                pendingInteractiveSettingsAcquisition = pending
                return .waiting
            }
            if let lease = interactiveSettingsLease {
                return .deliver(.alreadyHeld(lease))
            }

            let priorIntent: InteractiveSettingsPriorIntent
            switch runtimeSnapshot.phase {
            case .ready, .previewing:
                priorIntent = .ready
            case .paused:
                priorIntent = .paused
            case .stopped:
                return .deliver(.rejected(.stopped))
            case .unavailable:
                return .deliver(.rejected(.unavailable))
            case .interactiveSettings:
                return .deliver(.rejected(.unavailable))
            case .quitting:
                return .deliver(.rejected(.quitting))
            }

            guard advanceSafetyGenerationLocked() else {
                return .deliver(.rejected(.unavailable))
            }
            let lease = RuntimeInteractiveSettingsLease(
                safetyGeneration: safetyGeneration,
                identifier: UUID()
            )
            interactiveSettingsLease = lease
            interactiveSettingsPriorIntent = priorIntent
            runtimeSnapshot = RuntimeSnapshot(
                phase: .interactiveSettings
            )

            safetyKernel.setInputAdmissionSuppressed(true)
            if let activePreviewSession {
                _ = safetyKernel.endSession(activePreviewSession.token)
            }
            clearActivePreviewSessionLocked(
                preservingPausedPractice: priorIntent == .paused)
            // Settings itself is the Practice destination; a waiting lesson
            // cancelled by opening it needs no separate explanation.
            pendingPracticeNotice = nil
            safetyKernel.forceFailOpen()
            let presentationGeneration = releaseOwnedPresentationLocked()
            pendingInteractiveSettingsAcquisition =
                PendingInteractiveSettingsAcquisition(
                    lease: lease,
                    completions: [completion]
                )
            return .prepare(
                lease: lease,
                presentationGeneration: presentationGeneration
            )
        }

        switch action {
        case .deliver(let result):
            completion(result)
        case .waiting:
            break
        case .prepare(let lease, let presentationGeneration):
            if let presentationGeneration {
                overlayPresenter.hide(generation: presentationGeneration)
            }
            safetyKernel.prepareForInteractiveSettings { [weak self] result in
                self?.completeInteractiveSettingsAcquisition(
                    lease: lease,
                    result: result
                )
            }
        }
    }

    /// Atomically validates the exact lease that a queued UI callback is about
    /// to present. This is an admission check only; it does not create,
    /// recover, or expose any lease state.
    public func permitsInteractiveSettingsPresentation(
        _ lease: RuntimeInteractiveSettingsLease
    ) -> Bool {
        lock.withLock {
            runtimeSnapshot.phase == .interactiveSettings &&
                interactiveSettingsLease == lease &&
                pendingInteractiveSettingsAcquisition == nil &&
                !safetyGenerationExhausted &&
                lease.matches(safetyGeneration: safetyGeneration)
        }
    }

    /// Releases a settings lease only when it is the current generation-bound
    /// lease. Ready restoration revalidates the latest environment and kernel
    /// heartbeat; a terminal condition remains unavailable instead of being
    /// undone by a late window-close callback.
    @discardableResult
    public func releaseInteractiveSettings(
        _ lease: RuntimeInteractiveSettingsLease,
        currentEnvironment: RuntimeEnvironment? = nil
    ) -> RuntimeInteractiveSettingsLeaseReleaseResult {
        let result: (
            release: RuntimeInteractiveSettingsLeaseReleaseResult,
            delivery: PendingRuntimeStatus?,
            generation: UInt64?
        ) = lock.withLock {
            guard
                interactiveSettingsLease == lease,
                runtimeSnapshot.phase == .interactiveSettings,
                pendingInteractiveSettingsAcquisition == nil,
                let priorIntent = interactiveSettingsPriorIntent
            else {
                return (.ignored(.stale), nil, nil)
            }

            let candidateEnvironment = currentEnvironment ?? self.environment
            guard let candidateEnvironment,
                  environmentReadinessFailure(for: candidateEnvironment) == nil,
                  safetyKernel.recoverRuntimeHeartbeatAfterExplicitRestart()
            else {
                let failure: RuntimeUnavailableReason
                if safetyKernel.runtimeHeartbeatWatchdogIsTripped() {
                    failure = .runtimeHeartbeatStalled
                } else {
                    failure = candidateEnvironment.flatMap {
                        environmentReadinessFailure(for: $0)
                    } ?? .noDisplay
                }
                let transition = terminalizeRuntimeLocked(
                    fallback: failure
                )
                return (
                    .ignored(.terminal),
                    transition.delivery,
                    transition.generation
                )
            }

            guard advanceSafetyGenerationLocked() else {
                let transition = terminalizeRuntimeLocked(
                    fallback: .tapFailure
                )
                return (
                    .ignored(.terminal),
                    transition.delivery,
                    transition.generation
                )
            }

            interactiveSettingsLease = nil
            interactiveSettingsPriorIntent = nil
            self.environment = candidateEnvironment
            if pausedPractice?.environment != candidateEnvironment {
                pausedPractice = nil
            }
            safetyKernel.forceFailOpen()
            switch priorIntent {
            case .ready:
                safetyKernel.installIdlePolicy(
                    idleInputPolicy(for: candidateEnvironment)
                )
                safetyKernel.setInputAdmissionSuppressed(false)
                runtimeSnapshot = RuntimeSnapshot(phase: .ready)
                return (
                    .released(.ready),
                    prepareStatusDeliveryLocked(.previewReady),
                    nil
                )
            case .paused:
                safetyKernel.setInputAdmissionSuppressed(true)
                runtimeSnapshot = RuntimeSnapshot(phase: .paused)
                return (
                    .released(.paused),
                    prepareStatusDeliveryLocked(.paused),
                    nil
                )
            }
        }

        if let generation = result.generation {
            overlayPresenter.hide(generation: generation)
        }
        if let delivery = result.delivery {
            publishStatus(delivery)
        }
        return result.release
    }

    private func completeInteractiveSettingsAcquisition(
        lease: RuntimeInteractiveSettingsLease,
        result: SafetyKernelInteractiveSettingsPreparationResult
    ) {
        let transition: (
            completions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ],
            result: RuntimeInteractiveSettingsLeaseResult,
            generation: UInt64?,
            delivery: PendingRuntimeStatus?
        )? = lock.withLock {
            guard
                interactiveSettingsLease == lease,
                runtimeSnapshot.phase == .interactiveSettings,
                let pending = pendingInteractiveSettingsAcquisition,
                pending.lease == lease
            else {
                return nil
            }
            switch result {
            case .safeToProceed:
                pendingInteractiveSettingsAcquisition = nil
                return (
                    pending.completions,
                    .acquired(lease),
                    nil,
                    nil
                )
            case .cleanupUncertain:
                let transition = terminalizeRuntimeLocked(
                    fallback: .tapFailure
                )
                return (
                    pending.completions,
                    .rejected(.cleanupUncertain),
                    transition.generation,
                    transition.delivery
                )
            }
        }
        guard let transition else { return }

        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        if let delivery = transition.delivery {
            publishStatus(delivery)
        }
        for completion in transition.completions {
            completion(transition.result)
        }
    }

    /// A composed snapshot may never be dropped or replaced by the legacy
    /// initializer injection. All callers hold the Runtime lock.
    private func environmentConfigurationIsValid(_ candidate: RuntimeEnvironment) -> Bool {
        guard ActivationShortcuts(display: candidate.activation, window: candidate.windowActivation,
                                  quick: candidate.quickActivation, dialog: candidate.dialogActivation,
                                  gestures: candidate.activationGestures).isValid else { return false }
        guard gridKeyMatrixIsValid(for: candidate) else { return false }
        guard let snapshot = candidate.freeModeConfiguration else {
            return environment?.freeModeConfiguration == nil
        }
        return snapshot.configurationGeneration == candidate.configurationGeneration
            && snapshot.configuration != nil
            // The keys must still hold against this environment's own
            // actions, so a composed candidate cannot pair them with a
            // conflicting drag or action key.
            && snapshot.keyBindings?.isCompatible(
                with: candidate.inOverlayActions
            ) == true
    }

    /// The matrix must belong to this generation and still hold against the
    /// candidate's own actions and repeat key; Dialog labels must be its keys.
    /// A composed matrix may not be dropped for the legacy packaged one.
    private func gridKeyMatrixIsValid(for candidate: RuntimeEnvironment) -> Bool {
        if let snapshot = candidate.gridKeyMatrixSnapshot {
            guard snapshot.configurationGeneration == candidate.configurationGeneration
            else { return false }
        } else if environment?.gridKeyMatrixSnapshot != nil {
            return false
        }
        guard let matrix = candidate.gridKeyMatrix,
              matrix.isCompatible(with: candidate.inOverlayActions,
                                  repeatLastActionKey: candidate.repeatLastActionKey)
        else { return false }
        return candidate.modalConfiguration.map {
            $0.policy.alphabet == matrix.hintAlphabet
        } ?? true
    }

    private func environmentReadinessFailure(
        for environment: RuntimeEnvironment
    ) -> RuntimeUnavailableReason? {
        guard environmentConfigurationIsValid(environment) else {
            return .pointerPosting
        }
        if !environment.capability.inputMonitoring {
            return .inputMonitoring
        }
        if !environment.capability.activeFiltering {
            return .activeFiltering
        }
        if !environment.capability.pointerPosting {
            return .pointerPosting
        }
        if environment.displaySnapshot.logicalDisplays.isEmpty {
            return .noDisplay
        }
        return nil
    }

    private func terminalizeRuntimeLocked(
        fallback: RuntimeUnavailableReason
    ) -> (
        generation: UInt64?,
        delivery: PendingRuntimeStatus,
        settingsCompletions: [
            @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
        ]
    ) {
        safetyKernel.forceFailOpen()
        _ = advanceSafetyGenerationLocked()
        clearActivePreviewSessionLocked()
        let generation = releaseOwnedPresentationLocked()
        let settingsCompletions =
            pendingInteractiveSettingsAcquisition?.completions ?? []
        pendingInteractiveSettingsAcquisition = nil
        interactiveSettingsLease = nil
        interactiveSettingsPriorIntent = nil
        runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
        let reason = terminalReasonLocked(fallback: fallback)
        return (
            generation,
            prepareStatusDeliveryLocked(.unavailable(reason)),
            settingsCompletions
        )
    }

    public func issueExplicitRecoveryToken() -> RuntimeExplicitRecoveryToken? {
        enum Result {
            case token(RuntimeExplicitRecoveryToken)
            case invalidated(
                generation: UInt64?,
                delivery: PendingRuntimeStatus,
                completions: [
                    @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
                ]
            )
            case unavailable
        }

        let result: Result = lock.withLock {
            if runtimeSnapshot.phase == .interactiveSettings {
                let transition = terminalizeRuntimeLocked(
                    fallback: .tapFailure
                )
                return .invalidated(
                    generation: transition.generation,
                    delivery: transition.delivery,
                    completions: transition.settingsCompletions
                )
            }
            guard advanceSafetyGenerationLocked() else {
                return .unavailable
            }
            return .token(RuntimeExplicitRecoveryToken(
                safetyGeneration: safetyGeneration
            ))
        }
        switch result {
        case .token(let token):
            return token
        case .unavailable:
            return nil
        case .invalidated(let generation, let delivery, let completions):
            if let generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(delivery)
            for completion in completions {
                completion(.rejected(.unavailable))
            }
            return nil
        }
    }

    public func issueInputStartToken() -> RuntimeInputStartToken? {
        lock.withLock {
            guard runtimeSnapshot.phase == .ready else { return nil }
            return RuntimeInputStartToken(
                safetyGeneration: safetyGeneration
            )
        }
    }

    public func permitsInputStart(_ token: RuntimeInputStartToken) -> Bool {
        lock.withLock {
            runtimeSnapshot.phase == .ready &&
                !safetyGenerationExhausted &&
                token.safetyGeneration == safetyGeneration
        }
    }

    /// Linearizes the native tap-enable boundary with terminal runtime state.
    /// The action must not call back into `AppRuntime` synchronously.
    @discardableResult
    public func performIfInputStartPermitted(
        _ token: RuntimeInputStartToken,
        _ action: () -> Void
    ) -> Bool {
        lock.withLock {
            guard
                runtimeSnapshot.phase == .ready,
                !safetyGenerationExhausted,
                token.safetyGeneration == safetyGeneration
            else {
                return false
            }
            action()
            return true
        }
    }

    public func start(environment: RuntimeEnvironment) {
        let delivery: PendingRuntimeStatus? = lock.withLock {
            guard runtimeSnapshot.phase == .stopped else { return nil }
            self.environment = environment
            safetyKernel.start()
            return prepareStatusDeliveryLocked(
                transitionToCurrentReadiness(environment)
            )
        }
        if let delivery { publishStatus(delivery) }
    }

    public func handleInput(
        _ event: NormalizedInputEvent,
        pointerLocation: @autoclosure () -> DesktopPoint?
    ) -> InputRouting {
        retireGestureOpeningSupersededByInput()
        if event.eligibility == .eligibleSessionInput, !event.isRepeat,
           event.phase == .down, event.physicalKey == "Tab",
           event.modifiers == [.meta] || event.modifiers == [.meta, .shift] {
            relinquishUncommittedTargeting()
        }
        let handledWhileSettingsOpen = lock.withLock {
            guard runtimeSnapshot.phase == .interactiveSettings else {
                return false
            }
            _ = safetyKernel.observeInput(event)
            return true
        }
        guard !handledWhileSettingsOpen else {
            return .passThrough
        }
        // Serialize physical admission with guidance presentation changes.
        // The later decision barrier must never let an old Space acquire a
        // proposal which became visible after this point.
        var smartCancellation: (generation: UInt64?, delivery: PendingRuntimeStatus)?
        // The production kernel intentionally omits `decision.session` on
        // ordinary grid key downs. Capture the exact owner at observation so
        // a delayed decision cannot enter a replacement Practice session.
        var idlePassThrough = false
        var observedPracticeAdmission: PracticeInputAdmission?
        var observedModalAdmission: RuntimeModalInputAdmission?
        var replacedDialogEntry: (generation: UInt64?, delivery: PendingRuntimeStatus)?
        var orderedPracticeEffects: PracticeInputEffects?
        var observedArmedPracticeID: UUID?
        var quickProtectionFrame: QuickFrameResult?
        let (decision, earlyAdmission) = lock.withLock { () -> (
            KernelInputDecision, EarlyActionAdmission
        ) in
            if event.eligibility == .eligibleSessionInput {
                if event.phase == .down { modalHeldKeys.insert(event.physicalKey) }
                else { modalHeldKeys.remove(event.physicalKey) }
                if event.phase == .down, !event.isRepeat, activePracticeSession == nil, armedPractice == nil,
                   let environment, modalProvider != nil, environment.modalConfiguration != nil,
                   environment.activationGestures.dialog == nil,
                   InputChord(physicalKey: event.physicalKey, modifiers: event.modifiers) == environment.dialogActivation {
                    replacedDialogEntry = preparePreviewCancellationLocked(session: nil)
                }
            }
            let decision = safetyKernel.observeInput(event)
            idlePassThrough = runtimeSnapshot.phase == .ready && activePreviewSession == nil
                && activePracticeSession == nil && pendingWindowActivation == nil
                && decision.intent == .none && decision.routing == .passThrough
            if let session = activePreviewSession, let modal = session.modal {
                var fence = modal.engine.inputFence
                if !modal.readyFrameVisible, fence?.admission == .armed, let value = fence {
                    fence = ModalInputFence(stamp: value.stamp, previewRevision: value.previewRevision, admission: .notReady)
                }
                observedModalAdmission = RuntimeModalInputAdmission(revision: modal.inputRevision, identity: modal.identity, token: session.token, fence: fence)
                if event.eligibility == .eligibleSessionInput, event.modifiers.isEmpty,
                   event.physicalKey == modal.configuration.policy.confirmationKey,
                   decision.session == session.token {
                    modal.confirmationPressObserved = event.phase == .down
                }
            }
            if let practice = activePracticeSession {
                let generation = practice.reservation.generation
                observedPracticeAdmission = PracticeInputAdmission(
                    session: practice, stamp: practice.target.stamp,
                    reservation: practice.reservation,
                    wasVisible: practice.visiblyAcknowledged
                        && runtimeSnapshot.activePresentationGeneration == generation
                        && runtimeSnapshot.visiblyPresentedGeneration == generation,
                    modalFence: practice.modalPreview?.inputFence)
                if let admission = observedPracticeAdmission,
                   Self.practiceEdgeMayQueueForUnseenFrame(
                    decision, event: event, admission: admission) {
                    // Order an edge against an unseen frame in the same
                    // critical section as its kernel observation. An
                    // acknowledgement can then neither drain an earlier
                    // queued edge past it nor strand it on a stale
                    // reservation or behind an already drained queue.
                    orderedPracticeEffects = practiceInputLocked(
                        decision, event: event, admission: admission,
                        now: nudgeNowNanoseconds())
                }
            }
            observedArmedPracticeID = armedPracticeID
            let session = activePreviewSession
            // A new foreground command ends a retained session. Once
            // Return starts a click-and-exit, another fresh press cannot
            // overtake its release, even with an outstanding redraw.
            if let session, event.eligibility == .eligibleSessionInput, event.phase == .down, !event.isRepeat {
                let quick = session.quickMode
                let interrupted = decision.routing == .passThrough &&
                    (quick?.continuous == true || quick?.extendsSelection == true)
                let interruptedRange = quick?.extendsSelection == true && quick?.armedAction != nil
                if interrupted || interruptedRange || session.freeModeMotion?.clickAndExitPress != nil {
                    smartCancellation = preparePreviewCancellationLocked(session: session.token)
                }
            }
            var coordinatePress: UUID?
            if let session, session.token.launchMode == .grid,
               event.eligibility == .eligibleSessionInput, !event.isRepeat {
                let key = event.physicalKey
                if event.phase == .up {
                    coordinatePress = session.coordinatePresses.removeValue(forKey: key)
                } else if case .selectionKey = decision.intent {
                    coordinatePress = UUID()
                    session.coordinatePresses[key] = coordinatePress
                } else {
                    session.coordinatePresses.removeValue(forKey: key)
                }
            }
            let repeatKeyWasInGuidance = session?.guidance != nil || session?.smartCell != nil
            if let session {
                let freshRepeatPress: GridRepeatPress?
                if case .gridRepeatPressed(let press) = decision.intent {
                    freshRepeatPress = press
                } else {
                    freshRepeatPress = decision.gridRepeatPress
                }
                if let origin = session.gridRepeatOrigin,
                   !event.modifiers.isEmpty ||
                    (event.phase == .up && event.physicalKey == origin.physicalKey) ||
                    (event.phase == .down && !event.isRepeat && freshRepeatPress != origin) {
                    session.gridRepeatOrigin = nil
                }
                if let freshRepeatPress,
                   freshRepeatPress.session == session.token,
                   event.phase == .down, !event.isRepeat,
                   event.modifiers.isEmpty, !repeatKeyWasInGuidance {
                    session.gridRepeatOrigin = freshRepeatPress
                }
            }
            if let session, session.gridRepeatProposal != nil,
               event.phase == .down,
               !(event.isRepeat &&
                 event.physicalKey == session.gridRepeatProposal?.press.physicalKey) {
                // A held repeat proposal cannot be retargeted by another
                // fresh press before its exact up. Autorepeat has no effect.
                smartCancellation = preparePreviewCancellationLocked(
                    session: session.token)
            }
            if let session, hasPendingSmartMoveAuthorityLocked(session) {
                switch decision.intent {
                case .selectionKey where session.pendingPointerEffect != nil:
                    // A move already in flight cannot be transferred to a new point.
                    smartCancellation = preparePreviewCancellationLocked(session: session.token)
                case .undo, .enterFreeMode, .assistQuery, .cancel:
                    // Retire before the decision-handler barrier: an already
                    // finalized MOVE receipt must not revive an undone target.
                    smartCancellation = preparePreviewCancellationLocked(session: session.token)
                default: break
                }
            }
            // A main-cell proposal is advisory. Restore the original cell at
            // ingress, before a delayed presenter or a MOVE check can win.
            if case .selectionKey(let key) = decision.intent,
               let session, session.guidance?.query.kind == .singleTargetCell,
               session.pendingPointerEffect == nil, session.hasCurrentGridAuthority,
               session.coordinatePresses[key] != nil, smartCancellation == nil {
                let restored = session.interactionEngine.handle(.undo)
                if restored.accepted && restored.snapshot.stage == .cellSelected {
                    retireGuidanceLocked(session)
                    session.resolvedTarget = nil
                    session.resolvedPointerIntent = nil
                    session.resolvedTriggerRelease = nil
                } else {
                    smartCancellation = preparePreviewCancellationLocked(session: session.token)
                }
            }
            // Accepted mapped input wins over a late cell scan, even if the
            // subsequent decision handler is delayed outside this lock.
            if let session, session.smartCell?.release != nil {
                switch decision.intent {
                case .selectionKey, .undo, .cancel, .assistQuery, .earlyActionPressed, .enterFreeMode,
                     .cycleGuidedCandidate, .directActionPressed,
                     .cycleAction, .cycleButton, .cycleClickCount, .toggleContinuousPreview:
                    retireSmartCellLocked(session)
                default:
                    if !event.modifiers.isEmpty { retireSmartCellLocked(session) }
                }
            }
            // Every fresh confirmation or direct press starts a new gesture,
            // whichever physical key the bindings assign it.
            if var guidance = session?.guidance {
                if !event.modifiers.isEmpty ||
                    decision.intent == .cycleGuidedCandidate(reverse: false) ||
                    decision.intent == .cycleGuidedCandidate(reverse: true) ||
                    (event.phase == .down &&
                     decision.intent == .earlyActionPressed) ||
                    decision.intent.isDirectActionPress {
                    guidance.revokeGesture()
                }
                session?.guidance = guidance
            }
            let guidance = session?.guidance
            if let quick = session?.quickMode,
               (!event.modifiers.isEmpty ||
                (event.phase == .down &&
                 decision.intent == .earlyActionPressed) ||
                decision.intent.isDirectActionPress) {
                quick.revokeGesture()
            }
            // Any other fresh key press while a grid handoff is armed disarms
            // it, including presses the kernel consumed without an intent.
            if let quick = session?.quickMode, quick.armedGridHandoff,
               event.phase == .down, !event.isRepeat,
               decision.intent != .earlyActionPressed {
                quick.revokeGesture()
            }
            // Secure input is handled before any Quick selection is read.
            // Once names are dropped this event is spent: it gets no fence
            // and no eligible generation, so it can neither be reinterpreted
            // as a label nor arm or release a click.
            var quickNamesDropped = session.map(dropQuickNamesIfProtectedLocked) ?? false
            if quickNamesDropped, let session {
                quickProtectionFrame = quickFrameOrFailLocked(session)
            }
            let quick = session?.quickMode
            var quickEligible: UInt64?
            if session?.token == decision.session,
               !quickNamesDropped,
               let quick,
               quick.confirmationNonce == nil, quick.catalogIdentity != nil,
               quick.typing?.selectedHint != nil,
               let generation = quick.frameGeneration,
               runtimeSnapshot.activePresentationGeneration == generation,
               runtimeSnapshot.visiblyPresentedGeneration == generation {
                quickEligible = generation
            } else { quickEligible = nil }
            // Reading that selection asks the guard before each comparison.
            // If it refused, the event is spent in the same way.
            if !quickNamesDropped, let session, dropQuickNamesIfProtectedLocked(session) {
                quickNamesDropped = true
                quickEligible = nil
                quickProtectionFrame = quickFrameOrFailLocked(session)
            }
            let quickGridHandoff: UInt64?
            if session?.token == decision.session,
               let quick,
               quick.typing == nil,
               quick.gridHandoffOffered,
               quick.confirmationNonce == nil,
               session?.pendingPointerEffect == nil,
               let generation = quick.frameGeneration,
               runtimeSnapshot.activePresentationGeneration == generation,
               runtimeSnapshot.visiblyPresentedGeneration == generation {
                quickGridHandoff = generation
            } else { quickGridHandoff = nil }
            let eligible: UInt64?
            if let guidance,
               session?.token == decision.session,
               session?.resolvedTriggerReleased == true,
               session?.pendingPointerEffect == nil,
               let generation = guidance.frameGeneration,
               runtimeSnapshot.activePresentationGeneration == generation,
               runtimeSnapshot.visiblyPresentedGeneration == generation {
                switch guidance.phase {
                case .proposed, .settled: eligible = generation
                case .awaitingTriggerRelease, .searching, .confirming:
                    eligible = nil
                }
            } else {
                eligible = nil
            }
            if let session, smartCancellation == nil {
                if !event.modifiers.isEmpty,
                   session.quickMode?.extendsSelection == true || session.directActionOrigin != nil || session.configuredConfirmationHeld || session.dedicatedDrag != nil || session.dedicatedPhysicalOrigin != nil {
                    smartCancellation = preparePreviewCancellationLocked(session: session.token)
                } else {
                    switch decision.intent {
                    case .dedicatedDragPressed(let press): session.dedicatedPhysicalOrigin = press
                    case .dedicatedDragReleased(let press):
                        if session.dedicatedPhysicalOrigin == press { session.dedicatedPhysicalOrigin = nil }
                    case .earlyActionPressed:
                        session.configuredConfirmationHeld = !session.interactionEngine.actionBindings.isLegacyClickLayout
                    case .earlyActionReleased, .nudgeOriginRelease:
                        session.configuredConfirmationHeld = false
                    case .directActionPressed(let press):
                        session.directActionOrigin = press
                    case .directActionReleased(let press):
                        if session.directActionOrigin == press { session.directActionOrigin = nil }
                    default: break
                    }
                }
            }
            return (decision, EarlyActionAdmission(
                coordinatePress: coordinatePress,
                session: decision.session,
                continuousObserved: session?.interactionEngine.snapshot.isContinuousPreview == true,
                continuousSession: session?.token,
                continuousReservation: ownedPresentationReservation,
                continuousWasVisible: session?.interactionEngine.snapshot.isContinuousPreview == true
                    && ownedPresentationReservation?.generation == runtimeSnapshot.activePresentationGeneration
                    && runtimeSnapshot.activePresentationGeneration == runtimeSnapshot.visiblyPresentedGeneration,
                repeatKeyWasInGuidance: repeatKeyWasInGuidance,
                nudge: session?.activeNudgeHold.map { hold in
                    RuntimeNudgeAdmission(
                        hold: hold,
                        reservation: ownedPresentationReservation,
                        wasVisible: session?.token == hold.session
                            && ownedPresentationReservation?.generation == runtimeSnapshot.activePresentationGeneration
                            && runtimeSnapshot.activePresentationGeneration == runtimeSnapshot.visiblyPresentedGeneration)
                },
                guidedAttempt: session?.token == decision.session
                    ? guidance?.attempt : nil,
                dragGeneration: runtimeSnapshot.activePresentationGeneration == runtimeSnapshot.visiblyPresentedGeneration
                    ? runtimeSnapshot.visiblyPresentedGeneration : nil,
                exactTargetGeneration: session?.token == decision.session
                    && session?.resolvedTarget != nil
                    && session?.resolvedTriggerReleased == true
                    && runtimeSnapshot.activePresentationGeneration == runtimeSnapshot.visiblyPresentedGeneration
                    ? runtimeSnapshot.visiblyPresentedGeneration : nil,
                eligibleGeneration: eligible,
                gestureRevision: session?.token == decision.session
                    ? guidance?.gestureRevision : nil,
                quickEligibleGeneration: quickEligible,
                quickGestureRevision: session?.token == decision.session
                    ? quick?.gestureRevision : nil,
                quickFence: session?.token == decision.session && !quickNamesDropped && quick?.catalogWasVisible == true &&
                    quick?.confirmationNonce == nil && session?.pendingPointerEffect == nil
                    ? quick?.typing?.fence : nil,
                quickGeneration: session?.token == decision.session && !quickNamesDropped ? quick?.generation : nil,
                quickVisibleFrame: quick?.frameGeneration == runtimeSnapshot.visiblyPresentedGeneration
                    ? quick?.frameGeneration : nil,
                quickGridHandoffGeneration: quickGridHandoff,
                routedAt: decision.routedAt
            ))
        }
        deliverGuidancePresentation(replacedDialogEntry.map { .failed($0) })
        deliverGuidancePresentation(smartCancellation.map { .failed($0) })
        if smartCancellation == nil { finishQuickFrame(quickProtectionFrame) }
        inputDecisionBarrier?()
        // Cancellation consumed this intent in its original session. A new
        // session may have opened while delivery was delayed; never dispatch
        // the retired command into that replacement.
        if smartCancellation != nil || idlePassThrough { return decision.routing }
        if let admission = observedModalAdmission {
            handleModalInput(decision, event: event, admission: admission)
            return decision.routing
        }
        let nowNanoseconds = nudgeNowNanoseconds()
        if let practice = observedPracticeAdmission {
            if let orderedPracticeEffects {
                applyPracticeInputEffects(orderedPracticeEffects)
            } else {
                handlePracticeInput(decision, event: event, admission: practice,
                                    now: nowNanoseconds)
            }
            return decision.routing
        }
        if case .provisionalActivation(let token) = decision.intent,
           let observedArmedPracticeID {
            return admitPracticeSession(token, pointerLocation: pointerLocation(),
                                        requestedRouting: decision.routing,
                                        observedArmedPracticeID: observedArmedPracticeID)
        }
        if expireFreeModeAutoOffIfDue(atNanoseconds: nowNanoseconds) {
            return decision.routing
        }
        if handleDedicatedDragInput(decision, admission: earlyAdmission, modified: !event.modifiers.isEmpty) {
            return decision.routing
        }
        switch decision.intent {
        case .dedicatedDragPressed, .dedicatedDragReleased: return decision.routing
        case .provisionalActivation(let token):
            if token.activationScope == .activeWindow {
                return beginWindowActivation(token, requestedRouting: decision.routing)
            }
            lock.withLock {
                pendingWindowActivation?.cancel()
                pendingWindowActivation = nil
            }
            return admitPreviewSession(
                token,
                pointerLocation: pointerLocation(),
                requestedRouting: decision.routing
            )
        case .selectionKey(let key):
            if decision.session?.launchMode == .quick {
                quickKeyPressed(key, admission: earlyAdmission)
                return decision.routing
            }
            advancePreviewSelection(
                key,
                nowNanoseconds: nudgeNowNanoseconds(),
                admission: earlyAdmission
            )
            return decision.routing
        case .selectionKeyRelease(let key):
            if decision.session?.launchMode == .quick { return decision.routing }
            releasePreviewSelection(
                key,
                nowNanoseconds: nudgeNowNanoseconds(),
                smartRelease: decision.guidedMoveRelease,
                admission: earlyAdmission
            )
            return decision.routing
        case .undo:
            if decision.session?.launchMode == .quick {
                quickKeyPressed("Delete", admission: earlyAdmission)
                return decision.routing
            }
            undoPreviewSelection(admission: earlyAdmission)
            return decision.routing
        case .cycleAction:
            if decision.session?.launchMode == .quick {
                cycleQuickSelection(.cycleAction, session: decision.session,
                                    fence: earlyAdmission.quickFence)
                return decision.routing
            }
            updatePreviewSelection(.cycleAction, admission: earlyAdmission)
            return decision.routing
        case .cycleButton:
            if decision.session?.launchMode == .quick {
                cycleQuickSelection(.cycleButton, session: decision.session,
                                    fence: earlyAdmission.quickFence)
                return decision.routing
            }
            updatePreviewSelection(.cycleButton, admission: earlyAdmission)
            return decision.routing
        case .cycleGuidedCandidate(let reverse):
            if !reverse, !earlyAdmission.repeatKeyWasInGuidance,
               let press = decision.gridRepeatPress {
                beginGridRepeat(press, admission: earlyAdmission)
            } else {
                cycleGuidedCandidate(reverse: reverse, session: decision.session)
            }
            return decision.routing
        case .gridRepeatPressed(let press):
            beginGridRepeat(press, admission: earlyAdmission)
            return decision.routing
        case .gridRepeatReleased(let press):
            releaseGridRepeat(press, admission: earlyAdmission)
            return decision.routing
        case .cycleClickCount:
            if decision.session?.launchMode == .quick {
                cycleQuickSelection(.cycleClickCount, session: decision.session,
                                    fence: earlyAdmission.quickFence)
                return decision.routing
            }
            updatePreviewSelection(.cycleClickCount, admission: earlyAdmission)
            return decision.routing
        case .toggleContinuousPreview:
            guard let session = decision.session else { return decision.routing }
            updatePreviewSelection(
                .toggleContinuousPreview,
                requiredSession: session,
                admission: earlyAdmission
            )
            return decision.routing
        case .enterFreeMode:
            guard let session = decision.session else { return decision.routing }
            enterFreeMode(session: session, entryPoint: pointerLocation())
            return decision.routing
        case .returnToGridMode:
            guard let session = decision.session else { return decision.routing }
            returnToGridMode(session: session, handoff: decision.gridModeHandoff)
            return decision.routing
        case .freeModeDirection(let direction, let isHeld):
            guard let session = decision.session else { return decision.routing }
            updateFreeModeDirection(
                direction,
                isHeld: isHeld,
                nowNanoseconds: nowNanoseconds,
                session: session,
                press: decision.heldPress
            )
            return decision.routing
        case .freeModeScrollDirection(let direction, let isHeld):
            guard let session = decision.session else { return decision.routing }
            updateFreeModeScrollDirection(
                direction,
                isHeld: isHeld,
                nowNanoseconds: nowNanoseconds,
                session: session,
                press: decision.heldPress
            )
            return decision.routing
        case .freeModeButton(let button, let isHeld):
            guard let session = decision.session else { return decision.routing }
            if !isHeld, !event.modifiers.isEmpty, lock.withLock({
                activePreviewSession?.freeModeMotion?.clickAndExitPress != nil
            }) {
                cancelPreview(session: session)
                return decision.routing
            }
            updateFreeModeButton(
                button,
                isHeld: isHeld,
                nowNanoseconds: nowNanoseconds,
                session: session,
                press: decision.heldPress,
                committedAt: decision.routedAt
            )
            return decision.routing
        case .freeModeSpeed(let speed, let isHeld):
            guard let session = decision.session else { return decision.routing }
            updateFreeModeSpeed(
                speed,
                isHeld: isHeld,
                nowNanoseconds: nowNanoseconds,
                session: session,
                press: decision.heldPress
            )
            return decision.routing
        case .earlyActionPressed:
            if decision.session?.launchMode == .quick {
                armQuickConfirmation(admission: earlyAdmission, direct: nil)
                return decision.routing
            }
            beginEarlyAction(
                admission: earlyAdmission,
                nowNanoseconds: nudgeNowNanoseconds()
            )
            return decision.routing
        case .earlyActionReleased:
            if decision.session?.launchMode == .quick {
                releaseQuickConfirmation(admission: earlyAdmission,
                                         modified: !event.modifiers.isEmpty,
                                         direct: nil)
                return decision.routing
            }
            releaseEarlyAction(
                admission: earlyAdmission,
                modified: !event.modifiers.isEmpty,
                nowNanoseconds: nudgeNowNanoseconds()
            )
            return decision.routing
        case .directActionPressed(let press):
            // The kernel binds the press to its admitting session; the
            // runtime acts only while that session is still current.
            guard press.session == decision.session else { return decision.routing }
            if decision.session?.launchMode == .quick {
                armQuickConfirmation(admission: earlyAdmission, direct: press)
                return decision.routing
            }
            beginDirectAction(
                press,
                admission: earlyAdmission,
                nowNanoseconds: nudgeNowNanoseconds()
            )
            return decision.routing
        case .directActionReleased(let press):
            guard press.session == decision.session else { return decision.routing }
            if decision.session?.launchMode == .quick {
                releaseQuickConfirmation(admission: earlyAdmission,
                                         modified: !event.modifiers.isEmpty,
                                         direct: press)
                return decision.routing
            }
            releaseDirectAction(
                press,
                admission: earlyAdmission,
                modified: !event.modifiers.isEmpty,
                nowNanoseconds: nudgeNowNanoseconds()
            )
            return decision.routing
        case .assistQuery:
            guard let session = decision.session else { return decision.routing }
            requestManualGuidance(session: session, committedAt: decision.routedAt)
            return decision.routing
        case .nudge(let direction):
            nudgePreview(direction, admission: earlyAdmission)
            return decision.routing
        case .nudgeOriginRelease:
            releaseNudge(
                admission: earlyAdmission,
                nowNanoseconds: nudgeNowNanoseconds()
            )
            return decision.routing
        case .displayCycle(let direction):
            guard let session = decision.session else { return decision.routing }
            cyclePreviewDisplay(direction, session: session)
            return decision.routing
        case .activationRelease, .dialogKey, .none, .practiceContainedKey:
            // Only an accepted Practice session can produce a contained key;
            // its observed owner handled it above.
            return decision.routing
        case .cancel:
            cancelPreview(session: decision.session)
            return decision.routing
        }
    }

    /// A66. The one clock of gesture admission (the safety kernel's). The tap
    /// reads it when it sees a release; the kernel compares against it.
    public var activationClockNanoseconds: UInt64 { safetyKernel.activationClockNanoseconds() }

    /// The identity the tap's gesture recognizer is armed under. Nil unless
    /// the runtime can admit a new session or replace a preview with Dialog.
    /// Settings capture, pause, active Practice and unavailable disarm it. Any change
    /// of configuration, capability/permission, display or desktop/focus
    /// context, input-start token or phase resets a partial gesture.
    public var activationGestureContext: ActivationGestureContext? {
        lock.withLock { activationGestureContextLocked() }
    }

    /// Moves once per protected input gap; read with each gesture observation
    /// so the recognizer can drop held input whose release was hidden.
    public var protectedInputGapSequence: UInt64 {
        safetyKernel.protectedInputGapSequence
    }

    /// A protected input context, such as macOS secure input, began. Keys no
    /// longer reach Arpino, so an open session could neither be steered nor
    /// closed with Escape. It ends now through the ordinary fail-open path:
    /// held motion and scrolling stop, owned buttons are released, and the
    /// overlay closes. Listening continues; the kernel refuses a new session
    /// until the context ends, and then only a fresh activation opens one.
    public func protectedInputDidBegin() {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            observePointerReleaseSettlementLocked()
            safetyKernel.protectedInputDidBegin()
            return preparePreviewRetirementAwaitingReleaseLocked(session: nil)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    /// Releases run off this lock. Registered before the release debt is
    /// read, so a release settled after the read still calls back (and
    /// waits for this lock).
    private func observePointerReleaseSettlementLocked() {
        safetyKernel.setPointerReleaseConfirmationObserver { [weak self] in
            self?.pointerReleaseConfirmed()
        }
    }

    /// Retires the preview after protected input or a failed drag. A drag
    /// already acknowledged has no pending completion to report its button,
    /// so the kernel's debt decides, not the outcome that ended the session:
    /// the shared gate in `prepareStatusDeliveryLocked` shows the unconfirmed
    /// release until that debt settles.
    private func preparePreviewRetirementAwaitingReleaseLocked(
        session: ProvisionalSessionToken?
    ) -> (generation: UInt64?, delivery: PendingRuntimeStatus)? {
        preparePreviewCancellationLocked(session: session)
    }

    /// Ends a preview whose drag failed or lost its authority, through the
    /// same release-aware retirement as protected input.
    private func retirePreviewAfterDrag(
        session: ProvisionalSessionToken, reason: RuntimeUnavailableReason? = nil
    ) {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            observePointerReleaseSettlementLocked()
            return preparePreviewCancellationLocked(session: session, reason: reason)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    /// A45. The pointer observer retired this exact drag owner: physical
    /// pointer input during the drag, or observation lost. The kernel has
    /// already invalidated it. A still hold has no pending completion and no
    /// timer to notice, so the runtime retires the matching held or pending
    /// drag here, through the release-aware path: its frame hides, and the
    /// unconfirmed release shows until the kernel's debt settles. The match
    /// and the retirement share one lock hold; an owner that already ended
    /// or was replaced matches nothing, so a replacement is never hidden or
    /// released.
    private func pointerObservationRetiredDrag(_ owner: PointerDragOwner) {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == owner.session,
                  let drag = session.freeModeMotion?.drag, drag.button == owner.button
            else { return nil }
            if let current = drag.owner {
                guard current == owner else { return nil }
            } else {
                // A begin still pending: its down may already be posted.
                guard let pending = drag.pending, case .begin = pending.request.operation,
                      pending.request.session == owner.session,
                      pending.request.generations == owner.generations else { return nil }
            }
            return preparePreviewCancellationLocked(session: session.token)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    /// The kernel's release debt settled. Ready returns only if the
    /// unconfirmed-release report is still the current state, and only
    /// through the current readiness checks. A Pause or fault shown with the
    /// release pending (A69) is published again without it; nothing else
    /// changes, so a Pause never turns into Ready here.
    private func pointerReleaseConfirmed() {
        let delivery = lock.withLock { () -> PendingRuntimeStatus? in
            if let notice = releasePendingNotice {
                guard currentStatusDeliveryToken === notice.status,
                      runtimeSnapshot.phase == notice.phase else {
                    releasePendingNotice = nil
                    return nil
                }
                guard safetyKernel.pointerReleaseDebtIsSettled else { return nil }
                return prepareStatusDeliveryLocked(currentPreparedStatus)
            }
            guard let awaited = awaitedReleaseConfirmation else { return nil }
            guard currentStatusDeliveryToken === awaited.status,
                  runtimeSnapshot.phase == .unavailable, let environment else {
                awaitedReleaseConfirmation = nil
                return nil
            }
            guard awaited.generation == safetyGeneration, !safetyGenerationExhausted else {
                awaitedReleaseConfirmation = nil
                return nil
            }
            guard safetyKernel.pointerReleaseDebtIsSettled else { return nil }
            awaitedReleaseConfirmation = nil
            return prepareStatusDeliveryLocked(transitionToCurrentReadiness(environment))
        }
        if let delivery { publishStatus(delivery) }
    }

    /// A58. The release wait the runtime is showing now, when nothing has
    /// superseded it: the unconfirmed release in place of Ready, in the
    /// current safety generation. Nil otherwise. An explicit Resume that
    /// ends here may keep one pending listener restart tied to this value.
    public var releaseSettlementWait: RuntimeReleaseSettlementWait? {
        lock.withLock { releaseSettlementWaitLocked() }
    }

    /// A69. True while the status shown is a Pause or a fault that was
    /// published while the kernel still owed a release. The menu shows the
    /// pending release beside it; the kernel's confirmation publishes the
    /// same status again, with this false.
    public var statusShowsPendingRelease: Bool {
        lock.withLock {
            releasePendingNotice.map { $0.status === currentStatusDeliveryToken } ?? false
        }
    }

    /// The release warning is the status shown, whether or not its return
    /// to Ready is still due.
    private func releaseWarningIsShownLocked() -> Bool {
        guard let awaited = awaitedReleaseConfirmation else { return false }
        return awaited.status === currentStatusDeliveryToken &&
            runtimeSnapshot.phase == .unavailable
    }

    /// A68. What the Pause/Resume menu item and the pause chord do now. The
    /// one decision both use: the menu's title and the chord's handler read
    /// it, once each. While the release warning stands in for Ready and the
    /// return to Ready is still automatic, it is Pause, which withdraws that
    /// return (`pause`); otherwise the phase decides, so a deliberate stop
    /// or a fault offers Resume.
    public var previewToggleAction: PreviewToggleAction {
        lock.withLock {
            releaseSettlementWaitLocked() != nil
                ? .pauseAndStop : runtimeSnapshot.phase.previewToggleAction
        }
    }

    private func releaseSettlementWaitLocked() -> RuntimeReleaseSettlementWait? {
        guard let awaited = awaitedReleaseConfirmation,
              awaited.generation == safetyGeneration,
              !safetyGenerationExhausted,
              currentStatusDeliveryToken === awaited.status,
              runtimeSnapshot.phase == .unavailable
        else { return nil }
        return RuntimeReleaseSettlementWait(safetyGeneration: awaited.generation)
    }

    /// A67. One locked read of where a listener restart stands. With a wait:
    /// Ready from it with nothing in between, still waiting (the same or a
    /// later wait, same safety generation), or superseded. With none (an
    /// explicit Resume asking now): Ready now, a wait to keep, or neither.
    public func releaseSettlementProgress(
        after wait: RuntimeReleaseSettlementWait? = nil
    ) -> RuntimeReleaseSettlementProgress {
        lock.withLock {
            if let wait {
                guard !safetyGenerationExhausted,
                      safetyGeneration == wait.safetyGeneration else { return .superseded }
            }
            if runtimeSnapshot.phase == .ready { return .ready }
            return releaseSettlementWaitLocked().map { .waiting($0) } ?? .superseded
        }
    }

    /// Any application activation, including A→B→A between taps, ends the
    /// current gesture identity. Ordinary sessions keep their existing window
    /// lifecycle behavior; menu-issued Quick additionally cancels on this
    /// signal. No application identity is retained. Exhaustion fails closed.
    public func applicationFocusChanged() {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            if activationGestureFocusEpoch < .max { activationGestureFocusEpoch += 1 }
            else { activationGestureFocusExhausted = true }
            // Ordinary sessions retain their existing lifecycle behavior. A
            // menu-issued Quick command additionally retires on every focus
            // edge, including A→B→A before native window delivery catches up.
            guard pendingWindowActivation?.quickCommandContext != nil ||
                    activePreviewSession?.windowWork?.quickCommandContext != nil else { return nil }
            return preparePreviewCancellationLocked(session: nil)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    private func activationGestureContextLocked() -> ActivationGestureContext? {
        guard !activationGestureFocusExhausted, !activationGestureEnvironmentExhausted,
              runtimeSnapshot.phase == .ready || runtimeSnapshot.phase == .previewing,
              let environment,
              activePracticeSession == nil, pausedPractice == nil else { return nil }
        // An armed Practice lesson stays armable: the display gesture opens
        // it through the same Practice admission as the display chord.
        var bindings = activationBindings(for: environment)
        if runtimeSnapshot.phase == .previewing || pendingWindowActivation != nil {
            // Only Dialog has the chord's replace-current-preview behavior.
            // Keep the exact old owner in the context so a partial gesture
            // cannot bridge a preview replacement or delayed acquisition.
            guard armedPractice == nil else { return nil }
            // An open grid also keeps its own Display tap, which swaps between
            // the whole display and the front window.
            bindings = ActivationGestureBindings(
                display: gridScopeToggleTargetLocked() == nil ? nil : bindings.display,
                dialog: bindings.dialog)
        }
        guard !bindings.isEmpty else { return nil }
        return ActivationGestureContext(
            bindings: bindings,
            configurationGeneration: environment.configurationGeneration,
            capabilityGeneration: environment.capability.generation,
            displayGeneration: environment.displaySnapshot.generation,
            desktopContextGeneration: environment.displaySnapshot.desktopContextGeneration,
            safetyGeneration: safetyGeneration,
            focusEpoch: activationGestureFocusEpoch,
            environmentEpoch: activationGestureEnvironmentEpoch,
            previewOwner: activePreviewSession?.token,
            pendingWindowOwner: pendingWindowActivation?.token,
            armedPracticeID: armedPracticeID)
    }

    /// The scope a Display tap would switch an open grid to, or nil when there
    /// is no plain grid to switch: Quick Mode, Free Mode, a pending window, a
    /// pending pointer effect and Practice all keep the tap inert.
    private func gridScopeToggleTargetLocked() -> OverlayScope? {
        guard runtimeSnapshot.phase == .previewing, activeWindowProvider != nil,
              pendingWindowActivation == nil,
              activePracticeSession == nil, armedPractice == nil,
              let environment, !environment.windowGridHasOwnShortcut,
              let session = activePreviewSession,
              session.token.launchMode == .grid,
              session.quickMode == nil, session.modal == nil,
              session.pendingPointerEffect == nil,
              session.freeModeEngine?.snapshot.isActive != true
        else { return nil }
        return session.token.activationScope == .pointerSelectedDisplay
            ? .activeWindow : .pointerSelectedDisplay
    }

    /// A recognized modifier gesture. No key event is fabricated and the
    /// modifier events were already passed through. Admission is the same
    /// kernel provisional path as a chord; a context that is no longer the
    /// exact current one (stale generation, focus, permission, Settings
    /// capture, pause or active Practice) is refused. Dialog retires the
    /// observed preview before admission, exactly as its ordinary chord does.
    ///
    /// A66: `release` carries the gesture's own deadline and, for a tap
    /// accepted after its release, its display. The kernel owns that
    /// decision: it is read before anything open is displaced, the session
    /// minted for the gesture expires at that deadline, and acceptance
    /// (after the protected-input read or window acquisition) rechecks both.
    @discardableResult
    public func handleModifierGesture(_ gesture: ModifierActivationGesture,
                                      context: ActivationGestureContext,
                                      release: ModifierGestureRelease,
                                      pointerLocation: @autoclosure () -> DesktopPoint?) -> Bool {
        var observedArmedPracticeID: UUID?
        var replacedDialogEntry: (generation: UInt64?, delivery: PendingRuntimeStatus)?
        let token = lock.withLock { () -> ProvisionalSessionToken? in
            guard activationGestureContextLocked() == context,
                  let mode = context.bindings.mode(for: gesture),
                  // A66: a stale gesture never closes an open grid.
                  safetyKernel.modifierGestureReleaseIsCurrent(release) else { return nil }
            if mode == .dialog, activePracticeSession == nil, armedPractice == nil,
               modalProvider != nil, environment?.modalConfiguration != nil {
                replacedDialogEntry = preparePreviewCancellationLocked(session: nil)
            }
            // Tapping the Display key in an open grid swaps its scope. The old
            // grid closes exactly as Escape would close it, then the other
            // scope opens through the ordinary admission.
            var toggleTarget: OverlayScope?
            if mode == .display, let target = gridScopeToggleTargetLocked() {
                toggleTarget = target
                replacedDialogEntry = preparePreviewCancellationLocked(session: nil)
            }
            guard runtimeSnapshot.phase == .ready else { return nil }
            if toggleTarget == .activeWindow {
                return safetyKernel.beginExplicitTargeting(.grid, gestureRelease: release)
            }
            observedArmedPracticeID = armedPracticeID
            return safetyKernel.beginModifierGestureActivation(gesture, release: release)
        }
        deliverGuidancePresentation(replacedDialogEntry.map { .failed($0) })
        guard let token else { return false }
        if let observedArmedPracticeID {
            // Practice's own admission: display-scope grid only, rehearsal
            // output policy unchanged. Any other mode keeps the lesson waiting.
            _ = admitPracticeSession(token, pointerLocation: pointerLocation(), requestedRouting: .consume,
                                     observedArmedPracticeID: observedArmedPracticeID)
            return true
        }
        // `.consume` here is the kernel's admission request, as for the menu
        // entry; the modifier event itself has already been passed through.
        if token.activationScope == .activeWindow {
            _ = beginWindowActivation(token, requestedRouting: .consume)
            return true
        }
        lock.withLock {
            pendingWindowActivation?.cancel()
            pendingWindowActivation = nil
        }
        _ = admitPreviewSession(token, pointerLocation: pointerLocation(), requestedRouting: .consume)
        return true
    }

    /// For hosts that cannot intercept an idle chord. No key is held for
    /// routing and no synthetic key event is needed at release.
    public func openingShortcut(_ chord: InputChord) -> RuntimeOpeningShortcut? {
        lock.withLock { openingShortcutLocked(chord) }
    }

    private func openingShortcutLocked(_ chord: InputChord) -> RuntimeOpeningShortcut? {
        guard runtimeSnapshot.phase == .ready, environment?.capability.previewAvailable == true,
              pendingWindowActivation == nil, activePreviewSession == nil,
              interactiveSettingsLease == nil, pendingInteractiveSettingsAcquisition == nil,
              activePracticeSession == nil, armedPractice == nil, pausedPractice == nil,
              freeShortcutRevision < .max, let revision = quickModeApplicationCommandRevisionLocked(),
              (safetyKernel as? SafetyKernel)?.recognizesReleasedShortcut(chord) == true else { return nil }
        return RuntimeOpeningShortcut(chord: chord, revision: revision, owner: ObjectIdentifier(self),
                                      freeRevision: freeShortcutRevision)
    }

    public func handleReleasedShortcut(_ shortcut: RuntimeOpeningShortcut, release: ModifierGestureRelease,
                                       pointerLocation: DesktopPoint) {
        let token = lock.withLock { () -> ProvisionalSessionToken? in
            guard openingShortcutLocked(shortcut.chord) == shortcut else { return nil }
            return (safetyKernel as? SafetyKernel)?.beginReleasedShortcut(shortcut.chord, release: release)
        }
        guard let token else { return }
        if token.activationScope == .activeWindow {
            _ = beginWindowActivation(token, requestedRouting: .consume)
        } else {
            _ = admitPreviewSession(token, pointerLocation: pointerLocation, requestedRouting: .consume)
        }
    }

    /// Modifier flag transitions are never consumed. A modifier pressed and
    /// released entirely during a held Space still invalidates confirmation.
    public func modifierStateChanged() {
        retireGestureOpeningSupersededByInput()
        // A modifier change is an input event too: held names go here.
        settleQuickProtection()
        var smartCancellation: (generation: UInt64?, delivery: PendingRuntimeStatus)?
        var practiceCancellation: (generation: UInt64?, delivery: PendingRuntimeStatus)?
        lock.withLock {
            if let practice = activePracticeSession,
               practice.pendingResolution != nil || practice.nudgeHold != nil
                || practice.heldActionOrigin
                || practice.modalPreview?.hasLiveConfirmationOrigin == true
                || practice.freeMovement?.hasHeldDirections == true
                || practice.scroll?.hasHeldDirections == true
                || practice.drag?.hasLiveOrigin == true
                || practice.drag?.isCarrying == true
                || !practice.deferredMovementInputs.isEmpty {
                practiceCancellation = endPracticeLocked()
                return
            }
            if let session = activePreviewSession, let modal = session.modal {
                if modal.inputRevision < .max { modal.inputRevision += 1 }
                else { smartCancellation = preparePreviewCancellationLocked(session: session.token); return }
                if modal.confirmationPressObserved || modal.engine.validation != nil || modal.intent != nil {
                    smartCancellation = preparePreviewCancellationLocked(session: session.token)
                }
                return
            }
            activePreviewSession?.quickMode?.revokeGesture()
            if let session = activePreviewSession, session.quickMode?.extendsSelection == true {
                smartCancellation = preparePreviewCancellationLocked(session: session.token)
                return
            }
            guard let session = activePreviewSession else { return }
            session.gridRepeatOrigin = nil
            if session.freeModeMotion?.clickAndExitPress != nil {
                smartCancellation = preparePreviewCancellationLocked(session: session.token)
                return
            }
            if session.gridRepeatProposal != nil {
                smartCancellation = preparePreviewCancellationLocked(
                    session: session.token)
                return
            }
            // The real flagsChanged route does not enter observeInput. Revoke
            // cell discovery and automatic MOVE authority at this ingress too.
            retireSmartCellLocked(session)
            if hasPendingSmartMoveAuthorityLocked(session) || session.directActionOrigin != nil ||
                session.configuredConfirmationHeld || session.dedicatedDrag != nil || session.dedicatedPhysicalOrigin != nil {
                smartCancellation = preparePreviewCancellationLocked(session: session.token)
                return
            }
            guard var guidance = session.guidance else { return }
            guidance.revokeGesture()
            session.guidance = guidance
        }
        if let practiceCancellation {
            if let generation = practiceCancellation.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(practiceCancellation.delivery)
        }
        deliverGuidancePresentation(smartCancellation.map { .failed($0) })
    }

    @discardableResult
    public func handleSafetyFailure(_ failure: RuntimeSafetyFailure) -> Bool {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus,
            settingsCompletions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ]
        )? = lock.withLock {
            _ = advanceSafetyGenerationLocked()
            // A69: a fault while the release warning shows replaces it at
            // once, as it would replace Ready: its own reason and advice
            // show, with the release pending beside them. A fault already
            // shown stands.
            guard
                runtimeSnapshot.phase == .ready ||
                    runtimeSnapshot.phase == .previewing ||
                    runtimeSnapshot.phase == .paused ||
                    runtimeSnapshot.phase == .interactiveSettings ||
                    releaseWarningIsShownLocked()
            else {
                return nil
            }
            let reason = terminalReasonLocked(
                fallback: unavailableReason(for: failure)
            )
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            let generation = releaseOwnedPresentationLocked()
            let settingsCompletions =
                pendingInteractiveSettingsAcquisition?.completions ?? []
            pendingInteractiveSettingsAcquisition = nil
            interactiveSettingsLease = nil
            interactiveSettingsPriorIntent = nil
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return (
                generation,
                prepareStatusDeliveryLocked(.unavailable(reason)),
                settingsCompletions
            )
        }
        guard let transition else { return false }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
        for completion in transition.settingsCompletions {
            completion(.rejected(.unavailable))
        }
        return true
    }

    @discardableResult
    public func renewSafetyHeartbeat() -> Bool {
        let running = lock.withLock {
            runtimeSnapshot.phase != .stopped &&
                runtimeSnapshot.phase != .quitting
        }
        guard running else {
            runtimeHeartbeatWatchdogDidTrip()
            return false
        }
        // Outside the runtime lock: the kernel has its own lock, and a kernel
        // that stalls here must not also stall every runtime caller, including
        // the main thread, behind this one.
        let renewed = safetyKernel.renewRuntimeHeartbeat()
        if !renewed { runtimeHeartbeatWatchdogDidTrip() }
        return renewed
    }

    public func runtimeHeartbeatWatchdogDidTrip() {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus,
            settingsCompletions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ]
        )? = lock.withLock {
            guard
                runtimeSnapshot.phase == .ready ||
                    runtimeSnapshot.phase == .previewing ||
                    runtimeSnapshot.phase == .paused ||
                    runtimeSnapshot.phase == .interactiveSettings,
                safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
            else {
                return nil
            }
            _ = advanceSafetyGenerationLocked()
            clearActivePreviewSessionLocked()
            let generation = releaseOwnedPresentationLocked()
            let settingsCompletions =
                pendingInteractiveSettingsAcquisition?.completions ?? []
            pendingInteractiveSettingsAcquisition = nil
            interactiveSettingsLease = nil
            interactiveSettingsPriorIntent = nil
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return (
                generation,
                prepareStatusDeliveryLocked(
                    .unavailable(.runtimeHeartbeatStalled)
                ),
                settingsCompletions
            )
        }
        guard let transition else { return }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
        for completion in transition.settingsCompletions {
            completion(.rejected(.unavailable))
        }
    }

    @discardableResult
    public func inputStreamDisconnected(
        failure: RuntimeSafetyFailure = .tapFailure,
        emergencyReleaseCommand: RuntimeEmergencyReleaseCommand? = nil
    ) -> Bool {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus,
            settingsCompletions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ]
        )? = lock.withLock {
#if DEBUG
            let causality = claimTapDisableCausalityLocked()
            let causalityEntry = DispatchTime.now().uptimeNanoseconds
            let causalityPhase = runtimeSnapshot.phase
            let causalityGeneration = safetyGeneration
            let causalityKernelBefore = causality == nil
                ? nil : (safetyKernel as? SafetyKernel)?.tapDisableDiagnosticState()
#endif
            let canOwnTerminalCause = runtimeSnapshot.phase == .ready ||
                runtimeSnapshot.phase == .previewing
            let reason = canOwnTerminalCause
                ? terminalReasonLocked(
                    fallback: unavailableReason(for: failure)
                )
                : unavailableReason(for: failure)
            var emergency = emergencyPracticeOwnerLocked(for: emergencyReleaseCommand)
            if failure != .tapFailure || emergency?.inputDisconnected != false ||
                emergency?.pointerActionsRevoked != false {
                emergency = nil
            }
            safetyKernel.inputStreamDisconnected()
#if DEBUG
            let causalityKernelTransition = causality == nil
                ? nil : (safetyKernel as? SafetyKernel)?.tapDisableLastDisconnectTransition()
#endif
            let advanced = advanceSafetyGenerationLocked()
#if DEBUG
            tapDisableDisconnectSequence &+= 1
            if let causality {
                tapDisableCausalityRecord = AppRuntimeTapDisableDisconnectRecord(
                    ticket: causality,
                    failure: failure,
                    entryUptimeNanoseconds: causalityEntry,
                    phaseBefore: causalityPhase,
                    terminalCause: reason,
                    terminalCauseOwned: canOwnTerminalCause,
                    safetyGenerationBefore: causalityGeneration,
                    safetyGenerationAfter: safetyGeneration,
                    generationAdvanced: advanced,
                    disconnectSequence: tapDisableDisconnectSequence,
                    kernelBefore: causalityKernelBefore,
                    kernelTransition: causalityKernelTransition
                )
            }
#endif
            clearActivePreviewSessionLocked()
            if advanced, var emergency {
                emergency.safetyGeneration = safetyGeneration
                emergency.inputDisconnected = true
                pendingEmergencyPracticeCompletion = emergency
            }
            let settingsCompletions =
                pendingInteractiveSettingsAcquisition?.completions ?? []
            switch runtimeSnapshot.phase {
            case .ready, .previewing:
                let generation = releaseOwnedPresentationLocked()
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (
                    generation,
                    prepareStatusDeliveryLocked(.unavailable(reason)),
                    settingsCompletions
                )
            case .interactiveSettings:
                let generation = releaseOwnedPresentationLocked()
                pendingInteractiveSettingsAcquisition = nil
                interactiveSettingsLease = nil
                interactiveSettingsPriorIntent = nil
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (
                    generation,
                    prepareStatusDeliveryLocked(.unavailable(reason)),
                    settingsCompletions
                )
            case .unavailable:
                // A69: a lost stream while the release warning shows ends
                // its return to Ready and shows at once, with the release
                // pending beside it. A fault already shown stands.
                guard releaseWarningIsShownLocked() else { return nil }
                return (nil, prepareStatusDeliveryLocked(.unavailable(reason)), [])
            case .stopped, .paused, .quitting:
                return nil
            }
        }
        guard let transition else { return false }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
        for completion in transition.settingsCompletions {
            completion(.rejected(.unavailable))
        }
        return true
    }

    @discardableResult
    public func replaceEnvironment(
        _ environment: RuntimeEnvironment,
        explicitRecoveryToken: RuntimeExplicitRecoveryToken? = nil,
        emergencyReleaseCommand: RuntimeEmergencyReleaseCommand? = nil
    ) -> Bool {
        let result: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus?,
            settingsCompletions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ]
        )? = lock.withLock {
            guard runtimeSnapshot.phase != .quitting,
                  runtimeSnapshot.phase != .stopped
            else { return nil }
            guard environmentConfigurationIsValid(environment) else { return nil }
            if let explicitRecoveryToken,
               !permitsExplicitRecoveryLocked(explicitRecoveryToken)
            {
                return nil
            }

            // A valid environment adoption starts a new gesture identity,
            // even when its values/generations match or return to an earlier
            // environment. Partial taps cannot bridge A→B→A adoption.
            if activationGestureEnvironmentEpoch < .max {
                activationGestureEnvironmentEpoch += 1
            } else {
                activationGestureEnvironmentExhausted = true
            }
            if runtimeSnapshot.phase == .interactiveSettings {
                self.environment = environment
                guard let failure = environmentReadinessFailure(
                    for: environment
                ) else {
                    return (nil, nil, [])
                }
                let transition = terminalizeRuntimeLocked(fallback: failure)
                return (
                    transition.generation,
                    transition.delivery,
                    transition.settingsCompletions
                )
            }

            let wasPaused = runtimeSnapshot.phase == .paused
            let wasUnavailable = runtimeSnapshot.phase == .unavailable
            var emergency = emergencyPracticeOwnerLocked(for: emergencyReleaseCommand)
            if let pending = emergency,
               explicitRecoveryToken != nil || pending.pointerActionsRevoked ||
                environment.capability.generation < pending.environment.capability.generation ||
                environment != pending.environment.revokingPointerEffects(
                    capabilityGeneration: environment.capability.generation) {
                emergency = nil
            }
            // A fresh request carries no environment; admission re-checks the
            // current one. Only an idle ready refresh may keep it.
            var freshArm: RuntimePracticeRequest?
            if runtimeSnapshot.phase == .ready, activePracticeSession == nil,
               activePreviewSession == nil, case .fresh(let request) = armedPractice {
                freshArm = request
            }
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            self.environment = environment
            let generation = releaseOwnedPresentationLocked()

            let status: RuntimeStatus
            if wasPaused {
                safetyKernel.setInputAdmissionSuppressed(true)
                runtimeSnapshot = RuntimeSnapshot(phase: .paused)
                if var emergency {
                    emergency.environment = environment
                    emergency.pointerActionsRevoked = true
                    pendingEmergencyPracticeCompletion = emergency
                    _ = completePendingEmergencyPracticeLocked()
                }
                status = .paused
            } else if wasUnavailable,
                      !permitsExplicitRecoveryLocked(explicitRecoveryToken)
            {
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (generation, nil, [])
            } else {
                if wasUnavailable,
                   (environmentReadinessFailure(for: environment) != nil ||
                    !safetyKernel.recoverRuntimeHeartbeatAfterExplicitRestart())
                {
                    runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                    return (generation, nil, [])
                }
                status = transitionToCurrentReadiness(environment)
                if status == .previewReady {
                    safetyKernel.setInputAdmissionSuppressed(false)
                }
            }
            if let freshArm, !wasPaused, !wasUnavailable, status == .previewReady,
               runtimeSnapshot.phase == .ready, !safetyGenerationExhausted,
               environment.capability.previewAvailable {
                // A new identity: an activation observed before this refresh
                // cannot consume the preserved request.
                armedPractice = .fresh(freshArm)
                armedPracticeID = UUID()
                pendingPracticeNotice = nil
            }
            return (
                generation,
                prepareStatusDeliveryLocked(status),
                []
            )
        }
        guard let result else { return false }
        if let generation = result.generation {
            overlayPresenter.hide(generation: generation)
        }
        if let delivery = result.delivery {
            publishStatus(delivery)
        }
        for completion in result.settingsCompletions {
            completion(.rejected(.unavailable))
        }
        return true
    }

    /// Adopts a newer environment without interrupting a preview session.
    ///
    /// The phase check, generation check, environment swap, and idle-policy
    /// installation are one Runtime-authoritative critical section. An
    /// unavailable runtime is rejected without recovery or environment
    /// mutation; the caller retains its pending snapshot for a later explicit
    /// readiness transition. No presentation or status callbacks are
    /// performed here, and callers must commit their own accepted-configuration
    /// state only for `.adopted`.
    public func adoptEnvironmentIfIdle(
        _ environment: RuntimeEnvironment
    ) -> RuntimeEnvironmentAdoptionResult {
        lock.withLock {
            let phase = runtimeSnapshot.phase
            switch phase {
            case .stopped:
                return .rejected(.stopped)
            case .previewing:
                return .rejected(.previewing)
            case .interactiveSettings:
                return .rejected(.interactiveSettings)
            case .quitting:
                return .rejected(.quitting)
            case .ready, .paused:
                break
            case .unavailable:
                return .rejected(.unavailable)
            }

            guard pendingWindowActivation == nil else { return .rejected(.previewing) }
            guard
                let currentEnvironment = self.environment,
                environment.configurationGeneration
                    > currentEnvironment.configurationGeneration
            else {
                return .rejected(.nonAdvancingConfigurationGeneration)
            }

            if phase == .ready || phase == .paused {
                guard
                    environmentConfigurationIsValid(environment),
                    environment.capability.previewAvailable,
                    !environment.displaySnapshot.logicalDisplays.isEmpty
                else {
                    return .rejected(.environmentUnavailable)
                }
            }

            pendingEmergencyPracticeCompletion = nil
            self.environment = environment
            if phase == .ready {
                safetyKernel.installIdlePolicy(
                    idleInputPolicy(for: environment)
                )
            }
            return .adopted(
                configurationGeneration: environment.configurationGeneration,
                phase: phase
            )
        }
    }

    /// This menu preference is independent of the file's configuration
    /// generation. Do not bump or replace the loaded profile to change it.
    public func setDirectFreeModeEnabledIfIdle(_ enabled: Bool) -> Bool {
        lock.withLock {
            guard runtimeSnapshot.phase == .ready, var environment = baseEnvironment,
                  activePreviewSession == nil, pendingWindowActivation == nil,
                  activePracticeSession == nil, armedPractice == nil,
                  dragEffectInFlight == nil, motionEffectInFlight == nil else { return false }
            environment.directFreeModeEnabled = enabled
            let policy = idleInputPolicy(for: environment)
            guard !enabled || policy.freeActivation != nil else { return false }
            if freeShortcutRevision < .max { freeShortcutRevision += 1 }
            baseEnvironment = environment
            safetyKernel.installIdlePolicy(policy)
            return true
        }
    }

    public func setPaused(_ paused: Bool) {
        if paused {
            pause(emergencyReleaseCommand: nil)
            return
        }

        let delivery: PendingRuntimeStatus? = lock.withLock {
            guard runtimeSnapshot.phase == .paused, let environment else {
                return nil
            }
            pendingEmergencyPracticeCompletion = nil
            let status = transitionToCurrentReadiness(environment)
            if status == .previewReady {
                safetyKernel.setInputAdmissionSuppressed(false)
            }
            return prepareStatusDeliveryLocked(status)
        }
        if let delivery {
            publishStatus(delivery)
        }
    }

    /// Whether Redraw Overlay would be admitted now. Pure query: it reserves
    /// nothing and changes no session, presentation or kernel state.
    public var overlayRedrawAvailability: RuntimeOverlayRedrawAvailability {
        lock.withLock { () -> RuntimeOverlayRedrawAvailability in
            switch overlayRedrawAdmissionLocked() {
            case .success(let admission):
                return .available(generation: admission.generation)
            case .failure(let refusal):
                return .unavailable(refusal.reason)
            }
        }
    }

    /// R11 Redraw Overlay. Redisplays the exact immutable frame that is already
    /// visibly presented for the current ordinary preview session. It does not
    /// reserve a generation, rebuild or replay a frame, touch the kernel, or
    /// reuse the visible acknowledgement path, so selection, armed or held
    /// gestures and fresh confirmation requirements are exactly as they were.
    /// The presenter's native mutation runs only inside
    /// `commitOverlayRedraw`, which revalidates the complete admission and
    /// protects the exact presentation claim; completion revalidates again.
    public func requestOverlayRedraw(
        completion: @escaping @Sendable (RuntimeOverlayRedrawResult) -> Void
    ) {
        // Under secure input the labels replace any frame built from names
        // before a redraw is considered at all.
        settleQuickProtection()
        let admission: Result<PendingOverlayRedraw, OverlayRedrawRefusal> = lock.withLock {
            let admission = overlayRedrawAdmissionLocked()
            if case .success(let admitted) = admission { pendingOverlayRedraw = admitted }
            return admission
        }
        let admitted: PendingOverlayRedraw
        switch admission {
        case .success(let value):
            admitted = value
        case .failure(let refusal):
            completion(.unavailable(refusal.reason))
            return
        }
        overlayPresenter.redrawPresentedFrame(
            generation: admitted.generation,
            authorizeCommit: { [weak self] commit in
                self?.commitOverlayRedraw(admitted, commit)
            }
        ) { [weak self] outcome in
            guard let self else {
                completion(.superseded(generation: admitted.generation))
                return
            }
            let result = self.overlayRedrawCompleted(admitted, outcome: outcome)
            // Protection that began after admission refused the commit.
            self.settleQuickProtection()
            completion(result)
        }
    }

    /// A physical button press or an explicit switch to another app is a
    /// handoff, not another targeting instruction. Never disturb drag custody.
    public func relinquishUncommittedTargeting(interruptibleOnly: Bool = false) {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            guard activePracticeSession == nil, dragEffectInFlight == nil else { return nil }
            if interruptibleOnly {
                let quick = activePreviewSession?.quickMode
                guard quick?.continuous == true || quick?.extendsSelection == true ||
                    activePreviewSession?.freeModeMotion?.clickAndExitPress != nil else { return nil }
            }
            if let pending = pendingWindowActivation, pending.token.launchMode != .dialog {
                return preparePreviewCancellationLocked(session: pending.token)
            }
            guard let session = activePreviewSession, session.modal == nil,
                  session.dedicatedDrag == nil, session.dedicatedPhysicalOrigin == nil,
                  session.reviewContinuationPermit == nil,
                  session.freeModeMotion?.drag == nil else { return nil }
            return preparePreviewCancellationLocked(session: session.token)
        }
        if let transition {
            if let generation = transition.generation { overlayPresenter.hide(generation: generation) }
            publishStatus(transition.delivery)
        }
    }

    /// An input event the tap saw but did not route as a key: a pointer
    /// event or a key with no mapping. It is still the next input event for
    /// the secure-input rule, so held names are dropped and a search ends.
    /// It changes nothing else.
    public func inputObservedWithoutRouting() {
        retireGestureOpeningSupersededByInput()
        settleQuickProtection()
    }

    /// Drops protected names and presents the plain labels, outside any key.
    private func settleQuickProtection() {
        let frame: QuickFrameResult? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing, let session = activePreviewSession,
                  dropQuickNamesIfProtectedLocked(session) else { return nil }
            return quickFrameOrFailLocked(session)
        }
        finishQuickFrame(frame)
    }

    private struct OverlayRedrawRefusal: Error {
        let reason: RuntimeOverlayRedrawUnavailableReason
    }

    /// The synchronous native commit boundary. The runtime lock is held for
    /// the presenter's short main-thread mutation so no session transition or
    /// new effect, provider or drag work can be installed meanwhile; the
    /// exact claim is protected by the existing authority so a foreign claim
    /// or release cannot interleave. Nothing here dispatches or waits, and
    /// the mutation never calls back into runtime. Lock order is the existing
    /// runtime lock, then presentation authority.
    private func commitOverlayRedraw(
        _ request: PendingOverlayRedraw,
        _ commit: () -> Bool
    ) -> Bool? {
        lock.withLock { () -> Bool? in
            // A catalog whose names may no longer be used is not redisplayed.
            // The request is refused here and settled on its completion.
            if activePreviewSession?.quickMode?.typing?.namesAreProtected == true { return nil }
            guard pendingOverlayRedraw?.id == request.id,
                  case .success(let current) = overlayRedrawAdmissionLocked(
                    pendingRequestID: request.id),
                  current.session == request.session,
                  current.generation == request.generation,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == request.generation,
                  let committed = presentationGenerationAuthority.performWhileCurrent(
                    reservation, for: presentationProducer, commit)
            else { return nil }
            if committed { pendingOverlayRedraw?.committed = true }
            return committed
        }
    }

    /// Must be called under the runtime lock. `pendingRequestID` exempts that
    /// exact admitted request from the duplicate-request check only.
    private func overlayRedrawAdmissionLocked(
        pendingRequestID: UUID? = nil
    ) -> Result<PendingOverlayRedraw, OverlayRedrawRefusal> {
        func refuse(_ reason: RuntimeOverlayRedrawUnavailableReason)
            -> Result<PendingOverlayRedraw, OverlayRedrawRefusal>
        { .failure(OverlayRedrawRefusal(reason: reason)) }
        guard runtimeSnapshot.phase == .previewing else { return refuse(.noOverlay) }
        // Practice owns its stage and acknowledgement; Dialog owns its own
        // modal visibility confirmation. Neither is an ordinary grid frame.
        guard activePracticeSession == nil,
              pendingEmergencyPracticeCompletion == nil
        else { return refuse(.unsupportedOwner) }
        guard let session = activePreviewSession else { return refuse(.noOverlay) }
        guard session.modal == nil,
              pendingWindowActivation?.token.launchMode != .dialog
        else { return refuse(.unsupportedOwner) }
        guard let generation = runtimeSnapshot.activePresentationGeneration,
              let reservation = ownedPresentationReservation,
              reservation.generation == generation,
              presentationGenerationAuthority.isCurrent(
                reservation, for: presentationProducer)
        else { return refuse(.noOverlay) }
        guard runtimeSnapshot.visiblyPresentedGeneration == generation,
              pendingWindowActivation == nil
        else { return refuse(.awaitingVisibility) }
        guard session.hasCurrentGridAuthority else { return refuse(.contextChanged) }
        let dedicatedStepPending: Bool = switch session.dedicatedDrag?.phase {
        case .movingSource, .pickingUp, .movingDestination, .dropping: true
        default: false
        }
        let guidancePending: Bool = switch session.guidance?.phase {
        case .searching, .confirming: true
        default: false
        }
        // A Free-mode drag, at any stage, keeps advisory review feedback that
        // a redisplay would have to revalidate; it is refused instead.
        guard session.pendingPointerEffect == nil,
              dragEffectInFlight == nil,
              motionEffectInFlight == nil,
              motionProviderInFlight == nil,
              session.freeModeMotion?.drag == nil,
              reviewDragPreparation == nil
                || reviewDragPreparation?.currentPhase == .revoked,
              !dedicatedStepPending,
              !guidancePending,
              session.smartCell == nil,
              session.quickMode?.confirmationNonce == nil
        else { return refuse(.actionInFlight) }
        if let pending = pendingOverlayRedraw,
           pending.id != pendingRequestID,
           pending.session == session.token,
           pending.generation == generation {
            return refuse(.redrawInFlight)
        }
        return .success(PendingOverlayRedraw(
            id: UUID(), session: session.token, generation: generation))
    }

    /// Joins the presenter outcome with the same request and the complete
    /// current admission. Success additionally requires that the guarded
    /// commit actually ran. It changes nothing else.
    private func overlayRedrawCompleted(
        _ request: PendingOverlayRedraw,
        outcome: OverlayRedrawOutcome
    ) -> RuntimeOverlayRedrawResult {
        lock.withLock { () -> RuntimeOverlayRedrawResult in
            guard let slot = pendingOverlayRedraw, slot.id == request.id else {
                return .superseded(generation: request.generation)
            }
            pendingOverlayRedraw = nil
            guard outcome.generation == request.generation else {
                return .superseded(generation: request.generation)
            }
            switch overlayRedrawAdmissionLocked(pendingRequestID: request.id) {
            case .failure(let refusal):
                // Work begun after admission makes the request non-success.
                return refusal.reason == .actionInFlight
                    ? .unavailable(.actionInFlight)
                    : .superseded(generation: request.generation)
            case .success(let current):
                guard current.session == request.session,
                      current.generation == request.generation
                else { return .superseded(generation: request.generation) }
            }
            switch outcome {
            case .redrawn:
                return slot.committed
                    ? .redrawn(generation: request.generation)
                    : .superseded(generation: request.generation)
            case .superseded: return .superseded(generation: request.generation)
            case .unavailable: return .unavailable(.presenterUnavailable)
            }
        }
    }

    /// The app's actual Emergency Release & Pause command. It performs the
    /// same pause and never preserves a Practice checkpoint. It is the only
    /// route that completes an Emergency Release lesson, and only when it
    /// interrupts that lesson's exact, visibly acknowledged Guided stage.
    /// The app's own fail-open, input-tap stop and Pointer Actions revocation
    /// follow unchanged; nothing here restores them.
    @discardableResult
    public func emergencyReleaseAndPause() -> RuntimeEmergencyReleaseCommand {
        let command = RuntimeEmergencyReleaseCommand()
        pause(emergencyReleaseCommand: command)
        return command
    }

    private func pause(emergencyReleaseCommand: RuntimeEmergencyReleaseCommand?) {
        let emergencyRelease = emergencyReleaseCommand != nil
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus,
            settingsCompletions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ],
            emergency: RuntimeEmergencyReleaseCommand?
        )? = lock.withLock {
            pendingEmergencyPracticeCompletion = nil
            // A68, A69: a Pause while the release warning shows withdraws
            // its automatic return to Ready and shows at once, with the
            // release pending beside it; only an explicit Resume leaves it.
            if releaseWarningIsShownLocked() {
                _ = advanceSafetyGenerationLocked()
                let stalled = safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
                safetyKernel.forceFailOpen()
                runtimeSnapshot = RuntimeSnapshot(phase: stalled ? .unavailable : .paused)
                return (nil, prepareStatusDeliveryLocked(
                    stalled ? .unavailable(.runtimeHeartbeatStalled) : .paused), [], nil)
            }
            guard
                runtimeSnapshot.phase == .ready ||
                    runtimeSnapshot.phase == .previewing ||
                    runtimeSnapshot.phase == .interactiveSettings
            else {
                return nil
            }
            if runtimeSnapshot.phase == .interactiveSettings {
                let transition = terminalizeRuntimeLocked(
                    fallback: .tapFailure
                )
                runtimeSnapshot = RuntimeSnapshot(phase: .paused)
                return (
                    transition.generation,
                    prepareStatusDeliveryLocked(.paused),
                    transition.settingsCompletions,
                    nil
                )
            }
            // Observed against the current owner and generations, before
            // this pause advances them.
            let emergencyCompletion = emergencyRelease
                ? emergencyPracticeCompletionLocked() : nil
            _ = advanceSafetyGenerationLocked()
            let heartbeatOwnsTerminalCause =
                safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
            var practiceToPause: RuntimePausedPractice?
            if !emergencyRelease, let session = activePracticeSession,
               session.visiblyAcknowledged,
               var engine = session.engine {
                let transition = engine.pause(stamp: session.target.stamp,
                                              now: nudgeNowNanoseconds())
                if transition.disposition == .accepted,
                   case .paused = engine.snapshot.phase {
                    practiceToPause = RuntimePausedPractice(
                        request: session.request, engine: engine,
                        target: session.target, environment: session.environment,
                        stageGeneration: session.stageGeneration)
                }
            }
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            if !heartbeatOwnsTerminalCause {
                pausedPractice = practiceToPause
            }
            let generation = releaseOwnedPresentationLocked()
            if heartbeatOwnsTerminalCause {
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (
                    generation,
                    prepareStatusDeliveryLocked(
                        .unavailable(.runtimeHeartbeatStalled)
                    ),
                    [],
                    nil
                )
            }
            runtimeSnapshot = RuntimeSnapshot(phase: .paused)
            var emergency: RuntimeEmergencyReleaseCommand?
            if let emergencyCompletion, let generation, let environment,
               let emergencyReleaseCommand, !safetyGenerationExhausted {
                pendingEmergencyPracticeCompletion = PendingEmergencyPracticeCompletion(
                    command: emergencyReleaseCommand, completion: emergencyCompletion,
                    hideGeneration: generation, environment: environment,
                    safetyGeneration: safetyGeneration)
                emergency = emergencyReleaseCommand
            }
            return (
                generation,
                prepareStatusDeliveryLocked(.paused),
                [],
                emergency
            )
        }
        guard let transition else { return }
        if let generation = transition.generation {
            if let emergency = transition.emergency {
                overlayPresenter.hide(generation: generation) { [weak self] outcome in
                    self?.publishEmergencyPracticeCompletionAfterHide(
                        command: emergency, outcome: outcome)
                }
            } else {
                overlayPresenter.hide(generation: generation)
            }
        }
        publishStatus(transition.delivery)
        for completion in transition.settingsCompletions {
            completion(.rejected(.unavailable))
        }
    }

    /// The Emergency Release command observed against the exact, visibly
    /// acknowledged Guided Emergency stage it interrupts. An unseen or stale
    /// frame, another owner or generation, another lesson, or Challenge
    /// yields nothing; the command's real cleanup proceeds regardless.
    private func emergencyPracticeCompletionLocked() -> RuntimePracticeCompletion? {
        guard let session = activePracticeSession,
              session.request.lessonID == .emergencyRelease,
              session.request.mode == .guided,
              case .emergencyRelease = session.target.expectation,
              session.hasBeenVisible, session.visiblyAcknowledged,
              session.safetyGeneration == safetyGeneration,
              environment == session.environment,
              !safetyKernel.runtimeHeartbeatWatchdogIsTripped(),
              runtimeSnapshot.phase == .previewing,
              ownedPresentationReservation == session.reservation,
              runtimeSnapshot.activePresentationGeneration == session.reservation.generation,
              runtimeSnapshot.visiblyPresentedGeneration == session.reservation.generation,
              presentationGenerationAuthority.isCurrent(
                session.reservation, for: presentationProducer),
              var engine = session.engine,
              engine.confirmEmergencyRelease(
                stamp: session.target.stamp).disposition == .accepted,
              case .terminal(.completed) = engine.snapshot.phase,
              let completion = completedPractice(
                session: session, snapshot: engine.snapshot)
        else { return nil }
        session.engine = engine
        return completion
    }

    private func emergencyPracticeOwnerLocked(
        for command: RuntimeEmergencyReleaseCommand?
    ) -> PendingEmergencyPracticeCompletion? {
        guard let command, let pending = pendingEmergencyPracticeCompletion,
              pending.command == command,
              pending.safetyGeneration == safetyGeneration, !safetyGenerationExhausted,
              pending.environment == environment,
              runtimeSnapshot.phase == .paused,
              !safetyKernel.runtimeHeartbeatWatchdogIsTripped()
        else { return nil }
        return pending
    }

    /// Both callbacks may arrive first, but neither alone proves completion.
    /// The owner must still be paused in the same lifecycle, with output off.
    private func completePendingEmergencyPracticeLocked() -> Bool {
        guard let pending = emergencyPracticeOwnerLocked(
            for: pendingEmergencyPracticeCompletion?.command),
              pending.hideConfirmed, pending.pointerActionsRevoked,
              !pending.environment.capability.pointerEffects
        else { return false }
        pendingEmergencyPracticeCompletion = nil
        lastPracticeCompletion = pending.completion
        return true
    }

    private func publishEmergencyPracticeCompletionAfterHide(
        command: RuntimeEmergencyReleaseCommand, outcome: OverlayHideOutcome
    ) {
        let delivery: PendingRuntimeStatus? = lock.withLock {
            guard pendingEmergencyPracticeCompletion?.command == command else { return nil }
            guard var pending = emergencyPracticeOwnerLocked(for: command),
                  case .hidden(let hidden) = outcome, hidden == pending.hideGeneration
            else {
                pendingEmergencyPracticeCompletion = nil
                return nil
            }
            pending.hideConfirmed = true
            pendingEmergencyPracticeCompletion = pending
            return completePendingEmergencyPracticeLocked()
                ? prepareStatusDeliveryLocked(.paused) : nil
        }
        if let delivery { publishStatus(delivery) }
    }

    public func prepareForTermination(
        completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void
    ) {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus,
            settingsCompletions: [
                @Sendable (RuntimeInteractiveSettingsLeaseResult) -> Void
            ]
        )? = lock.withLock {
            safetyKernel.forceFailOpen()
            _ = advanceSafetyGenerationLocked()
            guard runtimeSnapshot.phase != .quitting else { return nil }
            clearActivePreviewSessionLocked()
            let generation = releaseOwnedPresentationLocked()
            let settingsCompletions =
                pendingInteractiveSettingsAcquisition?.completions ?? []
            pendingInteractiveSettingsAcquisition = nil
            interactiveSettingsLease = nil
            interactiveSettingsPriorIntent = nil
            runtimeSnapshot = RuntimeSnapshot(phase: .quitting)
            return (
                generation,
                prepareStatusDeliveryLocked(.quitting),
                settingsCompletions
            )
        }
        if let transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            for completion in transition.settingsCompletions {
                completion(.rejected(.quitting))
            }
        }
        safetyKernel.prepareForShutdown(completion: completion)
    }

    private func beginWindowActivation(_ token: ProvisionalSessionToken, requestedRouting: InputRouting,
                                       purpose: WindowActivationPurpose = .ordinary,
                                       quickCommand: (context: RuntimeQuickApplicationCommandContext,
                                                      application: RuntimeApplicationIdentity)? = nil) -> InputRouting {
        let work: PendingWindowActivation? = lock.withLock {
            guard requestedRouting == .consume, runtimeSnapshot.phase == .ready,
                  quickCommand.map({ token.launchMode == .quick && quickModeApplicationCommandContextLocked() == $0.context }) ?? true,
                  let environment, environment.capability.previewAvailable,
                  token.policyGeneration == environment.configurationGeneration,
                  activeWindowProvider != nil,
                  (token.launchMode != .quick || quickModeProvider != nil),
                  (token.launchMode != .dialog || (modalProvider != nil && environment.modalConfiguration != nil)),
                  let focusedContainerScope = purpose.queryScope(for: token),
                  safetyKernel.commitProvisionalActivationConsumption(token) else { return nil }
            pendingWindowActivation?.cancel()
            let work = PendingWindowActivation(token: token, environment: environment,
                                               focusedContainerScope: focusedContainerScope,
                                               quickCommandContext: quickCommand?.context)
            pendingWindowActivation = work
            return work
        }
        guard let work, let provider = activeWindowProvider else {
            safetyKernel.forceFailOpen(); return .passThrough
        }
        // Kernel expiry remains authoritative, on the kernel's own clock (A66):
        // the cleanup runs at the token's expiry, which for a gesture is its
        // own deadline. Acquisition can never extend admission.
        let now = safetyKernel.activationClockNanoseconds()
        let delay = min(500_000_000, token.expiresAtNanoseconds > now ? token.expiresAtNanoseconds - now : 0)
        work.install(freeModeAutoOffDeadlineScheduler.scheduleCancellable(afterNanoseconds: delay) { [weak self, weak work] in
            guard let work else { return }
            self?.failWindowActivation(work, reason: .unavailable)
        })
        let invalidated: @Sendable () -> Void = { [weak self, weak work] in
            guard let work else { return }
            self?.invalidateWindowActivation(work)
        }
        let completion: @Sendable (RuntimeWindowAcquisition) -> Void = { [weak self, weak work] result in
            guard let work, let self else {
                if case .available(let authority) = result { authority.cancel() }
                return
            }
            self.completeWindowActivation(work, result: result)
        }
        // A menu command's expectation can only narrow acquisition; providers
        // without support refuse rather than acquire an unconstrained window.
        let cancellation = quickCommand.map {
            provider.acquire(in: work.environment.displaySnapshot, expecting: $0.application,
                             invalidated: invalidated, completion: completion)
        } ?? provider.acquire(in: work.environment.displaySnapshot, scope: work.focusedContainerScope,
                              invalidated: invalidated, completion: completion)
        work.install(cancellation)
        return .consume
    }

    private func completeWindowActivation(_ work: PendingWindowActivation, result: RuntimeWindowAcquisition) {
        let (current, commandCurrent) = lock.withLock {
            (pendingWindowActivation === work && work.isCurrent && runtimeSnapshot.phase == .ready
                && baseEnvironment == work.environment,
             // A late command result after any focus, Pause/Resume or
             // environment revision cannot present.
             work.quickCommandContext.map { quickModeApplicationCommandRevisionLocked() == $0 } ?? true)
        }
        guard current, commandCurrent else {
            if case .available(let authority) = result { authority.cancel() }
            if current { failWindowActivation(work, reason: .changed) }
            return
        }
        switch result {
        case .unavailable(let reason): failWindowActivation(work, reason: reason)
        case .available(let authority):
            guard authority.isCurrent else { authority.cancel(); failWindowActivation(work, reason: .changed); return }
            switch authority.geometryAuthority.resolve(in: work.environment.displaySnapshot, pointerLocation: nil) {
            case .rejected(let reason):
                authority.cancel()
                failWindowActivation(work, reason: reason == .multipleDisplayRegionsUnsupported ? .spanningDisplays : .unavailable)
            case .resolved(let geometry):
                guard geometry.scope == .activeWindow else {
                    authority.cancel(); failWindowActivation(work, reason: .unsupported); return
                }
                if admitPreviewSession(work.token, pointerLocation: nil, requestedRouting: .consume,
                                       windowAuthority: authority, windowWork: work) != .consume {
                    authority.cancel()
                }
            }
        }
    }

    private func failWindowActivation(_ work: PendingWindowActivation, reason: RuntimeWindowFailure) {
        let delivery: PendingRuntimeStatus? = lock.withLock {
            guard pendingWindowActivation === work else { return nil }
            // A89: an opening that yielded to later input did not fail.
            guard !retireYieldedWindowActivationLocked(work) else { return nil }
            work.cancel(); pendingWindowActivation = nil
            safetyKernel.forceFailOpen()
            return prepareStatusDeliveryLocked(.unavailable(.activeWindow(reason)))
        }
        if let delivery { publishStatus(delivery) }
    }

    private func invalidateWindowActivation(_ work: PendingWindowActivation) {
        let transition: (UInt64?, PendingRuntimeStatus)? = lock.withLock {
            guard pendingWindowActivation === work || activePreviewSession?.windowWork === work else { return nil }
            // A89: an opening that yielded to later input did not fail.
            guard !retireYieldedWindowActivationLocked(work) else { return nil }
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            let generation = releaseOwnedPresentationLocked()
            runtimeSnapshot = RuntimeSnapshot(phase: .ready)
            return (generation, prepareStatusDeliveryLocked(.unavailable(.activeWindow(.changed))))
        }
        if let transition {
            if let generation = transition.0 { overlayPresenter.hide(generation: generation) }
            publishStatus(transition.1)
        }
    }

    /// A89. A gesture's opening that still waits for the front window yields
    /// to any input its listener received after the release; the kernel
    /// decides that (`gestureSessionYieldedToLaterInput`), from the same
    /// reading every gesture decision makes. Such an opening is retired here
    /// without a fault: the phase never left Ready, so the status stays as it
    /// was, and the input goes on to its own routing. False when `work` is
    /// not pending or did not yield, so its failure is real. Chord and menu
    /// openings have no release and never yield.
    private func retireYieldedWindowActivationLocked(_ work: PendingWindowActivation) -> Bool {
        guard pendingWindowActivation === work,
              safetyKernel.gestureSessionYieldedToLaterInput(work.token) else { return false }
        work.cancel()
        pendingWindowActivation = nil
        return true
    }

    /// A89. Every input reaching the runtime from the listener (a routed key,
    /// a key with no mapping, a pointer button or scroll, a modifier change)
    /// was numbered there first, so a gesture opening still waiting (for its
    /// window, or between its minting and its acquisition) yields to it at
    /// once: the old lookup is cancelled, and a fresh tap is no longer held
    /// back until that lookup returns. Runs before the input's own routing.
    private func retireGestureOpeningSupersededByInput() {
        lock.withLock {
            if let pending = pendingWindowActivation {
                _ = retireYieldedWindowActivationLocked(pending)
            } else {
                _ = safetyKernel.retireSupersededGestureSession()
            }
        }
    }

    /// The actual run position: the target's own ordinal, the lesson's fixed
    /// count for this mode, and the scoring engine's recorded attempts.
    private func practiceStageProgress(
        for target: PracticeTarget, in session: RuntimePracticeSession
    ) -> PracticeStageProgress? {
        guard let lesson = PracticeLesson.descriptor(for: session.request.lessonID)
        else { return nil }
        switch target.expectation {
        case .target, .freeMovementTarget, .scrollTarget, .dragDrop,
             .modalConfirm: break
        default: return nil
        }
        let count = session.request.mode == .guided
            ? lesson.guidedTargetCount : (lesson.challengeTargetCount ?? 0)
        let score = (session.engine ?? session.pausedEngine)?.snapshot.score
            ?? PracticeScoreSnapshot()
        return PracticeStageProgress(
            mode: session.request.mode, targetNumber: target.correctOrdinal + 1,
            targetCount: count, correctCount: score.correctCount,
            resolvedAttemptCount: score.resolvedAttemptCount)
    }

    /// First Target and Basic Targeting teach the three grid keys only.
    private static func practiceTeachesThreeGridKeys(_ lessonID: PracticeLessonID) -> Bool {
        lessonID == .firstSimulatedTarget || lessonID == .basicTargeting
    }

    private static func practiceTeachesFreeMode(_ lessonID: PracticeLessonID) -> Bool {
        lessonID == .freeMovement || lessonID == .scroll
    }

    /// The existing Practice containment policy passes function keys through.
    private static let practiceUncontainedConfirmationKeys = Set(
        (1...12).map { "F\($0)" })

    private func practiceMovementConfiguration(
        for environment: RuntimeEnvironment
    ) -> RuntimeFreeModeMotionConfiguration? {
        if let snapshot = environment.freeModeConfiguration {
            return snapshot.configuration
        }
        return freeModeMotionConfiguration
    }

    private func practiceScrollConfiguration(
        for environment: RuntimeEnvironment
    ) -> RuntimeFreeModeScrollConfiguration? {
        guard let motion = practiceMovementConfiguration(for: environment),
              let scroll = motion.scrollConfiguration
        else { return nil }
        // PracticeScroll consumes only the line step to move its local
        // viewport. A personal held-scroll capability never posts or ticks
        // pixels in this semantic-only lesson.
        return scroll
    }

    /// The keys the guided hint names come from the session's own accepted
    /// snapshot, the same result routing installs. Only the explicit
    /// absent-snapshot injection uses the packaged map; a snapshot of another
    /// generation, without bindings or conflicting with the session's actions
    /// refuses the frame instead of naming default keys.
    private func practiceFreeModeKeys(
        for environment: RuntimeEnvironment
    ) -> FreeModeKeyBindings? {
        guard let snapshot = environment.freeModeConfiguration else {
            return .macOSDefault
        }
        guard snapshot.configurationGeneration == environment.configurationGeneration,
              let bindings = snapshot.keyBindings,
              bindings.isCompatible(with: environment.inOverlayActions)
        else { return nil }
        return bindings
    }

    private func practiceFrame(
        for target: PracticeTarget, in session: RuntimePracticeSession,
        presentationGeneration: UInt64
    ) -> PracticeStageFrame? {
        guard let display = session.displaySnapshot.selectedDisplay,
              let displayTarget = session.displaySnapshot.selectedTarget,
              let freeModeKeys = practiceFreeModeKeys(for: session.environment)
        else {
            return nil
        }
        let context = PracticeStageFrameContext(
            lessonID: session.request.lessonID,
            expectedAttemptStamp: target.stamp,
            presentationGeneration: presentationGeneration,
            actionBindings: session.environment.inOverlayActions,
            modalConfirmationKey: session.request.lessonID == .modalPreviewConfirm
                ? session.environment.modalConfiguration?.policy.confirmationKey : nil,
            nudgeStepLogicalUnits: session.environment.nudgeConfiguration?.nudgeStepLogicalUnits
                ?? nudgeConfiguration.nudgeStepLogicalUnits,
            freeModeKeys: freeModeKeys,
            configurationGeneration: session.environment.configurationGeneration,
            capabilityGeneration: session.environment.capability.generation,
            geometryGeneration: session.environment.overlayGeometryAuthority.generation,
            themeGeneration: session.environment.theme.generation,
            displayTarget: displayTarget, display: display,
            layout: session.request.layout
        )
        guard case .success(let frame) = PracticeStageFrameFactory.make(
            context: context, displaySnapshot: session.displaySnapshot,
            target: target, interaction: session.interaction.snapshot,
            feedback: session.feedback, theme: session.environment.theme,
            progress: practiceStageProgress(for: target, in: session),
            notice: session.notice,
            freeMovement: session.freeMovement?.frame,
            scroll: session.scroll?.frame,
            drag: session.drag?.frame,
            continuousStep: session.continuousStep,
            modalPreview: session.modalPreview?.frame,
            pauseResuming: session.request.lessonID == .pause &&
                session.pausedEngine != nil
        ) else { return nil }
        return frame
    }

    private func admitPracticeSession(
        _ token: ProvisionalSessionToken,
        pointerLocation: DesktopPoint?, requestedRouting: InputRouting,
        observedArmedPracticeID: UUID
    ) -> InputRouting {
        guard token.activationScope == .pointerSelectedDisplay,
              token.launchMode == .grid else {
            // Only the display shortcut opens a lesson. The waiting lesson is
            // kept, nothing is presented and the kernel fails open as before.
            let delivery: PendingRuntimeStatus? = lock.withLock {
                guard runtimeSnapshot.phase == .ready,
                      armedPracticeID == observedArmedPracticeID,
                      armedPractice != nil else { return nil }
                pendingPracticeNotice = .waitingForDisplayShortcut
                return prepareStatusDeliveryLocked(.previewReady)
            }
            safetyKernel.forceFailOpen()
            if let delivery { publishStatus(delivery) }
            return .passThrough
        }
        let frame: PracticeStageFrame? = lock.withLock {
            guard requestedRouting == .consume,
                  runtimeSnapshot.phase == .ready,
                  armedPracticeID == observedArmedPracticeID,
                  let armedPractice,
                  let environment,
                  environment.capability.previewAvailable,
                  token.policyGeneration == environment.configurationGeneration,
                  token.activationScope == .pointerSelectedDisplay,
                  let selected = environment.displaySnapshot.selectingDisplay(at: pointerLocation),
                  selected.selectedTarget != nil,
                  let reservation = presentationGenerationAuthority.reservePresentation()
            else { return nil }
            let request: RuntimePracticeRequest
            let lessonGeneration: UInt64
            let stageGeneration: UInt64
            let targetGeneration: UInt64
            let pausedEngine: PracticeEngine?
            let pausedStamp: PracticeAttemptStamp?
            switch armedPractice {
            case .fresh(let fresh):
                guard nextPracticeLessonGeneration < .max,
                      nextPracticeStageGeneration < .max else { return nil }
                request = fresh
                lessonGeneration = nextPracticeLessonGeneration + 1
                stageGeneration = nextPracticeStageGeneration + 1
                targetGeneration = 1
                pausedEngine = nil
                pausedStamp = nil
            case .resuming(let paused):
                guard paused.environment == environment,
                      paused.target.stamp.displayGeneration == selected.generation,
                      paused.target.stamp.desktopContextGeneration == selected.desktopContextGeneration,
                      paused.target.stamp.targetGeneration < .max else { return nil }
                request = paused.request
                lessonGeneration = paused.target.stamp.lessonGeneration
                stageGeneration = paused.stageGeneration
                targetGeneration = paused.target.stamp.targetGeneration + 1
                pausedEngine = paused.engine
                pausedStamp = paused.target.stamp
            }
            let stamp = PracticeAttemptStamp(
                lessonGeneration: lessonGeneration,
                stageGeneration: stageGeneration,
                displayGeneration: selected.generation,
                desktopContextGeneration: selected.desktopContextGeneration,
                targetGeneration: targetGeneration,
                presentationGeneration: reservation.generation
            )
            let ordinal = pausedEngine.flatMap { engine -> Int? in
                if case .paused(let target, _) = engine.snapshot.phase {
                    return target.correctOrdinal
                }
                return nil
            } ?? 0
            guard let target = PracticeTargetGenerator.make(
                lessonID: request.lessonID, correctOrdinal: ordinal,
                seed: request.seed, layout: request.layout, stamp: stamp
            ) else { return nil }
            if request.lessonID == .nudge {
                guard let display = selected.selectedDisplay else { return nil }
                let step = environment.nudgeConfiguration?.nudgeStepLogicalUnits
                    ?? nudgeConfiguration.nudgeStepLogicalUnits
                let count = request.mode == .challenge
                    ? PracticeLesson.descriptor(for: .nudge)?.challengeTargetCount ?? 0
                    : PracticeLesson.descriptor(for: .nudge)?.guidedTargetCount ?? 0
                guard count > 0, (0..<count).allSatisfy({ ordinal in
                    guard let candidate = PracticeTargetGenerator.make(
                        lessonID: .nudge, correctOrdinal: ordinal,
                        seed: request.seed, layout: request.layout, stamp: stamp),
                        case .target(let region, .nudge?, _) = candidate.expectation
                    else { return false }
                    return PracticeNudgeRoute.find(
                        to: region, display: display,
                        stepLogicalUnits: step) != nil
                }) else { return nil }
            }
            guard let keyMatrix = environment.gridKeyMatrix else { return nil }
            let interaction = InteractionEngine(
                nudgeConfiguration: environment.nudgeConfiguration ?? nudgeConfiguration,
                decisionMode: .semanticOnly,
                actionBindings: environment.inOverlayActions,
                allowsSimulatedContinuousTargets: request.lessonID == .continuous,
                keyMatrix: keyMatrix
            )
            let session = RuntimePracticeSession(
                token: token, safetyGeneration: safetyGeneration,
                environment: environment, displaySnapshot: selected,
                request: request, stageGeneration: stageGeneration,
                reservation: reservation, target: target,
                interaction: interaction, pausedEngine: pausedEngine,
                pausedStamp: pausedStamp
            )
            if request.lessonID == .modalPreviewConfirm {
                guard let key = environment.modalConfiguration?.policy.confirmationKey,
                      let modal = PracticeModalPreview(
                        target: target, confirmationKey: key,
                        presentationGeneration: reservation.generation,
                        confirmationKeyHeld: modalHeldKeys.contains(key),
                        alphabet: keyMatrix.hintAlphabet)
                else { return nil }
                session.modalPreview = modal
            }
            if request.lessonID == .continuous {
                session.continuousStep = .activate
            }
            if case .freeMovementTarget(let region) = target.expectation {
                guard let display = selected.selectedDisplay,
                      let configuration = practiceMovementConfiguration(for: environment),
                      let movement = PracticeFreeMovement(
                        target: region, safeRegion: request.layout.safeRegion,
                        fieldWidth: display.screenFrame.width - 2 * OverlayGeometry.fieldInset,
                        fieldHeight: display.screenFrame.height - 2 * OverlayGeometry.fieldInset,
                        policy: configuration.policy)
                else { return nil }
                session.freeMovement = movement
            }
            if case .scrollTarget(let goal) = target.expectation {
                guard let configuration = practiceScrollConfiguration(for: environment),
                      let scroll = PracticeScroll(
                        goal: goal, viewport: request.layout.safeRegion,
                        lineStep: configuration.lineStep)
                else { return nil }
                session.scroll = scroll
            }
            if case .dragDrop(let goal) = target.expectation {
                guard let control = environment.inOverlayActions.dragControl,
                      let drag = PracticeDrag(goal: goal, gesture: control.gesture)
                else { return nil }
                session.drag = drag
            }
            guard let frame = practiceFrame(
                for: target, in: session,
                presentationGeneration: reservation.generation),
                  safetyKernel.acceptProvisionalSession(token),
                  presentationGenerationAuthority.claim(
                    reservation, for: presentationProducer)
            else { return nil }
            if pausedEngine == nil {
                nextPracticeLessonGeneration = lessonGeneration
                nextPracticeStageGeneration = stageGeneration
            }
            self.armedPractice = nil
            self.armedPracticeID = nil
            activePracticeSession = session
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: reservation.generation)
            return frame
        }
        guard let frame else {
            let delivery: PendingRuntimeStatus? = lock.withLock {
                guard armedPracticeID == observedArmedPracticeID else { return nil }
                armedPractice = nil
                armedPracticeID = nil
                pendingPracticeNotice = .startFailed
                return runtimeSnapshot.phase == .ready
                    ? prepareStatusDeliveryLocked(.previewReady) : nil
            }
            safetyKernel.forceFailOpen()
            if let delivery { publishStatus(delivery) }
            return .passThrough
        }
        overlayPresenter.presentPractice(frame) { [weak self] outcome in
            self?.practicePresentationCompleted(outcome)
        }
        return .consume
    }

    private func practicePresentationCompleted(_ outcome: OverlayPresentationOutcome) {
        var completedOnResume: (RuntimePracticeCompletion, UUID)?
        var replay: [PracticeInputEffects] = []
        var movementToSchedule: RuntimePracticeSession?
        var modalRedraw: (
            frame: PracticeStageFrame,
            ownershipLoss: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss
        )?
        let transition: (generation: UInt64?, delivery: PendingRuntimeStatus)? = lock.withLock {
            guard let session = activePracticeSession,
                  !session.visiblyAcknowledged,
                  session.reservation.generation == outcome.generation,
                  runtimeSnapshot.activePresentationGeneration == outcome.generation,
                  ownedPresentationReservation == session.reservation
            else { return nil }
            guard case .presented = outcome,
                  session.safetyGeneration == safetyGeneration,
                  environment == session.environment,
                  !safetyKernel.runtimeHeartbeatWatchdogIsTripped(),
                  presentationGenerationAuthority.isCurrent(
                    session.reservation, for: presentationProducer)
            else {
                if !session.hasBeenVisible { pendingPracticeNotice = .startFailed }
                return endPracticeLocked()
            }
            if var pendingEngine = session.engine {
                switch session.presentationPurpose {
                case .target:
                    let transition = pendingEngine.supplyTarget(session.target)
                    guard transition.disposition == .accepted else { return endPracticeLocked() }
                    session.engine = pendingEngine
                case .redraw:
                    guard case .active(let activeTarget) = pendingEngine.snapshot.phase,
                          activeTarget == session.target
                    else { return endPracticeLocked() }
                }
            } else if var pausedEngine = session.pausedEngine,
               let pausedStamp = session.pausedStamp {
                let transition = pausedEngine.resume(
                    pausedStamp: pausedStamp,
                    refreshedTarget: session.target,
                    now: nudgeNowNanoseconds())
                guard transition.disposition == .accepted else { return endPracticeLocked() }
                session.engine = pausedEngine
                session.pausedEngine = nil
                session.pausedStamp = nil
                if session.request.lessonID == .pause {
                    let confirmed = pausedEngine.confirmVisiblePauseResume(
                        stamp: session.target.stamp)
                    guard confirmed.disposition == .accepted else {
                        return endPracticeLocked()
                    }
                    session.engine = pausedEngine
                }
                if case .terminal(.completed) = pausedEngine.snapshot.phase {
                    guard let completion = completedPractice(
                        session: session, snapshot: pausedEngine.snapshot)
                    else { return endPracticeLocked() }
                    let retired = endPracticeLocked()
                    let id = UUID()
                    pendingPracticeCompletion = id
                    completedOnResume = (completion, id)
                    return retired
                }
            } else {
                guard let engine = PracticeEngine(
                    lessonID: session.request.lessonID,
                    mode: session.request.mode,
                    progress: session.request.progress,
                    modalLessonAvailable: session.request.modalLessonAvailable,
                    seed: session.request.seed,
                    layout: session.request.layout,
                    firstTarget: session.target,
                    scoringVersion: session.request.scoringVersion,
                    startedAt: nudgeNowNanoseconds())
                else { return endPracticeLocked() }
                session.engine = engine
            }
            if !session.hasBeenVisible {
                // The opaque stage owns input only once the kernel contains
                // plain stray keys for this exact session; otherwise it must
                // not become playable over the obscured app.
                guard safetyKernel.setPracticeInputContainment(for: session.token) else {
                    pendingPracticeNotice = .startFailed
                    return endPracticeLocked()
                }
                session.hasBeenVisible = true
            }
            session.visiblyAcknowledged = true
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: outcome.generation,
                visiblyPresentedGeneration: outcome.generation)
            if var modal = session.modalPreview {
                guard let receipt = modal.frame,
                      receipt.presentationGeneration == outcome.generation,
                      modal.acknowledge(receipt, visible: true)
                else { return endPracticeLocked() }
                session.modalPreview = modal
                if receipt.phase == .proposalPending {
                    let delivery = prepareStatusDeliveryLocked(.previewActive)
                    guard let replacement = practiceRedrawLocked(
                        session, modalArmedCue: true)
                    else { return endPracticeLocked() }
                    modalRedraw = replacement
                    return (nil, delivery)
                }
            }
            if let deferred = session.deferredRelease {
                session.deferredRelease = nil
                let delivery = prepareStatusDeliveryLocked(.previewActive)
                if session.presentationPurpose == .redraw,
                   deferred.reservation == session.reservation,
                   deferred.stamp == session.target.stamp {
                    // The exact release, admitted by its own reservation's
                    // real visible acknowledgement in the same critical
                    // section, so no later input can be ordered before it.
                    replay.append(practiceInputLocked(
                        deferred.decision, event: deferred.event,
                        admission: PracticeInputAdmission(
                            session: session, stamp: deferred.stamp,
                            reservation: deferred.reservation, wasVisible: true),
                        now: nudgeNowNanoseconds()))
                }
                return (nil, delivery)
            }
            let delivery = prepareStatusDeliveryLocked(.previewActive)
            if let settlement = session.freeMovementSettlement ?? session.scrollSettlement
                ?? session.dragSettlement {
                session.freeMovementSettlement = nil
                session.scrollSettlement = nil
                session.dragSettlement = nil
                replay.append(practiceInputLocked(
                    settlement.decision, event: settlement.event,
                    admission: PracticeInputAdmission(
                        session: session, stamp: settlement.stamp,
                        reservation: settlement.reservation, wasVisible: true),
                    now: nudgeNowNanoseconds()))
            } else if !session.deferredMovementInputs.isEmpty {
                while !session.deferredMovementInputs.isEmpty {
                    let input = session.deferredMovementInputs.removeFirst()
                    guard activePracticeSession === session,
                          session.target.stamp == input.stamp,
                          session.reservation == input.reservation ||
                            session.deferredMovementContinuation == session.reservation
                    else { return endPracticeLocked() }
                    let acknowledgedReservation = session.reservation
                    let effect = practiceInputLocked(
                        input.decision, event: input.event,
                        admission: PracticeInputAdmission(
                            session: session, stamp: input.stamp,
                            reservation: acknowledgedReservation, wasVisible: true),
                        now: nudgeNowNanoseconds())
                    if session.scrollSettlement != nil,
                       !session.deferredMovementInputs.isEmpty {
                        // A later physically accepted edge was already
                        // observed before this stop. Retire rather than let
                        // the stop credit while that edge waits unseen.
                        replay.append(PracticeInputEffects(
                            result: .none, nudgeSchedule: nil,
                            displacedOwnership: effect.displacedOwnership))
                        return endPracticeLocked()
                    }
                    replay.append(effect)
                    guard activePracticeSession === session else { break }
                    if session.reservation != acknowledgedReservation {
                        // This edge opened the next redraw. Remaining physical
                        // edges stay ordered and wait for that exact frame's
                        // real acknowledgement, still bound to this attempt.
                        session.deferredMovementContinuation =
                            session.deferredMovementInputs.isEmpty ? nil : session.reservation
                        break
                    }
                }
                if session.deferredMovementInputs.isEmpty {
                    session.deferredMovementContinuation = nil
                }
            }
            if session.freeMovement?.hasHeldDirections == true &&
                session.visiblyAcknowledged {
                movementToSchedule = session
            }
            return (nil, delivery)
        }
        guard let transition else { return }
        if let generation = transition.generation {
            if let completedOnResume {
                overlayPresenter.hide(generation: generation) { [weak self] outcome in
                    self?.publishPracticeCompletionAfterHide(
                        completedOnResume.0, id: completedOnResume.1,
                        generation: generation, outcome: outcome)
                }
            } else {
                overlayPresenter.hide(generation: generation)
            }
        }
        if let modalRedraw {
            modalRedraw.ownershipLoss.deliver()
            overlayPresenter.presentPractice(modalRedraw.frame) { [weak self] outcome in
                self?.practicePresentationCompleted(outcome)
            }
        }
        publishStatus(transition.delivery)
        for effect in replay { applyPracticeInputEffects(effect) }
        if let movementToSchedule { schedulePracticeFreeMovementTick(movementToSchedule) }
    }

    private func endPracticeLocked() -> (
        generation: UInt64?, delivery: PendingRuntimeStatus
    ) {
        clearActivePreviewSessionLocked()
        let generation = releaseOwnedPresentationLocked()
        if safetyKernel.claimRuntimeHeartbeatWatchdogTrip() {
            _ = advanceSafetyGenerationLocked()
            safetyKernel.forceFailOpen()
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return (generation, prepareStatusDeliveryLocked(
                .unavailable(.runtimeHeartbeatStalled)))
        }
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return (generation, prepareStatusDeliveryLocked(.previewReady))
    }

    private func completedPractice(
        session: RuntimePracticeSession, snapshot: PracticeSnapshot
    ) -> RuntimePracticeCompletion? {
        let result: PracticeChallengeResult?
        if session.request.mode == .challenge {
            guard let challenge = PracticeChallengeResult.completed(
                score: snapshot.score,
                elapsedNanoseconds: snapshot.clock.elapsedNanoseconds)
            else { return nil }
            result = challenge
        } else {
            result = nil
        }
        return RuntimePracticeCompletion(
            lessonID: session.request.lessonID,
            mode: session.request.mode,
            progress: snapshot.progress,
            scoringVersion: session.request.scoringVersion,
            challengeResult: result)
    }

    private func publishPracticeCompletionAfterHide(
        _ completion: RuntimePracticeCompletion, id: UUID,
        generation: UInt64, outcome: OverlayHideOutcome
    ) {
        guard case .hidden(let hidden) = outcome,
              hidden == generation else { return }
        let delivery: PendingRuntimeStatus? = lock.withLock {
            guard pendingPracticeCompletion == id else { return nil }
            pendingPracticeCompletion = nil
            lastPracticeCompletion = completion
            return prepareStatusDeliveryLocked(.previewReady)
        }
        if let delivery { publishStatus(delivery) }
    }

    /// Called under the runtime lock after the semantic state has changed.
    /// The active attempt stays bound to its original target stamp; only the
    /// surface revision and its observed input admission advance.
    private func practiceRedrawLocked(
        _ session: RuntimePracticeSession,
        modalChoice: (key: String, fence: PracticeModalInputFence)? = nil,
        modalArmedCue: Bool = false
    ) -> (
        frame: PracticeStageFrame,
        ownershipLoss: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss
    )? {
        let previous = session.reservation
        guard ownedPresentationReservation == previous else { return nil }
#if DEBUG
        // Race a rival claim before reserving the next generation.
        practiceBeforeReplacementClaimForTesting?()
#endif
        guard let reservation = presentationGenerationAuthority.reservePresentation()
        else { return nil }
        if let modalChoice {
            guard var modal = session.modalPreview,
                  modal.choose(modalChoice.key, phase: .down, repeated: false,
                    fence: modalChoice.fence,
                    nextPresentationGeneration: reservation.generation)
            else { return nil }
            session.modalPreview = modal
        }
        if modalArmedCue {
            guard var modal = session.modalPreview,
                  modal.prepareArmedPresentation(
                    nextPresentationGeneration: reservation.generation)
            else { return nil }
            session.modalPreview = modal
        }
        guard let frame = practiceFrame(
                for: session.target, in: session,
                presentationGeneration: reservation.generation)
        else { return nil }
        guard let ownershipLoss = presentationGenerationAuthority.claimDeferringOwnershipLoss(
            reservation, for: presentationProducer, replacing: previous)
        else { return nil }
        session.cancelFreeMovementTick()
        session.reservation = reservation
        session.visiblyAcknowledged = false
        session.presentationPurpose = .redraw
        session.deferredRelease = nil
        ownedPresentationReservation = reservation
        runtimeSnapshot = RuntimeSnapshot(
            phase: .previewing,
            activePresentationGeneration: reservation.generation)
        return (frame, ownershipLoss)
    }

    private func practiceNudgeDeadlineFired(
        token: ProvisionalSessionToken, hold: NudgeHoldToken
    ) {
        var displacedOwnership: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        enum Result {
            case none, present(PracticeStageFrame)
            case end(UInt64?, PendingRuntimeStatus)
        }
        let result: Result = lock.withLock {
            guard let session = activePracticeSession,
                  session.token == token,
                  session.nudgeHold == hold,
                  session.visiblyAcknowledged,
                  session.safetyGeneration == safetyGeneration,
                  environment == session.environment,
                  !safetyKernel.runtimeHeartbeatWatchdogIsTripped(),
                  presentationGenerationAuthority.isCurrent(
                    session.reservation, for: presentationProducer),
                  nudgeNowNanoseconds() >= hold.deadlineNanoseconds
            else { return .none }
            guard let pending = session.pendingResolution,
                  safetyKernel.beginNudgeInput(
                    originKey: pending.physicalKey, permitsWASD: false),
                  session.interaction.enterNudge(
                    hold, nowNanoseconds: nudgeNowNanoseconds()).accepted
            else {
                session.interaction.cancelNudgeHold(hold)
                session.nudgeHold = nil
                safetyKernel.endNudgeInput()
                return .none
            }
            guard let replacement = practiceRedrawLocked(session) else {
                let retired = endPracticeLocked()
                return .end(retired.generation, retired.delivery)
            }
            displacedOwnership = replacement.ownershipLoss
            return .present(replacement.frame)
        }
        displacedOwnership?.deliver()
        switch result {
        case .none: break
        case .present(let frame):
            overlayPresenter.presentPractice(frame) { [weak self] outcome in
                self?.practicePresentationCompleted(outcome)
            }
        case .end(let generation, let delivery):
            if let generation { overlayPresenter.hide(generation: generation) }
            publishStatus(delivery)
        }
    }

    private func schedulePracticeFreeMovementTick(_ session: RuntimePracticeSession) {
        let work: (UUID, UInt64)? = lock.withLock {
            guard activePracticeSession === session,
                  session.visiblyAcknowledged,
                  session.freeMovement?.hasHeldDirections == true,
                  session.freeMovementTickID == nil,
                  let configuration = practiceMovementConfiguration(
                    for: session.environment),
                  session.safetyGeneration == safetyGeneration,
                  environment == session.environment,
                  !safetyKernel.runtimeHeartbeatWatchdogIsTripped(),
                  ownedPresentationReservation == session.reservation,
                  presentationGenerationAuthority.isCurrent(
                    session.reservation, for: presentationProducer)
            else { return nil }
            let id = UUID()
            session.freeMovementTickID = id
            return (id, configuration.tickNanoseconds)
        }
        guard let work else { return }
        let cancellation = freeModeAutoOffDeadlineScheduler.scheduleCancellable(
            afterNanoseconds: work.1) { [weak self, token = session.token] in
                self?.practiceFreeMovementTickFired(token: token, id: work.0)
            }
        let retained = lock.withLock {
            guard activePracticeSession === session,
                  session.freeMovementTickID == work.0 else { return false }
            session.freeMovementTickCancellation = cancellation
            return true
        }
        if !retained { cancellation.cancel() }
    }

    private func practiceFreeMovementTickFired(token: ProvisionalSessionToken, id: UUID) {
        var effects: PracticeInputEffects?
        var repeatTick = false
        var sessionToRepeat: RuntimePracticeSession?
        lock.withLock {
            guard let session = activePracticeSession,
                  session.token == token,
                  session.freeMovementTickID == id else { return }
            session.freeMovementTickID = nil
            session.freeMovementTickCancellation = nil
            guard session.visiblyAcknowledged,
                  session.safetyGeneration == safetyGeneration,
                  environment == session.environment,
                  !safetyKernel.runtimeHeartbeatWatchdogIsTripped(),
                  ownedPresentationReservation == session.reservation,
                  presentationGenerationAuthority.isCurrent(
                    session.reservation, for: presentationProducer),
                  var movement = session.freeMovement,
                  movement.hasHeldDirections
            else {
                let retired = endPracticeLocked()
                effects = PracticeInputEffects(result: .end(retired.generation, retired.delivery),
                                               nudgeSchedule: nil, displacedOwnership: nil)
                return
            }
            if movement.sample(atNanoseconds: nudgeNowNanoseconds()) {
                session.freeMovement = movement
                guard let replacement = practiceRedrawLocked(session) else {
                    let retired = endPracticeLocked()
                    effects = PracticeInputEffects(result: .end(retired.generation, retired.delivery),
                                                   nudgeSchedule: nil, displacedOwnership: nil)
                    return
                }
                effects = PracticeInputEffects(result: .present(replacement.frame),
                    nudgeSchedule: nil, displacedOwnership: replacement.ownershipLoss)
            } else {
                session.freeMovement = movement
                repeatTick = true
                sessionToRepeat = session
            }
        }
        if let effects { applyPracticeInputEffects(effects) }
        if repeatTick, let sessionToRepeat {
            schedulePracticeFreeMovementTick(sessionToRepeat)
        }
    }

    private enum PracticeInputResult {
        case none
        case present(PracticeStageFrame)
        case end(UInt64?, PendingRuntimeStatus)
        case complete(UInt64?, PendingRuntimeStatus,
                      RuntimePracticeCompletion, UUID)
    }

    /// Effects decided under the runtime lock and performed after it.
    private struct PracticeInputEffects {
        let result: PracticeInputResult
        let nudgeSchedule: (ProvisionalSessionToken, NudgeHoldToken, UInt64)?
        let displacedOwnership: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        var movementToSchedule: RuntimePracticeSession? = nil
    }

    private func handlePracticeInput(
        _ decision: KernelInputDecision, event: NormalizedInputEvent,
        admission: PracticeInputAdmission, now: UInt64
    ) {
        let effects = lock.withLock {
            practiceInputLocked(decision, event: event, admission: admission, now: now)
        }
        applyPracticeInputEffects(effects)
    }

    /// An edge that the Free Movement, Scroll or Drag queue branches below
    /// may keep for an unseen frame. Those branches still decide, with
    /// every ownership, modifier and bound gate, whether it is kept.
    private static func practiceEdgeMayQueueForUnseenFrame(
        _ decision: KernelInputDecision, event: NormalizedInputEvent,
        admission: PracticeInputAdmission
    ) -> Bool {
        guard !admission.wasVisible, !event.isRepeat
        else { return false }
        let session = admission.session
        switch decision.intent {
        case .freeModeDirection, .freeModeSpeed:
            return session.freeMovement != nil
        case .freeModeScrollDirection:
            return session.scroll != nil
        case .returnToGridMode:
            return event.phase == .down
                && (session.freeMovement != nil || session.scroll != nil)
        case .dedicatedDragReleased, .selectionKeyRelease:
            return session.drag != nil && event.phase == .up
        default: return false
        }
    }

    private func practiceInputLocked(
        _ decision: KernelInputDecision, event: NormalizedInputEvent,
        admission: PracticeInputAdmission, now: UInt64
    ) -> PracticeInputEffects {
        typealias Result = PracticeInputResult
        var nudgeSchedule: (ProvisionalSessionToken, NudgeHoldToken, UInt64)?
        var displacedOwnership: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        var movementToSchedule: RuntimePracticeSession?
        let result: Result = {
            let session = admission.session
            guard activePracticeSession === session else { return .none }
            guard session.safetyGeneration == safetyGeneration,
                  environment == session.environment,
                  !safetyKernel.runtimeHeartbeatWatchdogIsTripped(),
                  ownedPresentationReservation == session.reservation,
                  presentationGenerationAuthority.isCurrent(
                    session.reservation, for: presentationProducer)
            else {
                let transition = endPracticeLocked()
                return .end(transition.generation, transition.delivery)
            }
            if decision.routing == .passThrough ||
               (decision.intent == .cancel &&
                (session.request.lessonID != .activationEscape || !admission.wasVisible)) {
                let transition = endPracticeLocked()
                return .end(transition.generation, transition.delivery)
            }
            if session.modalPreview != nil, decision.intent == .activationRelease {
                guard decision.routing == .consume,
                      event.eligibility == .eligibleSessionInput,
                      event.phase == .up, !event.isRepeat,
                      session.modalActivationReleasePending,
                      event.physicalKey == session.environment.activation.physicalKey,
                      event.modifiers.isSubset(
                        of: session.environment.activation.modifiers),
                      admission.stamp == session.target.stamp,
                      admission.reservation == session.reservation,
                      decision.session == nil || decision.session == session.token
                else {
                    let transition = endPracticeLocked()
                    return .end(transition.generation, transition.delivery)
                }
                session.modalActivationReleasePending = false
                session.modalPreview?.settleActivationRelease(event.physicalKey)
                return .none
            }
            if session.modalPreview != nil, !event.modifiers.isEmpty {
                let transition = endPracticeLocked()
                return .end(transition.generation, transition.delivery)
            }
            if !admission.wasVisible,
               var modal = session.modalPreview,
               event.physicalKey == modal.confirmationKey,
               let fence = admission.modalFence {
                // Keep the physical hold honest even while the proposal or
                // READY cue is awaiting its exact visible acknowledgement.
                _ = modal.confirm(event.physicalKey, phase: event.phase,
                                  repeated: event.isRepeat, fence: fence)
                session.modalPreview = modal
                return .none
            }
            if !admission.wasVisible,
               !event.modifiers.isEmpty,
               session.deferredRelease != nil {
                // A modifier interrupts the recorded release's provenance.
                let transition = endPracticeLocked()
                return .end(transition.generation, transition.delivery)
            }
            if !admission.wasVisible, session.scrollSettlement != nil {
                // A completed local scroll can only settle when this frame is
                // the next visible event. Any intervening accepted input
                // retires it instead of being dropped behind the settlement.
                let transition = endPracticeLocked()
                return .end(transition.generation, transition.delivery)
            }
            // Drag and Drop orders its kept releases in one queue below.
            let releasesPendingKeyBeforeAck = !admission.wasVisible
                && session.drag == nil
                && Self.practiceReleaseMayWaitForAck(
                    decision, event: event, admission: admission, session: session)
            if releasesPendingKeyBeforeAck, !session.visiblyAcknowledged {
                // Only the exact pending final key's release is kept, bound to
                // the attempt and reservation it was observed against.
                session.deferredRelease = RuntimePracticeDeferredRelease(
                    stamp: admission.stamp, reservation: admission.reservation,
                    event: event, decision: decision)
                return .none
            }
            if !admission.wasVisible,
               (session.freeMovement != nil || session.scroll != nil),
               admission.stamp == session.target.stamp,
               admission.reservation == session.reservation,
               session.presentationPurpose == .redraw,
               decision.routing == .consume,
               decision.session == nil || decision.session == session.token {
                guard event.modifiers.isEmpty else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                switch decision.intent {
                case .freeModeDirection(_, let held),
                     .freeModeSpeed(_, let held):
                    guard session.freeMovement != nil else { return .none }
                    guard event.phase == (held ? .down : .up), !event.isRepeat
                    else { return .none }
                    guard session.deferredMovementInputs.count < 16 else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    // Keep accepted edges in order. A down/up/down sequence for
                    // one key is a new hold, even while this redraw awaits its
                    // visible acknowledgement. Repeat events are rejected above.
                    session.deferredMovementInputs.append(
                        RuntimePracticeDeferredMovementInput(
                            stamp: admission.stamp, reservation: admission.reservation,
                            event: event, decision: decision))
                    return .none
                case .freeModeScrollDirection(_, let held):
                    guard session.scroll != nil,
                          event.phase == (held ? .down : .up), !event.isRepeat
                    else { return .none }
                    guard session.deferredMovementInputs.count < 16 else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.deferredMovementInputs.append(
                        RuntimePracticeDeferredMovementInput(
                            stamp: admission.stamp, reservation: admission.reservation,
                            event: event, decision: decision))
                    return .none
                case .returnToGridMode where event.phase == .down && !event.isRepeat:
                    if session.scroll != nil {
                        // A grid-return command already accepted behind a
                        // possible final release must retire this attempt now;
                        // it cannot be dropped behind a settlement redraw.
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    guard session.deferredMovementInputs.count < 16 else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.deferredMovementInputs.append(
                        RuntimePracticeDeferredMovementInput(
                            stamp: admission.stamp, reservation: admission.reservation,
                            event: event, decision: decision))
                    return .none
                default: break
                }
            }
            var dragReleaseAfterAck = false
            if !admission.wasVisible, let drag = session.drag,
               admission.stamp == session.target.stamp,
               admission.reservation == session.reservation,
               decision.routing == .consume,
               decision.session == nil || decision.session == session.token {
                if !event.modifiers.isEmpty {
                    guard !drag.hasLiveOrigin, !drag.isCarrying,
                          session.pendingResolution == nil,
                          session.deferredMovementInputs.isEmpty
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    return .none
                }
                // Only the release of the exact pending final grid key or of
                // the parcel's live drag-key origin waits for this redraw.
                // A key down against an unseen frame is never kept.
                let keeps: Bool
                switch decision.intent {
                case .dedicatedDragReleased(let press):
                    keeps = drag.ownsRelease(press.identity)
                case .selectionKeyRelease(let key):
                    keeps = session.pendingResolution?.physicalKey == key &&
                        session.pendingResolution?.stamp == admission.stamp
                default: keeps = false
                }
                guard keeps, event.phase == .up, !event.isRepeat,
                      session.presentationPurpose == .redraw,
                      session.dragSettlement == nil,
                      !session.deferredMovementInputs.contains(where: {
                          $0.event.physicalKey == event.physicalKey })
                else { return .none }
                if session.visiblyAcknowledged {
                    // The exact frame this release was admitted against is
                    // already acknowledged, so its acknowledgement already
                    // drained the queue. Handle it now, in order, rather
                    // than wait for a frame that will never come.
                    guard session.deferredMovementInputs.isEmpty else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    dragReleaseAfterAck = true
                } else {
                    guard session.deferredMovementInputs.count < 16 else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.deferredMovementInputs.append(
                        RuntimePracticeDeferredMovementInput(
                            stamp: admission.stamp, reservation: admission.reservation,
                            event: event, decision: decision))
                    return .none
                }
            }
            guard admission.wasVisible || releasesPendingKeyBeforeAck || dragReleaseAfterAck,
                  admission.stamp == session.target.stamp,
                  admission.reservation == session.reservation
            else { return .none }
            if event.isRepeat,
               var modal = session.modalPreview,
               event.physicalKey == modal.confirmationKey,
               admission.stamp == session.target.stamp,
               admission.reservation == session.reservation,
               let fence = admission.modalFence {
                _ = modal.confirm(event.physicalKey, phase: event.phase,
                                  repeated: true, fence: fence)
                session.modalPreview = modal
                return .none
            }
            if session.continuousStep != nil,
               case .toggleContinuousPreview = decision.intent,
               (event.isRepeat || event.phase != .down) { return .none }
            if let step = session.continuousStep, event.phase == .down {
                switch (step, decision.intent) {
                case (.activate, .selectionKey), (.activate, .undo),
                     (.activate, .cycleAction), (.activate, .cycleButton),
                     (.activate, .cycleClickCount):
                    return .none
                case (.select, .toggleContinuousPreview),
                     (.stop, .selectionKey), (.stop, .undo),
                     (.stop, .cycleAction), (.stop, .cycleButton),
                     (.stop, .cycleClickCount):
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                default: break
                }
            }
            if !event.modifiers.isEmpty {
                if session.pendingResolution != nil || session.nudgeHold != nil
                    || session.heldActionOrigin
                    || session.freeMovement?.hasHeldDirections == true
                    || session.scroll?.hasHeldDirections == true
                    || session.drag?.hasLiveOrigin == true
                    || session.drag?.isCarrying == true
                    || !session.deferredMovementInputs.isEmpty {
                    let transition = endPracticeLocked()
                    return .end(transition.generation, transition.delivery)
                }
                session.pendingResolution = nil
                return .none
            }
            // A nonnil kernel identity must match; nil is legitimate for
            // accepted grid key downs and is bound by observedPracticeSession.
            guard decision.routing == .consume,
                  decision.session == nil || decision.session == session.token,
                  session.visiblyAcknowledged,
                  !event.isRepeat,
                  var engine = session.engine
            else { return .none }

            let previousInteraction = session.interaction.snapshot
            let previousNotice = session.notice
            let previousDrag = session.drag?.frame
            var newNotice: PracticeStageNotice?
            var movementChanged = false

            switch decision.intent {
            case .earlyActionPressed, .directActionPressed:
                session.heldActionOrigin = true
            case .earlyActionReleased, .directActionReleased:
                session.heldActionOrigin = false
            default: break
            }

            var resolution: PracticeResolution?
            if var modal = session.modalPreview {
                guard let fence = admission.modalFence,
                      fence.attemptStamp == session.target.stamp,
                      fence.presentationGeneration == session.reservation.generation,
                      fence == modal.inputFence
                else { return .none }
                if event.physicalKey == modal.confirmationKey {
                    resolution = modal.confirm(
                        event.physicalKey, phase: event.phase,
                        repeated: event.isRepeat, fence: fence)
                    session.modalPreview = modal
                    if resolution == nil { return .none }
                } else if event.phase == .down,
                          modal.choices.contains(where: {
                            $0.key.token == event.physicalKey }),
                          modal.selectedKey != event.physicalKey {
                    guard case .selectionKey(let key) = decision.intent,
                          key == event.physicalKey else { return .none }
                    guard let replacement = practiceRedrawLocked(
                        session, modalChoice: (key: key, fence: fence))
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    displacedOwnership = replacement.ownershipLoss
                    return .present(replacement.frame)
                } else { return .none }
            }
            if session.freeMovementSettling,
               event.phase == .up,
               case .freeModeDirection(_, isHeld: false) = decision.intent,
               let point = session.freeMovement?.stoppedPoint() {
                session.freeMovementSettling = false
                resolution = .freeMovementStopped(point: point)
            }
            if session.scrollSettling,
               event.phase == .up,
               case .freeModeScrollDirection(_, isHeld: false) = decision.intent,
               let point = session.scroll?.stoppedPoint() {
                session.scrollSettling = false
                resolution = .scrollStopped(point: point)
            }
            if session.dragSettling,
               event.phase == .up,
               case .dedicatedDragReleased = decision.intent,
               let point = session.drag?.droppedPoint {
                // The dropped parcel has now been visibly acknowledged.
                session.dragSettling = false
                resolution = .parcelDropped(point: point)
            }
            if let pending = session.pendingResolution,
               event.phase == .down,
               event.physicalKey != pending.physicalKey,
               decision.intent != .none,
               decision.intent != .practiceContainedKey {
                // An admitted arrow adjusts the same held final coordinate;
                // its origin remains pending across the arrow's redraw so an
                // exact physical release can wait for that frame's ack.
                let preservesNudgeOrigin: Bool = {
                    guard case .nudge = decision.intent,
                          case .target(_, .nudge, _) = session.target.expectation,
                          case .target(_, .threeKey, _) = pending.resolution,
                          pending.stamp == session.target.stamp,
                          session.nudgeHold != nil else { return false }
                    return true
                }()
                if !preservesNudgeOrigin {
                    session.pendingResolution = nil
                    session.deferredRelease = nil
                }
            }
            if let pending = session.pendingResolution {
                if event.phase == .up,
                   event.physicalKey == pending.physicalKey,
                   pending.stamp == session.target.stamp {
                    switch (pending.resolution, decision.intent) {
                    case (.target, .selectionKeyRelease(let key))
                        where key == pending.physicalKey:
                        resolution = pending.resolution
                    case (.modalConfirmed, .selectionKeyRelease(let key))
                        where key == pending.physicalKey:
                        resolution = pending.resolution
                    case (.continuous, .none):
                        resolution = pending.resolution
                    default: break
                    }
                }
                if (event.phase == .up && event.physicalKey == pending.physicalKey)
                    || decision.intent == .cancel {
                    session.pendingResolution = nil
                    if let hold = session.nudgeHold,
                       event.physicalKey == pending.physicalKey,
                       decision.intent != .nudgeOriginRelease(pending.physicalKey) {
                        session.interaction.cancelNudgeHold(hold)
                        session.nudgeHold = nil
                        safetyKernel.endNudgeInput()
                    }
                }
            }
            if case .target(_, .nudge, _) = session.target.expectation,
               case .target(_, .threeKey, _) = resolution {
                // A plain final-key release is not a Nudge attempt. Keep the
                // target and score while returning to the visible full grid.
                resolution = nil
                session.interaction = InteractionEngine(
                    nudgeConfiguration: session.environment.nudgeConfiguration ?? nudgeConfiguration,
                    decisionMode: .semanticOnly,
                    actionBindings: session.environment.inOverlayActions,
                    keyMatrix: session.interaction.keyMatrix)
                newNotice = .nudgeNeedsMovement
            }
            if resolution == nil {
                let interactionEvent: InteractionEvent?
                switch decision.intent {
                case .enterFreeMode:
                    if Self.practiceTeachesFreeMode(session.request.lessonID) {
                        safetyKernel.setFreeModeInputActive(true)
                        if var movement = session.freeMovement {
                            movement.enter()
                            session.freeMovement = movement
                            movementChanged = true
                        }
                        if var scroll = session.scroll {
                            scroll.enter()
                            session.scroll = scroll
                            movementChanged = true
                        }
                    } else {
                        newNotice = session.drag == nil
                            ? .freeModeNotInLesson : .dragUsesGridNavigation
                    }
                    interactionEvent = nil
                case .dedicatedDragPressed(let press) where session.drag != nil:
                    // The kernel mints this only for a fresh, unmodified,
                    // non-repeat press of the saved drag key.
                    guard press.session == session.token,
                          press.control == session.environment.inOverlayActions.dragControl,
                          var drag = session.drag
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    if drag.press(press.identity) == .needsSourceSelection {
                        newNotice = .dragSelectParcelFirst
                    }
                    session.drag = drag
                    interactionEvent = nil
                case .dedicatedDragReleased(let press) where session.drag != nil:
                    guard press.session == session.token, var drag = session.drag
                    else { interactionEvent = nil; break }
                    let step = drag.release(press.identity)
                    session.drag = drag
                    switch step {
                    case .dropped:
                        // Show the parcel put down before anything is scored.
                        session.dragSettling = true
                        session.notice = nil
                        guard let replacement = practiceRedrawLocked(session) else {
                            let retired = endPracticeLocked()
                            return .end(retired.generation, retired.delivery)
                        }
                        session.dragSettlement = RuntimePracticeDeferredRelease(
                            stamp: session.target.stamp,
                            reservation: session.reservation,
                            event: event, decision: decision)
                        displacedOwnership = replacement.ownershipLoss
                        return .present(replacement.frame)
                    case .droppedWithoutTravel:
                        newNotice = .dragNeedsTravel
                    default: break
                    }
                    interactionEvent = nil
                case .selectionKey where session.drag?.blocksNavigation == true,
                     .undo where session.drag?.blocksNavigation == true:
                    // A pending toggle tap owns the parcel until its release.
                    interactionEvent = nil
                case .practiceContainedKey:
                    newNotice = .otherKeyIgnored
                    interactionEvent = nil
                case .returnToGridMode:
                    safetyKernel.setFreeModeInputActive(false)
                    if var movement = session.freeMovement {
                        movement.leave()
                        session.freeMovement = movement
                        session.cancelFreeMovementTick()
                        movementChanged = true
                    }
                    if var scroll = session.scroll {
                        scroll.leave()
                        session.scroll = scroll
                        session.cancelFreeMovementTick()
                        movementChanged = true
                    }
                    interactionEvent = nil
                case .freeModeDirection(let direction, let held)
                    where session.request.lessonID == .freeMovement:
                    guard var movement = session.freeMovement,
                          movement.frame.isActive else {
                        interactionEvent = nil
                        break
                    }
                    movement.direction(direction, held: held, atNanoseconds: now)
                    session.freeMovement = movement
                    if held || movement.hasHeldDirections {
                        movementToSchedule = session
                    } else {
                        session.cancelFreeMovementTick()
                        if movement.stoppedPoint() != nil {
                            session.freeMovementSettling = true
                            guard let replacement = practiceRedrawLocked(session) else {
                                let retired = endPracticeLocked()
                                return .end(retired.generation, retired.delivery)
                            }
                            session.freeMovementSettlement = RuntimePracticeDeferredRelease(
                                stamp: session.target.stamp,
                                reservation: session.reservation,
                                event: event, decision: decision)
                            displacedOwnership = replacement.ownershipLoss
                            return .present(replacement.frame)
                        }
                        newNotice = .freeMovementNeedsTravel
                        movementChanged = true
                    }
                    interactionEvent = nil
                case .freeModeSpeed(let speed, let held)
                    where session.request.lessonID == .freeMovement:
                    if var movement = session.freeMovement, movement.frame.isActive {
                        movement.speed(speed, held: held, atNanoseconds: now)
                        session.freeMovement = movement
                        if movement.hasHeldDirections { movementToSchedule = session }
                    }
                    interactionEvent = nil
                case .freeModeScrollDirection(let direction, let held)
                    where session.request.lessonID == .scroll:
                    guard var scroll = session.scroll, scroll.frame.isActive else {
                        interactionEvent = nil
                        break
                    }
                    let applied = scroll.direction(direction, held: held)
                    session.scroll = scroll
                    if !held && !scroll.hasHeldDirections {
                        let stoppedInsideBand = scroll.stoppedPoint() != nil
                        if stoppedInsideBand && session.deferredMovementInputs.isEmpty {
                            session.scrollSettling = true
                            guard let replacement = practiceRedrawLocked(session) else {
                                let retired = endPracticeLocked()
                                return .end(retired.generation, retired.delivery)
                            }
                            session.scrollSettlement = RuntimePracticeDeferredRelease(
                                stamp: session.target.stamp,
                                reservation: session.reservation,
                                event: event, decision: decision)
                            displacedOwnership = replacement.ownershipLoss
                            return .present(replacement.frame)
                        }
                        // A later accepted tap on this attempt makes this
                        // otherwise in-band stop provisional. Show its frame,
                        // then drain the next edge after that frame is visible.
                        newNotice = stoppedInsideBand ? nil :
                            (scroll.frame.hasScrolled
                                ? .scrollContinueToBand : .scrollNeedsTravel)
                        movementChanged = true
                    } else if applied {
                        movementChanged = true
                    }
                    interactionEvent = nil
                case .selectionKey(let key):
                    session.drag?.selectionStarted()
                    interactionEvent = .selectionKey(key)
                case .undo:
                    session.drag?.selectionStarted()
                    interactionEvent = .undo
                case .cycleAction: interactionEvent = .cycleAction
                case .cycleButton: interactionEvent = .cycleButton
                case .cycleClickCount: interactionEvent = .cycleClickCount
                case .toggleContinuousPreview: interactionEvent = .toggleContinuousPreview
                case .earlyActionPressed: interactionEvent = .earlyActionPressed
                case .earlyActionReleased: interactionEvent = .earlyActionReleased
                case .directActionPressed(let press) where press.session == session.token:
                    interactionEvent = .directActionPressed(DirectInteractionAction(
                        selection: press.selection, triggerKey: press.physicalKey,
                        identity: press.identity))
                case .directActionReleased(let press) where press.session == session.token:
                    interactionEvent = .directActionReleased(DirectInteractionAction(
                        selection: press.selection, triggerKey: press.physicalKey,
                        identity: press.identity))
                case .nudge(let direction):
                    if let hold = session.nudgeHold,
                       now >= hold.deadlineNanoseconds,
                       let display = session.displaySnapshot.selectedDisplay {
                        let step = session.environment.nudgeConfiguration?.nudgeStepLogicalUnits
                            ?? nudgeConfiguration.nudgeStepLogicalUnits
                        let dx: Double
                        let dy: Double
                        switch direction {
                        case .up: dx = 0; dy = -step / display.frame.height
                        case .down: dx = 0; dy = step / display.frame.height
                        case .left: dx = -step / display.frame.width; dy = 0
                        case .right: dx = step / display.frame.width; dy = 0
                        }
                        _ = session.interaction.nudge(
                            hold, adjustment: NudgeAdjustment(
                                direction: direction, normalizedDeltaX: dx,
                                normalizedDeltaY: dy,
                                requestedLogicalUnits: step))
                    }
                    interactionEvent = nil
                case .nudgeOriginRelease(let key):
                    if let hold = session.nudgeHold,
                       key == event.physicalKey {
                        let nudge = session.interaction.snapshot.nudge
                        let moved = nudge?.entryID == hold.id
                            && nudge?.cumulativeLogicalUnits.isFinite == true
                            && (nudge?.cumulativeLogicalUnits ?? 0) > 0
                        let output = session.interaction.releaseNudge(
                            hold, nowNanoseconds: now)
                        if moved, case .target(let point, let route, let intent) =
                            output.semanticResolution,
                           route == .nudge {
                            resolution = .target(point: point, route: .nudge,
                                                 intent: intent)
                        } else {
                            session.pendingResolution = nil
                            session.interaction = InteractionEngine(
                                nudgeConfiguration: session.environment.nudgeConfiguration ?? nudgeConfiguration,
                                decisionMode: .semanticOnly,
                                actionBindings: session.environment.inOverlayActions,
                                keyMatrix: session.interaction.keyMatrix)
                            newNotice = .nudgeNeedsMovement
                        }
                        session.nudgeHold = nil
                        safetyKernel.endNudgeInput()
                    }
                    interactionEvent = nil
                case .cancel:
                    resolution = .selectionCancelled
                    interactionEvent = nil
                default: interactionEvent = nil
                }
                if let interactionEvent {
                    let handled = session.interaction.handle(interactionEvent)
                    // The semantic grammar cannot carry a pointer request.
                    guard handled.pointerActionIntent == nil else {
                        let transition = endPracticeLocked()
                        return .end(transition.generation, transition.delivery)
                    }
                    if let semantic = handled.semanticResolution {
                        switch semantic {
                        case .target(let point, let route, let intent):
                            let practiceRoute: PracticeTargetingRoute
                            switch route {
                            case .threeKey: practiceRoute = .threeKey
                            case .earlyAction: practiceRoute = .earlyAction
                            case .nudge: practiceRoute = .nudge
                            }
                            let targetResolution = PracticeResolution.target(
                                point: point, route: practiceRoute, intent: intent)
                            if case .selectionKey(let key) = decision.intent {
                                session.pendingResolution = RuntimePracticePendingResolution(
                                    physicalKey: key, stamp: session.target.stamp,
                                    resolution: targetResolution)
                                if case .target(_, .nudge, _) =
                                    session.target.expectation,
                                   let hold = session.interaction.armNudgeHold(
                                    origin: .finalCoordinate(key),
                                    startedAtNanoseconds: now) {
                                    session.nudgeHold = hold
                                    nudgeSchedule = (session.token, hold,
                                        hold.deadlineNanoseconds - now)
                                }
                            } else {
                                resolution = targetResolution
                            }
                        case .continuous(let state):
                            session.pendingResolution = RuntimePracticePendingResolution(
                                physicalKey: event.physicalKey,
                                stamp: session.target.stamp,
                                resolution: .continuous(state))
                        }
                    }
                }
            }
            if case .target(_, let route, _) = resolution, route != .threeKey,
               Self.practiceTeachesThreeGridKeys(session.request.lessonID) {
                // Neutral, unscored: start the three-key sequence again.
                session.pendingResolution = nil
                session.deferredRelease = nil
                if let hold = session.nudgeHold {
                    session.interaction.cancelNudgeHold(hold)
                    session.nudgeHold = nil
                    safetyKernel.endNudgeInput()
                }
                session.interaction = InteractionEngine(
                    nudgeConfiguration: session.environment.nudgeConfiguration ?? nudgeConfiguration,
                    decisionMode: .semanticOnly,
                    actionBindings: session.environment.inOverlayActions,
                    keyMatrix: session.interaction.keyMatrix)
                newNotice = .threeGridKeysRequired
                resolution = nil
            }
            if var drag = session.drag, case .target(let point, let route, _) = resolution {
                // A completed selection selects or carries the parcel. It never
                // picks up, drops or scores; only the drag key does that.
                resolution = nil
                session.pendingResolution = nil
                session.deferredRelease = nil
                session.interaction = InteractionEngine(
                    nudgeConfiguration: session.environment.nudgeConfiguration ?? nudgeConfiguration,
                    decisionMode: .semanticOnly,
                    actionBindings: session.environment.inOverlayActions,
                    keyMatrix: session.interaction.keyMatrix)
                if route != .threeKey {
                    newNotice = .threeGridKeysRequired
                } else if drag.select(point) == .sourceMissed {
                    newNotice = .dragSelectionMissedParcel
                }
                session.drag = drag
                movementChanged = true
            }
            if session.drag?.frame != previousDrag { movementChanged = true }
            guard var resolution else {
                let selectionChanged = session.interaction.snapshot != previousInteraction
                session.notice = newNotice ?? ((selectionChanged || movementChanged)
                    ? nil : previousNotice)
                guard selectionChanged || movementChanged ||
                      session.notice != previousNotice else { return .none }
                guard let replacement = practiceRedrawLocked(session) else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                displacedOwnership = replacement.ownershipLoss
                return .present(replacement.frame)
            }
            if session.request.lessonID == .continuous {
                switch (session.continuousStep, resolution) {
                case (.activate?, .continuous(.active)):
                    guard session.interaction.snapshot.continuousPreview == .active else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.continuousStep = .select
                    guard let replacement = practiceRedrawLocked(session) else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    displacedOwnership = replacement.ownershipLoss
                    return .present(replacement.frame)
                case (.stop?, .continuous(.inactive)):
                    guard session.interaction.snapshot.continuousPreview == .inactive,
                          let final = session.continuousFinalResolution else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.continuousFinalResolution = nil
                    resolution = final
                case (.select?, .target):
                    let lesson = PracticeLesson.descriptor(for: .continuous)
                    let count = session.request.mode == .guided
                        ? lesson?.guidedTargetCount : lesson?.challengeTargetCount
                    if let count, session.target.correctOrdinal + 1 == count,
                       session.target.matching(resolution) == .correct {
                        guard session.interaction.resetSimulatedContinuousTarget() != nil else {
                            let retired = endPracticeLocked()
                            return .end(retired.generation, retired.delivery)
                        }
                        session.continuousFinalResolution = resolution
                        session.continuousStep = .stop
                        session.notice = nil
                        guard let replacement = practiceRedrawLocked(session) else {
                            let retired = endPracticeLocked()
                            return .end(retired.generation, retired.delivery)
                        }
                        displacedOwnership = replacement.ownershipLoss
                        return .present(replacement.frame)
                    }
                default: return .none
                }
            }
            let transition = engine.resolved(
                stamp: session.target.stamp, resolution: resolution, now: now)
            guard transition.disposition == .accepted else {
                // A put-down parcel can never wait unscored on the stage.
                if case .parcelDropped = resolution {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                return .none
            }
            session.engine = engine
            switch engine.snapshot.phase {
            case .terminal(.completed):
                guard let completion = completedPractice(
                    session: session, snapshot: engine.snapshot)
                else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                let retired = endPracticeLocked()
                let id = UUID()
                pendingPracticeCompletion = id
                return .complete(retired.generation, retired.delivery,
                                 completion, id)
            case .terminal:
                let retired = endPracticeLocked()
                return .end(retired.generation, retired.delivery)
            case .awaitingTarget(let request):
                guard session.target.stamp.targetGeneration < .max
                else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
#if DEBUG
                // The rival must claim before Practice reserves its replacement.
                practiceBeforeReplacementClaimForTesting?()
#endif
                guard let reservation = presentationGenerationAuthority.reservePresentation()
                else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                let oldStamp = session.target.stamp
                let stamp = PracticeAttemptStamp(
                    lessonGeneration: oldStamp.lessonGeneration,
                    stageGeneration: oldStamp.stageGeneration,
                    displayGeneration: oldStamp.displayGeneration,
                    desktopContextGeneration: oldStamp.desktopContextGeneration,
                    targetGeneration: oldStamp.targetGeneration + 1,
                    presentationGeneration: reservation.generation)
                let nextTarget: PracticeTarget?
                switch request {
                case .retry(let expected):
                    nextTarget = expected.reissuedForReservedPresentation(with: stamp)
                case .next(let ordinal):
                    nextTarget = PracticeTargetGenerator.make(
                        lessonID: session.request.lessonID,
                        correctOrdinal: ordinal, seed: session.request.seed,
                        layout: session.request.layout, stamp: stamp)
                }
                guard let nextTarget else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                session.target = nextTarget
                if session.request.lessonID == .modalPreviewConfirm {
                    guard let key = session.environment.modalConfiguration?.policy.confirmationKey,
                          let modal = PracticeModalPreview(
                            target: nextTarget, confirmationKey: key,
                            presentationGeneration: reservation.generation,
                            confirmationKeyHeld: modalHeldKeys.contains(key),
                            alphabet: session.interaction.keyMatrix.hintAlphabet)
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.modalPreview = modal
                }
                session.cancelFreeMovementTick()
                session.freeMovementSettling = false
                session.freeMovementSettlement = nil
                session.scrollSettling = false
                session.scrollSettlement = nil
                session.deferredMovementInputs = []
                session.deferredMovementContinuation = nil
                session.dragSettling = false
                session.dragSettlement = nil
                if case .dragDrop(let goal) = nextTarget.expectation {
                    guard let control = session.environment.inOverlayActions.dragControl,
                          let drag = PracticeDrag(goal: goal, gesture: control.gesture)
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    session.drag = drag
                }
                if case .freeMovementTarget(let region) = nextTarget.expectation {
                    guard let display = session.displaySnapshot.selectedDisplay,
                          let configuration = practiceMovementConfiguration(
                            for: session.environment),
                          var movement = PracticeFreeMovement(
                            target: region,
                            safeRegion: session.request.layout.safeRegion,
                            fieldWidth: display.screenFrame.width - 2 * OverlayGeometry.fieldInset,
                            fieldHeight: display.screenFrame.height - 2 * OverlayGeometry.fieldInset,
                            policy: configuration.policy)
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    movement.enter()
                    session.freeMovement = movement
                }
                if case .scrollTarget(let goal) = nextTarget.expectation {
                    guard let configuration = practiceScrollConfiguration(
                            for: session.environment),
                          var scroll = PracticeScroll(
                            goal: goal, viewport: session.request.layout.safeRegion,
                            lineStep: configuration.lineStep)
                    else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                    scroll.enter()
                    session.scroll = scroll
                }
                session.pendingResolution = nil
                session.deferredRelease = nil
                session.notice = nil
                if case .retry = request {
                    session.feedback = .resolvedWrong
                } else {
                    session.feedback = .correct
                }
                if session.request.lessonID == .continuous {
                    guard session.interaction.resetSimulatedContinuousTarget() != nil else {
                        let retired = endPracticeLocked()
                        return .end(retired.generation, retired.delivery)
                    }
                } else {
                    session.interaction = InteractionEngine(
                        nudgeConfiguration: session.environment.nudgeConfiguration ?? nudgeConfiguration,
                        decisionMode: .semanticOnly,
                        actionBindings: session.environment.inOverlayActions,
                        keyMatrix: session.interaction.keyMatrix)
                }
                guard let frame = practiceFrame(
                    for: nextTarget, in: session,
                    presentationGeneration: reservation.generation)
                else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                guard let replacement = presentationGenerationAuthority.claimDeferringOwnershipLoss(
                    reservation, for: presentationProducer,
                    replacing: session.reservation)
                else {
                    let retired = endPracticeLocked()
                    return .end(retired.generation, retired.delivery)
                }
                displacedOwnership = replacement
                session.reservation = reservation
                session.visiblyAcknowledged = false
                session.presentationPurpose = .target
                ownedPresentationReservation = reservation
                runtimeSnapshot = RuntimeSnapshot(
                    phase: .previewing,
                    activePresentationGeneration: reservation.generation)
                return .present(frame)
            case .active, .paused:
                return .none
            }
        }()
        return PracticeInputEffects(result: result, nudgeSchedule: nudgeSchedule,
                                    displacedOwnership: displacedOwnership,
                                    movementToSchedule: movementToSchedule)
    }

    private func applyPracticeInputEffects(_ effects: PracticeInputEffects) {
        effects.displacedOwnership?.deliver()
        switch effects.result {
        case .none: break
        case .present(let frame):
            overlayPresenter.presentPractice(frame) { [weak self] outcome in
                self?.practicePresentationCompleted(outcome)
            }
        case .end(let generation, let delivery):
            if let generation { overlayPresenter.hide(generation: generation) }
            publishStatus(delivery)
        case .complete(let generation, let delivery, let completion, let id):
            if let generation {
                overlayPresenter.hide(generation: generation) { [weak self] outcome in
                    self?.publishPracticeCompletionAfterHide(
                        completion, id: id, generation: generation,
                        outcome: outcome)
                }
            }
            publishStatus(delivery)
        }
        if let nudgeSchedule = effects.nudgeSchedule {
            nudgeDeadlineScheduler.schedule(
                afterNanoseconds: nudgeSchedule.2) { [weak self] in
                    self?.practiceNudgeDeadlineFired(
                        token: nudgeSchedule.0, hold: nudgeSchedule.1)
            }
        }
        if let movementToSchedule = effects.movementToSchedule {
            schedulePracticeFreeMovementTick(movementToSchedule)
        }
    }

    /// The release of the exact pending final key, observed after its key
    /// down was visibly admitted but before the redraw it caused was
    /// acknowledged. New key downs are never deferred.
    private static func practiceReleaseMayWaitForAck(
        _ decision: KernelInputDecision, event: NormalizedInputEvent,
        admission: PracticeInputAdmission, session: RuntimePracticeSession
    ) -> Bool {
        guard event.phase == .up, event.modifiers.isEmpty, !event.isRepeat,
              decision.routing == .consume,
              decision.session == nil || decision.session == session.token,
              session.presentationPurpose == .redraw,
              session.deferredRelease == nil,
              admission.stamp == session.target.stamp,
              admission.reservation == session.reservation,
              let pending = session.pendingResolution,
              pending.stamp == admission.stamp,
              pending.physicalKey == event.physicalKey
        else { return false }
        if case .target(_, .nudge, _) = session.target.expectation,
           let hold = session.nudgeHold {
            guard case .target(_, .threeKey, _) = pending.resolution
            else { return false }
            switch decision.intent {
            case .nudgeOriginRelease(let key):
                guard key == pending.physicalKey,
                      session.interaction.snapshot.nudge?.entryID == hold.id
                else { return false }
            case .selectionKeyRelease(let key):
                // Before the hold deadline, this is still the exact final
                // selection key. Its neutral reset must survive its redraw.
                guard key == pending.physicalKey,
                      session.interaction.snapshot.nudge == nil
                else { return false }
            default: return false
            }
        }
        return true
    }

    private func admitPreviewSession(
        _ token: ProvisionalSessionToken,
        pointerLocation: DesktopPoint?,
        requestedRouting: InputRouting,
        windowAuthority: (any RuntimeWindowSessionAuthorizing)? = nil,
        windowWork: PendingWindowActivation? = nil
    ) -> InputRouting {
        var quickRequest: (generation: UInt64, scope: DesktopRect)?
        var modalStart: UInt64?
        let frame: OverlayFrame? = lock.withLock {
            let environment = windowAuthority.flatMap { authority in
                self.environment?.withGeometry(authority.geometryAuthority)
            } ?? self.environment
            guard windowWork == nil ||
                    (pendingWindowActivation === windowWork && windowWork?.isCurrent == true &&
                     baseEnvironment == windowWork?.environment && windowAuthority?.isCurrent == true),
                windowWork?.quickCommandContext.map({ quickModeApplicationCommandRevisionLocked() == $0 }) ?? true,
                requestedRouting == .consume,
                runtimeSnapshot.phase == .ready,
                let environment,
                environment.capability.previewAvailable,
                token.policyGeneration == environment.configurationGeneration,
                case .resolved(let geometry) =
                    environment.overlayGeometryAuthority.resolve(
                        in: environment.displaySnapshot,
                        pointerLocation: pointerLocation
                    )
            else {
                return nil
            }

            guard let keyMatrix = environment.gridKeyMatrix else { return nil }
            let interactionEngine = InteractionEngine(
                nudgeConfiguration: activeNudgeConfiguration,
                gridResolution: geometry.scope == .activeWindow
                    ? GridResolution.activeWindow(
                        targetFrame: geometry.targetFrame,
                        on: geometry.display
                    )
                    : .display,
                actionBindings: environment.inOverlayActions,
                keyMatrix: keyMatrix
            )
            let freeModeActivationOrigin =
                geometry.scope == .pointerSelectedDisplay
                ? pointerLocation.flatMap(geometry.normalizedPoint)
                : nil
            guard
                (token.launchMode != .quick || nextQuickSessionGeneration < .max),
                (token.launchMode != .dialog || (nextModalSession < .max && modalStatusGeneration < .max && environment.modalConfiguration?.generation == environment.configurationGeneration)),
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let baseFrame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: geometry,
                    interaction: interactionEngine.snapshot,
                    freeMode: token.opensFreeMode ? .init(isActive: true, heldDirections: [],
                        direction: nil, heldScrollDirections: [], scrollDirection: nil, pendingButton: nil) : nil,
                    quickMode: token.launchMode == .quick
                ),
                safetyKernel.acceptProvisionalSession(token),
                safetyKernel.bindPointerEffectLease(PointerEffectLease(
                    session: token,
                    configurationGeneration: environment.configurationGeneration,
                    displayGeneration: environment.displaySnapshot.generation,
                    desktopContextGeneration: environment.displaySnapshot.desktopContextGeneration,
                    capabilityGeneration: environment.capability.generation
                )),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer
                )
            else {
                return nil
            }

            activePreviewSession = ActivePreviewSession(
                token: token,
                interactionEngine: interactionEngine,
                geometry: geometry,
                freeModeActivationOrigin: freeModeActivationOrigin
            )
            activePreviewSession?.windowAuthority = windowAuthority
            activePreviewSession?.windowWork = windowWork
            let frame: OverlayFrame
            if token.launchMode == .dialog, let configuration = environment.modalConfiguration {
                lastModalFailure = nil
                nextModalSession += 1
                let modal = RuntimeModal(identity: nextModalSession, configuration: configuration)
                modal.frameGeneration = baseFrame.presentationGeneration
                activePreviewSession?.modal = modal
                modalStart = modal.identity
                frame = baseFrame.annotatingModal(modalAnnotation(modal, environment: environment))
            } else if token.launchMode == .quick {
                nextQuickSessionGeneration += 1
                let quick = RuntimeQuickMode(generation: nextQuickSessionGeneration)
                quick.status = Self.quickLoadingStatus(enabled: environment.capability.pointerEffects)
                quick.frameGeneration = baseFrame.presentationGeneration
                activePreviewSession?.quickMode = quick
                quickRequest = (quick.generation, geometry.display.frame)
                frame = baseFrame.annotatingQuickMode(.init(statusFragments: quick.status, hints: []))
            } else {
                frame = baseFrame
            }
            if windowWork != nil { pendingWindowActivation = nil }
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return frame
        }

        guard let frame else {
            if let windowWork { failWindowActivation(windowWork, reason: .changed) }
            else { safetyKernel.forceFailOpen() }
            return .passThrough
        }

        if token.opensFreeMode {
            // Keep the usual grid token, lease and release ownership, but
            // never show a transient grid or replay M as a scroll command.
            enterFreeMode(session: token, entryPoint: pointerLocation)
            return .consume
        }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
        if let modalStart { beginModalNativeSession(modalStart) }
        if let quickRequest {
            startQuickDiscovery(token: token, generation: quickRequest.generation, scope: quickRequest.scope, area: nil)
        }
        return .consume
    }

    private func presentationCompleted(_ outcome: OverlayPresentationOutcome) {
        switch outcome {
        case .presented(let generation):
            presentationSucceeded(generation)
        case .unavailable(let generation):
            presentationUnavailable(generation)
        }
    }

    /// Menu/settings ingress revokes Dialog immediately, before UI work queues.
    public func dialogStatusUIEntered() {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            if modalStatusGeneration < .max { modalStatusGeneration += 1 }
            guard activePreviewSession?.modal != nil || pendingWindowActivation?.token.launchMode == .dialog else { return nil }
            return preparePreviewCancellationLocked(session: nil)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    /// Called only after the app's menu dismissal barrier. No fabricated key
    /// event, held-key origin or previously resolved target is reused.
    public func dialogCommand(_ command: RuntimeDialogCommand) {
        let result = lock.withLock { () -> (ProvisionalSessionToken?, (generation: UInt64?, delivery: PendingRuntimeStatus)?) in
            guard runtimeSnapshot.phase == .ready || runtimeSnapshot.phase == .previewing,
                  activePracticeSession == nil, armedPractice == nil, pausedPractice == nil,
                  modalProvider != nil, environment?.modalConfiguration != nil else { return (nil, nil) }
            let transition = preparePreviewCancellationLocked(session: nil)
            guard runtimeSnapshot.phase == .ready else { return (nil, transition) }
            if command != .grid { lastModalFailure = nil }
            return (safetyKernel.beginExplicitTargeting(command == .grid ? .grid : .dialog), transition)
        }
        deliverGuidancePresentation(result.1.map { .failed($0) })
        if let token = result.0 { _ = beginWindowActivation(token, requestedRouting: .consume) }
    }

    /// Pure snapshot for the status menu's Open Quick Mode command. Nil
    /// unless the runtime is in ordinary ready state with nothing to replace.
    public func quickModeApplicationCommandContext() -> RuntimeQuickApplicationCommandContext? {
        lock.withLock { quickModeApplicationCommandContextLocked() }
    }

    private func quickModeApplicationCommandContextLocked() -> RuntimeQuickApplicationCommandContext? {
        guard runtimeSnapshot.phase == .ready, let environment, environment.capability.previewAvailable,
              activeWindowProvider != nil, quickModeProvider != nil,
              pendingWindowActivation == nil, activePreviewSession == nil,
              pendingInteractiveSettingsAcquisition == nil, interactiveSettingsLease == nil,
              activePracticeSession == nil, armedPractice == nil, pausedPractice == nil else { return nil }
        return quickModeApplicationCommandRevisionLocked()
    }

    /// Cheap local revisions only; no native read occurs under the lock.
    private func quickModeApplicationCommandRevisionLocked() -> RuntimeQuickApplicationCommandContext? {
        guard !safetyGenerationExhausted, !activationGestureFocusExhausted, !activationGestureEnvironmentExhausted,
              let environment else { return nil }
        return RuntimeQuickApplicationCommandContext(
            configurationGeneration: environment.configurationGeneration,
            capabilityGeneration: environment.capability.generation,
            displayGeneration: environment.displaySnapshot.generation,
            desktopContextGeneration: environment.displaySnapshot.desktopContextGeneration,
            safetyGeneration: safetyGeneration,
            focusEpoch: activationGestureFocusEpoch,
            environmentEpoch: activationGestureEnvironmentEpoch)
    }

    /// Called only after the app's menu dismissal barrier. Ready-only: it never
    /// replaces a preview, pending acquisition or Practice. The kernel mints its
    /// own explicit token; no key event or input origin is fabricated, and the
    /// expected application is only verified, never activated or substituted.
    @discardableResult
    public func openQuickModeFromApplicationCommand(context: RuntimeQuickApplicationCommandContext,
                                                    expectedApplication: RuntimeApplicationIdentity) -> Bool {
        let token = lock.withLock { () -> ProvisionalSessionToken? in
            guard quickModeApplicationCommandContextLocked() == context else { return nil }
            return safetyKernel.beginExplicitTargeting(.quick)
        }
        guard let token else { return false }
        return beginWindowActivation(token, requestedRouting: .consume,
                                     quickCommand: (context, expectedApplication)) == .consume
    }

    /// A new own-menu/UI ingress may retire a still-pending menu command,
    /// without cancelling an already visible Quick overlay before Pause.
    public func cancelPendingQuickModeApplicationCommand() {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            guard pendingWindowActivation?.quickCommandContext != nil else { return nil }
            return preparePreviewCancellationLocked(session: nil)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    private func modalAnnotation(_ modal: RuntimeModal, environment: RuntimeEnvironment) -> OverlayModalAnnotation {
        .init(session: modal.identity, bounds: activePreviewSession!.geometry.targetFrame, preview: modal.engine.preview, phase: modal.engine.phase == .idle ? .scanning : modal.engine.phase,
              confirmationKey: modal.configuration.policy.confirmationKey,
              ready: modal.readyFrame, pointerEnabled: environment.capability.pointerEffects)
    }

    private func beginModalNativeSession(_ identity: UInt64) {
        let work = lock.withLock { () -> (RuntimeModalContext, DesktopRect, RuntimeModalConfiguration, any RuntimeWindowSessionAuthorizing)? in
            guard let session = activePreviewSession, let modal = session.modal, modal.identity == identity,
                  let environment, let window = session.windowAuthority, window.isCurrent else { return nil }
            let now = modalNowNanoseconds()
            guard now <= .max - modal.configuration.policy.requestLifetime else { return nil }
            scheduleModalDeadlineLocked(modal, at: now + modal.configuration.policy.requestLifetime)
            return (.init(session: identity, statusUI: modalStatusGeneration,
                display: environment.displaySnapshot.generation,
                desktop: environment.displaySnapshot.desktopContextGeneration,
                capability: environment.capability.generation,
                configuration: environment.configurationGeneration, presentationOwner: identity),
                session.geometry.targetFrame, modal.configuration, window)
        }
        guard let work, let provider = modalProvider else { invalidateModalSession(identity); return }
        provider.begin(context: work.0, bounds: work.1, configuration: work.2, window: work.3,
            invalidated: { [weak self] reason in self?.invalidateModalSession(identity, reason: reason) },
            completion: { [weak self] environment in
                guard let self else { return }
                let effects = self.lock.withLock { () -> [@Sendable () -> Void] in
                    guard let session = self.activePreviewSession, let modal = session.modal,
                          modal.identity == identity, session.windowAuthority?.isCurrent == true,
                          let environment, self.modalEnvironmentLocked(modal) == environment else { return [] }
                    let requests = modal.engine.start(environment: environment, now: self.modalNowNanoseconds(),
                        confirmationKeyHeld: self.modalHeldKeys.contains(modal.configuration.policy.confirmationKey))
                    return self.applyModalRequestsLocked(requests, session: session)
                }
                if environment == nil { self.invalidateModalSession(identity) }
                for effect in effects { effect() }
            })
    }

    private func modalEnvironmentLocked(_ modal: RuntimeModal) -> ModalEnvironment? {
        guard let current = modalProvider?.environment(session: modal.identity), let environment,
              current.context.session == modal.identity,
              current.context.statusUI == modalStatusGeneration,
              current.context.display == environment.displaySnapshot.generation,
              current.context.desktop == environment.displaySnapshot.desktopContextGeneration,
              current.context.capability == environment.capability.generation,
              current.context.configuration == environment.configurationGeneration,
              current.context.presentationOwner == modal.identity,
              activePreviewSession?.windowAuthority?.isCurrent == true,
              current.bounds == activePreviewSession?.geometry.targetFrame else { return nil }
        return current
    }

    private func invalidateModalSession(_ identity: UInt64, reason: RuntimeModalInvalidation = .contextChanged) {
        let transition = lock.withLock { () -> (generation: UInt64?, delivery: PendingRuntimeStatus)? in
            guard activePreviewSession?.modal?.identity == identity else { return nil }
            lastModalFailure = reason == .secureInput ? .secureInput : reason == .semanticUnavailable ? .semanticUnavailable : .stale
            let transition = preparePreviewCancellationLocked(session: activePreviewSession?.token)
            if reason == .secureInput {
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (transition?.generation, prepareStatusDeliveryLocked(.unavailable(.systemSessionUnavailable)))
            }
            return transition
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    private func scheduleModalDeadlineLocked(_ modal: RuntimeModal, at deadline: UInt64) {
        if modal.deadline == deadline { return }
        modal.deadlineWork?.cancel()
        modal.deadline = deadline
        let identity = modal.identity, now = modalNowNanoseconds()
        modal.deadlineWork = freeModeAutoOffDeadlineScheduler.scheduleCancellable(
            afterNanoseconds: deadline > now ? deadline - now : 0) { [weak self] in
                self?.modalDeadlineFired(identity, deadline: deadline)
            }
    }

    private func modalDeadlineFired(_ identity: UInt64, deadline: UInt64) {
        var stale = false
        let effects = lock.withLock { () -> [@Sendable () -> Void] in
            guard let session = activePreviewSession, let modal = session.modal,
                  modal.identity == identity, modal.deadline == deadline else { return [] }
            modal.deadline = nil; modal.deadlineWork = nil
            guard let environment = modalEnvironmentLocked(modal), modal.engine.scan != nil else { stale = true; return [] }
            let requests = modal.engine.observe(environment: environment, now: modalNowNanoseconds())
            return applyModalRequestsLocked(requests, session: session)
        }
        if stale { invalidateModalSession(identity) }
        for effect in effects { effect() }
    }

    private func handleModalInput(_ decision: KernelInputDecision, event: NormalizedInputEvent,
                                  admission: RuntimeModalInputAdmission) {
        var stale = false
        let effects = lock.withLock { () -> [@Sendable () -> Void] in
            guard let session = activePreviewSession, session.token == admission.token,
                  let modal = session.modal, modal.identity == admission.identity, modal.inputRevision == admission.revision,
                  event.eligibility == .eligibleSessionInput else { return [] }
            guard event.modifiers.isEmpty else {
                // Entry modifiers may remain held until its release. A new
                // admitted modified command always cancels the current owner.
                if decision.intent == .cancel {
                    let requests = modal.engine.cancel(.recovery)
                    return applyModalRequestsLocked(requests.isEmpty ? [.end(.inactive)] : requests, session: session)
                }
                return []
            }
            if decision.intent == .cancel || (decision.intent == .dialogKey("Escape") && event.phase == .down && !event.isRepeat) {
                let requests = modal.engine.cancel(.escape)
                return applyModalRequestsLocked(requests.isEmpty ? [.end(.freshGrid)] : requests, session: session)
            }
            if event.phase == .up, event.physicalKey == modal.configuration.policy.confirmationKey,
               decision.session != session.token, decision.intent != .activationRelease,
               let fence = admission.fence, let environment = modalEnvironmentLocked(modal) {
                // A pre-entry pass-through key still owns its release. Clear
                // held state with an explicitly unarmed fence; never confirm.
                return applyModalRequestsLocked(modal.engine.key(event.physicalKey, phase: .up,
                    repeated: event.isRepeat, fence: .init(stamp: fence.stamp,
                        previewRevision: fence.previewRevision, admission: .notReady),
                    environment: environment, now: modalNowNanoseconds()), session: session)
            }
            guard decision.routing == .consume,
                  decision.session == session.token || decision.intent == .activationRelease,
                  let fence = admission.fence else { return [] }
            guard let environment = modalEnvironmentLocked(modal) else { stale = true; return [] }
            let requests = modal.engine.key(event.physicalKey, phase: event.phase, repeated: event.isRepeat,
                fence: fence, environment: environment, now: modalNowNanoseconds())
            return applyModalRequestsLocked(requests, session: session)
        }
        if stale { invalidateModalSession(admission.identity) }
        for effect in effects { effect() }
    }

    private func modalFrameLocked(_ session: ActivePreviewSession) -> OverlayFrame? {
        guard let modal = session.modal, let environment, session.windowAuthority?.isCurrent == true,
              let current = ownedPresentationReservation,
              presentationGenerationAuthority.isCurrent(current, for: presentationProducer),
              let reservation = presentationGenerationAuthority.reservePresentation(),
              let base = GridFrameFactory.makeGridFrame(presentationGeneration: reservation.generation,
                  environment: environment, geometry: session.geometry, interaction: session.interactionEngine.snapshot),
              presentationGenerationAuthority.claim(reservation, for: presentationProducer, replacing: current) else { return nil }
        modal.frameGeneration = reservation.generation
        modal.framePreview = modal.engine.preview
        modal.readyFrameVisible = false
        ownedPresentationReservation = reservation
        runtimeSnapshot = RuntimeSnapshot(phase: .previewing, activePresentationGeneration: reservation.generation)
        return base.annotatingModal(modalAnnotation(modal, environment: environment))
    }

    private func modalPresentationCompleted(_ generation: UInt64, visible: Bool) -> Bool {
        var handled = false, staleIdentity: UInt64?
        let effects = lock.withLock { () -> [@Sendable () -> Void] in
            guard let session = activePreviewSession, let modal = session.modal,
                  modal.frameGeneration == generation else { return [] }
            handled = true
            guard let reservation = ownedPresentationReservation, reservation.generation == generation,
                  runtimeSnapshot.activePresentationGeneration == generation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer) else {
                staleIdentity = modal.identity; return []
            }
            guard visible else {
                lastModalFailure = .confirmationRejected(.presentationRejected)
                if let preview = modal.framePreview, !modal.readyFrame,
                   let environment = modalEnvironmentLocked(modal) {
                    return applyModalRequestsLocked(modal.engine.acknowledgePreview(preview, visible: false,
                        environment: environment, now: modalNowNanoseconds()), session: session)
                }
                // Initial/ready-successor failure cannot acknowledge a core
                // preview twice. Retire it and honor the fresh-grid destination.
                let requests = modal.engine.cancel(.grid)
                return applyModalRequestsLocked(requests.isEmpty ? [.end(.freshGrid)] : requests, session: session)
            }
            runtimeSnapshot = RuntimeSnapshot(phase: .previewing, activePresentationGeneration: generation,
                                               visiblyPresentedGeneration: generation)
            guard let preview = modal.framePreview else { return [] }
            guard let environment = modalEnvironmentLocked(modal) else { staleIdentity = modal.identity; return [] }
            if modal.readyFrame {
                // This successor can only finish the exact acknowledged
                // predecessor revision. Input remains unarmed until this ack.
                guard modal.engine.preview == preview, modal.engine.phase == .confirmationArmed else { return [] }
                modal.readyFrameVisible = true
                return applyModalRequestsLocked(modal.engine.observe(environment: environment, now: modalNowNanoseconds()), session: session)
            }
            let requests = modal.engine.acknowledgePreview(preview, visible: true,
                environment: environment, now: modalNowNanoseconds())
            var effects = applyModalRequestsLocked(requests, session: session)
            if activePreviewSession === session, modal.engine.phase == .confirmationArmed {
                modal.readyFrame = true
                if let frame = modalFrameLocked(session) {
                    effects.append { [weak self] in self?.overlayPresenter.present(frame) { [weak self] in self?.presentationCompleted($0) } }
                } else { staleIdentity = modal.identity }
            }
            return effects
        }
        if let identity = staleIdentity { invalidateModalSession(identity) }
        for effect in effects { effect() }
        return handled
    }

    /// Mutates the reducer only under the runtime lock. Native, presentation
    /// and pointer calls are returned as work and run after releasing it.
    private func applyModalRequestsLocked(_ requests: [ModalInteractionRequest], session: ActivePreviewSession) -> [@Sendable () -> Void] {
        guard let modal = session.modal, activePreviewSession === session else { return [] }
        let identity = modal.identity
        var work: [@Sendable () -> Void] = []
        for request in requests {
            switch request {
            case .scan(let scan):
                work.append { [weak self] in self?.modalProvider?.scan(scan) { [weak self] result in
                    self?.modalScanCompleted(identity, request: scan, result: result)
                } }
            case .preview:
                modal.readyFrame = false; modal.readyFrameVisible = false
                if let frame = modalFrameLocked(session) {
                    work.append { [weak self] in self?.overlayPresenter.present(frame) { [weak self] in self?.presentationCompleted($0) } }
                } else { work.append { [weak self] in self?.invalidateModalSession(identity) } }
            case .revalidate(let validation):
                modal.readyFrameVisible = false
                if let window = session.windowAuthority {
                    work.append { [weak self] in window.prepareSubmission(target: validation.candidate.actionPoint) { [weak self] proof in
                        self?.modalWindowPrepared(identity, request: validation, proof: proof)
                    } }
                } else { work.append { [weak self] in self?.invalidateModalSession(identity) } }
            case .actionReady(let intent):
                if let environment = modalEnvironmentLocked(modal) {
                    work += applyModalRequestsLocked(modal.engine.consumeAction(intent, environment: environment,
                        now: modalNowNanoseconds()), session: session)
                } else { work.append { [weak self] in self?.invalidateModalSession(identity) } }
            case .primaryAction(let intent):
                guard let environment, environment.capability.pointerEffects,
                      let check = modalProvider?.submissionCheck(intent), check(),
                      let proof = modal.windowProof, proof.isCurrent,
                      let reservation = ownedPresentationReservation,
                      reservation.generation == modal.frameGeneration,
                      runtimeSnapshot.visiblyPresentedGeneration == reservation.generation,
                      presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer),
                      nextPointerRequestGeneration < .max, session.pendingPointerEffect == nil else {
                    work.append { [weak self] in self?.invalidateModalSession(identity) }; continue
                }
                let validity = PointerEffectSubmissionValidity(guidedSubmissionCheck: check, windowAuthority: session.windowAuthority)
                guard validity.installWindowProof(proof) else { work.append { [weak self] in self?.invalidateModalSession(identity) }; continue }
                nextPointerRequestGeneration += 1
                let effect = PointerEffectRequest(effectID: nextPointerEffectID(), session: session.token,
                    generations: .init(configuration: environment.configurationGeneration,
                        display: environment.displaySnapshot.generation,
                        desktopContext: environment.displaySnapshot.desktopContextGeneration,
                        capability: environment.capability.generation, presentation: reservation.generation,
                        request: nextPointerRequestGeneration), plan: .moveAndPrimaryClick(target: intent.validation.candidate.actionPoint))
                modal.intent = intent
                session.pendingPointerEffect = effect; session.pointerEffectSubmissionValidity = validity
                work.append { [weak self] in self?.submitPointerEffect(effect) }
            case .retire(let stamp):
                modalProvider?.retire(stamp)
                session.pointerEffectSubmissionValidity?.invalidate()
                modal.deadlineWork?.cancel(); modal.deadlineWork = nil; modal.deadline = nil
            case .end(let destination):
                if case .failed(let failure) = modal.engine.phase { lastModalFailure = failure }
                _ = safetyKernel.endSession(session.token)
                clearActivePreviewSessionLocked(); safetyKernel.forceFailOpen()
                let generation = releaseOwnedPresentationLocked()
                let status: RuntimeStatus
                switch destination {
                case .paused: runtimeSnapshot = RuntimeSnapshot(phase: .paused); status = .paused
                case .locked: runtimeSnapshot = RuntimeSnapshot(phase: .unavailable); status = .unavailable(.systemSessionUnavailable)
                case .inactive, .partialReady, .freshGrid:
                    status = environment.map { transitionToCurrentReadiness($0) } ?? .stopped
                }
                let delivery = prepareStatusDeliveryLocked(status)
                let fresh = destination == .freshGrid && runtimeSnapshot.phase == .ready
                    ? safetyKernel.beginExplicitTargeting(.grid) : nil
                work.append { [weak self] in
                    guard let self else { return }
                    if let generation { self.overlayPresenter.hide(generation: generation) }
                    self.publishStatus(delivery)
                    if let fresh {
                        _ = self.beginWindowActivation(fresh, requestedRouting: .consume,
                                                       purpose: .modalGridReturn(fresh))
                    }
                }
            }
        }
        if activePreviewSession === session, let scan = modal.engine.scan {
            scheduleModalDeadlineLocked(modal, at: modal.engine.action?.deadline ?? modal.engine.validation?.deadline ?? scan.deadline)
        }
        return work
    }

    private func modalScanCompleted(_ identity: UInt64, request: ModalScanRequest, result: ModalScanOutcome) {
        var stale = false
        let work = lock.withLock { () -> [@Sendable () -> Void] in
            guard let session = activePreviewSession, let modal = session.modal, modal.identity == identity,
                  modal.engine.scan == request else { return [] }
            guard let environment = modalEnvironmentLocked(modal) else { stale = true; return [] }
            return applyModalRequestsLocked(modal.engine.scanned(result, stamp: request.stamp,
                environment: environment, now: modalNowNanoseconds()), session: session)
        }
        if stale { invalidateModalSession(identity) }
        for action in work { action() }
    }

    private func modalWindowPrepared(_ identity: UInt64, request: ModalRevalidationRequest,
                                      proof: (any RuntimeWindowSubmissionAuthorizing)?) {
        let valid = lock.withLock { () -> Bool in
            guard let session = activePreviewSession, let modal = session.modal, modal.identity == identity,
                  modal.engine.validation == request, modal.engine.phase == .revalidating,
                  let proof, proof.isCurrent, modalEnvironmentLocked(modal) != nil,
                  modalNowNanoseconds() < request.deadline else { return false }
            modal.windowProof = proof
            return true
        }
        guard valid else { invalidateModalSession(identity); return }
        modalProvider?.revalidate(request) { [weak self] result in
            self?.modalRevalidated(identity, request: request, result: result)
        }
    }

    private func modalRevalidated(_ identity: UInt64, request: ModalRevalidationRequest, result: ModalRevalidationOutcome) {
        var stale = false
        let work = lock.withLock { () -> [@Sendable () -> Void] in
            guard let session = activePreviewSession, let modal = session.modal, modal.identity == identity,
                  modal.engine.validation == request else { return [] }
            guard let environment = modalEnvironmentLocked(modal), modal.windowProof?.isCurrent == true else { stale = true; return [] }
            return applyModalRequestsLocked(modal.engine.revalidated(result, request: request,
                environment: environment, now: modalNowNanoseconds()), session: session)
        }
        if stale { invalidateModalSession(identity) }
        for action in work { action() }
    }

    private func modalPointerEffectCompleted(_ receipt: PointerEffectAcknowledgement) -> Bool {
        var handled = false, stale: UInt64?
        let work = lock.withLock { () -> [@Sendable () -> Void] in
            guard let session = activePreviewSession, let modal = session.modal, let intent = modal.intent,
                  let effect = session.pendingPointerEffect, effect.effectID == receipt.effectID,
                  effect.session.id == receipt.sessionID, effect.session.safetyEpoch == receipt.safetyEpoch,
                  effect.generations == receipt.generations else { return [] }
            handled = true
            guard let environment = modalEnvironmentLocked(modal), let current = self.environment,
                  effect.generations.configuration == current.configurationGeneration,
                  effect.generations.display == current.displaySnapshot.generation,
                  effect.generations.desktopContext == current.displaySnapshot.desktopContextGeneration,
                  effect.generations.capability == current.capability.generation,
                  effect.generations.presentation == runtimeSnapshot.activePresentationGeneration,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == effect.generations.presentation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer) else { stale = modal.identity; return [] }
            let result: ModalActionAcknowledgement = receipt.outcome == .committed && receipt.certainty == .effectCompleted ? .committed : .unconfirmed
            let work = applyModalRequestsLocked(modal.engine.acknowledgeAction(intent, result: result,
                environment: environment, now: modalNowNanoseconds()), session: session)
            if receipt.outcome == .cleanupUncertain {
                // A62. An ending that went toward Ready already read the
                // debt through the shared gate. Another ending (a locked
                // session) shows its own status again, with the release
                // pending beside it while it is owed (A69). Unreachable while
                // Dialog mode is removed (`DialogModeAvailability`).
                let awaiting = awaitedReleaseConfirmation.map {
                    $0.status === currentStatusDeliveryToken } ?? false
                if activePreviewSession == nil {
                    guard runtimeSnapshot.phase != .ready, !awaiting else { return work }
                    let delivery = prepareStatusDeliveryLocked(currentPreparedStatus)
                    return work + [{ [weak self] in self?.publishStatus(delivery) }]
                }
                let delivery = prepareStatusDeliveryLocked(releaseUnconfirmedStatusLocked())
                return work + [{ [weak self] in self?.publishStatus(delivery) }]
            }
            return work
        }
        if let stale { invalidateModalSession(stale) }
        for action in work { action() }
        return handled
    }

    private enum QuickFrameResult {
        case frame(OverlayFrame)
        case failed((generation: UInt64?, delivery: PendingRuntimeStatus))
    }

    private func quickFrameOrFailLocked(_ session: ActivePreviewSession) -> QuickFrameResult {
        // No Quick frame is ever built from names while secure input is active.
        _ = dropQuickNamesIfProtectedLocked(session)
        if let frame = presentQuickFrameLocked(session) { return .frame(frame) }
        return .failed(preparePreviewFailureLocked(fallback: .noDisplay))
    }

    private func finishQuickFrame(_ result: QuickFrameResult?) {
        switch result {
        case .frame(let frame):
            overlayPresenter.present(frame) { [weak self] outcome in
                self?.presentationCompleted(outcome)
            }
        case .failed(let transition):
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
        case nil: break
        }
    }

    private static func quickLoadingStatus(enabled: Bool) -> [OverlayStatusFragment] {
        var status: [OverlayStatusFragment] = [.state("Quick Mode"), .state("Loading controls…")]
        if !enabled { status.append(.state("Clicks off · Esc, then turn on in the menu")) }
        status.append(.instruction("Tab to choose an area"))
        return status
    }

    private func startQuickDiscovery(token: ProvisionalSessionToken, generation: UInt64,
                                     scope: DesktopRect, area: DesktopRect?) {
        // Presentation can synchronously fail or close. A cancellation racing
        // this check also retires the provider's generation before its scan.
        guard let provider = quickModeProvider, lock.withLock({
            runtimeSnapshot.phase == .previewing && activePreviewSession?.token == token &&
                activePreviewSession?.quickMode?.generation == generation &&
                activePreviewSession?.windowAuthority?.isCurrent == true
        }) else { return }
        provider.discover(sessionGeneration: generation, scope: scope, area: area, onLabels: { [weak self] request in
            self?.quickDiscoveryCompleted(token: token, generation: generation,
                result: .complete(.init(identity: UUID(), request: request.withNames([:]))), preview: true)
        }) { [weak self] result in
            self?.quickDiscoveryCompleted(token: token, generation: generation, result: result)
        }
    }

    /// Only immutable inputs escape the routing lock. A completed plan owns
    /// neither a native target nor a presentation until its second check.
    private struct QuickStatusContext {
        let bindings: InOverlayActionBindings
        let enabled: Bool
        let selection: PointerSelection
        let continuous: Bool
        let extendsSelection: Bool
        let inArea: Bool
    }

    private func quickStatusContext(_ session: ActivePreviewSession) -> QuickStatusContext {
        .init(bindings: session.interactionEngine.actionBindings,
              enabled: environment?.capability.pointerEffects == true,
              selection: session.quickMode?.selection ?? .default,
              continuous: session.quickMode?.continuous == true,
              extendsSelection: session.quickMode?.extendsSelection == true,
              inArea: session.quickMode?.area != nil)
    }

    private func quickDiscoveryCompleted(
        token: ProvisionalSessionToken, generation: UInt64,
        result: RuntimeQuickModeDiscovery, preview: Bool = false
    ) {
        func currentSession() -> ActivePreviewSession? {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == token,
                  let quick = session.quickMode, quick.generation == generation,
                  !quick.discoveryFinished, !quick.choosingArea,
                  !preview || quick.typing == nil,
                  session.windowAuthority?.isCurrent == true else { return nil }
            return session
        }
        var prepared: QuickModeTypingState?
        var layout: QuickModeLayoutPlan?
        if case .complete(let catalog) = result {
            let snapshot = lock.withLock { () -> (ResolvedOverlayGeometry, QuickModeAlphabet,
                                                   QuickStatusContext, Double, QuickModeNameGuard)? in
                guard let session = currentSession() else { return nil }
                return (session.geometry, session.interactionEngine.keyMatrix.hintAlphabet,
                        quickStatusContext(session), environment?.theme.fontSize ?? 14,
                        QuickModeNameGuard(quickSearchPermission))
            }
            guard let (geometry, alphabet, context, fontSize, nameGuard) = snapshot else { return }
            let request = catalog.request.names.isEmpty || nameGuard.permits()
                ? catalog.request : catalog.request.withNames([:])
            if request.sessionGeneration == generation,
               case .success(let typing) = QuickModeTypingState.begin(
                request, alphabet: alphabet, nameGuard: nameGuard),
               typing.catalog.scope == geometry.targetFrame {
                prepared = typing
                let display = geometry.scope == .activeWindow ? geometry.display : nil
                layout = QuickModeOverlayLayout.plan(
                    for: typing.catalog, in: geometry.targetFrame, display: display?.frame,
                    usableArea: display?.effectiveActiveFrame,
                    statusTexts: quickStatusTextsForLayout(typing, context: context),
                    adjacentStatusTexts: quickStatusTextsForAdjacentShelf(typing, context: context),
                    fontSize: fontSize)
            }
        }
        let frame: QuickFrameResult? = lock.withLock {
            guard let session = currentSession(), let quick = session.quickMode else { return nil }
            if preview && layout == nil { return nil }
            quick.discoveryFinished = !preview
            quick.gridHandoffOffered = false
            func refuseOfferingGrid(_ reason: String) {
                quick.typing = nil
                quick.labels = []
                quick.statusShelf = nil
                quick.gridHandoffOffered = true
                quick.status = Self.quickClosingStatus(reason,
                    gridKeyName: session.interactionEngine.actionBindings.confirmKeyName)
                quick.status.append(.instruction(quick.area == nil ? "Tab to choose an area" : "Delete for whole window"))
            }
            switch result {
            case .complete(let catalog):
                guard var typing = prepared else {
                    refuseOfferingGrid("Controls could not be labeled")
                    break
                }
                if let area = quick.area, !typing.catalog.hints.allSatisfy({ area.contains($0.advisoryActionPoint) }) {
                    if preview { return nil }
                    refuseOfferingGrid("Controls outside selected area")
                    break
                }
                guard let layout else {
                    refuseOfferingGrid("Not enough room for labels")
                    break
                }
                if typing.namesAreProtected { typing = typing.droppingNames() }
                // Discovery may supply the names after labels were drawn.
                // Transfer edits only if every token and label is identical.
                if let prior = quick.typing, !preview {
                    if let preserved = typing.preservingLabelEdits(from: prior) {
                        quick.previewFence = prior.fence
                        typing = preserved
                    } else { quick.catalogWasVisible = false }
                }
                quick.catalogIdentity = preview ? nil : catalog.identity
                quick.typing = typing
                safetyKernel.setQuickSearchActive(false, for: token)
                quick.labels = layout.labels
                quick.statusShelf = layout.adjacentStatus
                quick.status = quickStatus(typing, session: session)
            case .empty: refuseOfferingGrid("No supported controls")
            case .noLabelableControls: refuseOfferingGrid("Controls overlap or are obscured")
            case .unknownCoverageUnavailable: refuseOfferingGrid("Some controls unavailable · No verified labels")
            case .overflow: refuseOfferingGrid("Too many controls")
            case .incomplete, .timedOut: refuseOfferingGrid("Discovery incomplete")
            case .unavailable, .cancelled, .stale:
                quick.typing = nil
                quick.labels = []
                quick.statusShelf = nil
                if case .unavailable = result { quick.status = Self.quickClosingStatus("Window unavailable") }
                else { quick.status = Self.quickClosingStatus("Discovery changed") }
            }
            return quickFrameOrFailLocked(session)
        }
        finishQuickFrame(frame)
    }

    private static func quickClosingStatus(_ reason: String,
                                           gridKeyName: String? = nil) -> [OverlayStatusFragment] {
        var fragments: [OverlayStatusFragment] = [.state("Quick Mode"), .state(reason)]
        if let gridKeyName { fragments.append(.instruction("\(gridKeyName) for grid")) }
        fragments.append(.instruction("Escape to close"))
        return fragments
    }

    /// Layout reserves for the longest visible Quick status shape: the current
    /// state and a fully selected label with all teaching hints enabled. The
    /// resulting badge positions stay fixed when typing or the hints setting
    /// later filters the visible text.
    private func quickStatusTextsForLayout(
        _ typing: QuickModeTypingState, context: QuickStatusContext
    ) -> [String] {
        quickLayoutStates(typing).map {
            quickStatus($0, context: context).statusText(showingHints: true)
        }
    }

    /// The initial state, then each prefix of the longest label through its
    /// full selection.
    private func quickLayoutStates(_ typing: QuickModeTypingState) -> [QuickModeTypingState] {
        var states = [typing]
        if typing.searchIsAvailable { states.append(typing.searchLayoutPlaceholder()) }
        guard let firstHint = typing.catalog.hints.max(by: { $0.labelTokens.count < $1.labelTokens.count }) else { return states }
        var prefix = typing
        for token in firstHint.labelTokens {
            guard case let .accepted(next) = QuickModeReducer.reduce(
                prefix, .init(fence: prefix.fence, physicalKey: token)) else { break }
            prefix = next
            states.append(prefix)
        }
        return states
    }

    /// A shelf beside the window has no labels under it, so it is sized for
    /// every status this labeled catalog can show, not just the current
    /// selection: each layout state with any Quick selection, a refused
    /// selection, and the closing reasons after a confirmation.
    private func quickStatusTextsForAdjacentShelf(
        _ typing: QuickModeTypingState, context: QuickStatusContext
    ) -> [String] {
        let buttons: [PointerSelection.Button] = [.primary, .secondary, .middle, .back, .forward]
        let selections = [PointerSelection.Action.click, .move, .drag].flatMap { action in
            buttons.flatMap { button in
                (1...3).map { PointerSelection(action: action, button: button, clickCount: $0) }
            }
        }
        var texts = quickStatusTextsForLayout(typing, context: context)
        for state in quickLayoutStates(typing) {
            for selection in selections {
                texts.append(quickStatus(state, context: context, selection: selection)
                    .statusText(showingHints: true))
                texts.append(quickStatus(state, context: context, refused: selection)
                    .statusText(showingHints: true))
            }
        }
        for reason in ["Control changed", "Control unavailable"] {
            texts.append(Self.quickClosingStatus(reason).statusText(showingHints: true))
        }
        return texts
    }

    private func quickStatus(_ typing: QuickModeTypingState, session: ActivePreviewSession,
                             refused: PointerSelection? = nil) -> [OverlayStatusFragment] {
        if session.quickMode?.discoveryFinished != true {
            return [.state(typing.typedText.isEmpty ? "Type a label" : "Typed \(typing.typedText)"),
                    .state("Checking controls…"), .instruction("Wait to confirm")]
        }
        return quickStatus(typing, context: quickStatusContext(session), refused: refused)
    }

    private func quickStatus(_ typing: QuickModeTypingState,
                             context: QuickStatusContext,
                             refused: PointerSelection? = nil,
                             selection planned: PointerSelection? = nil) -> [OverlayStatusFragment] {
        let opening = typing.searchQuery == nil && typing.typedText.isEmpty
        let close = OverlayStatusFragment.instruction("Escape to close", compact: opening ? "" : nil)
        var heading: [OverlayStatusFragment] = [.state("Quick Mode", compact: opening ? "" : nil)]
        if let query = typing.searchQuery {
            heading.append(query.isEmpty ? .instruction("Type a name") : .state("Search \(query)"))
            if !query.isEmpty, typing.selectedHint == nil {
                heading.append(typing.visibleHints.isEmpty ? .state("No matches") : .instruction("Keep typing"))
            }
            heading.append(.instruction("Delete for labels"))
        } else if typing.typedText.isEmpty {
            let key = KeyLegends.glyph(forKey: QuickModeSearch.startKey)
            heading.append(.instruction(typing.searchIsAvailable ? "Type a label, or \(key) to search" : "Type a label",
                                        compact: typing.searchIsAvailable ? "[\(key)] Search" : ""))
        } else {
            heading.append(.state("Typed \(typing.typedText)"))
            if typing.invalidLabel { heading.append(.state("No matches · Delete to correct")) }
        }
        if opening {
            if context.inArea { heading.append(.instruction("Delete for whole window")) }
            else if context.bindings.command(forPhysicalKey: "Tab") == nil {
                heading.append(.instruction("Tab for area"))
            }
            if context.enabled && context.bindings.command(forPhysicalKey: "B") == nil &&
                typing.catalog.hints.contains(where: { $0.candidate.role == .checkBox }) {
                heading.append(.instruction(context.continuous ? "B to stop" : "B to keep picking checkboxes"))
            }
        }
        if context.continuous { heading.append(.state("Repeat checkboxes")) }
        if typing.catalog.coverage == .verifiedSubset {
            heading.append(.state("Some controls unavailable"))
        }
        if !context.enabled {
            return heading + [.state("Clicks off · Esc, then turn on in the menu", compact: "Clicks off")]
        }
        let bindings = context.bindings
        guard !bindings.isLegacyClickLayout else {
            return typing.selectedHint == nil
                ? heading + [close]
                : heading + [.instruction("Space to click"), close]
        }
        if let refused {
            return heading + [.state("\(Self.quickSelectionText(refused)) isn't available in Quick Mode"), close]
        }
        let selection = planned ?? context.selection
        var selectionText = Self.quickSelectionText(selection)
        if InteractionEngine.plannedPointerAction(
            for: selection, explicit: false, allowSelectedAuxiliaryClicks: true
        ) == nil {
            selectionText += " unavailable"
        }
        // The selected action and its availability are state; only the
        // confirm key that teaches how to act is a hint.
        // While searching, a letter or digit confirmation key is text, so it
        // is not taught.
        let confirmStillActs = typing.searchQuery == nil
            || !QuickModeSearch.belongsToSearch(bindings.confirmKey)
        let confirm = confirmStillActs
            ? OverlayStatusFragment.state(selectionText, instructionPrefix: "\(bindings.confirmKeyName): ",
                                          compact: opening && selection == .default ? "" : nil)
            : OverlayStatusFragment.state(selectionText)
        guard typing.selectedHint != nil else {
            return heading + [confirm, close]
        }
        if supportsExtendedSelection, typing.searchQuery == nil, typing.selectedHint?.candidate.role == .selectableItem,
           let key = bindings.primarySingleKey, bindings.command(forPhysicalKey: "Tab") == nil {
            if context.extendsSelection {
                let click = InOverlayActionBindings.displayName(forPhysicalKey: key)
                return heading + [.state("Extend selection"), .instruction("\(click) to Shift-click · Tab to cancel"), close]
            }
            heading.append(.instruction("Tab to extend selection"))
        }
        let direct: [OverlayStatusFragment] = [
            bindings.primarySingleKey.map { OverlayStatusFragment.instruction("\(InOverlayActionBindings.displayName(forPhysicalKey: $0)) to click") },
            bindings.primaryDoubleKey.map { OverlayStatusFragment.instruction("\(InOverlayActionBindings.displayName(forPhysicalKey: $0)) to double-click") },
            bindings.middleSingleKey.map { OverlayStatusFragment.instruction("\(InOverlayActionBindings.displayName(forPhysicalKey: $0)) to middle-click") },
        ].compactMap { $0 }
        // While searching, letters are text, so only keys that still act are taught.
        guard typing.searchQuery == nil else {
            let stillActs = bindings.primarySingleKey.flatMap { key in
                QuickModeSearch.belongsToSearch(key) ? nil
                    : OverlayStatusFragment.instruction("\(InOverlayActionBindings.displayName(forPhysicalKey: key)) to click")
            }
            return heading + [stillActs].compactMap { $0 } + [confirm, close]
        }
        return heading + direct + [confirm, close]
    }

    private static func quickSelectionText(_ selection: PointerSelection) -> String {
        let button = switch selection.button {
        case .primary: "Primary"
        case .secondary: "Secondary"
        case .middle: "Middle"
        case .back: "Back"
        case .forward: "Forward"
        }
        switch selection.action {
        case .move:
            return "Move"
        case .drag:
            return "\(button) drag"
        case .click:
            let count = switch selection.clickCount {
            case 2: "double-click"
            case 3: "triple-click"
            default: "click"
            }
            return "\(button) \(count)"
        }
    }

    /// Must be called under the runtime lock. The presentation generation is
    /// renewed for each visible typing state, while label positions stay fixed.
    private func presentQuickFrameLocked(_ session: ActivePreviewSession) -> OverlayFrame? {
        guard let quick = session.quickMode,
              let environment,
              session.windowAuthority?.isCurrent == true,
              let reservation = presentationGenerationAuthority.reservePresentation(),
              let base = GridFrameFactory.makeGridFrame(
                presentationGeneration: reservation.generation,
                environment: environment,
                geometry: session.geometry,
                interaction: session.interactionEngine.snapshot, quickMode: true
              ),
              presentationGenerationAuthority.claim(reservation, for: presentationProducer)
        else { return nil }
        // The guard is asked before each comparison these reads make. A pass
        // it refuses is discarded whole and redone on the plain labels, so a
        // frame is never built from a partial or protected match.
        var hints: [OverlayQuickHint] = []
        for _ in 0..<2 {
            _ = dropQuickNamesIfProtectedLocked(session)
            guard let typing = quick.typing else { hints = quick.choosingArea ? quick.labels : []; break }
            let visible = Set(typing.visibleHints.map(\.candidate.token))
            let selected = typing.selectedHint?.candidate.token
            hints = zip(typing.catalog.hints, quick.labels).compactMap { hint, label in
                guard visible.contains(hint.candidate.token) else { return nil }
                return .init(text: label.text, position: label.position,
                             selected: selected == hint.candidate.token,
                             density: label.density)
            }
            if !typing.namesAreProtected { break }
        }
        // A frame filtered by a search carries its guard to the presenter,
        // which asks it once more at the moment the frame is shown.
        let searchGuard = quick.typing?.searchQuery != nil ? quick.typing?.nameGuard : nil
        let frame = base.annotatingQuickMode(.init(statusFragments: quick.status, hints: hints,
                                                   statusShelf: quick.statusShelf,
                                                   nameGuard: searchGuard))
        quick.frameGeneration = frame.presentationGeneration
        quick.revokeGesture()
        ownedPresentationReservation = reservation
        runtimeSnapshot = RuntimeSnapshot(phase: .previewing,
                                          activePresentationGeneration: frame.presentationGeneration)
        return frame
    }

    /// Whether Quick Mode may use control names right now. The app answers
    /// false while secure input is active. Set once, before `start`.
    public func setQuickSearchPermission(_ permission: @escaping @Sendable () -> Bool) {
        lock.withLock { quickSearchPermission = permission }
    }

    /// The one place names are given up. When the open catalog holds names
    /// and secure input is active, every name is forgotten, the kernel stops
    /// routing letters as search text and any armed gesture is revoked. It
    /// must run before anything reads a selection, because reading a
    /// searched selection compares names.
    ///
    /// Returns true when the labels were restored and must be redrawn; the
    /// caller presents that frame and treats its key as spent. While a
    /// confirmation is in flight or a click is pending, the names are
    /// forgotten silently and false is returned: that work holds its control
    /// by label, a redraw would strand it on a stale frame, and its own
    /// protection checks settle it.
    private func dropQuickNamesIfProtectedLocked(_ session: ActivePreviewSession) -> Bool {
        guard let quick = session.quickMode,
              let typing = quick.typing,
              typing.namesAreProtected || ((quick.continuous || quick.extendsSelection) && !typing.nameGuard.permits())
        else { return false }
        // Delayed search text cannot become a label on the plain catalog.
        let busy = quick.confirmationNonce != nil || session.pendingPointerEffect != nil
        let plain = busy ? typing.droppingNames() : typing.droppingNames().renewingEditFence()
        quick.previewFence = nil
        quick.typing = plain
        quick.continuous = false
        quick.extendsSelection = false
        safetyKernel.setQuickSearchActive(false, for: session.token)
        guard quick.confirmationNonce == nil, session.pendingPointerEffect == nil
        else { return false }
        quick.revokeGesture()
        quick.status = quickStatus(plain, session: session)
        return true
    }

    private func quickKeyPressed(_ key: String, admission: EarlyActionAdmission) {
        var restart: (ProvisionalSessionToken, UInt64, DesktopRect, DesktopRect?)?
        let result: QuickFrameResult? = lock.withLock {
            guard let token = admission.session,
                  runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == token,
                  let quick = session.quickMode, quick.generation == admission.quickGeneration,
                  quick.confirmationNonce == nil, session.pendingPointerEffect == nil,
                  session.windowAuthority?.isCurrent == true
            else { return nil }
            if dropQuickNamesIfProtectedLocked(session) { return quickFrameOrFailLocked(session) }

            let visible = admission.quickVisibleFrame != nil && admission.quickVisibleFrame == quick.frameGeneration &&
                quick.frameGeneration == runtimeSnapshot.visiblyPresentedGeneration
            let matrix = session.interactionEngine.keyMatrix
            let frame = session.geometry.targetFrame
            let enabled = environment?.capability.pointerEffects == true
            let opening = quick.typing?.searchQuery == nil && (quick.typing?.typedTokens.isEmpty ?? true)
            func replaceDiscovery(area: DesktopRect?, choosing: Bool) -> QuickFrameResult? {
                guard nextQuickSessionGeneration < .max else { return nil }
                nextQuickSessionGeneration += 1
                let replacement = RuntimeQuickMode(generation: nextQuickSessionGeneration)
                replacement.continuous = quick.continuous
                replacement.area = area
                replacement.choosingArea = choosing
                if choosing {
                    replacement.status = [.state("Choose an area"), .instruction("Type its key · Delete to go back")]
                    let texts = [replacement.status.statusText(showingHints: true)]
                    let size = environment?.theme.fontSize ?? 14
                    let display = session.geometry.display
                    let inside = QuickModeOverlayLayout.statusReservation(for: texts, in: frame, fontSize: size)
                    if (inside?.y ?? frame.y) - frame.y < frame.height * 0.875 + 12 {
                        replacement.statusShelf = QuickModeOverlayLayout.adjacentStatusShelf(
                            for: texts, scope: frame, display: display.frame,
                            usableArea: display.effectiveActiveFrame, fontSize: size)
                    }
                    let bottom = replacement.statusShelf == nil ? (inside?.y ?? frame.y) - frame.y - 12 : frame.height
                    guard frame.width >= 160, frame.height >= 96, bottom >= frame.height * 0.75 + 8 else {
                        quick.status = Self.quickClosingStatus("Not enough room for areas")
                        return quickFrameOrFailLocked(session)
                    }
                    replacement.labels = matrix.labels.enumerated().map { index, label in
                        let center = NormalizedGridPoint(x: (Double(index % 4) + 0.5) / 4,
                            y: min((Double(index / 4) + 0.5) / 4, bottom / frame.height))
                        return OverlayQuickHint(text: label, position: center, selected: false, density: .compact)
                    }
                } else {
                    replacement.status = Self.quickLoadingStatus(enabled: enabled)
                    restart = (token, replacement.generation, session.geometry.display.frame, area)
                }
                quickModeProvider?.cancel(sessionGeneration: quick.generation)
                safetyKernel.setQuickSearchActive(false, for: token)
                session.quickMode = replacement
                return quickFrameOrFailLocked(session)
            }
            if quick.choosingArea {
                guard visible else { return nil }
                if key == "Delete" || key == "Tab" { return replaceDiscovery(area: nil, choosing: false) }
                guard let index = matrix.keys.firstIndex(of: key) else { return nil }
                let area = DesktopRect(x: frame.x + Double(index % 4) * frame.width / 4,
                                       y: frame.y + Double(index / 4) * frame.height / 4,
                                       width: frame.width / 4, height: frame.height / 4)
                return replaceDiscovery(area: area, choosing: false)
            }
            if visible && opening && key == "Tab" {
                return replaceDiscovery(area: nil, choosing: true)
            }
            if visible && opening && quick.area != nil && key == "Delete" {
                return replaceDiscovery(area: nil, choosing: false)
            }
            guard let typing = quick.typing, let fence = admission.quickFence,
                  typing.fence == fence || quick.previewFence == fence else { return nil }
            if !supportsExtendedSelection, key == "Tab", typing.searchQuery == nil,
               typing.selectedHint?.candidate.role == .selectableItem {
                // Never let Tab followed by Space silently become an ordinary
                // click on a host that cannot post a modified mouse event.
                quick.previewFence = nil
                quick.typing = typing.readyForNextLabel()
                quick.continuous = false
                quick.status = [.state("Range selection unavailable"), .instruction("Type a label")]
                return quickFrameOrFailLocked(session)
            }
            if visible && typing.searchQuery == nil && quick.catalogIdentity != nil && enabled &&
                (key == "Tab" || key == GridInteractionConfiguration.macOSDefault.continuousToggleKey) &&
                typing.nameGuard.permits() {
                if key == "Tab", typing.selectedHint?.candidate.role == .selectableItem,
                   session.interactionEngine.actionBindings.primarySingleKey != nil {
                    quick.extendsSelection.toggle()
                    quick.continuous = false
                } else if opening && key == GridInteractionConfiguration.macOSDefault.continuousToggleKey &&
                            typing.catalog.hints.contains(where: { $0.candidate.role == .checkBox }) {
                    quick.continuous.toggle()
                } else {
                    return applyQuickEditLocked(key, typing: typing, session: session, quick: quick)
                }
                quick.status = quickStatus(typing, session: session)
                return quickFrameOrFailLocked(session)
            }
            return applyQuickEditLocked(key, typing: typing, session: session, quick: quick)
        }
        finishQuickFrame(result)
        if let (token, generation, scope, area) = restart {
            startQuickDiscovery(token: token, generation: generation, scope: scope, area: area)
        }
    }

    /// Edits operate on the last ordered state after the initial labels were
    /// shown. A press that can act still needs its own exact visible frame.
    private func applyQuickEditLocked(_ key: String, typing: QuickModeTypingState,
                                      session: ActivePreviewSession, quick: RuntimeQuickMode) -> QuickFrameResult? {
        guard case .accepted(let updated) = QuickModeReducer.reduce(
            typing, .init(fence: typing.fence, physicalKey: key)
        ) else {
            return dropQuickNamesIfProtectedLocked(session) ? quickFrameOrFailLocked(session) : nil
        }
        quick.extendsSelection = false
        if updated.searchQuery != nil { quick.continuous = false }
        quick.typing = updated
        safetyKernel.setQuickSearchActive(updated.searchQuery != nil, for: session.token)
        quick.status = quickStatus(updated, session: session)
        return quickFrameOrFailLocked(session)
    }

    /// Arms one fresh press on the exact visible selected hint. The action is
    /// fixed now: a direct key's explicit selection, or Quick's own selection
    /// for the confirmation key. An unsupported selection is refused visibly.
    private func armQuickConfirmation(admission: EarlyActionAdmission,
                                      direct: DirectActionPress?) {
        let refusal: QuickFrameResult? = lock.withLock {
            if direct == nil, armQuickGridHandoffLocked(admission) { return nil }
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  session.token == admission.session,
                  let quick = session.quickMode,
                  let generation = admission.quickEligibleGeneration,
                  generation == quick.frameGeneration,
                  generation == runtimeSnapshot.activePresentationGeneration,
                  generation == runtimeSnapshot.visiblyPresentedGeneration,
                  admission.quickGestureRevision == quick.gestureRevision,
                  environment?.capability.pointerEffects == true,
                  session.windowAuthority?.isCurrent == true,
                  session.pendingPointerEffect == nil
            else { return nil }
            // Nothing is armed once secure input is active while names are
            // held. The names go, and the labels are shown again. This comes
            // before the selection is read, which compares names.
            if dropQuickNamesIfProtectedLocked(session) { return quickFrameOrFailLocked(session) }
            guard quick.typing?.selectedHint != nil else {
                return dropQuickNamesIfProtectedLocked(session) ? quickFrameOrFailLocked(session) : nil
            }
            if let direct, session.directActionOrigin != direct { return nil }
            if quick.extendsSelection && direct?.command != .primarySingle {
                quick.extendsSelection = false
                guard let typing = quick.typing else { return nil }
                quick.status = quickStatus(typing, session: session)
                return quickFrameOrFailLocked(session)
            }
            let selection = direct?.selection ?? quick.selection
            guard let action = InteractionEngine.plannedPointerAction(
                for: selection, explicit: direct != nil,
                allowSelectedAuxiliaryClicks: !session.interactionEngine.actionBindings.isLegacyClickLayout
            ) else {
                guard let typing = quick.typing else { return nil }
                quick.status = quickStatus(typing, session: session, refused: selection)
                return quickFrameOrFailLocked(session)
            }
            quick.armedGeneration = generation
            quick.armedRevision = quick.gestureRevision
            quick.armedAction = RuntimeArmedAction(action: action, direct: direct)
            return nil
        }
        finishQuickFrame(refusal)
    }

    /// Typed local selection for Quick Mode only. It is a status change, so
    /// the new frame revokes any armed gesture like every Quick frame.
    private func cycleQuickSelection(_ event: InteractionEvent,
                                     session token: ProvisionalSessionToken?,
                                     fence: QuickModeFence?) {
        let result: QuickFrameResult? = lock.withLock {
            guard let token, let fence,
                  runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == token,
                  !session.interactionEngine.actionBindings.isLegacyClickLayout,
                  let quick = session.quickMode,
                  let typing = quick.typing, typing.fence == fence,
                  quick.confirmationNonce == nil,
                  quick.frameGeneration == runtimeSnapshot.visiblyPresentedGeneration,
                  session.pendingPointerEffect == nil
            else { return nil }
            if dropQuickNamesIfProtectedLocked(session) { return quickFrameOrFailLocked(session) }
            quick.extendsSelection = false
            switch event {
            case .cycleAction: quick.selection = quick.selection.cyclingAction()
            case .cycleButton: quick.selection = quick.selection.cyclingButton()
            case .cycleClickCount: quick.selection = quick.selection.cyclingClickCount()
            default: return nil
            }
            quick.status = quickStatus(typing, session: session)
            return quickFrameOrFailLocked(session)
        }
        finishQuickFrame(result)
    }

    /// Arms a grid handoff from one fresh unmodified confirm-key press on the
    /// visible settled refusal. Direct keys never reach this; a selected hint
    /// keeps the ordinary confirmation path.
    private func armQuickGridHandoffLocked(_ admission: EarlyActionAdmission) -> Bool {
        guard runtimeSnapshot.phase == .previewing,
              let session = activePreviewSession,
              session.token == admission.session,
              let quick = session.quickMode,
              quick.typing == nil, quick.gridHandoffOffered,
              quick.confirmationNonce == nil,
              let generation = admission.quickGridHandoffGeneration,
              generation == quick.frameGeneration,
              generation == runtimeSnapshot.activePresentationGeneration,
              generation == runtimeSnapshot.visiblyPresentedGeneration,
              admission.quickGestureRevision == quick.gestureRevision,
              session.windowAuthority?.isCurrent == true,
              session.pendingPointerEffect == nil
        else { return false }
        quick.armedGeneration = generation
        quick.armedRevision = quick.gestureRevision
        quick.armedGridHandoff = true
        return true
    }

    /// The matching release ends Quick and requests a fresh ordinary Window
    /// grid, following the Dialog fresh-grid return. Nothing moves or clicks:
    /// the new token re-queries the currently focused window under its own
    /// guards and still needs a new grid selection. No Quick authority carries over.
    private func beginQuickGridHandoff(admission: EarlyActionAdmission, modified: Bool) -> Bool {
        let handoff: (generation: UInt64?, delivery: PendingRuntimeStatus,
                      fresh: ProvisionalSessionToken?)? = lock.withLock {
            guard !modified,
                  runtimeSnapshot.phase == .previewing,
                  let environment,
                  let session = activePreviewSession,
                  session.token == admission.session,
                  let quick = session.quickMode,
                  quick.armedGridHandoff,
                  quick.typing == nil, quick.gridHandoffOffered,
                  quick.confirmationNonce == nil,
                  let generation = quick.armedGeneration,
                  generation == admission.quickGridHandoffGeneration,
                  generation == quick.frameGeneration,
                  generation == runtimeSnapshot.activePresentationGeneration,
                  generation == runtimeSnapshot.visiblyPresentedGeneration,
                  quick.armedRevision == admission.quickGestureRevision,
                  quick.gestureRevision == admission.quickGestureRevision,
                  session.windowAuthority?.isCurrent == true,
                  session.pendingPointerEffect == nil
            else { return nil }
            quick.revokeGesture()
            _ = safetyKernel.endSession(session.token)
            clearActivePreviewSessionLocked(); safetyKernel.forceFailOpen()
            let releasedGeneration = releaseOwnedPresentationLocked()
            let delivery = prepareStatusDeliveryLocked(transitionToCurrentReadiness(environment))
            let fresh = runtimeSnapshot.phase == .ready
                ? safetyKernel.beginExplicitTargeting(.grid) : nil
            return (releasedGeneration, delivery, fresh)
        }
        guard let handoff else { return false }
        if let generation = handoff.generation { overlayPresenter.hide(generation: generation) }
        publishStatus(handoff.delivery)
        if let fresh = handoff.fresh {
            _ = beginWindowActivation(fresh, requestedRouting: .consume)
        }
        return true
    }

    private func releaseQuickConfirmation(admission: EarlyActionAdmission,
                                          modified: Bool,
                                          direct: DirectActionPress?) {
        if direct == nil, beginQuickGridHandoff(admission: admission, modified: modified) { return }
        var protectionFrame: QuickFrameResult?
        struct Confirmation {
            let identity: UUID
            let hint: QuickModeHint
            let nonce: UUID
            let token: ProvisionalSessionToken
            let generation: UInt64
            let action: PointerAction
            let extendsSelection: Bool
            let continuous: Bool
        }
        let work: Confirmation? = lock.withLock {
            // Secure input may have begun between the press and this release.
            if let session = activePreviewSession, session.token == admission.session,
               dropQuickNamesIfProtectedLocked(session) {
                protectionFrame = quickFrameOrFailLocked(session)
                return nil
            }
            guard !modified,
                  runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  session.token == admission.session,
                  let quick = session.quickMode,
                  let catalogIdentity = quick.catalogIdentity,
                  let generation = quick.armedGeneration,
                  generation == admission.quickEligibleGeneration,
                  generation == quick.frameGeneration,
                  generation == runtimeSnapshot.activePresentationGeneration,
                  generation == runtimeSnapshot.visiblyPresentedGeneration,
                  quick.armedRevision == admission.quickGestureRevision,
                  quick.gestureRevision == admission.quickGestureRevision,
                  let armed = quick.armedAction,
                  armed.direct == direct,
                  let typing = quick.typing,
                  environment?.capability.pointerEffects == true,
                  session.windowAuthority?.isCurrent == true
            else { return nil }
            // The guard is asked inside each of these reads. A refusal ends
            // the gesture and restores the labels.
            func refused() -> Confirmation? {
                if dropQuickNamesIfProtectedLocked(session) {
                    protectionFrame = quickFrameOrFailLocked(session)
                }
                return nil
            }
            guard let hint = typing.selectedHint else { return refused() }
            if typing.searchQuery != nil || hint.candidate.role != .checkBox ||
                armed.action != .singleClick(.primary) { quick.continuous = false }
            guard !quick.extendsSelection || (supportsExtendedSelection && direct?.command == .primarySingle &&
                typing.searchQuery == nil && hint.candidate.role == .selectableItem &&
                armed.action == .singleClick(.primary)) else { return refused() }
            quick.revokeGesture()
            // The reducer's confirmation token is abstract; every bound
            // confirmation or direct key confirms through the same state.
            guard case .accepted(let confirming) = QuickModeReducer.reduce(
                typing, .init(fence: typing.fence, physicalKey: QuickModeReducer.confirmKey)
            ) else { return refused() }
            // From here the control is held by its label. A match found by
            // name is not compared again while the confirmation is in flight.
            quick.typing = confirming.pinned(to: hint)
            let nonce = UUID()
            quick.confirmationNonce = nonce
            return Confirmation(identity: catalogIdentity, hint: hint, nonce: nonce,
                token: session.token, generation: generation, action: armed.action,
                extendsSelection: quick.extendsSelection, continuous: quick.continuous)
        }
        finishQuickFrame(protectionFrame)
        guard let work, let provider = quickModeProvider else { return }
        // A123. This release commits the click. Its routing revision is bound
        // now, before the control check and the window proof, so a shortcut
        // or mode key routed during either refuses the click's presses.
        let committedAt = admission.routedAt
        provider.confirm(catalogIdentity: work.identity, hint: work.hint) { [weak self] outcome in
            self?.quickConfirmationCompleted(token: work.token, generation: work.generation,
                nonce: work.nonce, hint: work.hint, action: work.action, committedAt: committedAt,
                extendsSelection: work.extendsSelection, continuous: work.continuous, outcome: outcome)
        }
    }

    private func quickConfirmationCompleted(
        token: ProvisionalSessionToken, generation: UInt64, nonce: UUID,
        hint: QuickModeHint, action: PointerAction, committedAt: UInt64?,
        extendsSelection: Bool, continuous: Bool,
        outcome: RuntimeQuickModeConfirmation
    ) {
        let result: (PointerEffectRequest?, QuickFrameResult?) = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  session.token == token,
                  let quick = session.quickMode,
                  quick.confirmationNonce == nonce,
                  quick.frameGeneration == generation,
                  runtimeSnapshot.activePresentationGeneration == generation,
                  runtimeSnapshot.visiblyPresentedGeneration == generation,
                  session.windowAuthority?.isCurrent == true
            else { return (nil, nil) }
            // Protection first. The selection is held by label, so checking
            // it compares no name either way.
            _ = dropQuickNamesIfProtectedLocked(session)
            guard quick.typing?.selectedHint?.candidate.token == hint.candidate.token
            else { return (nil, nil) }
            quick.confirmationNonce = nil
            switch outcome {
            case .confirmed(let confirmed):
                // A control that carries a name is clicked only while names
                // may be used, at this point and again at submission. There
                // the live reads (the provider's and the name guard's) run
                // in the blocking phase; the bounded check that follows
                // reads only the control proof and both refusal latches.
                let nameGuard = quick.typing?.nameGuard ?? QuickModeNameGuard(quickSearchPermission)
                let named = hint.searchName != nil || extendsSelection || continuous
                if confirmed.point == hint.advisoryActionPoint,
                   quick.extendsSelection == extendsSelection, quick.continuous == continuous,
                   !named || nameGuard.permits(),
                   let request = makeQuickPointerEffectRequestIfReady(
                    session: session, generation: generation,
                    point: confirmed.point, action: action, committedAt: committedAt,
                    probe: { confirmed.submissionProbe() && (!named || nameGuard.permits()) },
                    check: { confirmed.submissionCheck() && (!named || !nameGuard.hasRefused) }
                   ) {
                    return (request, nil)
                }
                quick.status = Self.quickClosingStatus("Control changed")
            case .changed:
                quick.status = Self.quickClosingStatus("Control changed")
            case .unavailable:
                quick.status = Self.quickClosingStatus("Control unavailable")
            }
            quick.typing = nil
            quick.continuous = false
            quick.extendsSelection = false
            safetyKernel.setQuickSearchActive(false, for: session.token)
            return (nil, quickFrameOrFailLocked(session))
        }
        if let request = result.0 { submitPointerEffect(request) }
        finishQuickFrame(result.1)
    }

    private func makeQuickPointerEffectRequestIfReady(
        session: ActivePreviewSession, generation: UInt64,
        point: DesktopPoint, action: PointerAction, committedAt: UInt64?,
        probe: @escaping @Sendable () -> Bool,
        check: @escaping @Sendable () -> Bool
    ) -> PointerEffectRequest? {
        guard let environment, environment.capability.pointerEffects,
              let quick = session.quickMode,
              session.pendingPointerEffect == nil,
              session.windowAuthority?.isCurrent == true,
              session.geometry.targetFrame.contains(point),
              let reservation = ownedPresentationReservation,
              reservation.generation == generation,
              presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer),
              check()
        else { return nil }
        nextPointerRequestGeneration &+= 1
        let request = PointerEffectRequest(
            effectID: nextPointerEffectID(),
            session: session.token,
            generations: PointerEffectGenerations(
                configuration: environment.configurationGeneration,
                display: environment.displaySnapshot.generation,
                desktopContext: environment.displaySnapshot.desktopContextGeneration,
                capability: environment.capability.generation,
                presentation: generation,
                request: nextPointerRequestGeneration
            ),
            plan: pointerEffectPlan(for: action, target: point),
            completionPolicy: quick.continuous ? .continueQuickSession : .endSession,
            routedAt: committedAt, extendsSelection: quick.extendsSelection
        )
        session.pendingPointerEffect = request
        session.pointerEffectSubmissionValidity = PointerEffectSubmissionValidity(
            guidedSubmissionCheck: check, guidedSubmissionProbe: probe,
            windowAuthority: session.windowAuthority
        )
        return request
    }

    private func presentationSucceeded(_ generation: UInt64) {
        if modalPresentationCompleted(generation, visible: true) { return }
        defer { reviewDragFeedbackSource?.deliverPending() }
        let result: (
            delivery: PendingRuntimeStatus?,
            request: PointerEffectRequest?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                runtimeSnapshot.activePresentationGeneration == generation
            else {
                return (nil, nil, nil)
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: generation
            ) {
                return (nil, nil, transition)
            }
            guard
                let reservation = ownedPresentationReservation,
                reservation.generation == generation
            else {
                return (nil, nil, nil)
            }
            guard let protectedResult = presentationGenerationAuthority
                .performWhileCurrent(
                    reservation,
                    for: presentationProducer,
                    {
                    runtimeSnapshot = RuntimeSnapshot(
                        phase: .previewing,
                        activePresentationGeneration: generation,
                        visiblyPresentedGeneration: generation
                    )
                    if let quick = activePreviewSession?.quickMode, quick.frameGeneration == generation,
                       quick.typing != nil {
                        quick.catalogWasVisible = true
                    }
                    refreshReviewFeedbackFrameLocked()
                    return (
                        prepareStatusDeliveryLocked(.previewActive),
                        makePointerEffectRequestIfReady(
                            presentationGeneration: generation
                        )
                    )
                    }
                )
            else {
                return (
                    nil,
                    nil,
                    preparePresentationOwnershipLossLocked(
                        presentationGeneration: generation
                    )
                )
            }
            return (
                protectedResult.0,
                protectedResult.1,
                nil
            )
        }
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        guard let delivery = result.delivery else { return }

        publishStatus(delivery)

        if let request = result.request { submitPointerEffect(request) }
        startSmartMoveIfReady(generation: generation)
        reconcileFreeModeMotion()
    }

    private func presentationUnavailable(_ generation: UInt64) {
        if modalPresentationCompleted(generation, visible: false) { return }
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus
        )? = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                runtimeSnapshot.activePresentationGeneration == generation
            else {
                return nil
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: generation
            ) {
                return transition
            }
            guard
                let reservation = ownedPresentationReservation,
                reservation.generation == generation
            else {
                return nil
            }
            guard presentationGenerationAuthority.performWhileCurrent(
                reservation,
                for: presentationProducer,
                { true }
            ) == true else {
                return preparePresentationOwnershipLossLocked(
                    presentationGeneration: generation
                )
            }
            return preparePreviewFailureLocked(fallback: .noDisplay)
        }
        guard let transition else { return }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
    }

    private func cancelPreview(
        session: ProvisionalSessionToken?,
        releaseUnconfirmed: Bool = false
    ) {
        let transition = lock.withLock {
            preparePreviewCancellationLocked(session: session, releaseUnconfirmed: releaseUnconfirmed)
        }
        deliverGuidancePresentation(transition.map { .failed($0) })
    }

    /// Shared cancellation custody; callers may retire authority atomically
    /// with input admission, then deliver hide/status outside the lock.
    private func preparePreviewCancellationLocked(
        session: ProvisionalSessionToken?,
        releaseUnconfirmed: Bool = false,
        reason: RuntimeUnavailableReason? = nil
    ) -> (generation: UInt64?, delivery: PendingRuntimeStatus)? {
        if let pending = pendingWindowActivation,
           session == nil || session == pending.token {
            pending.cancel(); pendingWindowActivation = nil
            safetyKernel.forceFailOpen()
            return (nil, prepareStatusDeliveryLocked(.previewReady))
        }
        guard
            runtimeSnapshot.phase == .previewing,
            (session.map { activePreviewSession?.token == $0 } ?? true)
        else {
            return nil
        }
        if safetyKernel.claimRuntimeHeartbeatWatchdogTrip() {
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            _ = advanceSafetyGenerationLocked()
            let generation = releaseOwnedPresentationLocked()
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return (
                generation,
                prepareStatusDeliveryLocked(
                    .unavailable(.runtimeHeartbeatStalled)
                )
            )
        }
        if let activePreviewSession {
            _ = safetyKernel.endSession(activePreviewSession.token)
        }
        clearActivePreviewSessionLocked()
        safetyKernel.forceFailOpen()
        let generation = releaseOwnedPresentationLocked()
        // A62: `releaseUnconfirmed` no longer chooses the status. Every
        // ending reads the debt through the shared gate, so an unconfirmed
        // release is never shown without a wait that can end it.
        return (generation, prepareReadinessAfterReleaseOnlyFailureLocked(reason: reason))
    }

    private func unavailableReason(
        for failure: RuntimeSafetyFailure
    ) -> RuntimeUnavailableReason {
        switch failure {
        case .accessibilityPermissionLost:
            .accessibilityPermissionLost
        case .inputMonitoringPermissionLost:
            .inputMonitoringPermissionLost
        case .pointerPostingPermissionLost:
            .pointerPostingPermissionLost
        case .tapFailure:
            .tapFailure
        case .systemSessionUnavailable:
            .systemSessionUnavailable
        }
    }

    private func terminalReasonLocked(
        fallback: RuntimeUnavailableReason
    ) -> RuntimeUnavailableReason {
        safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
            ? .runtimeHeartbeatStalled
            : fallback
    }

    private func advanceSafetyGenerationLocked() -> Bool {
        pendingEmergencyPracticeCompletion = nil
        guard !safetyGenerationExhausted, safetyGeneration < .max else {
            safetyGenerationExhausted = true
            return false
        }
        safetyGeneration += 1
        return true
    }

    private func permitsExplicitRecoveryLocked(
        _ token: RuntimeExplicitRecoveryToken?
    ) -> Bool {
        guard let token else { return false }
        return !safetyGenerationExhausted &&
            token.safetyGeneration == safetyGeneration
    }

    private func transitionToCurrentReadiness(
        _ environment: RuntimeEnvironment
    ) -> RuntimeStatus {
        if safetyKernel.claimRuntimeHeartbeatWatchdogTrip() {
            _ = advanceSafetyGenerationLocked()
            safetyKernel.forceFailOpen()
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return .unavailable(.runtimeHeartbeatStalled)
        }
        let unavailableReason = environmentReadinessFailure(for: environment)

        if let unavailableReason {
            _ = advanceSafetyGenerationLocked()
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return .unavailable(terminalReasonLocked(
                fallback: unavailableReason
            ))
        }

        safetyKernel.installIdlePolicy(idleInputPolicy(for: environment))
        safetyKernel.pointerEffectCapabilityDidRecover()
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return .previewReady
    }

    /// The native listener asks this on every event, even outside a session.
    /// Building the complete grid and motion key maps here would tax ordinary typing.
    private func activationBindings(for environment: RuntimeEnvironment) -> ActivationGestureBindings {
        ActivationGestureBindings(
                display: environment.activationGestures.display,
                window: activeWindowProvider == nil || !environment.windowGridHasOwnShortcut
                    ? nil : environment.activationGestures.window,
                quick: activeWindowProvider == nil || quickModeProvider == nil
                    ? nil : environment.activationGestures.quick,
                dialog: activeWindowProvider == nil || modalProvider == nil || environment.modalConfiguration == nil
                    ? nil : environment.activationGestures.dialog)
    }

    private func idleInputPolicy(
        for environment: RuntimeEnvironment
    ) -> IdleInputPolicy {
        let freeModeKeys = freeModeKeyMaps(for: environment)
        // Admission refuses a nil matrix; it never falls back to the default.
        let matrix = environment.gridKeyMatrix
        var policy = IdleInputPolicy(
            generation: environment.configurationGeneration,
            activation: environment.activation,
            windowActivation: activeWindowProvider == nil || !environment.windowGridHasOwnShortcut
                ? nil : environment.windowActivation,
            quickActivation: activeWindowProvider == nil || quickModeProvider == nil
                ? nil : environment.quickActivation,
            dialogActivation: activeWindowProvider == nil || modalProvider == nil || environment.modalConfiguration == nil ? nil : environment.dialogActivation,
            inOverlayActions: environment.inOverlayActions,
            selectionKeys: Set(matrix?.keys ?? []),
            activeKeys: matrix.map {
                GridInteractionConfiguration.macOSDefault.activeKeys(selecting: $0)
            } ?? [],
            displayCycleKeys: GridInteractionConfiguration.macOSDefault
                .displayCycleKeys,
            undoKey: GridInteractionConfiguration.macOSDefault.undoKey,
            earlyActionKey: GridInteractionConfiguration.macOSDefault
                .earlyActionKey,
            assistKey: GridInteractionConfiguration.macOSDefault.assistKey,
            actionCycleKey: GridInteractionConfiguration.macOSDefault
                .actionCycleKey,
            buttonCycleKey: GridInteractionConfiguration.macOSDefault
                .buttonCycleKey,
            clickCountCycleKey: GridInteractionConfiguration.macOSDefault
                .clickCountCycleKey,
            continuousToggleKey: GridInteractionConfiguration.macOSDefault
                .continuousToggleKey,
            repeatLastActionKey: environment.repeatLastActionKey,
            freeModeKey: GridInteractionConfiguration.macOSDefault.freeModeKey,
            gridModeKey: GridInteractionConfiguration.macOSDefault.gridModeKey,
            freeModeDirectionKeys: freeModeKeys.directions,
            freeModeScrollDirectionKeys: freeModeKeys.scroll,
            freeModeButtonKeys: freeModeKeys.buttons,
            freeModeSpeedKeys: freeModeKeys.speeds,
            nudgeArrowKeys: GridInteractionConfiguration.macOSDefault
                .nudgeArrowKeys,
            nudgeWASDKeys: GridInteractionConfiguration.macOSDefault
                .nudgeWASDKeys,
            enableWASDWhileHoldingSpace:
                (environment.nudgeConfiguration ?? nudgeConfiguration)
                    .enableWASDWhileHoldingSpace,
            activationGestures: activationBindings(for: environment)
        )
        let shortcut = IdleInputPolicy.freeShortcut
        if environment.directFreeModeEnabled,
           ![environment.activation, environment.windowActivation, environment.quickActivation,
             environment.dialogActivation].contains(where: {
                $0.physicalKey == shortcut.physicalKey && $0.modifiers.subtracting([.function]) == shortcut.modifiers
           }) {
            policy.freeActivation = shortcut
        }
        return policy
    }

    /// Absence supports existing explicit simulation injection. A composed
    /// snapshot installs all three maps from its one validated result and
    /// never borrows the default; readiness already refuses one without bindings.
    private func freeModeKeyMaps(
        for environment: RuntimeEnvironment
    ) -> (
        directions: [String: FreeModeDirection],
        speeds: [String: FreeModeSpeedModifier],
        scroll: [String: FreeModeScrollDirection],
        buttons: [String: FreeModeButton]
    ) {
        guard let snapshot = environment.freeModeConfiguration else {
            let grid = GridInteractionConfiguration.macOSDefault
            return (grid.freeModeDirectionKeys, grid.freeModeSpeedKeys,
                    grid.freeModeScrollDirectionKeys, grid.freeModeButtonKeys)
        }
        guard let bindings = snapshot.keyBindings else { return ([:], [:], [:], [:]) }
        return (bindings.directionKeys, bindings.speedKeys, bindings.scrollDirectionKeys, bindings.buttons.buttonKeys)
    }

    /// The one release-settlement gate (A46). Every status reaches the user
    /// through this delivery, so every return to Ready passes here: Escape,
    /// a failed Grid handoff, refresh, Resume, practice, window and guidance
    /// changes alike. A delivery that would leave the runtime Ready, either
    /// `.previewReady` or any notice published in the ready phase, first
    /// registers the settlement observer and then reads the kernel's whole
    /// release debt: recorded owners and presses posted but not yet
    /// recorded. The caller has already ended the session, so nothing new can
    /// add to that debt. While anything is owed, Ready would be untrue: the
    /// unconfirmed release shows instead, and Ready returns once, through
    /// `pointerReleaseConfirmed`, only while this report is still the current
    /// status in the same safety generation. Later Pause, Emergency, Quit or
    /// another fault supersedes it.
    ///
    /// A69. Every other status that stops Arpino (Pause, or a fault with its
    /// own reason and advice) is shown at once and keeps its reason. The
    /// same observe-then-read marks it as having the release pending while
    /// anything is owed (`releasePendingNotice`); the confirmation publishes
    /// it again without the mark. This is the one place either mark is set,
    /// and each new status replaces both.
    private func prepareStatusDeliveryLocked(
        _ status: RuntimeStatus
    ) -> PendingRuntimeStatus {
        var status = status
        var awaitsRelease = false
        var releasePending = false
        if status == .previewReady || runtimeSnapshot.phase == .ready {
            observePointerReleaseSettlementLocked()
            if !safetyKernel.pointerReleaseDebtIsSettled {
                status = releaseUnconfirmedStatusLocked()
                awaitsRelease = true
            }
        } else if Self.statusShowsReleaseBesideIt(status) {
            observePointerReleaseSettlementLocked()
            releasePending = !safetyKernel.pointerReleaseDebtIsSettled
        }
        let token = RuntimeStatusDeliveryToken()
        currentStatusDeliveryToken = token
        currentPreparedStatus = status
        // F69/A125. A grid, a Pause or a fault after a clash close
        // supersedes its explanation before anything could show it.
        if !RuntimeStatusDelivery.canExplainFreeModeClose(status) {
            pendingFreeModeKeyClash = nil
        }
        awaitedReleaseConfirmation = awaitsRelease ? (safetyGeneration, token) : nil
        releasePendingNotice = releasePending ? (token, runtimeSnapshot.phase) : nil
        return PendingRuntimeStatus(token: token, status: status)
    }

    /// A69. Pause and every fault reason. Not Ready or a grid (the gate
    /// above), not the release warning itself, and not Stopped or Quitting,
    /// which have their own refusal when a release is owed.
    private static func statusShowsReleaseBesideIt(_ status: RuntimeStatus) -> Bool {
        switch status {
        case .paused: true
        case .unavailable(let reason): reason != .pointerReleaseUnconfirmed
        case .previewReady, .previewActive, .stopped, .quitting: false
        }
    }

    /// A62. A release-only failure: the session has ended and the only
    /// problem is a release the kernel has not confirmed. It goes through
    /// the same observe-then-read gate as every other return to Ready, so
    /// a release confirmed before this read shows Ready at once, and one
    /// confirmed later restores Ready through `pointerReleaseConfirmed`.
    /// The failed click is never replayed.
    /// A117. With a reason, Ready says why the session ended; the same gate
    /// replaces it with the release warning while a release is owed.
    private func prepareReadinessAfterReleaseOnlyFailureLocked(
        reason: RuntimeUnavailableReason? = nil
    ) -> PendingRuntimeStatus {
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return prepareStatusDeliveryLocked(reason.map { .unavailable($0) } ?? .previewReady)
    }

    /// A117/F75. A reason that promises no click must survive both the
    /// kernel's submission record (including ordinary Grid plans) and the
    /// context path's ordered results. An unarmed pick can fail only on
    /// its own context. Never reconstruct the reason from the keys now held.
    private func clickRefusalReasonLocked(
        _ session: ActivePreviewSession,
        request: PointerEffectRequest,
        acknowledgement: PointerEffectAcknowledgement?
    ) -> RuntimeUnavailableReason? {
        guard let validity = session.pointerEffectSubmissionValidity else { return nil }
        if let acknowledgement {
            switch acknowledgement.outcome {
            case .committed, .cleanupUncertain: return nil
            case .rejected, .failedAndCleaned: break
            }
            if acknowledgement.certainty != .noOutputPosted,
               validity.mayHavePressed(request.plan) { return nil }
            if acknowledgement.refusedByShortcut { return .clickCancelledByKey }
        }
        return session.quickMode != nil && validity.refusedByContext ? .quickControlChanged : nil
    }

    private func publishStatus(_ delivery: PendingRuntimeStatus) {
        statusDeliveryLock.lock()
        defer {
            statusDeliveryLock.unlock()
            reviewDragFeedbackSource?.deliverPending()
        }
        // F69/A125. The one place a clash explanation is handed over: with
        // the current delivery, under the same lock as the currency check,
        // only to a Ready or release warning prepared after the close.
        // Deliveries are serialized here, so the receiver gets them in this
        // order and an older one can never carry a newer close's reason.
        let handover: RuntimeStatusDelivery? = lock.withLock {
            guard currentStatusDeliveryToken === delivery.token else { return nil }
            var clash: FreeModeKeyClash?
            if let pending = pendingFreeModeKeyClash,
               pending.before !== delivery.token,
               RuntimeStatusDelivery.canExplainFreeModeClose(delivery.status) {
                clash = pending.clash
                pendingFreeModeKeyClash = nil
            }
            return RuntimeStatusDelivery(status: delivery.status, freeModeKeyClash: clash)
        }
        if let handover { deliverStatus(handover) }
    }

    private func preparePreviewFailureLocked(
        fallback: RuntimeUnavailableReason
    ) -> (generation: UInt64?, delivery: PendingRuntimeStatus) {
        safetyKernel.forceFailOpen()
        _ = advanceSafetyGenerationLocked()
        clearActivePreviewSessionLocked()
        let generation = releaseOwnedPresentationLocked()
        runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
        let reason = terminalReasonLocked(fallback: fallback)
        return (
            generation,
            prepareStatusDeliveryLocked(.unavailable(reason))
        )
    }

    private func cyclePreviewDisplay(
        _ direction: DisplayCycleDirection,
        session: ProvisionalSessionToken
    ) {
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                activePreviewSession.token == session,
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                activePreviewSession.pendingPointerEffect == nil,
                activePreviewSession.freeModeEngine == nil,
                let nextDisplay = environment.displaySnapshot.cycledDisplay(
                    after: activePreviewSession.geometry.display.id,
                    direction: direction
                )
            else {
                return (nil, nil)
            }

            guard nextDisplay.id != activePreviewSession.geometry.display.id else {
                return (nil, nil)
            }
            guard let activeGeneration = runtimeSnapshot
                .activePresentationGeneration
            else {
                return (nil, nil)
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: activeGeneration
            ) {
                return (nil, transition)
            }
            guard let currentReservation = ownedPresentationReservation,
                  currentReservation.generation == activeGeneration
            else {
                return (nil, preparePreviewFailureLocked(fallback: .noDisplay))
            }
            safetyKernel.endNudgeInput()
            guard case .resolved(let geometry) =
                environment.overlayGeometryAuthority.resolve(
                    displayID: nextDisplay.id,
                    in: environment.displaySnapshot
                ),
                geometry.scope == .pointerSelectedDisplay
            else {
                return (nil, preparePreviewFailureLocked(fallback: .noDisplay))
            }

            let interactionEngine = InteractionEngine(
                nudgeConfiguration: activeNudgeConfiguration,
                pointerSelection: activePreviewSession.interactionEngine
                    .snapshot.pointerSelection,
                actionBindings: activePreviewSession.interactionEngine
                    .actionBindings,
                keyMatrix: activePreviewSession.interactionEngine.keyMatrix
            )
            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: geometry,
                    interaction: interactionEngine.snapshot
                ),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer,
                    replacing: currentReservation
                )
            else {
                return (nil, preparePresentationOwnershipLossLocked(
                    presentationGeneration: activeGeneration
                ) ?? preparePreviewFailureLocked(fallback: .noDisplay))
            }

            activePreviewSession.pointerEffectSubmissionValidity?.invalidate()
            retireGuidanceLocked(activePreviewSession)
            self.activePreviewSession = ActivePreviewSession(
                token: activePreviewSession.token,
                interactionEngine: interactionEngine,
                geometry: geometry
            )
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (frame, nil)
        }

        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        guard let frame = result.frame else { return }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
    }

    private func enterFreeMode(session: ProvisionalSessionToken, entryPoint: DesktopPoint?) {
        let nowNanoseconds = nudgeNowNanoseconds()
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?,
            autoOffTimer: RuntimeFreeModeAutoOffTimer?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                activePreviewSession.token == session,
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                activePreviewSession.pendingPointerEffect == nil,
                activePreviewSession.freeModeEngine == nil,
                activePreviewSession.interactionEngine.snapshot.nudge == nil
            else {
                return (nil, nil, nil)
            }
            activePreviewSession.pendingNudgeHold = nil
            activePreviewSession.activeNudgeHold = nil
            if environment.displaySnapshot.logicalDisplays.count > 1,
               entryPoint.flatMap({ environment.displaySnapshot.selectedDisplay(at: $0)?.id }) != activePreviewSession.geometry.display.id {
                let transition = preparePreviewCancellationLocked(session: session, reason: .freeModeDisplayMismatch)
                return (nil, transition, nil)
            }
            activePreviewSession.lastCommittedGridClick = nil
            activePreviewSession.gridRepeatProposal = nil
            activePreviewSession.resolvedTarget = nil
            activePreviewSession.resolvedPointerIntent = nil
            activePreviewSession.resolvedTriggerRelease = nil
            retireGuidanceLocked(activePreviewSession)
            activePreviewSession.interactionEngine.prepareForFreeMode()
            safetyKernel.endNudgeInput()
            guard let activeGeneration = runtimeSnapshot
                .activePresentationGeneration
            else {
                return (nil, nil, nil)
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: activeGeneration
            ) {
                return (nil, transition, nil)
            }
            guard let currentReservation = ownedPresentationReservation,
                  currentReservation.generation == activeGeneration
            else {
                return (
                    nil,
                    preparePreviewFailureLocked(fallback: .noDisplay),
                    nil
                )
            }
            // Absence supports existing explicit simulation injection. A
            // present failed projection never falls through to that value.
            let configuredMotion: RuntimeFreeModeMotionConfiguration?
            if let snapshot = environment.freeModeConfiguration {
                configuredMotion = snapshot.configuration
            } else {
                configuredMotion = freeModeMotionConfiguration
            }
            let motionConfiguration = configuredMotion.flatMap { configuration in
                environment.capability.pointerEffects &&
                    configuration.schedule != nil &&
                    (configuration.pointerLocation != nil ||
                     configuration.scrollConfiguration != nil)
                    ? configuration : nil
            }
            if motionConfiguration != nil,
               !safetyKernel.prepareFreeModeMotion(for: activePreviewSession.token) {
                return (nil, preparePreviewFailureLocked(fallback: .noDisplay), nil)
            }
            var engine = FreeModeEngine()
            let snapshot = engine.enter().withAutoOffState(
                freeModeAutoOffConfiguration.presentationState
            )
            var autoOffEngine = FreeModeAutoOffEngine(
                configuration: freeModeAutoOffConfiguration
            )
            let autoOffDeadline = autoOffEngine.begin(
                atNanoseconds: nowNanoseconds
            ).map {
                RuntimeFreeModeAutoOffDeadline(
                    session: activePreviewSession.token,
                    deadline: $0
                )
            }
            let autoOffTimer = autoOffDeadline.map { _ in
                RuntimeFreeModeAutoOffTimer(
                    session: activePreviewSession.token,
                    id: UUID()
                )
            }
            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: activePreviewSession.geometry,
                    interaction: activePreviewSession.interactionEngine.snapshot,
                    freeMode: snapshot,
                    freeModePendingDragOrigin:
                        activePreviewSession.freeModeActivationOrigin,
                    freeModeActivationOrigin:
                        activePreviewSession.freeModeActivationOrigin
                ),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer,
                    replacing: currentReservation
                )
            else {
                return (nil, preparePresentationOwnershipLossLocked(
                    presentationGeneration: activeGeneration
                ) ?? preparePreviewFailureLocked(fallback: .noDisplay), nil)
            }
            activePreviewSession.freeModeEngine = engine
            if let configuration = motionConfiguration {
                activePreviewSession.freeModeMotion = RuntimeFreeModeMotion(
                    configuration: configuration,
                    autoOffDeadline:
                        autoOffDeadline?.deadline.deadlineNanoseconds
                )
            }
            // Copy follows the motion just installed; it grants nothing.
            let enteredFrame = frame.annotatingFreeModeAvailability(
                freeModePresentationAvailabilityLocked(activePreviewSession, environment: environment)
            )
            activePreviewSession.freeModeAutoOffEngine = autoOffEngine
            activePreviewSession.freeModeAutoOffDeadline = autoOffDeadline
            activePreviewSession.freeModeAutoOffTimer = autoOffTimer
            activePreviewSession.freeModeAutoOffCancellation?.cancel()
            activePreviewSession.freeModeAutoOffCancellation = nil
            // Grid-only holds end at this admitted handoff. The kernel still
            // owns consumed releases; none may arm an action in the new mode.
            activePreviewSession.directActionOrigin = nil
            activePreviewSession.configuredConfirmationHeld = false
            safetyKernel.setFreeModeInputActive(true)
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (enteredFrame, nil, autoOffTimer)
        }
        presentFreeModeResult((result.frame, result.transition))
        if let timer = result.autoOffTimer {
            scheduleFreeModeAutoOffTimer(timer)
        }
    }

    private func returnToGridMode(session: ProvisionalSessionToken, handoff: GridModeHandoff?) {
        defer { reviewDragFeedbackSource?.deliverPending() }
        var dragCleanup: (owner: PointerDragOwner, handoff: GridModeHandoff)?
        var deferredOwnershipLoss: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                activePreviewSession.token == session,
                activePreviewSession.freeModeEngine != nil
            else {
                return (nil, nil)
            }
            guard let activeGeneration = runtimeSnapshot
                .activePresentationGeneration
            else {
                return (nil, nil)
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: activeGeneration
            ) {
                return (nil, transition)
            }
            guard let currentReservation = ownedPresentationReservation,
                  currentReservation.generation == activeGeneration
            else {
                return (nil, preparePreviewFailureLocked(fallback: .noDisplay))
            }
            let retiresReview = reviewDragPreparation?.context.session == session ||
                activePreviewSession.reviewContinuationPermit != nil
            if let motion = activePreviewSession.freeModeMotion {
                motion.cancelTimer()
                motion.resetMotion()
                motion.resetScroll()
                motion.command = UUID()
                motion.pendingLineScrolls.removeAll()
                activePreviewSession.pointerEffectSubmissionValidity?.invalidate()
                motion.drag?.pending?.validity.invalidate()
                if let drag = motion.drag {
                    if let binding = drag.review?.feedbackBinding {
                        binding.withdrawHeldFeedback()
                        reviewDragFeedbackSource?.record(binding: binding, state: .cleanupUnconfirmed,
                            owner: drag.owner, frameAuthority: reviewFeedbackFrameAuthority)
                    }
                    guard let handoff else {
                        return (nil, preparePreviewFailureLocked(fallback: .noDisplay))
                    }
                    // G has already revoked the old lease. A pending primitive
                    // drains through its ack; an idle hold waits for recovery.
                    motion.gridHandoff = handoff
                    if drag.pending == nil {
                        if let owner = drag.owner { dragCleanup = (owner, handoff) }
                        else { motion.drag = nil; motion.gridHandoff = nil }
                    }
                    if motion.drag != nil { return (nil, nil) }
                }
                if activePreviewSession.pendingPointerEffect != nil {
                    guard let handoff else {
                        return (nil, preparePreviewFailureLocked(fallback: .noDisplay))
                    }
                    motion.gridHandoff = handoff
                    return (nil, nil)
                }
            }
            if let handoff {
                guard let token = safetyKernel.acceptGridModeHandoff(handoff),
                      safetyKernel.bindPointerEffectLease(PointerEffectLease(
                        session: token,
                        configurationGeneration: environment.configurationGeneration,
                        displayGeneration: environment.displaySnapshot.generation,
                        desktopContextGeneration: environment.displaySnapshot.desktopContextGeneration,
                        capabilityGeneration: environment.capability.generation
                      ))
                else { return (nil, preparePreviewFailureLocked(fallback: .noDisplay)) }
                if reviewDragPreparation?.context.session == session {
                    reviewDragPreparation?.invalidate()
                    reviewDragPreparation = nil
                }
                activePreviewSession.reviewContinuationPermit = nil
                activePreviewSession.token = token
            }
            activePreviewSession.freeModeMotion?.autoOffAuthority.invalidate()
            activePreviewSession.freeModeMotion = nil
            activePreviewSession.freeModeEngine = nil
            activePreviewSession.freeModeAutoOffEngine = nil
            activePreviewSession.freeModeAutoOffDeadline = nil
            activePreviewSession.freeModeAutoOffTimer = nil
            activePreviewSession.freeModeAutoOffCancellation?.cancel()
            activePreviewSession.freeModeAutoOffCancellation = nil
            safetyKernel.setFreeModeInputActive(false)
            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: activePreviewSession.geometry,
                    interaction: activePreviewSession.interactionEngine.snapshot
                )
            else {
                return (nil, preparePresentationOwnershipLossLocked(
                    presentationGeneration: activeGeneration
                ) ?? preparePreviewFailureLocked(fallback: .noDisplay))
            }
            if retiresReview {
                guard let notification = presentationGenerationAuthority.claimDeferringOwnershipLoss(
                    reservation, for: presentationProducer, replacing: currentReservation
                ) else {
                    return (nil, preparePresentationOwnershipLossLocked(
                        presentationGeneration: activeGeneration
                    ) ?? preparePreviewFailureLocked(fallback: .noDisplay))
                }
                deferredOwnershipLoss = notification
            } else {
                guard presentationGenerationAuthority.claim(
                    reservation, for: presentationProducer, replacing: currentReservation
                ) else {
                    return (nil, preparePresentationOwnershipLossLocked(
                        presentationGeneration: activeGeneration
                    ) ?? preparePreviewFailureLocked(fallback: .noDisplay))
                }
            }
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (frame, nil)
        }
        deferredOwnershipLoss?.deliver()
        presentFreeModeResult(result)
        if let dragCleanup, let kernel = safetyKernel as? any RuntimePointerDragControlling {
            kernel.invalidateDrag(dragCleanup.owner) { [weak self] safe in
                guard let self else { return }
                let current = self.lock.withLock {
                    guard self.activePreviewSession?.token == session,
                          let motion = self.activePreviewSession?.freeModeMotion,
                          motion.gridHandoff == dragCleanup.handoff,
                          motion.drag?.owner == dragCleanup.owner else { return false }
                    motion.drag = nil
                    motion.gridHandoff = nil
                    return true
                }
                guard current else { return }
                if safe { self.returnToGridMode(session: session, handoff: dragCleanup.handoff) }
                else { self.cancelPreview(session: session) }
            }
        }
    }

    private func updateFreeModeDirection(
        _ direction: FreeModeDirection,
        isHeld: Bool,
        nowNanoseconds: UInt64,
        session: ProvisionalSessionToken,
        press: HeldPress? = nil
    ) {
        updateFreeMode(nowNanoseconds: nowNanoseconds, session: session,
                       heldDown: isHeld ? .some(press) : nil,
                       releasing: isHeld ? nil : HeldContributions(directions: [direction])) { engine in
            (
                isHeld ? engine.hold(direction) : engine.release(direction),
                nil
            )
        }
    }

    private func updateFreeModeScrollDirection(
        _ direction: FreeModeScrollDirection,
        isHeld: Bool,
        nowNanoseconds: UInt64,
        session: ProvisionalSessionToken,
        press: HeldPress? = nil
    ) {
        updateFreeMode(
            nowNanoseconds: nowNanoseconds,
            session: session,
            initialLineScroll: isHeld ? direction : nil,
            heldDown: isHeld ? .some(press) : nil,
            releasing: isHeld ? nil : HeldContributions(scrollDirections: [direction])
        ) { engine in
            (
                isHeld
                    ? engine.holdScroll(direction)
                    : engine.releaseScroll(direction),
                nil
            )
        }
    }

    private func updateFreeModeButton(
        _ button: FreeModeButton,
        isHeld: Bool,
        nowNanoseconds: UInt64,
        session: ProvisionalSessionToken,
        press: HeldPress? = nil,
        committedAt: UInt64?
    ) {
        updateFreeMode(nowNanoseconds: nowNanoseconds, session: session,
                       heldDown: isHeld ? .some(press) : nil,
                       buttonRelease: isHeld ? nil : press, committedAt: committedAt) { engine in
            if isHeld {
                return (engine.pressButton(button), nil)
            }
            let result = engine.releaseButtonWithGestureIntent(button)
            return (result.snapshot, result.gestureIntent)
        }
    }

    private func updateFreeModeSpeed(
        _ speed: FreeModeSpeedModifier,
        isHeld: Bool,
        nowNanoseconds: UInt64,
        session: ProvisionalSessionToken,
        press: HeldPress? = nil
    ) {
        updateFreeMode(nowNanoseconds: nowNanoseconds, session: session,
                       heldDown: isHeld ? .some(press) : nil,
                       releasing: isHeld ? nil : HeldContributions(speeds: [speed])) { engine in
            (
                isHeld ? engine.holdSpeed(speed) : engine.releaseSpeed(speed),
                nil
            )
        }
    }

    /// `heldDown` is set for a held-key down and names the press it began
    /// (A57): that down takes effect only while its press is current, under
    /// the runtime lock, so it cannot follow its own settled release.
    ///
    /// `releasing` is set for the release of a movement, scroll or speed
    /// hold, whatever its source: a seen key-up, a check that found the key
    /// up, or the reconciliation of an unsupported hold (A65). The release
    /// takes effect only if no current press still supports it, read from
    /// the kernel under the runtime lock in this same transition, so a
    /// release decided before a re-press cannot erase the newer hold. The
    /// kernel's current presses are the one account; the engine follows it.
    /// A pointer-button release is never held back: it always clicks or drops.
    /// A123. `committedAt` is the routing revision of a pointer-button key's
    /// press or release: a drag that press begins, or a click that release
    /// makes, carries it to the down's final decision.
    private func updateFreeMode(
        nowNanoseconds: UInt64,
        session: ProvisionalSessionToken,
        initialLineScroll: FreeModeScrollDirection? = nil,
        heldDown: HeldPress?? = nil,
        releasing: HeldContributions? = nil,
        buttonRelease: HeldPress? = nil,
        committedAt: UInt64? = nil,
        _ reduce: (inout FreeModeEngine) -> (
            snapshot: FreeModeSnapshot,
            gestureIntent: FreeModeButtonGestureIntent?
        )
    ) {
        defer { reviewDragFeedbackSource?.deliverPending() }
        // A56. Every hold is checked on its own schedule from its down on.
        defer { if heldDown != nil { armHeldInputCheck(session: session) } }
        var deferredOwnershipLoss: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?,
            autoOffTimer: RuntimeFreeModeAutoOffTimer?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                activePreviewSession.token == session,
                activePreviewSession.freeModeMotion?.gridHandoff == nil,
                activePreviewSession.freeModeMotion?.pendingClick == nil,
                var engine = activePreviewSession.freeModeEngine
            else { return (nil, nil, nil) }
            guard let activeGeneration = runtimeSnapshot
                .activePresentationGeneration
            else {
                return (nil, nil, nil)
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: activeGeneration
            ) {
                return (nil, transition, nil)
            }
            guard let currentReservation = ownedPresentationReservation,
                  currentReservation.generation == activeGeneration
            else {
                return (
                    nil,
                    preparePreviewFailureLocked(fallback: .noDisplay),
                    nil
                )
            }
            if activePreviewSession.dedicatedDrag?.awaitsFirstHeldFrame == true {
                // A72 and A119. Until its first Held frame a dedicated drag
                // owns the frame and the output. Key changes stay in the
                // kernel's record, and that frame takes exactly the live keys
                // (`matchFreeEngineToLiveKeysLocked`). A held-key check that
                // finds an engine hold unsupported meanwhile changes nothing
                // here, so it never replaces the frame a drag-key tap began on.
                return (nil, nil, nil)
            }
            if let heldDown, let kernel = safetyKernel as? any RuntimeHeldInputConfirming {
                // The kernel lock nests under this one, in the usual order.
                guard let press = heldDown, kernel.isHeldPressCurrent(press, session: session)
                else { return (nil, nil, nil) }
            }
            if let releasing, let kernel = safetyKernel as? any RuntimeHeldInputConfirming,
               let supported = kernel.heldContributions(for: session),
               !supported.directions.isDisjoint(with: releasing.directions) ||
                !supported.scrollDirections.isDisjoint(with: releasing.scrollDirections) ||
                !supported.speeds.isDisjoint(with: releasing.speeds) {
                // A65. A current press still holds this: keep it.
                return (nil, nil, nil)
            }
            // Return and the ordinary primary are distinct physical
            // presses. A delayed release of either can never settle the other.
            func isExitKey(_ key: String) -> Bool {
                let actions = environment.inOverlayActions
                guard !actions.isLegacyClickLayout, key == actions.confirmKey else { return false }
                return key == FreeModeButtonBindings.clickAndExitKey(
                    in: environment.freeModeConfiguration?.keyBindings ?? .macOSDefault, actions: actions)
            }
            if let buttonRelease {
                let armed = activePreviewSession.freeModeMotion?.clickAndExitPress
                if armed != nil || isExitKey(buttonRelease.key) {
                    guard armed == buttonRelease else { return (nil, nil, nil) }
                }
            }
            let previous = engine.snapshot
            let reduction = reduce(&engine)
            let reducedSnapshot = reduction.snapshot
            guard reducedSnapshot != previous else { return (nil, nil, nil) }
            // The confirm key is a separate tap, never a drag origin.
            // Require a visible neutral frame and refuse any overlapping
            // gesture. A reserved review drag may only use its own button.
            if previous.pendingButton == nil, reducedSnapshot.pendingButton == .primary,
               let heldDown, let press = heldDown, isExitKey(press.key) {
                guard let motion = activePreviewSession.freeModeMotion, motion.motionEnabled
                else { return (nil, nil, nil) }
                guard motion.drag == nil, motion.sampling == nil,
                      activePreviewSession.pendingPointerEffect == nil,
                      activePreviewSession.dedicatedDrag == nil,
                      reviewDragPreparation == nil, motion.pendingLineScrolls.isEmpty,
                      previous.heldDirections.isEmpty, previous.heldScrollDirections.isEmpty,
                      previous.heldSpeedModifiers.isEmpty,
                      runtimeSnapshot.visiblyPresentedGeneration == activeGeneration
                else { return (nil, preparePreviewCancellationLocked(session: session), nil) }
                motion.clickAndExitPress = press
            } else if let armed = activePreviewSession.freeModeMotion?.clickAndExitPress {
                guard buttonRelease == armed, case .click(.primary) = reduction.gestureIntent else {
                    return (nil, preparePreviewCancellationLocked(session: session), nil)
                }
            }
            let consumingReview: RuntimeReviewDragState?
            if let review = reviewDragPreparation, review.currentPhase != .consumed {
                guard review.currentPhase == .bound,
                      reviewDragStateIsCurrentLocked(review, nowNanoseconds: nowNanoseconds),
                      previous.pendingButton == nil,
                      let button = reducedSnapshot.pendingButton,
                      pointerButton(for: button) == review.context.button,
                      reducedSnapshot.heldDirections == previous.heldDirections,
                      reducedSnapshot.heldScrollDirections == previous.heldScrollDirections,
                      reducedSnapshot.heldSpeedModifiers == previous.heldSpeedModifiers,
                      review.consume()
                else {
                    review.invalidate()
                    return (nil, preparePreviewFailureLocked(fallback: .noDisplay), nil)
                }
                consumingReview = review
            } else { consumingReview = nil }
            activePreviewSession.freeModeEngine = engine
            if let motion = activePreviewSession.freeModeMotion {
                motion.command = UUID()
                motion.cancelTimer()
                motion.tickStartedAt = nil
                // A87 and A112. A tick's move not yet past its final check,
                // drag step or not, is withheld by the kernel there if the
                // routed keys no longer give the movement it was made for.
                let scrollDirectionChanged = previous.scrollDirection !=
                    reducedSnapshot.scrollDirection
                let speedChanged = previous.speedClass != reducedSnapshot.speedClass
                if previous.direction != reducedSnapshot.direction || (speedChanged && motion.drag != nil) {
                    motion.resetMotion()
                } else if speedChanged {
                    motion.changeSpeed(to: reducedSnapshot)
                }
                if scrollDirectionChanged { motion.resetScroll() }
                // A118. A drag whose button key is already up still waits for
                // its up; a fresh press made then keeps its first line. The
                // drag owns reconciliation until that up's successful
                // acknowledgement, and the line then needs a newer visible
                // frame, its own live press and its final claim.
                if let direction = initialLineScroll, motion.hasScroll,
                   motion.drag == nil || motion.drag?.releaseRequested == true,
                   reducedSnapshot.heldScrollDirections.contains(direction),
                   !previous.heldScrollDirections.contains(direction) {
                    // Owed whatever is in flight now; reconciliation posts
                    // it in order once the output and a newer frame allow.
                    motion.pendingLineScrolls.append(RuntimeFreeModePendingLineScroll(
                        direction: direction, press: heldDown ?? nil, session: activePreviewSession.token,
                        environment: environment, safetyGeneration: safetyGeneration,
                        notBeforeGeneration: activeGeneration + 1))
                }
                let dragKernel = motion.motionEnabled ? safetyKernel as? any RuntimePointerDragControlling : nil
                let beginsDrag = dragKernel?.supportsRuntimeDrag == true && motion.drag == nil &&
                    motion.clickAndExitPress == nil && previous.pendingButton == nil && reducedSnapshot.pendingButton != nil
                // Releasing stops at once: a released key's unposted step
                // goes, whether it still waits here or is in preparation. A
                // pointer-button press supersedes every scroll step not yet
                // posted, so no scroll moves what it is about to press (A96).
                motion.pendingLineScrolls.removeAll {
                    beginsDrag || !reducedSnapshot.heldScrollDirections.contains($0.direction)
                }
                // A scroll step already made keeps its request and
                // presentation until its acknowledgement. The kernel's final
                // claim alone withholds it once what it was made for no
                // longer stands or a pointer-button press superseded it
                // (A96, A98, A104).
                if beginsDrag, let dragKernel, let button = reducedSnapshot.pendingButton {
                    motion.drag = RuntimeFreeModeDrag(
                        button: pointerButton(for: button), review: consumingReview,
                        committedAt: committedAt
                    )
                    dragKernel.setRuntimeDragInputPending(true, for: activePreviewSession.token)
                }
                if let drag = motion.drag, let intent = reduction.gestureIntent {
                    drag.releaseRequested = true
                    if let binding = drag.review?.feedbackBinding {
                        binding.withdrawHeldFeedback()
                        reviewDragFeedbackSource?.record(binding: binding, state: .releasePending,
                            owner: drag.owner, frameAuthority: reviewFeedbackFrameAuthority)
                    }
                    if case .click = intent, drag.review != nil { drag.endsSession = true }
                }
                if motion.motionEnabled,
                   motion.drag == nil,
                   case .click(let button) = reduction.gestureIntent {
                    motion.pendingClick = RuntimeFreeModePendingClick(
                        button: pointerButton(for: button),
                        session: activePreviewSession.token,
                        environment: environment,
                        safetyGeneration: safetyGeneration,
                        command: motion.command,
                        presentationGeneration: activeGeneration,
                        committedAt: committedAt
                    )
                }
            }
            let autoOffTimer: RuntimeFreeModeAutoOffTimer?
            if var autoOffEngine = activePreviewSession.freeModeAutoOffEngine {
                let autoOffDeadline = autoOffEngine.renew(
                    atNanoseconds: nowNanoseconds
                ).map {
                    RuntimeFreeModeAutoOffDeadline(
                        session: activePreviewSession.token,
                        deadline: $0
                    )
                }
                activePreviewSession.freeModeAutoOffEngine = autoOffEngine
                activePreviewSession.freeModeAutoOffDeadline = autoOffDeadline
                activePreviewSession.freeModeMotion?.autoOffAuthority.renew(
                    deadline: autoOffDeadline?.deadline.deadlineNanoseconds
                )
                autoOffTimer = autoOffDeadline.map { _ in
                    RuntimeFreeModeAutoOffTimer(
                        session: activePreviewSession.token,
                        id: UUID()
                    )
                }
                activePreviewSession.freeModeAutoOffCancellation?.cancel()
                activePreviewSession.freeModeAutoOffCancellation = nil
                activePreviewSession.freeModeAutoOffTimer = autoOffTimer
            } else {
                autoOffTimer = nil
            }
            if consumingReview == nil,
               let motion = activePreviewSession.freeModeMotion,
               let drag = motion.drag, drag.review != nil, drag.owner == nil {
                // Retain the reserved first frame through visibility and the
                // initial held acknowledgement, buffering only latest input.
                motion.presentationPending = true
                return (nil, nil, autoOffTimer)
            }
            if let motion = activePreviewSession.freeModeMotion,
               activePreviewSession.pendingPointerEffect != nil || motion.drag?.pending != nil {
                // Preserve the armed interval's presentation through its ack.
                // Only the latest held state is retained, never a motion queue.
                motion.presentationPending = true
                return (nil, nil, autoOffTimer)
            }
            if activePreviewSession.freeModeMotion?.pendingClick != nil ||
                activePreviewSession.freeModeMotion?.drag?.releaseRequested == true {
                // The visibly acknowledged button-down frame remains the
                // terminal action authority. Do not race it with a cleared
                // presentation before the click result is known.
                return (nil, nil, autoOffTimer)
            }
            let nextFrame: OverlayFrame?
            if let consumingReview {
                let preparedFrame = makeReviewDragFrameLocked(
                    activePreviewSession, environment: environment, review: consumingReview
                )
                nextFrame = preparedFrame?.frame
                deferredOwnershipLoss = preparedFrame?.notification
            } else {
                nextFrame = makeFreeModeFrameLocked(
                    activePreviewSession, environment: environment,
                    replacing: currentReservation, deferredOwnershipLoss: &deferredOwnershipLoss
                )
            }
            guard let frame = nextFrame else {
                return (nil, preparePresentationOwnershipLossLocked(
                    presentationGeneration: activeGeneration
                ) ?? preparePreviewFailureLocked(fallback: .noDisplay), nil)
            }
            activePreviewSession.freeModeMotion?.pauseForPresentation(
                atNanoseconds: nowNanoseconds
            )
            return (frame, nil, autoOffTimer)
        }
        deferredOwnershipLoss?.deliver()
        presentFreeModeResult((result.frame, result.transition))
        if let timer = result.autoOffTimer {
            scheduleFreeModeAutoOffTimer(timer)
        }
        reconcileFreeModeMotion()
    }

    private func pointerButton(for button: FreeModeButton) -> PointerButton {
        switch button {
        case .primary: .primary
        case .secondary: .secondary
        case .middle: .middle
        case .back: .back
        case .forward: .forward
        }
    }

    private static func freeModeButton(for button: PointerButton) -> FreeModeButton {
        switch button {
        case .primary: .primary
        case .secondary: .secondary
        case .middle: .middle
        case .back: .back
        case .forward: .forward
        }
    }

    private func makeFreeModeFrameLocked(
        _ session: ActivePreviewSession,
        environment: RuntimeEnvironment,
        replacing current: OverlayPresentationGenerationAuthority.Reservation,
        deferredOwnershipLoss: inout OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
    ) -> OverlayFrame? {
        guard let snapshot = session.freeModeEngine?.snapshot,
              let reservation = presentationGenerationAuthority.reservePresentation(),
              let frame = GridFrameFactory.makeGridFrame(
                presentationGeneration: reservation.generation,
                environment: environment, geometry: session.geometry,
                interaction: session.interactionEngine.snapshot,
                freeMode: snapshot.withAutoOffState(freeModeAutoOffConfiguration.presentationState),
                freeModePendingDragOrigin: session.freeModeActivationOrigin,
                freeModeActivationOrigin: session.freeModeActivationOrigin
              )
        else { return nil }
        if session.freeModeMotion?.drag?.review != nil || session.reviewContinuationPermit != nil {
            guard let notification = presentationGenerationAuthority.claimDeferringOwnershipLoss(
                reservation, for: presentationProducer, replacing: current
            ) else { return nil }
            deferredOwnershipLoss = notification
        } else {
            guard presentationGenerationAuthority.claim(
                reservation, for: presentationProducer, replacing: current
            ) else { return nil }
        }
        let feedbackFrame = frame.associatingReviewDragFeedback(session.freeModeMotion?.drag?.review?.feedbackBinding)
            .annotatingDedicatedDrag(session.dedicatedDrag?.status)
            .annotatingFreeModeAvailability(freeModePresentationAvailabilityLocked(session, environment: environment))
        ownedPresentationReservation = reservation
        runtimeSnapshot = RuntimeSnapshot(phase: .previewing, activePresentationGeneration: frame.presentationGeneration)
        session.freeModeMotion?.presentationPending = false
        if reviewDragFeedbackSource != nil { reviewFeedbackFrameAuthority = frame.frameAuthority }
        reviewDragFeedbackSource?.setFrameReservation(reservation)
        return feedbackFrame
    }

    private func makeReviewDragFrameLocked(
        _ session: ActivePreviewSession, environment: RuntimeEnvironment,
        review: RuntimeReviewDragState
    ) -> (frame: OverlayFrame, notification: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss)? {
        guard review.permitsSubmission,
              let snapshot = session.freeModeEngine?.snapshot,
              let frame = GridFrameFactory.makeGridFrame(
                presentationGeneration: review.reservation.generation,
                environment: environment, geometry: session.geometry,
                interaction: session.interactionEngine.snapshot,
                freeMode: snapshot.withAutoOffState(freeModeAutoOffConfiguration.presentationState),
                freeModePendingDragOrigin: session.freeModeActivationOrigin,
                freeModeActivationOrigin: session.freeModeActivationOrigin
              ),
              let notification = presentationGenerationAuthority.claimDeferringOwnershipLoss(
                review.reservation, for: presentationProducer, replacing: review.sourceReservation
              ) else { return nil }
        let feedbackFrame = frame.associatingReviewDragFeedback(review.feedbackBinding)
            .annotatingFreeModeAvailability(freeModePresentationAvailabilityLocked(session, environment: environment))
        ownedPresentationReservation = review.reservation
        runtimeSnapshot = RuntimeSnapshot(phase: .previewing,
                                          activePresentationGeneration: frame.presentationGeneration)
        session.freeModeMotion?.presentationPending = false
        if reviewDragFeedbackSource != nil { reviewFeedbackFrameAuthority = frame.frameAuthority }
        reviewDragFeedbackSource?.setFrameReservation(review.reservation)
        return (feedbackFrame, notification)
    }

    /// Advisory copy only: the families the CURRENT admitted motion and
    /// capability could act on, mirroring their dependency predicates. Never
    /// permission, delivery or success evidence; output gates stay separate.
    private func freeModePresentationAvailabilityLocked(
        _ session: ActivePreviewSession,
        environment: RuntimeEnvironment
    ) -> FreeModePresentationAvailability {
        guard environment.capability.pointerEffects,
              let motion = session.freeModeMotion
        else { return .none }
        let supportsDrag = (safetyKernel as? any RuntimePointerDragControlling)?
            .supportsRuntimeDrag == true
        return FreeModePresentationAvailability(
            movement: motion.motionEnabled,
            click: motion.motionEnabled,
            drag: motion.motionEnabled && supportsDrag,
            continuousScroll: motion.hasScroll &&
                motion.configuration.scrollConfiguration?.allowsContinuousPixelScroll == true,
            lineScroll: motion.hasScroll
        )
    }

    private func presentFreeModeResult(
        _ result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        )
    ) {
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        guard let frame = result.frame else { return }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
    }

    /// Starts one fresh interval only after the latest frame is visibly owned.
    /// Completion time is sampled without retaining displacement, so a blocked
    /// effect cannot accumulate travel for a later catch-up burst.
    /// Returns true while a drag transition owns reconciliation. A settled hold
    /// permits only the existing bounded motion sampler, never a stateless plan.
    private func reconcileFreeModeDrag() -> Bool {
        var failedSession: ProvisionalSessionToken?
        let result: (work: RuntimeFreeModeDragSubmission?, waiting: Bool) = lock.withLock {
            if dragEffectInFlight != nil { return (nil, true) }
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, let motion = session.freeModeMotion,
                  let drag = motion.drag else { return (nil, false) }
            guard let environment, environment.capability.pointerEffects,
                  motion.gridHandoff == nil,
                  session.freeModeEngine?.snapshot.isActive == true,
                  let generation = runtimeSnapshot.activePresentationGeneration,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == generation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
            else { failedSession = session.token; return (nil, true) }
            // A drag and a scroll direction never stand together: the
            // session ends, exactly as before. R14 (owner decision
            // 2026-12-12): when the drag's key is already let go and only
            // its release is owed (still waiting on the drag's own output),
            // the kernel decides from its routed keys whether this is a key
            // clash and, if so, ends the session through its one clash path,
            // so the retirement explains it (F63). It decides nothing else:
            // the close and the owner-bound release are the same either way.
            if session.freeModeEngine?.snapshot.scrollDirection != nil {
                if drag.releaseRequested {
                    _ = (safetyKernel as? any RuntimeFreeModeScrollControlling)?
                        .failOpenForKeyClashWhileReleaseOwed(session.token)
                }
                failedSession = session.token
                return (nil, true)
            }
            guard runtimeSnapshot.visiblyPresentedGeneration == generation,
                  session.pendingPointerEffect == nil, motionEffectInFlight == nil,
                  motionProviderInFlight == nil, motion.sampling == nil
            else { return (nil, true) }
            let operation: PointerDragOperation
            if let owner = drag.owner {
                guard drag.releaseRequested else { return (nil, false) }
                operation = .release(owner: owner)
            } else { operation = .begin(button: drag.button) }
            let held = dragHeldInputLocked(operation, session: session)
            if held.refused {
                // A93. A completed tap whose press no longer has its timely
                // release (its key was pressed again) can never click: it
                // ends as a refused down does. A held press instead waits
                // for its key-up or its cutoff (A64, A71).
                if case .begin = operation, drag.releaseRequested { failedSession = session.token }
                return (nil, true)
            }
            motion.cancelTimer()
            guard let work = makeDragSubmissionLocked(operation: operation, session: session,
                motion: motion, drag: drag, environment: environment, reservation: reservation,
                heldInput: held.authorization)
            else { failedSession = session.token; return (nil, true) }
            return (work, true)
        }
        if let failedSession { cancelPreview(session: failedSession) }
        if let work = result.work { submitFreeModeDrag(work) }
        return result.waiting
    }

    /// A56 and A59. The holds one drag operation depends on: the Hold key
    /// of a dedicated Hold drag or the pointer-button key of a Free Mode
    /// drag, plus the movement keys of a tick's move. `refused` means one of
    /// them has no current press; the operation is then not made. A release
    /// depends on nothing. A93: a Free Mode down whose release was already
    /// seen depends on that same press's timely release, which a second
    /// press of its key cancels.
    private func dragHeldInputLocked(
        _ operation: PointerDragOperation, session: ActivePreviewSession,
        motion: HeldContributions = HeldContributions()
    ) -> (refused: Bool, authorization: RuntimeHeldInputAuthorization?) {
        let isBegin: Bool
        switch operation {
        case .release: return (false, nil)
        case .begin: isBegin = true
        case .move: isBegin = false
        }
        let owner: HeldOwnerQuery?
        if let state = session.dedicatedDrag {
            if state.control.gesture == .hold {
                guard let press = state.holdOrigin else { return (true, nil) }
                owner = .dedicated(press)
            } else {
                owner = nil
            }
        } else if let button = session.freeModeEngine?.snapshot.pendingButton {
            owner = .button(button, clickable: isBegin)
        } else if case .begin(let button) = operation {
            owner = .button(Self.freeModeButton(for: button), clickable: true)
        } else {
            return (true, nil)
        }
        let held = heldAuthorizationLocked(session: session.token, owner: owner, motion: motion, withholds: !isBegin)
        return (held.required && held.authorization == nil, held.authorization)
    }

    private func makeDragSubmissionLocked(
        operation: PointerDragOperation, session: ActivePreviewSession,
        motion: RuntimeFreeModeMotion, drag: RuntimeFreeModeDrag,
        environment: RuntimeEnvironment,
        reservation: OverlayPresentationGenerationAuthority.Reservation,
        heldInput: RuntimeHeldInputAuthorization?
    ) -> RuntimeFreeModeDragSubmission? {
        guard dragEffectInFlight == nil, motionEffectInFlight == nil,
              session.pendingPointerEffect == nil, drag.pending == nil,
              nextPointerRequestGeneration < .max else { return nil }
        let generations: PointerEffectGenerations
        let effectSuffix: String
        if let review = drag.review, drag.owner == nil {
            guard review.permitsSubmission,
                  review.context.session == session.token,
                  review.reservation == reservation,
                  nextPointerRequestGeneration == review.context.generations.request
            else { return nil }
            generations = review.context.generations
            // Request identity is minted only at the acknowledged real input
            // boundary. Preparation and binding do not call ID providers.
            effectSuffix = UUID().uuidString
        } else {
            nextPointerRequestGeneration += 1
            generations = PointerEffectGenerations(
                configuration: environment.configurationGeneration,
                display: environment.displaySnapshot.generation,
                desktopContext: environment.displaySnapshot.desktopContextGeneration,
                capability: environment.capability.generation,
                presentation: drag.owner?.generations.presentation ?? reservation.generation,
                request: nextPointerRequestGeneration
            )
            effectSuffix = nextPointerEffectID()
        }
        let namespace = motionEffectNamespace ?? UUID()
        motionEffectNamespace = namespace
        var committedAt: UInt64?
        if case .begin = operation { committedAt = drag.committedAt }
        let request = PointerDragRequest(
            effectID: "\(namespace)/\(generations.request)/\(effectSuffix)",
            session: session.token,
            generations: generations, operation: operation,
            routedAt: committedAt
        )
        let work = RuntimeFreeModeDragSubmission(request: request, reviewWitness: drag.review?.witness,
            continuationPermit: session.reviewContinuationPermit,
            reservation: reservation,
            validity: PointerEffectSubmissionValidity(autoOffAuthority: motion.autoOffAuthority,
                                                      reviewDrag: drag.review,
                                                      windowAuthority: session.dedicatedDrag != nil ? session.windowAuthority : nil),
            heldInput: heldInput)
        drag.pending = work
        dragEffectInFlight = request
        motion.rebaseAfterWork = true
        if case .begin = operation, let binding = drag.review?.feedbackBinding {
            reviewDragFeedbackSource?.record(binding: binding,
                state: drag.releaseRequested ? .releasePending : .pendingBegin,
                request: request, frameAuthority: reviewFeedbackFrameAuthority)
        }
        return work
    }

    private func submitFreeModeDrag(_ work: RuntimeFreeModeDragSubmission) {
        switch work.validity.claimWindowPreparation() {
        case .waiting: return
        case .start:
            let target: DesktopPoint? = lock.withLock {
                guard let session = activePreviewSession, session.token == work.request.session else { return nil }
                if case .move(_, let target) = work.request.operation { return target }
                return session.dedicatedDrag?.lastPoint
            }
            guard let target, let authority = work.validity.windowAuthority else {
                cancelPreview(session: work.request.session); return
            }
            authority.prepareSubmission(target: target) { [weak self] proof in
                guard work.validity.installWindowProof(proof) else {
                    self?.cancelPreview(session: work.request.session); return
                }
                self?.submitFreeModeDrag(work)
            }
            return
        case .unnecessary: break
        }
        guard let kernel = safetyKernel as? any RuntimePointerDragControlling else {
            cancelPreview(session: work.request.session)
            return
        }
        _ = kernel.performDrag(work.request,
            reviewWitness: work.reviewWitness,
            continuationPermit: work.continuationPermit,
            heldInput: work.heldInput,
            submissionAuthorization: { [weak self, presentationGenerationAuthority, presentationProducer] submit in
                let result: PointerPrimitiveOutputResult? = presentationGenerationAuthority.performWhileCurrent(
                    work.reservation, for: presentationProducer
                ) {
                    guard work.validity.isValid, work.validity.permitsContextSubmission() else { return nil }
                    return submit()
                } ?? nil
                self?.releaseProtectedPresentationIfInactive(session: work.request.session, reservation: work.reservation)
                return result
            }, submissionIsCurrent: { [nudgeNowNanoseconds] in
                work.validity.permits(at: nudgeNowNanoseconds()) && work.validity.permitsContextSubmission()
            }, completion: { [weak self] acknowledgement in
                self?.freeModeDragCompleted(acknowledgement)
            })
    }

    private func freeModeDragCompleted(_ acknowledgement: PointerDragAcknowledgement) {
        // A71. Every drag step's final check may have read a hold as not
        // down and recorded it; the next check must then come by its cutoff.
        defer { armHeldInputCheck(session: acknowledgement.request.session) }
        if completeDedicatedDrag(acknowledgement) { return }
        defer { reviewDragFeedbackSource?.deliverPending() }
        var endedSession: ProvisionalSessionToken?
        var handoff: (ProvisionalSessionToken, GridModeHandoff)?
        var deferredOwnershipLoss: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        // The kernel authenticates its recorded exact release before minting
        // this Core-only permit. No runtime lock is held at this boundary.
        let continuationPermit = (safetyKernel as? any RuntimePointerDragControlling)?
            .reviewContinuationPermit(after: acknowledgement)
        let frame: OverlayFrame? = lock.withLock {
            guard dragEffectInFlight == acknowledgement.request else { return nil }
            dragEffectInFlight = nil
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == acknowledgement.request.session,
                  let motion = session.freeModeMotion, let drag = motion.drag,
                  let work = drag.pending, work.request == acknowledgement.request
            else { return nil }
            drag.pending = nil
            defer {
                work.validity.invalidate()
                if endedSession == session.token, let binding = drag.review?.feedbackBinding,
                   reviewDragFeedbackSource?.snapshot?.state != .cleared {
                    binding.withdrawHeldFeedback()
                    reviewDragFeedbackSource?.record(binding: binding, state: .cleanupUnconfirmed,
                        owner: drag.owner, frameAuthority: reviewFeedbackFrameAuthority)
                }
            }
            if let grant = motion.gridHandoff {
                if let binding = drag.review?.feedbackBinding {
                    binding.withdrawHeldFeedback()
                    reviewDragFeedbackSource?.record(binding: binding, state: .cleanupUnconfirmed,
                        owner: drag.owner, frameAuthority: reviewFeedbackFrameAuthority)
                }
                motion.drag = nil
                motion.gridHandoff = nil
                handoff = (session.token, grant)
                return nil
            }
            if work.wasWithheldForHold(acknowledgement) {
                // A59. Nothing was posted and the button is still held. The
                // hold's own release, or the next check, decides what follows.
                // A87. Input that changed the step while it waited is shown
                // now, as for a retired ordinary move; motion then continues
                // from where the item is.
                guard motion.presentationPending, !drag.releaseRequested, let environment,
                      runtimeSnapshot.activePresentationGeneration == work.reservation.generation,
                      runtimeSnapshot.visiblyPresentedGeneration == work.reservation.generation,
                      presentationGenerationAuthority.isCurrent(work.reservation, for: presentationProducer)
                else { return nil }
                guard let frame = makeFreeModeFrameLocked(
                    session, environment: environment, replacing: work.reservation,
                    deferredOwnershipLoss: &deferredOwnershipLoss
                )
                else { endedSession = session.token; return nil }
                return frame
            }
            guard let environment, work.validity.permits(at: nudgeNowNanoseconds()),
                  acknowledgement.certainty == .effectCompleted,
                  runtimeSnapshot.activePresentationGeneration == work.reservation.generation,
                  runtimeSnapshot.visiblyPresentedGeneration == work.reservation.generation,
                  presentationGenerationAuthority.isCurrent(work.reservation, for: presentationProducer)
            else { endedSession = session.token; return nil }
            switch (work.request.operation, acknowledgement.outcome) {
            case (.begin, .held(let owner)):
                guard owner.session == session.token, owner.button == drag.button,
                      owner.generations == work.request.generations else {
                    endedSession = session.token; return nil
                }
                drag.owner = owner
                // F67. The kernel dropped the scroll keys held from before
                // when it confirmed this down; the engine lets them go with
                // it, all at once.
                releaseFreeEngineScrollHoldsKernelDroppedLocked(session)
                if !drag.releaseRequested, let binding = drag.review?.feedbackBinding {
                    reviewDragFeedbackSource?.record(binding: binding, state: .acknowledgedHeld,
                        request: work.request, owner: owner, frameAuthority: reviewFeedbackFrameAuthority)
                }
            case (.move(let owner, _), .moved(let result)) where owner == result && drag.owner == owner:
                motion.confirmWholePointMove(effectID: work.request.effectID)
            case (.release(let owner), .released(let result)) where owner == result && drag.owner == owner:
                if drag.review != nil, !drag.endsSession {
                    guard let continuationPermit else { endedSession = session.token; return nil }
                    session.reviewContinuationPermit = continuationPermit
                }
                if let binding = drag.review?.feedbackBinding {
                    binding.withdrawHeldFeedback()
                    reviewDragFeedbackSource?.record(binding: binding, state: .cleared,
                        owner: owner, frameAuthority: reviewFeedbackFrameAuthority)
                }
                drag.review?.invalidate()
                if reviewDragPreparation === drag.review { reviewDragPreparation = nil }
                motion.drag = nil
                if drag.endsSession { endedSession = session.token; return nil }
                (safetyKernel as? any RuntimePointerDragControlling)?
                    .setRuntimeDragInputPending(false, for: session.token)
                motion.presentationPending = true
            default:
                endedSession = session.token; return nil
            }
            // Quick release keeps the acknowledged held frame until its up.
            if motion.drag?.releaseRequested == true { return nil }
            guard motion.presentationPending else { return nil }
            guard let frame = makeFreeModeFrameLocked(
                session, environment: environment, replacing: work.reservation,
                deferredOwnershipLoss: &deferredOwnershipLoss
            )
            else { endedSession = session.token; return nil }
            return frame
        }
        deferredOwnershipLoss?.deliver()
        if let (session, grant) = handoff {
            returnToGridMode(session: session, handoff: grant)
            return
        }
        if let endedSession {
            // A button-key begin has one primitive. The kernel also checks
            // its own submission record before it can explain that refusal.
            let cancelled = acknowledgement.refusedByShortcut &&
                acknowledgement.certainty == .noOutputPosted && acknowledgement.outcome == .failedAndCleaned
            retirePreviewAfterDrag(session: endedSession, reason: cancelled ? .clickCancelledByKey : nil)
        }
        if let frame { presentFreeModeResult((frame, nil)) }
        reconcileFreeModeMotion()
    }

    private func refreshReviewFeedbackFrameLocked() {
        guard let source = reviewDragFeedbackSource,
              let drag = activePreviewSession?.freeModeMotion?.drag,
              let binding = drag.review?.feedbackBinding,
              let value = source.snapshot, value.binding === binding,
              let frame = reviewFeedbackFrameAuthority,
              frame.presentationGeneration == runtimeSnapshot.visiblyPresentedGeneration else { return }
        source.record(binding: binding, state: value.state, owner: value.owner, frameAuthority: frame)
    }

    private func reconcileFreeModeMotion() {
        if reconcileDedicatedDrag() { return }
        if reconcileFreeModeDrag() { return }
        var failedLineSession: ProvisionalSessionToken?
        var waitingForLineProvider = false
        let lineRequest: PointerEffectRequest? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  let motion = session.freeModeMotion
            else { return nil }
            // The engine is the one account of held keys: a step whose key it
            // no longer holds is never posted, whatever released it.
            let heldScrolls = session.freeModeEngine?.snapshot.heldScrollDirections ?? []
            motion.pendingLineScrolls.removeAll { !heldScrolls.contains($0.direction) }
            while let pending = motion.pendingLineScrolls.first {
                guard pending.session == session.token,
                      pending.environment == environment,
                      pending.safetyGeneration == safetyGeneration,
                      let configuration = motion.configuration.scrollConfiguration
                else {
                    motion.pendingLineScrolls.removeAll()
                    return nil
                }
                // Wait, never drop: for a visible frame made after the press,
                // and for the previous effect's acknowledgement, whose
                // completion reconciles again. No tick is scheduled while a
                // step is owed.
                guard !motion.presentationPending,
                      let generation = runtimeSnapshot.activePresentationGeneration,
                      generation >= pending.notBeforeGeneration,
                      generation == runtimeSnapshot.visiblyPresentedGeneration,
                      let reservation = ownedPresentationReservation,
                      reservation.generation == generation,
                      presentationGenerationAuthority.isCurrent(
                        reservation, for: presentationProducer
                      ),
                      session.pendingPointerEffect == nil,
                      motionEffectInFlight == nil,
                      dragEffectInFlight == nil,
                      motion.timer == nil
                else { return nil }
                // Provider completion reconciles again after retiring the
                // sample. Keep this step and recheck every gate on that pass.
                guard motionProviderInFlight == nil, motion.sampling == nil else {
                    waitingForLineProvider = true
                    return nil
                }
                motion.pendingLineScrolls.removeFirst()
                // A96. A press that has ended or read as up owes nothing more;
                // the next owed step, if any, goes in its place.
                let press = lineScrollAuthorizationLocked(session: session.token, press: pending.press)
                if press.ended { continue }
                guard let request = makeContinuedPointerEffectRequestLocked(
                    plan: .lineScrollOnly(
                        configuration.lineScrollDelta(for: pending.direction)
                    ),
                    session: session,
                    environment: pending.environment,
                    generation: generation,
                    motion: motion,
                    heldInput: press.authorization
                ) else {
                    failedLineSession = session.token
                    return nil
                }
                return request
            }
            return nil
        }
        if let failedLineSession {
            cancelPreview(session: failedLineSession)
            return
        }
        if let lineRequest {
            submitPointerEffect(lineRequest)
            return
        }
        // Do not let this pass schedule a timer if the provider drains between
        // the line check and timer reconciliation. Its completion owns retry.
        if waitingForLineProvider { return }
        let now = nudgeNowNanoseconds()
        var failedClickSession: ProvisionalSessionToken?
        let clickWork: (
            request: PointerEffectRequest?,
            pending: Bool
        ) = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  let motion = session.freeModeMotion,
                  let pendingClick = motion.pendingClick
            else { return (nil, false) }
            guard session.token == pendingClick.session,
                  safetyGeneration == pendingClick.safetyGeneration,
                  environment == pendingClick.environment,
                  motion.command == pendingClick.command,
                  motion.gridHandoff == nil,
                  session.freeModeEngine?.snapshot.isActive == true,
                  runtimeSnapshot.activePresentationGeneration
                    == pendingClick.presentationGeneration,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == pendingClick.presentationGeneration,
                  presentationGenerationAuthority.isCurrent(
                    reservation,
                    for: presentationProducer
                  )
            else {
                motion.pendingClick = nil
                failedClickSession = session.token
                return (nil, false)
            }
            guard session.pendingPointerEffect == nil,
                  motionProviderInFlight == nil,
                  motionEffectInFlight == nil,
                  motion.sampling == nil
            else { return (nil, true) }
            guard environment?.capability.pointerEffects == true,
                  nextPointerRequestGeneration < .max else {
                motion.pendingClick = nil
                failedClickSession = session.token
                return (nil, false)
            }
            guard runtimeSnapshot.visiblyPresentedGeneration
                    == pendingClick.presentationGeneration
            else { return (nil, true) }
            var authorization: RuntimeHeldInputAuthorization?
            if let press = motion.clickAndExitPress {
                // The final check must still name this physical press.
                // A re-press of either primary key cannot stand in for it.
                guard let proof = heldAuthorizationLocked(
                    session: session.token, owner: .button(.primary, clickable: true),
                    motion: HeldContributions(), withholds: false
                ).authorization, proof.owner == press else {
                    motion.pendingClick = nil
                    failedClickSession = session.token
                    return (nil, false)
                }
                authorization = proof
            }
            nextPointerRequestGeneration += 1
            let namespace = motionEffectNamespace ?? UUID()
            motionEffectNamespace = namespace
            let request = PointerEffectRequest(
                effectID: "\(namespace)/\(nextPointerRequestGeneration)/\(nextPointerEffectID())",
                session: session.token,
                generations: PointerEffectGenerations(
                    configuration: pendingClick.environment.configurationGeneration,
                    display: pendingClick.environment.displaySnapshot.generation,
                    desktopContext: pendingClick.environment.displaySnapshot
                        .desktopContextGeneration,
                    capability: pendingClick.environment.capability.generation,
                    presentation: pendingClick.presentationGeneration,
                    request: nextPointerRequestGeneration
                ),
                plan: .click(button: pendingClick.button),
                completionPolicy: .endSession,
                routedAt: pendingClick.committedAt
            )
            motion.pendingClick = nil
            session.pendingPointerEffect = request
            motionEffectInFlight = request
            session.pointerEffectSubmissionValidity =
                PointerEffectSubmissionValidity(
                    autoOffAuthority: motion.autoOffAuthority,
                    heldInput: authorization
                )
            return (request, false)
        }
        if let failedClickSession {
            cancelPreview(session: failedClickSession)
            return
        }
        if let request = clickWork.request {
            submitPointerEffect(request)
            return
        }
        if clickWork.pending { return }
        var failedSession: ProvisionalSessionToken?
        let work: (session: ProvisionalSessionToken, motion: RuntimeFreeModeMotion,
                   id: UUID, delay: UInt64)? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, let motion = session.freeModeMotion,
                  motion.pendingLineScrolls.isEmpty,
                  let snapshot = session.freeModeEngine?.snapshot,
                  motion.gridHandoff == nil, session.pendingPointerEffect == nil,
                  motionProviderInFlight == nil, motionEffectInFlight == nil,
                  dragEffectInFlight == nil,
                  motion.sampling == nil, motion.timer == nil,
                  snapshot.isActive,
                  (motion.motionEnabled && snapshot.direction != nil) ||
                    (snapshot.scrollDirection != nil && motion.hasScroll &&
                     motion.configuration.scrollConfiguration?
                        .allowsContinuousPixelScroll == true),
                  let generation = runtimeSnapshot.visiblyPresentedGeneration,
                  generation == runtimeSnapshot.activePresentationGeneration,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == generation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
            else { return nil }
            let period = motion.configuration.tickNanoseconds
            let baseline: UInt64
            if let start = motion.tickStartedAt, start <= now, now - start < period,
               motion.drag == nil, session.dedicatedDrag == nil {
                baseline = start
            } else {
                baseline = now
            }
            motion.tickStartedAt = nil
            let deadline = baseline.addingReportingOverflow(period)
            guard !deadline.overflow else { failedSession = session.token; return nil }
            motion.prepareInterval(snapshot, atNanoseconds: baseline)
            let id = UUID()
            motion.timer = id
            motion.deadline = deadline.partialValue
            motion.registeringTimer = true
            return (session.token, motion, id, deadline.partialValue - now)
        }
        if let failedSession { cancelPreview(session: failedSession) }
        guard let work else { return }
        let configuration = work.motion.configuration
        guard let schedule = configuration.schedule else {
            cancelPreview(session: work.session)
            return
        }
        do {
            let cancellation = try schedule(work.delay) { [weak self, token = work.session, id = work.id] in
                self?.freeModeMotionTimerFired(session: token, id: id)
            }
            let retained = lock.withLock {
                guard activePreviewSession?.token == work.session,
                      activePreviewSession?.freeModeMotion === work.motion,
                      work.motion.timer == work.id else { return false }
                work.motion.registeringTimer = false
                work.motion.cancellation = cancellation
                return true
            }
            if !retained { cancellation.cancel() }
        } catch {
            let current = lock.withLock {
                activePreviewSession?.token == work.session && work.motion.timer == work.id
            }
            if current { cancelPreview(session: work.session) }
        }
    }

    private func freeModeMotionTimerFired(session token: ProvisionalSessionToken, id: UUID) {
        guard lock.withLock({
            activePreviewSession?.token == token && activePreviewSession?.freeModeMotion?.timer == id
        }) else { return }
        guard confirmHeldFreeModeInput(session: token, timer: id) else { return }
        let now = nudgeNowNanoseconds()
        // These operations check authority; neither renews a deadline.
        if expireFreeModeAutoOffIfDue(atNanoseconds: now) { return }
        if safetyKernel.runtimeHeartbeatWatchdogTick() == .tripped {
            runtimeHeartbeatWatchdogDidTrip()
            return
        }
        var failed = false
        let work: RuntimeFreeModeTickWork? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == token,
                  let motion = session.freeModeMotion, motion.timer == id
            else { return nil }
            guard !motion.registeringTimer, let deadline = motion.deadline, now >= deadline,
                  let environment, environment.capability.pointerEffects,
                  let snapshot = session.freeModeEngine?.snapshot,
                  snapshot.isActive, motion.gridHandoff == nil,
                  session.pendingPointerEffect == nil, motion.sampling == nil,
                  motionProviderInFlight == nil, motionEffectInFlight == nil,
                  dragEffectInFlight == nil,
                  let generation = runtimeSnapshot.visiblyPresentedGeneration,
                  generation == runtimeSnapshot.activePresentationGeneration,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == generation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
            else { failed = true; return nil }
            let scrollOwnsTick = motion.scrollOwnsTick(snapshot)
            guard scrollOwnsTick ||
                    (motion.motionEnabled && snapshot.direction != nil)
            else {
                failed = true
                return nil
            }
            motion.cancelTimer()
            motion.rebaseAfterWork = true
            motion.tickStartedAt = motion.drag == nil && session.dedicatedDrag == nil ? now : nil
            if scrollOwnsTick {
                let quantization = motion.sampleScroll(
                    snapshot,
                    atNanoseconds: now
                )
                switch quantization {
                case .invalid:
                    failed = true
                    return nil
                case .insufficient:
                    return nil
                case .output(let delta):
                    // Always present: the scroll owns this tick (A98).
                    guard snapshot.scrollDirection != nil else { return nil }
                    // A59. Named now, checked again at the final check.
                    let held = heldAuthorizationLocked(
                        session: session.token, owner: nil,
                        motion: HeldContributions(scrollDirections: snapshot.heldScrollDirections,
                                                  speeds: snapshot.heldSpeedModifiers),
                        withholds: true)
                    if held.required, held.authorization == nil { return nil }
                    guard let request = makeContinuedPointerEffectRequestLocked(
                        plan: .scrollOnly(delta),
                        session: session,
                        environment: environment,
                        generation: generation,
                        motion: motion,
                        heldInput: held.authorization
                    ) else {
                        failed = true
                        return nil
                    }
                    return .scroll(request)
                }
            }
            let delta = motion.sampleMotion(snapshot, atNanoseconds: now)
            guard delta != .zero else { return nil }
            motion.sampling = id
            motionProviderInFlight = id
            return .motion(RuntimeFreeModePointerSample(
                motion: motion,
                command: motion.command,
                environment: environment,
                generation: generation,
                delta: delta
            ))
        }
        if failed { cancelPreview(session: token); return }
        guard let work else { reconcileFreeModeMotion(); return }
        if case .scroll(let request) = work {
            submitPointerEffect(request)
            return
        }
        guard case .motion(let sample) = work else { return }
        let point: DesktopPoint?
        do { point = try sample.motion.configuration.pointerLocation?() }
        catch { point = nil }
        let expired = expireFreeModeAutoOffIfDue(
            atNanoseconds: nudgeNowNanoseconds(), requiredSession: token
        )
        // Provider calls are outside the runtime lock and may reenter any
        // lifecycle/input operation. Revalidate the complete captured state.
        var invalidPoint = false
        var dragWork: RuntimeFreeModeDragSubmission?
        let request: PointerEffectRequest? = lock.withLock {
            guard motionProviderInFlight == id else { return nil }
            motionProviderInFlight = nil
            // A selected expiry timer may have lost to genuine input renewal.
            // Retire this completed sample before that expiry-related exit;
            // never clear a different sample or a replacement session's state.
            guard sample.motion.sampling == id else { return nil }
            sample.motion.sampling = nil
            guard !expired, let session = activePreviewSession, session.token == token,
                  session.freeModeMotion === sample.motion
            else { return nil }
            guard runtimeSnapshot.phase == .previewing,
                  environment == sample.environment,
                  sample.motion.command == sample.command,
                  sample.motion.gridHandoff == nil,
                  session.pendingPointerEffect == nil,
                  runtimeSnapshot.activePresentationGeneration == sample.generation,
                  runtimeSnapshot.visiblyPresentedGeneration == sample.generation,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == sample.generation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
            else { return nil }
            guard let point, point.isFinite,
                  session.geometry.scope == .pointerSelectedDisplay,
                  sample.environment.displaySnapshot.logicalDisplays.contains(session.geometry.display),
                  let bounds = session.geometry.display.effectiveActiveFrame,
                  bounds.contains(point),
                  sample.environment.displaySnapshot.selectedDisplay(at: point)?.id == session.geometry.display.id
            else { invalidPoint = true; return nil }
            if sample.motion.configuration.wholePointTargets {
                sample.motion.observePointer(point)
            }
            let remainder = sample.motion.configuration.wholePointTargets
                ? sample.motion.wholePointRemainder : .zero
            let proposed = DesktopPoint(
                x: point.x + remainder.x + sample.delta.x,
                y: point.y + remainder.y + sample.delta.y
            )
            let steering = sample.motion.drag == nil && session.dedicatedDrag == nil
                && session.freeModeEngine?.snapshot.pendingButton == nil
            guard proposed.isFinite else { invalidPoint = true; return nil }
            // The current point had to be valid already. Limit only ordinary
            // steering to the selected display. A drag still refuses excursions.
            let rawTarget = steering ? DesktopPoint(
                x: min(max(proposed.x, bounds.x), bounds.maxX.nextDown),
                y: min(max(proposed.y, bounds.y), bounds.maxY.nextDown)
            ) : proposed
            guard bounds.contains(rawTarget),
                  sample.environment.displaySnapshot.selectedDisplay(at: rawTarget)?.id == session.geometry.display.id
            else { invalidPoint = true; return nil }
            let target: DesktopPoint
            if sample.motion.configuration.wholePointTargets {
                guard let resolved = WholePointPointerTarget.resolve(
                    rawTarget, in: bounds
                ), sample.environment.displaySnapshot.selectedDisplay(at: resolved)?.id ==
                    session.geometry.display.id
                else { invalidPoint = true; return nil }
                target = resolved
            } else {
                target = rawTarget
            }
            // Never bank travel into the wall. Keep fractions on the other
            // axis so a diagonal continues sliding along an edge.
            let nextRemainder = FreeModeMotionDelta(
                x: proposed.x == rawTarget.x ? rawTarget.x - target.x : 0,
                y: proposed.y == rawTarget.y ? rawTarget.y - target.y : 0
            )
            // A59. The read may have blocked across a hidden release: the
            // holds this move depends on must still have their presses now,
            // and are checked again at the final check.
            let heldMotion = HeldContributions(
                directions: session.freeModeEngine?.snapshot.heldDirections ?? [],
                speeds: session.freeModeEngine?.snapshot.heldSpeedModifiers ?? [])
            if let drag = sample.motion.drag {
                guard let owner = drag.owner, !drag.releaseRequested else { invalidPoint = true; return nil }
                let operation = PointerDragOperation.move(owner: owner, target: target)
                let held = dragHeldInputLocked(operation, session: session, motion: heldMotion)
                if held.refused { return nil }
                // A87 and A112. Its holds name the movement it was made for.
                guard let work = makeDragSubmissionLocked(operation: operation,
                        session: session, motion: sample.motion, drag: drag,
                        environment: sample.environment, reservation: reservation,
                        heldInput: held.authorization)
                else { invalidPoint = true; return nil }
                if sample.motion.configuration.wholePointTargets {
                    sample.motion.pendingWholePointMove = (work.request.effectID, target, nextRemainder)
                }
                dragWork = work
                return nil
            }
            let held = heldAuthorizationLocked(session: session.token, owner: nil,
                                               motion: heldMotion, withholds: true)
            if held.required, held.authorization == nil { return nil }
            if steering, target == point {
                // There is no output to acknowledge. Carry the estimate
                // only while the next provider read sees this same point.
                if sample.motion.configuration.wholePointTargets {
                    sample.motion.expectedWholePoint = point
                    sample.motion.wholePointRemainder = nextRemainder
                }
                return nil
            }
            guard let request = makeContinuedPointerEffectRequestLocked(
                    plan: .moveOnly(target: target),
                    session: session,
                    environment: sample.environment,
                    generation: sample.generation,
                    motion: sample.motion,
                    heldInput: held.authorization
                  ) else {
                invalidPoint = true; return nil
            }
            if sample.motion.configuration.wholePointTargets {
                sample.motion.pendingWholePointMove = (request.effectID, target, nextRemainder)
            }
            return request
        }
        if invalidPoint { cancelPreview(session: token); return }
        if let dragWork { submitFreeModeDrag(dragWork) }
        else if let request { submitPointerEffect(request) }
        else { reconcileFreeModeMotion() }
    }

    /// A49. Every Free Mode tick renews movement, scrolling or a drag from
    /// keys believed held, so each tick first confirms those keys are still
    /// down. A key that is not is released exactly as its unseen key-up
    /// would have been, which also revokes its unsubmitted move. A held
    /// button or drag key that is not down ends the session. Returns false
    /// when this tick must not run.
    private func confirmHeldFreeModeInput(
        session token: ProvisionalSessionToken, timer id: UUID
    ) -> Bool {
        switch checkHeldInput(session: token) {
        case .ended:
            return false
        case .deferred:
            // A57. No read could be trusted: this tick makes nothing and the
            // next one checks again.
            let current = lock.withLock { () -> Bool in
                guard activePreviewSession?.token == token,
                      let motion = activePreviewSession?.freeModeMotion, motion.timer == id else { return false }
                motion.cancelTimer()
                return true
            }
            if current { reconcileFreeModeMotion() }
            return false
        case .checked:
            // A release replaces this tick; the next one, if any, is already set.
            return lock.withLock {
                activePreviewSession?.token == token && activePreviewSession?.freeModeMotion?.timer == id
            }
        }
    }

    private enum HeldInputCheck { case checked, deferred, ended }

    /// A49, A56 and A57. One check of every hold the session relies on, for a
    /// tick or the stationary schedule: confirm each key is still down, apply
    /// the releases found, then release any engine hold that no current
    /// press supports, so the engine never keeps a hold the kernel ended.
    /// A71: the next check is then set by the kernel's schedule.
    private func checkHeldInput(session token: ProvisionalSessionToken) -> HeldInputCheck {
        guard let kernel = safetyKernel as? any RuntimeHeldInputConfirming else { return .checked }
        let confirmation = kernel.confirmHeldInput(for: token)
        if confirmation.endsSession {
            cancelPreview(session: token)
            return .ended
        }
        if confirmation.deferred {
            // A71. Reads it recorded still bring the next check forward.
            armHeldInputCheck(session: token)
            return .deferred
        }
        let now = nudgeNowNanoseconds()
        for release in confirmation.releases {
            switch release {
            case .freeModeDirection(let direction, _):
                updateFreeModeDirection(direction, isHeld: false, nowNanoseconds: now, session: token)
            case .freeModeScrollDirection(let direction, _):
                updateFreeModeScrollDirection(direction, isHeld: false, nowNanoseconds: now, session: token)
            case .freeModeSpeed(let speed, _):
                updateFreeModeSpeed(speed, isHeld: false, nowNanoseconds: now, session: token)
            default:
                break
            }
        }
        releaseUnsupportedFreeModeHolds(session: token, kernel: kernel, nowNanoseconds: now)
        armHeldInputCheck(session: token)
        return .checked
    }

    /// A56. Keeps one bounded check of held keys pending while the session
    /// relies on any, whether or not anything moves: a stationary held
    /// button, a Hold drag waiting in Grid, a hold during pickup. It needs a
    /// live key read; the kernel reports none without one.
    ///
    /// A71. The kernel's schedule names when the check is due: within the
    /// interval, and no later than the earliest owner cutoff, counting only
    /// what is left of its grace. A pending check due later is replaced, so
    /// a read recorded by any check, including an output's final check,
    /// brings the timer forward. The kernel is asked before the runtime lock
    /// is taken, and the scheduler is called with no lock held.
    private func armHeldInputCheck(
        session token: ProvisionalSessionToken,
        periodicNanoseconds: UInt64 = AppRuntime.heldInputCheckIntervalNanoseconds
    ) {
        guard let kernel = safetyKernel as? any RuntimeHeldInputConfirming,
              let schedule = kernel.heldInputCheckSchedule(for: token, periodicNanoseconds: periodicNanoseconds)
        else { return }
        let id = UUID()
        // A81. Claim the due time. The wake already installed stays, and
        // stays usable, until this check's own wake replaces it.
        guard lock.withLock({ () -> Bool in
            guard activePreviewSession?.token == token else { return false }
            if let pending = heldInputCheck, pending.session == token,
               pending.dueNanoseconds <= schedule.dueNanoseconds { return false }
            heldInputCheck = (token, id, schedule.dueNanoseconds)
            return true
        }) else { return }
#if DEBUG
        lock.withLock { heldInputCheckInstallHook }?()
#endif
        // A81 and A94. The scheduler gets the due time itself, on the
        // kernel's own clock, and converts it at its own anchor, so neither
        // the waits above nor the scheduler's setup add to the wake.
        let cancellation = heldInputCheckScheduler.scheduleCancellable(
            until: kernel.heldInputCheckDeadline(until: schedule.dueNanoseconds)
        ) { [weak self] in
            self?.heldInputCheckFired(session: token, id: id)
        }
        // Installed only while its claim stands; the wake it replaces is
        // cancelled only now. A claim that was replaced or already ran
        // cancels its own wake instead.
        let obsolete: (any RuntimeDeadlineCancellation)? = lock.withLock {
            guard heldInputCheck?.id == id else { return cancellation }
            let replaced = heldInputCheckWake?.cancellation
            heldInputCheckWake = (token, id, cancellation)
            return replaced
        }
        obsolete?.cancel()
    }

    private func heldInputCheckFired(session token: ProvisionalSessionToken, id: UUID) {
        let (runs, superseded) = lock.withLock { () -> (Bool, (any RuntimeDeadlineCancellation)?) in
            var superseded: (any RuntimeDeadlineCancellation)?
            if heldInputCheck?.id == id {
                // The pending check's own wake, installed or about to be.
                if heldInputCheckWake?.id != id { superseded = heldInputCheckWake?.cancellation }
                heldInputCheck = nil
                heldInputCheckWake = nil
            } else if let wake = heldInputCheckWake, wake.id == id {
                // A81. The installed wake a newer check is replacing. It still
                // runs the check its session needs; that newer claim, if it is
                // this session's, is served now and cancels its own wake.
                heldInputCheckWake = nil
                if heldInputCheck?.session == wake.session { heldInputCheck = nil }
            } else {
                return (false, nil)
            }
            return (activePreviewSession?.token == token && runtimeSnapshot.phase == .previewing, superseded)
        }
        superseded?.cancel()
        guard runs else { return }
        switch checkHeldInput(session: token) {
        case .ended:
            lock.withLock { heldInputCheckDeferrals = 0 }
        case .deferred:
            // Evidence that cannot be read is not evidence of a hold.
            let expired = lock.withLock { () -> Bool in
                heldInputCheckDeferrals += 1
                return heldInputCheckDeferrals >= Self.heldInputCheckMaximumDeferrals
            }
            if expired {
                lock.withLock { heldInputCheckDeferrals = 0 }
                cancelPreview(session: token)
                return
            }
            armHeldInputCheck(session: token, periodicNanoseconds: Self.heldInputCheckIntervalNanoseconds / 5)
        case .checked:
            // The check has already set the next one.
            lock.withLock { heldInputCheckDeferrals = 0 }
        }
    }

    /// A57. The engine may hold only what current presses support. Any other
    /// hold, such as one whose down was applied after its key was settled,
    /// is released exactly as its key-up would be.
    private func releaseUnsupportedFreeModeHolds(
        session token: ProvisionalSessionToken, kernel: any RuntimeHeldInputConfirming,
        nowNanoseconds now: UInt64
    ) {
        let stale: HeldContributions? = lock.withLock {
            guard let session = activePreviewSession, session.token == token,
                  let snapshot = session.freeModeEngine?.snapshot,
                  let supported = kernel.heldContributions(for: token) else { return nil }
            return HeldContributions(
                directions: snapshot.heldDirections.subtracting(supported.directions),
                scrollDirections: snapshot.heldScrollDirections.subtracting(supported.scrollDirections),
                speeds: snapshot.heldSpeedModifiers.subtracting(supported.speeds)
            )
        }
        guard let stale else { return }
        for direction in stale.directions {
            updateFreeModeDirection(direction, isHeld: false, nowNanoseconds: now, session: token)
        }
        for direction in stale.scrollDirections {
            updateFreeModeScrollDirection(direction, isHeld: false, nowNanoseconds: now, session: token)
        }
        for speed in stale.speeds {
            updateFreeModeSpeed(speed, isHeld: false, nowNanoseconds: now, session: token)
        }
    }

    /// A56 and A59. Names the presses an output depends on. A required
    /// authorization that is nil means a hold has no current press, so the
    /// output is not made. A kernel with no held-input seam checks nothing,
    /// and a session the kernel no longer accepts is left to the kernel,
    /// which refuses its output and ends it as before.
    private func heldAuthorizationLocked(
        session token: ProvisionalSessionToken, owner: HeldOwnerQuery?,
        motion: HeldContributions, withholds: Bool
    ) -> (required: Bool, authorization: RuntimeHeldInputAuthorization?) {
        guard let kernel = safetyKernel as? any RuntimeHeldInputConfirming else { return (false, nil) }
        if owner == nil, motion == HeldContributions() { return (false, nil) }
        switch kernel.heldInputAuthorization(for: token, owner: owner, motion: motion, withholds: withholds) {
        case .authorized(let authorization): return (true, authorization)
        case .notHeld: return (true, nil)
        case .sessionInactive: return (false, nil)
        }
    }

    /// A96. The exact press a line step is owed to, named for its final
    /// check. `ended` means that press no longer stands, so its step is
    /// dropped. A kernel without the held-input seam, or a session it no
    /// longer accepts, names nothing; the kernel then refuses as before.
    private func lineScrollAuthorizationLocked(
        session token: ProvisionalSessionToken, press: HeldPress?
    ) -> (ended: Bool, authorization: RuntimeHeldInputAuthorization?) {
        guard let press, let kernel = safetyKernel as? any RuntimeHeldInputConfirming else { return (false, nil) }
        switch kernel.heldInputAuthorization(for: token, scrollPress: press) {
        case .authorized(let authorization): return (false, authorization)
        case .notHeld: return (true, nil)
        case .sessionInactive: return (false, nil)
        }
    }

    private func makeContinuedPointerEffectRequestLocked(
        plan: PointerEffectPlan,
        session: ActivePreviewSession,
        environment: RuntimeEnvironment,
        generation: UInt64,
        motion: RuntimeFreeModeMotion,
        heldInput: RuntimeHeldInputAuthorization? = nil
    ) -> PointerEffectRequest? {
        switch plan {
        case .moveOnly(let target) where target.isFinite:
            break
        case .scrollOnly(let delta) where !delta.isZero:
            break
        case .lineScrollOnly(let delta) where delta.isValid:
            break
        default:
            return nil
        }
        guard dragEffectInFlight == nil, motion.drag == nil,
              nextPointerRequestGeneration < .max else { return nil }
        nextPointerRequestGeneration += 1
        let namespace = motionEffectNamespace ?? UUID()
        motionEffectNamespace = namespace
        let request = PointerEffectRequest(
            effectID: "\(namespace)/\(nextPointerRequestGeneration)/\(nextPointerEffectID())",
            session: session.token,
            generations: PointerEffectGenerations(
                configuration: environment.configurationGeneration,
                display: environment.displaySnapshot.generation,
                desktopContext:
                    environment.displaySnapshot.desktopContextGeneration,
                capability: environment.capability.generation,
                presentation: generation,
                request: nextPointerRequestGeneration
            ),
            plan: plan,
            completionPolicy: .continueFreeModeSession
        )
        session.pendingPointerEffect = request
        motionEffectInFlight = request
        var scrollCancellation: RuntimeFreeModeScrollCancellation?
        var moveCancellation: RuntimeFreeModeScrollCancellation?
        if safetyKernel is any RuntimeFreeModeScrollControlling {
            switch plan {
            // A104. The kernel's claim for this step rides with its cell.
            case .scrollOnly:
                scrollCancellation = RuntimeFreeModeScrollCancellation(request: request, claim: heldInput?.scrollClaim)
            case .lineScrollOnly:
                scrollCancellation = RuntimeFreeModeScrollCancellation(lineRequest: request, claim: heldInput?.scrollClaim)
            // A112. A tick's move carries the movement it was made for.
            case .moveOnly:
                moveCancellation = RuntimeFreeModeScrollCancellation(moveRequest: request, claim: heldInput?.motionClaim)
            default: break
            }
        }
        // Read the live pointer in the adapter's blocking probe. The
        // bounded phase that follows still checks all leases and holds.
        // A scroll-only simulation has no pointer provider by construction.
        let displayProbe: (@Sendable () -> Bool)?
        switch plan {
        case .lineScrollOnly, .scrollOnly:
            if let location = motion.configuration.pointerLocation {
                let display = session.geometry.display
                let space = environment.displaySnapshot
                guard session.geometry.scope == .pointerSelectedDisplay,
                      let bounds = display.effectiveActiveFrame,
                      space.logicalDisplays.contains(display) else {
                    session.pendingPointerEffect = nil
                    motionEffectInFlight = nil
                    return nil
                }
                displayProbe = {
                    guard let point = try? location(), bounds.contains(point) else { return false }
                    return space.selectedDisplay(at: point)?.id == display.id
                }
            } else { displayProbe = nil }
        default: displayProbe = nil
        }
        session.pointerEffectSubmissionValidity = PointerEffectSubmissionValidity(
            autoOffAuthority: motion.autoOffAuthority,
            scrollCancellation: scrollCancellation,
            moveCancellation: moveCancellation,
            guidedSubmissionProbe: displayProbe,
            heldInput: heldInput
        )
        return request
    }

    private func advancePreviewSelection(
        _ key: String,
        nowNanoseconds: UInt64,
        admission: EarlyActionAdmission
    ) {
        updatePreviewSelection(
            .selectionKey(key),
            requiredSession: admission.continuousSession,
            admission: admission,
            nudgeOrigin: .finalCoordinate(key),
            nudgeStartedAtNanoseconds: nowNanoseconds
        )
    }

    /// A continuous command must have been observed over this exact visible
    /// frame. In particular, a handler delayed before the decision barrier
    /// cannot enter the newly presented grid after the previous click.
    private func continuousInputIsCurrentLocked(
        _ admission: EarlyActionAdmission?,
        session: ActivePreviewSession
    ) -> Bool {
        let active = session.interactionEngine.snapshot.isContinuousPreview
        guard active || admission?.continuousObserved == true else { return true }
        guard active, let admission, admission.continuousObserved,
              admission.continuousWasVisible,
              admission.continuousSession == session.token,
              let reservation = admission.continuousReservation,
              ownedPresentationReservation == reservation,
              runtimeSnapshot.activePresentationGeneration == reservation.generation,
              runtimeSnapshot.visiblyPresentedGeneration == reservation.generation,
              presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
        else { return false }
        return true
    }

    private func undoPreviewSelection(admission: EarlyActionAdmission) {
        let admitted = lock.withLock { () -> Bool in
            guard let activePreviewSession,
                  continuousInputIsCurrentLocked(admission, session: activePreviewSession)
            else { return false }
            activePreviewSession.pendingNudgeHold = nil
            activePreviewSession.activeNudgeHold = nil
            safetyKernel.endNudgeInput()
            return true
        }
        guard admitted else { return }
        updatePreviewSelection(.undo, admission: admission)
    }

    private func beginEarlyAction(
        admission: EarlyActionAdmission,
        nowNanoseconds: UInt64
    ) {
        let hold: RuntimeNudgeHold? = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let activePreviewSession,
                activePreviewSession.token == admission.session,
                activePreviewSession.hasCurrentGridAuthority,
                activePreviewSession.pendingPointerEffect == nil,
                continuousInputIsCurrentLocked(admission, session: activePreviewSession)
            else {
                return nil
            }
            if activePreviewSession.guidance != nil {
                // Space while guided can only arm a fresh confirmation.
                if activePreviewSession.guidance?.attempt
                    == admission.guidedAttempt,
                   activePreviewSession.guidance?.frameGeneration
                    == admission.eligibleGeneration,
                   activePreviewSession.guidance?.gestureRevision
                    == admission.gestureRevision,
                   activePreviewSession.guidance?.gestureRevisionExhausted
                    == false,
                   admission.eligibleGeneration != nil {
                    armGuidedConfirmationLocked(activePreviewSession,
                                                admission: admission,
                                                direct: nil)
                }
                return nil
            }
            guard admission.guidedAttempt == nil else { return nil }
            let decision = activePreviewSession.interactionEngine.handle(
                .earlyActionPressed
            )
            // The session's own confirmation key; Space when legacy.
            let confirmKey = activePreviewSession.interactionEngine
                .actionBindings.confirmKey
            guard decision.accepted,
                  activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                  let token = activePreviewSession.interactionEngine.armNudgeHold(
                    origin: .earlyAction(confirmKey),
                    startedAtNanoseconds: nowNanoseconds
                  )
            else {
                return nil
            }
            let hold = RuntimeNudgeHold(
                session: activePreviewSession.token,
                hold: token,
                origin: .earlyAction(confirmKey),
                delayNanoseconds: activeNudgeConfiguration.finalKeyHoldNanoseconds
            )
            activePreviewSession.pendingNudgeHold = hold
            return hold
        }
        if let hold { scheduleNudgeDeadline(hold) }
    }

    private func releaseEarlyAction(
        admission: EarlyActionAdmission,
        modified: Bool,
        nowNanoseconds: UInt64
    ) {
        guard lock.withLock({
            guard let session = activePreviewSession else { return false }
            return continuousInputIsCurrentLocked(admission, session: session)
        }) else { return }
        if admission.guidedAttempt != nil {
            guard !modified else { return }
            _ = releaseGuidedConfirmation(admission: admission, direct: nil)
            return
        }
        let confirmKey: String? = lock.withLock {
            guard activePreviewSession?.token == admission.session else { return nil }
            return activePreviewSession?.interactionEngine.actionBindings.confirmKey
        }
        guard let confirmKey else { return }
        guard admission.guidedAttempt == nil else { return }
        if releaseNudgeIfDue(
            origin: .earlyAction(confirmKey),
            nowNanoseconds: nowNanoseconds,
            committedAt: admission.routedAt
        ) {
            return
        }
        updatePreviewSelection(
            .earlyActionReleased,
            triggerReleased: true,
            requireCurrentPresentation: true,
            admission: admission
        )
    }

    /// A direct key press uses the early-action admission shape: while
    /// guided it may only arm a fresh confirmation of the exact visible
    /// frame; otherwise the engine records it over the current region or
    /// owned resolved target. The explicit selection stays in the press.
    private func beginDirectAction(
        _ press: DirectActionPress,
        admission: EarlyActionAdmission,
        nowNanoseconds: UInt64
    ) {
        let hold: RuntimeNudgeHold? = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let activePreviewSession,
                activePreviewSession.token == admission.session,
                activePreviewSession.token == press.session,
                activePreviewSession.directActionOrigin == press,
                activePreviewSession.hasCurrentGridAuthority,
                activePreviewSession.freeModeEngine == nil,
                activePreviewSession.pendingPointerEffect == nil,
                continuousInputIsCurrentLocked(admission, session: activePreviewSession)
            else {
                return nil
            }
            if activePreviewSession.guidance != nil {
                if activePreviewSession.guidance?.attempt
                    == admission.guidedAttempt,
                   activePreviewSession.guidance?.frameGeneration
                    == admission.eligibleGeneration,
                   activePreviewSession.guidance?.gestureRevision
                    == admission.gestureRevision,
                   activePreviewSession.guidance?.gestureRevisionExhausted
                    == false,
                   admission.eligibleGeneration != nil {
                    armGuidedConfirmationLocked(activePreviewSession,
                                                admission: admission,
                                                direct: press)
                }
                return nil
            }
            guard admission.guidedAttempt == nil else { return nil }
            // A resolved target acts only once its own trigger was released
            // over an owned frame. Guided sessions own resolved targets
            // through their proposal, so a direct key never bypasses it.
            if activePreviewSession.interactionEngine.snapshot.stage == .resolved {
                guard
                    activePreviewSession.resolvedTarget != nil,
                    activePreviewSession.resolvedTriggerReleased,
                    let generation = admission.exactTargetGeneration,
                    runtimeSnapshot.activePresentationGeneration == generation,
                    runtimeSnapshot.visiblyPresentedGeneration == generation,
                    !selectionGuidanceIsEnabledLocked
                else {
                    return nil
                }
            }
            let action = DirectInteractionAction(
                selection: press.selection,
                triggerKey: press.physicalKey,
                identity: press.identity
            )
            let engine = activePreviewSession.interactionEngine
            guard
                engine.handle(.directActionPressed(action)).accepted,
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                let token = engine.armNudgeHold(
                    origin: .directAction(action),
                    startedAtNanoseconds: nowNanoseconds
                )
            else {
                return nil
            }
            let hold = RuntimeNudgeHold(
                session: activePreviewSession.token,
                hold: token,
                origin: .directAction(action),
                delayNanoseconds: activeNudgeConfiguration.finalKeyHoldNanoseconds
            )
            activePreviewSession.pendingNudgeHold = hold
            return hold
        }
        if let hold { scheduleNudgeDeadline(hold) }
    }

    private func releaseDirectAction(
        _ press: DirectActionPress,
        admission: EarlyActionAdmission,
        modified: Bool,
        nowNanoseconds: UInt64
    ) {
        guard lock.withLock({
            guard let session = activePreviewSession else { return false }
            return continuousInputIsCurrentLocked(admission, session: session)
        }) else { return }
        // A modifier introduced while the direct key was held must never
        // turn that release into a click or a nudged action. Ending the owned
        // preview retires the engine's pending one-shot origin as well.
        if modified {
            cancelPreview(session: press.session)
            return
        }
        if admission.guidedAttempt != nil {
            _ = releaseGuidedConfirmation(admission: admission, direct: press)
            return
        }
        let current = lock.withLock {
            activePreviewSession?.token == admission.session &&
                activePreviewSession?.token == press.session
        }
        guard current else { return }
        let action = DirectInteractionAction(
            selection: press.selection,
            triggerKey: press.physicalKey,
            identity: press.identity
        )
        if releaseNudgeIfDue(
            origin: .directAction(action),
            nowNanoseconds: nowNanoseconds,
            committedAt: admission.routedAt
        ) {
            return
        }
        updatePreviewSelection(
            .directActionReleased(action),
            triggerReleased: true,
            requireCurrentPresentation: true,
            admission: admission
        )
    }

    private func updatePreviewSelection(
        _ event: InteractionEvent,
        triggerReleased: Bool = false,
        requireCurrentPresentation: Bool = false,
        requiredSession: ProvisionalSessionToken? = nil,
        admission: EarlyActionAdmission? = nil,
        nudgeOrigin: NudgeHoldOrigin? = nil,
        nudgeStartedAtNanoseconds: UInt64? = nil
    ) {
        var guidanceQuery: GuidedTargetQuery?
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?,
            nudgeHold: RuntimeNudgeHold?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                requiredSession == nil
                    || activePreviewSession.token == requiredSession,
                activePreviewSession.freeModeEngine == nil,
                continuousInputIsCurrentLocked(admission, session: activePreviewSession),
                (event != .undo && event != .earlyActionReleased
                    && !event.isDirectActionRelease)
                    || activePreviewSession.pendingPointerEffect == nil
            else {
                return (nil, nil, nil)
            }
            if activePreviewSession.guidance != nil {
                switch event {
                case .undo:
                    break
                case .selectionKey, .cycleAction, .cycleButton,
                     .cycleClickCount, .toggleContinuousPreview,
                     .earlyActionPressed, .earlyActionReleased,
                     .directActionPressed, .directActionReleased:
                    // The proposal is fixed; only undo, retry, confirm or
                    // cancel may change it.
                    return (nil, nil, nil)
                }
            }
            if event == .toggleContinuousPreview {
                guard
                    activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                    activePreviewSession.pendingPointerEffect == nil,
                    activePreviewSession.interactionEngine.snapshot.nudge == nil
                else {
                    return (nil, nil, nil)
                }
            }
            if requireCurrentPresentation {
                guard let activeGeneration = runtimeSnapshot
                    .activePresentationGeneration
                else {
                    return (nil, nil, nil)
                }
                if let transition = preparePresentationOwnershipLossLocked(
                    presentationGeneration: activeGeneration
                ) {
                    return (nil, transition, nil)
                }
            }
            let decision = activePreviewSession.interactionEngine.handle(
                event
            )
            guard decision.presentationChanged else { return (nil, nil, nil) }
            if !decision.snapshot.isContinuousPreview {
                activePreviewSession.lastCommittedGridClick = nil
                activePreviewSession.gridRepeatProposal = nil
            }
            retireGuidanceLocked(activePreviewSession)
            // Cycling changes only the selected action. Keep the original
            // coordinate/release proof, but never create a plan from a cycle.
            let preservesResolvedTarget: Bool
            switch event {
            case .cycleAction, .cycleButton, .cycleClickCount:
                preservesResolvedTarget = decision.snapshot.stage == .resolved
                    && activePreviewSession.resolvedTarget?.target == decision.snapshot.reticle
            default:
                preservesResolvedTarget = false
            }
            if !preservesResolvedTarget {
                activePreviewSession.resolvedTarget = decision.resolvedTarget
                if case .selectionKey = event, decision.resolvedTarget != nil {
                    activePreviewSession.resolvedCoordinatePress = admission?.coordinatePress
                }
                activePreviewSession.resolvedTriggerRelease = triggerReleased
                    && decision.resolvedTarget != nil
                    ? RuntimeTriggerRelease(routedAt: admission?.routedAt) : nil
            }
            activePreviewSession.resolvedPointerIntent = decision.pointerActionIntent
            if
                selectionGuidanceIsEnabledLocked,
                !decision.snapshot.isContinuousPreview,
                let target = decision.resolvedTarget,
                event.startsAutomaticGuidance,
                let query = makeGuidanceQueryLocked(
                    activePreviewSession,
                    kind: .automatic,
                    anchor: target.target,
                    region: nil
                )
            {
                let released = activePreviewSession.resolvedTriggerReleased
                activePreviewSession.guidance = RuntimeGuidance(
                    query: query,
                    phase: released ? .searching : .awaitingTriggerRelease
                )
                if released { guidanceQuery = query }
            }

            if selectionGuidanceMode == .guided,
               case .selectionKey(let key) = event,
               decision.snapshot.stage == .cellSelected,
               decision.snapshot.pointerSelection == .default,
               !decision.snapshot.isContinuousPreview,
               let region = decision.snapshot.selectedRegion,
               let query = makeSmartCellQueryLocked(activePreviewSession, region: region) {
                activePreviewSession.smartCell = RuntimeSmartCell(query: query, triggerKey: key)
            }

            let nudgeHold: RuntimeNudgeHold?
            if
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                let nudgeOrigin,
                let nudgeStartedAtNanoseconds,
                decision.pointerActionIntent != nil,
                let token = activePreviewSession.interactionEngine.armNudgeHold(
                    origin: nudgeOrigin,
                    startedAtNanoseconds: nudgeStartedAtNanoseconds
                )
            {
                let hold = RuntimeNudgeHold(
                    session: activePreviewSession.token,
                    hold: token,
                    origin: nudgeOrigin,
                    delayNanoseconds: activeNudgeConfiguration.finalKeyHoldNanoseconds
                )
                activePreviewSession.pendingNudgeHold = hold
                nudgeHold = hold
            } else {
                nudgeHold = nil
            }

            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: activePreviewSession.geometry,
                    interaction: decision.snapshot
                ).map({
                    $0.annotatingTargetRelease(intent: activePreviewSession.resolvedPointerIntent,
                                               released: activePreviewSession.resolvedTriggerReleased)
                        .annotatingGuidance(guidanceAnnotationLocked(
                        activePreviewSession,
                        environment: environment
                    )).annotatingGridRepeatAvailable(
                        activePreviewSession.lastCommittedGridClick == nil
                            ? nil : idleInputPolicy(
                                for: environment).effectiveGridRepeatKey)
                }),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer
                )
            else {
                guidanceQuery = nil
                return (
                    nil,
                    preparePreviewFailureLocked(fallback: .noDisplay),
                    nil
                )
            }
            ownedPresentationReservation = reservation
            activePreviewSession.guidance?.frameGeneration = frame.presentationGeneration
            activePreviewSession.smartCell?.generation = frame.presentationGeneration
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (frame, nil, nudgeHold)
        }
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        guard let frame = result.frame else { return }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
        if let hold = result.nudgeHold { scheduleNudgeDeadline(hold) }
        if let guidanceQuery { startGuidanceQuery(guidanceQuery) }
    }

    private func scheduleNudgeDeadline(_ hold: RuntimeNudgeHold) {
        nudgeDeadlineScheduler.schedule(
            afterNanoseconds: hold.delayNanoseconds
        ) { [weak self] in
            self?.nudgeDeadlineFired(hold)
        }
    }

    private func scheduleFreeModeAutoOffTimer(
        _ timer: RuntimeFreeModeAutoOffTimer
    ) {
        let nowNanoseconds = nudgeNowNanoseconds()
        let delayNanoseconds: UInt64? = lock.withLock {
            guard
                let activePreviewSession,
                activePreviewSession.freeModeAutoOffTimer == timer,
                let deadline = activePreviewSession.freeModeAutoOffDeadline,
                let autoOffEngine = activePreviewSession.freeModeAutoOffEngine
            else {
                return nil
            }
            return autoOffEngine.remainingNanoseconds(
                until: deadline.deadline,
                atNanoseconds: nowNanoseconds
            )
        }
        guard let delayNanoseconds else { return }
        let cancellation = freeModeAutoOffDeadlineScheduler.scheduleCancellable(
            afterNanoseconds: delayNanoseconds
        ) {
            [weak self] in
            self?.freeModeAutoOffTimerFired(timer)
        }
        let shouldCancel = lock.withLock {
            guard
                let activePreviewSession,
                activePreviewSession.token == timer.session,
                activePreviewSession.freeModeAutoOffTimer == timer
            else {
                return true
            }
            activePreviewSession.freeModeAutoOffCancellation?.cancel()
            activePreviewSession.freeModeAutoOffCancellation = cancellation
            return false
        }
        if shouldCancel { cancellation.cancel() }
    }

    @discardableResult
    private func expireFreeModeAutoOffIfDue(
        atNanoseconds nowNanoseconds: UInt64,
        requiredSession: ProvisionalSessionToken? = nil
    ) -> Bool {
        let dueTimer: RuntimeFreeModeAutoOffTimer? = lock.withLock {
            guard
                let activePreviewSession,
                requiredSession.map({ activePreviewSession.token == $0 }) ?? true,
                let deadline = activePreviewSession.freeModeAutoOffDeadline,
                let timer = activePreviewSession.freeModeAutoOffTimer,
                let autoOffEngine = activePreviewSession.freeModeAutoOffEngine,
                autoOffEngine.remainingNanoseconds(
                    until: deadline.deadline,
                    atNanoseconds: nowNanoseconds
                ) == 0
            else {
                return nil
            }
            return timer
        }
        guard let dueTimer else { return false }
        freeModeAutoOffTimerFired(dueTimer)
        return true
    }

    private func freeModeAutoOffTimerFired(
        _ timer: RuntimeFreeModeAutoOffTimer
    ) {
        let nowNanoseconds = nudgeNowNanoseconds()
        let result: (
            rescheduleTimer: RuntimeFreeModeAutoOffTimer?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let activePreviewSession,
                activePreviewSession.token == timer.session,
                activePreviewSession.freeModeEngine != nil,
                activePreviewSession.freeModeAutoOffTimer == timer,
                let deadline = activePreviewSession.freeModeAutoOffDeadline,
                let autoOffEngine = activePreviewSession.freeModeAutoOffEngine,
                let remainingNanoseconds = autoOffEngine.remainingNanoseconds(
                    until: deadline.deadline,
                    atNanoseconds: nowNanoseconds
                )
            else {
                return (nil, nil)
            }
            guard remainingNanoseconds == 0 else {
                activePreviewSession.freeModeAutoOffCancellation?.cancel()
                activePreviewSession.freeModeAutoOffCancellation = nil
                let replacementTimer = RuntimeFreeModeAutoOffTimer(
                    session: activePreviewSession.token,
                    id: UUID()
                )
                activePreviewSession.freeModeAutoOffTimer = replacementTimer
                return (replacementTimer, nil)
            }
            activePreviewSession.freeModeAutoOffCancellation?.cancel()
            activePreviewSession.freeModeAutoOffCancellation = nil
            if let activeGeneration = runtimeSnapshot.activePresentationGeneration,
               let transition = preparePresentationOwnershipLossLocked(
                   presentationGeneration: activeGeneration
               )
            {
                return (nil, transition)
            }
            _ = safetyKernel.endSession(activePreviewSession.token)
            let heartbeatOwnsTerminalCause =
                safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            if heartbeatOwnsTerminalCause {
                _ = advanceSafetyGenerationLocked()
                let generation = releaseOwnedPresentationLocked()
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (
                    nil,
                    (
                        generation,
                        prepareStatusDeliveryLocked(
                            .unavailable(.runtimeHeartbeatStalled)
                        )
                    )
                )
            }
            let generation = releaseOwnedPresentationLocked()
            runtimeSnapshot = RuntimeSnapshot(phase: .ready)
            return (
                nil,
                (
                    generation,
                    prepareStatusDeliveryLocked(.previewReady)
                )
            )
        }
        if let rescheduleTimer = result.rescheduleTimer {
            scheduleFreeModeAutoOffTimer(rescheduleTimer)
            return
        }
        guard let transition = result.transition else { return }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
    }

    private func nudgeDeadlineFired(_ hold: RuntimeNudgeHold) {
        let nowNanoseconds = nudgeNowNanoseconds()
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?,
            retryAfterNanoseconds: UInt64?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                activePreviewSession.token == hold.session,
                activePreviewSession.pendingNudgeHold == hold,
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                activePreviewSession.pendingPointerEffect == nil
            else {
                return (nil, nil, nil)
            }
            guard nowNanoseconds >= hold.hold.deadlineNanoseconds else {
                return (
                    nil,
                    nil,
                    hold.hold.deadlineNanoseconds - nowNanoseconds
                )
            }
            if let activeGeneration = runtimeSnapshot.activePresentationGeneration,
               let transition = preparePresentationOwnershipLossLocked(
                   presentationGeneration: activeGeneration
               )
            {
                return (nil, transition, nil)
            }
            guard safetyKernel.beginNudgeInput(
                originKey: hold.origin.physicalKey,
                permitsWASD: activeNudgeConfiguration.enableWASDWhileHoldingSpace
                    && hold.origin.isActionKeyHold
            ) else {
                activePreviewSession.interactionEngine.cancelNudgeHold(hold.hold)
                activePreviewSession.pendingNudgeHold = nil
                return (nil, nil, nil)
            }
            let decision = activePreviewSession.interactionEngine.enterNudge(
                hold.hold,
                nowNanoseconds: nowNanoseconds
            )
            guard decision.accepted else {
                safetyKernel.endNudgeInput()
                activePreviewSession.pendingNudgeHold = nil
                return (nil, nil, nil)
            }
            activePreviewSession.pendingNudgeHold = nil
            activePreviewSession.activeNudgeHold = hold
            activePreviewSession.resolvedTarget = nil
            activePreviewSession.resolvedPointerIntent = nil
            activePreviewSession.resolvedTriggerRelease = nil
            // Held nudge keeps its exact behavior; guidance never follows it.
            retireGuidanceLocked(activePreviewSession)

            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: activePreviewSession.geometry,
                    interaction: decision.snapshot
                ),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer
                )
            else {
                return (
                    nil,
                    preparePreviewFailureLocked(fallback: .noDisplay),
                    nil
                )
            }
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (frame, nil, nil)
        }
        if let retryAfterNanoseconds = result.retryAfterNanoseconds {
            nudgeDeadlineScheduler.schedule(
                afterNanoseconds: retryAfterNanoseconds
            ) { [weak self] in
                self?.nudgeDeadlineFired(hold)
            }
            return
        }
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        guard let frame = result.frame else { return }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
    }

    private func releaseNudgeIfDue(
        origin: NudgeHoldOrigin,
        nowNanoseconds: UInt64,
        coordinatePress: UUID? = nil,
        committedAt: UInt64?
    ) -> Bool {
        let hold: RuntimeNudgeHold? = lock.withLock {
            guard let activePreviewSession else {
                return nil
            }
            if case .finalCoordinate = origin,
               coordinatePress == nil || activePreviewSession.resolvedCoordinatePress != coordinatePress {
                return nil
            }
            if let hold = activePreviewSession.activeNudgeHold,
               hold.origin == origin
            {
                return hold
            }
            guard let hold = activePreviewSession.pendingNudgeHold,
                  hold.origin == origin
            else {
                return nil
            }
            guard nowNanoseconds >= hold.hold.deadlineNanoseconds else {
                activePreviewSession.interactionEngine.cancelNudgeHold(hold.hold)
                activePreviewSession.pendingNudgeHold = nil
                return nil
            }
            return hold
        }
        guard let hold else { return false }
        releaseNudge(hold: hold, nowNanoseconds: nowNanoseconds, committedAt: committedAt)
        return true
    }

    private func nudgeAdmissionIsCurrentLocked(
        _ admission: EarlyActionAdmission,
        session: ActivePreviewSession
    ) -> Bool {
        guard let nudge = admission.nudge,
              nudge.wasVisible,
              session.token == nudge.hold.session,
              session.activeNudgeHold == nudge.hold,
              let reservation = nudge.reservation,
              ownedPresentationReservation == reservation,
              runtimeSnapshot.activePresentationGeneration == reservation.generation,
              runtimeSnapshot.visiblyPresentedGeneration == reservation.generation,
              presentationGenerationAuthority.isCurrent(
                reservation, for: presentationProducer)
        else { return false }
        return true
    }

    private func nudgePreview(
        _ direction: NudgeDirection,
        admission: EarlyActionAdmission
    ) {
        let result: (
            frame: OverlayFrame?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                nudgeAdmissionIsCurrentLocked(admission, session: activePreviewSession),
                activePreviewSession.freeModeEngine == nil,
                let hold = activePreviewSession.activeNudgeHold,
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                activePreviewSession.pendingPointerEffect == nil,
                let currentTarget = activePreviewSession.interactionEngine
                    .snapshot.reticle,
                let adjustment = activePreviewSession.geometry.nudgeAdjustment(
                    from: currentTarget,
                    direction: direction,
                    logicalUnits: activeNudgeConfiguration.nudgeStepLogicalUnits
                )
            else {
                return (nil, nil)
            }
            if let activeGeneration = runtimeSnapshot.activePresentationGeneration,
               let transition = preparePresentationOwnershipLossLocked(
                   presentationGeneration: activeGeneration
               )
            {
                return (nil, transition)
            }
            let decision = activePreviewSession.interactionEngine.nudge(
                hold.hold,
                adjustment: adjustment
            )
            guard decision.accepted, decision.presentationChanged else {
                return (nil, nil)
            }
            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: activePreviewSession.geometry,
                    interaction: decision.snapshot
                ),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer
                )
            else {
                return (nil, preparePreviewFailureLocked(fallback: .noDisplay))
            }
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (frame, nil)
        }
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        guard let frame = result.frame else { return }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
    }

    private func releaseNudge(
        admission: EarlyActionAdmission,
        nowNanoseconds: UInt64
    ) {
        guard let hold = admission.nudge?.hold else { return }
        releaseNudge(hold: hold, nowNanoseconds: nowNanoseconds,
                     admission: admission, committedAt: admission.routedAt)
    }

    private func releaseNudge(
        hold: RuntimeNudgeHold,
        nowNanoseconds: UInt64,
        admission: EarlyActionAdmission? = nil,
        committedAt: UInt64?
    ) {
        let result: (
            frame: OverlayFrame?,
            request: PointerEffectRequest?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                activePreviewSession.token == hold.session,
                (activePreviewSession.activeNudgeHold == hold
                    || activePreviewSession.pendingNudgeHold == hold),
                activePreviewSession.geometry.scope == .pointerSelectedDisplay,
                activePreviewSession.pendingPointerEffect == nil
            else {
                return (nil, nil, nil)
            }
            if let admission,
               !nudgeAdmissionIsCurrentLocked(admission, session: activePreviewSession) {
                // This physical origin was released, so a changed frame for
                // the same hold cannot remain armed with no future release.
                return (nil, nil, preparePreviewCancellationLocked(
                    session: hold.session))
            }
            if let activeGeneration = runtimeSnapshot.activePresentationGeneration,
               let transition = preparePresentationOwnershipLossLocked(
                   presentationGeneration: activeGeneration
               )
            {
                return (nil, nil, transition)
            }
            let decision = activePreviewSession.interactionEngine.releaseNudge(
                hold.hold,
                nowNanoseconds: nowNanoseconds
            )
            guard decision.accepted else { return (nil, nil, nil) }
            activePreviewSession.pendingNudgeHold = nil
            activePreviewSession.activeNudgeHold = nil
            safetyKernel.endNudgeInput()
            activePreviewSession.resolvedTarget = decision.resolvedTarget
            activePreviewSession.resolvedPointerIntent = decision.pointerActionIntent
            activePreviewSession.resolvedTriggerRelease = RuntimeTriggerRelease(routedAt: committedAt)

            guard
                let reservation = presentationGenerationAuthority
                    .reservePresentation(),
                let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment,
                    geometry: activePreviewSession.geometry,
                    interaction: decision.snapshot
                )?.annotatingTargetRelease(intent: decision.pointerActionIntent, released: true),
                presentationGenerationAuthority.claim(
                    reservation,
                    for: presentationProducer
                )
            else {
                return (
                    nil,
                    nil,
                    preparePreviewFailureLocked(fallback: .noDisplay)
                )
            }
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return (frame, nil, nil)
        }
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        if let request = result.request { submitPointerEffect(request) }
        guard let frame = result.frame else { return }
        overlayPresenter.present(frame) { [weak self] outcome in
            self?.presentationCompleted(outcome)
        }
    }

    /// A123. A click is judged from the input that committed it: the
    /// trigger's release, or a guided confirmation's own release
    /// (`guidedCommittedAt`), whichever this request is made for.
    private func makePointerEffectRequestIfReady(
        presentationGeneration: UInt64,
        guidedConfirmation: Bool = false,
        guidedTarget: DesktopPoint? = nil,
        guidedSubmissionCheck: (@Sendable () -> Bool)? = nil,
        guidedSubmissionProbe: (@Sendable () -> Bool)? = nil,
        explicitSelection: PointerSelection? = nil,
        guidedCommittedAt: UInt64? = nil
    ) -> PointerEffectRequest? {
        guard
            let environment,
            environment.capability.pointerEffects,
            let activePreviewSession,
            let reservation = ownedPresentationReservation,
            reservation.generation == presentationGeneration,
            presentationGenerationAuthority.isCurrent(
                reservation,
                for: presentationProducer
            ),
            activePreviewSession.hasCurrentGridAuthority,
            activePreviewSession.freeModeEngine == nil,
            activePreviewSession.dedicatedDrag == nil,
            let resolvedTarget = activePreviewSession.resolvedTarget,
            activePreviewSession.resolvedTriggerReleased,
            runtimeSnapshot.visiblyPresentedGeneration == presentationGeneration,
            activePreviewSession.pendingPointerEffect == nil,
            // A guided selection owns its target: release or presentation
            // alone can never click it. Only its own confirmation can.
            guidedConfirmation == (activePreviewSession.guidance != nil),
            guidedConfirmation
                || (guidedTarget == nil && guidedSubmissionCheck == nil && guidedSubmissionProbe == nil),
            guidedConfirmation || explicitSelection == nil
        else {
            return nil
        }
        // Guided confirmation chooses its action at confirmation time: a
        // direct press's own selection, or the preview selection for the
        // confirmation key even when a direct release resolved the target.
        // Every other request acts with the resolved intent unchanged.
        let action: PointerAction
        if let explicitSelection {
            guard let planned = InteractionEngine.plannedPointerAction(
                for: explicitSelection, explicit: true
            ) else { return nil }
            action = planned
        } else if guidedConfirmation {
            guard let planned = InteractionEngine.plannedPointerAction(
                for: activePreviewSession.interactionEngine.snapshot.pointerSelection,
                explicit: false,
                allowSelectedAuxiliaryClicks:
                    !activePreviewSession.interactionEngine.actionBindings.isLegacyClickLayout
            ) else { return nil }
            action = planned
        } else {
            guard let intent = activePreviewSession.resolvedPointerIntent else { return nil }
            action = intent.action
        }

        nextPointerRequestGeneration &+= 1
        let effectID = nextPointerEffectID()
        guard presentationGenerationAuthority.isCurrent(
            reservation,
            for: presentationProducer
        ) else {
            return nil
        }
        let projectedTarget: DesktopPoint?
        if let guidedTarget {
            projectedTarget = activePreviewSession.geometry.targetFrame
                .contains(guidedTarget) ? guidedTarget : nil
        } else {
            projectedTarget = activePreviewSession.geometry
                .projectedDesktopPoint(at: resolvedTarget.target)
        }
        guard let target = projectedTarget else {
            return nil
        }
        guard presentationGenerationAuthority.isCurrent(
            reservation,
            for: presentationProducer
        ) else {
            return nil
        }
        guard activePreviewSession.interactionEngine.beginPointerEffect(
            effectID: effectID,
            requestGeneration: nextPointerRequestGeneration
        ) else {
            return nil
        }
        let request = PointerEffectRequest(
            effectID: effectID,
            session: activePreviewSession.token,
            generations: PointerEffectGenerations(
                configuration: environment.configurationGeneration,
                display: environment.displaySnapshot.generation,
                desktopContext: environment.displaySnapshot.desktopContextGeneration,
                capability: environment.capability.generation,
                presentation: presentationGeneration,
                request: nextPointerRequestGeneration
            ),
            plan: pointerEffectPlan(for: action, target: target),
            completionPolicy: activePreviewSession.interactionEngine.snapshot.isContinuousPreview
                && !guidedConfirmation
                && activePreviewSession.quickMode == nil
                && activePreviewSession.geometry.scope == .pointerSelectedDisplay
                ? .continueContinuousGridSession : .endSession,
            routedAt: guidedConfirmation
                ? guidedCommittedAt : activePreviewSession.resolvedTriggerRelease?.routedAt
        )
        activePreviewSession.pendingPointerEffect = request
        activePreviewSession.pointerEffectSubmissionValidity =
            PointerEffectSubmissionValidity(
                guidedSubmissionCheck: guidedSubmissionCheck,
                guidedSubmissionProbe: guidedSubmissionProbe,
                windowAuthority: activePreviewSession.windowAuthority
            )
        return request
    }

    private func pointerEffectPlan(
        for action: PointerAction,
        target: DesktopPoint
    ) -> PointerEffectPlan {
        switch action {
        case .singleClick(.primary): .moveAndPrimaryClick(target: target)
        case .singleClick(let button): .moveAndClick(target: target, button: button)
        case .multiClick(let button, let clickCount):
            .moveAndClickSequence(
                target: target,
                button: button,
                clickCount: clickCount
            )
        }
    }

    private func committedGridClickDescriptor(
        request: PointerEffectRequest,
        target: NormalizedGridPoint
    ) -> RuntimeGridRepeatDescriptor? {
        let action: PointerAction
        switch request.plan {
        case .moveAndPrimaryClick(_):
            action = .singleClick(.primary)
        case .moveAndClick(_, let button):
            action = .singleClick(button)
        case .moveAndClickSequence(_, let button, let count):
            action = .multiClick(button, count)
        default:
            return nil
        }
        return RuntimeGridRepeatDescriptor(
            target: target, action: action,
            configuration: request.generations.configuration,
            display: request.generations.display,
            desktopContext: request.generations.desktopContext,
            capability: request.generations.capability
        )
    }

    /// Only a fresh observed press over the already visible next Grid may
    /// reserve a repeat proposal. A posted effect never supplies this origin.
    private func beginGridRepeat(
        _ press: GridRepeatPress, admission: EarlyActionAdmission
    ) {
        let result: (OverlayFrame?, (generation: UInt64?, delivery: PendingRuntimeStatus)?) = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let environment, environment.capability.pointerEffects,
                  idleInputPolicy(for: environment).effectiveGridRepeatKey == press.physicalKey,
                  let session = activePreviewSession,
                  session.token == press.session,
                  session.token == admission.session,
                  session.geometry.scope == .pointerSelectedDisplay,
                  session.hasCurrentGridAuthority,
                  session.freeModeEngine == nil, session.dedicatedDrag == nil,
                  session.freeModeMotion == nil,
                  session.reviewContinuationPermit == nil,
                  dragEffectInFlight == nil, motionEffectInFlight == nil,
                  session.pendingNudgeHold == nil, session.activeNudgeHold == nil,
                  session.guidance == nil, session.smartCell == nil,
                  session.pendingPointerEffect == nil,
                  session.gridRepeatProposal == nil,
                  session.gridRepeatOrigin == press,
                  session.interactionEngine.snapshot.isContinuousPreview,
                  session.interactionEngine.snapshot.stage == .fullGrid,
                  let descriptor = session.lastCommittedGridClick,
                  descriptor.matches(environment),
                  session.geometry.projectedDesktopPoint(at: descriptor.target) != nil,
                  continuousInputIsCurrentLocked(admission, session: session),
                  let current = ownedPresentationReservation
            else { return (nil, nil) }
            guard let reservation = presentationGenerationAuthority.reservePresentation(),
                  let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: reservation.generation,
                    environment: environment, geometry: session.geometry,
                    interaction: session.interactionEngine.snapshot
                  )?.annotatingGridRepeat(.init(
                    target: descriptor.target, action: descriptor.action,
                    keyName: press.physicalKey)),
                  presentationGenerationAuthority.claim(
                    reservation, for: presentationProducer, replacing: current)
            else { return (nil, preparePreviewFailureLocked(fallback: .noDisplay)) }
            session.gridRepeatProposal = RuntimeGridRepeatProposal(
                press: press, descriptor: descriptor,
                reservation: reservation, requestEffectID: nil)
            ownedPresentationReservation = reservation
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: reservation.generation)
            return (frame, nil)
        }
        if let transition = result.1 {
            if let generation = transition.generation { overlayPresenter.hide(generation: generation) }
            publishStatus(transition.delivery)
        }
        if let frame = result.0 {
            overlayPresenter.present(frame) { [weak self] outcome in
                self?.presentationCompleted(outcome)
            }
        }
    }

    private func releaseGridRepeat(
        _ press: GridRepeatPress, admission: EarlyActionAdmission
    ) {
        let result: (PointerEffectRequest?, (generation: UInt64?, delivery: PendingRuntimeStatus)?) = lock.withLock {
            guard let session = activePreviewSession,
                  session.token == press.session,
                  session.gridRepeatProposal?.press == press
            else { return (nil, nil) }
            guard runtimeSnapshot.phase == .previewing,
                  let environment, environment.capability.pointerEffects,
                  idleInputPolicy(for: environment).effectiveGridRepeatKey == press.physicalKey,
                  let proposal = session.gridRepeatProposal,
                  proposal.requestEffectID == nil,
                  proposal.descriptor.matches(environment),
                  session.hasCurrentGridAuthority,
                  session.freeModeEngine == nil, session.dedicatedDrag == nil,
                  session.freeModeMotion == nil,
                  session.reviewContinuationPermit == nil,
                  dragEffectInFlight == nil, motionEffectInFlight == nil,
                  session.pendingNudgeHold == nil, session.activeNudgeHold == nil,
                  session.pendingPointerEffect == nil,
                  session.interactionEngine.snapshot.isContinuousPreview,
                  session.interactionEngine.snapshot.stage == .fullGrid,
                  continuousInputIsCurrentLocked(admission, session: session),
                  admission.continuousReservation == proposal.reservation,
                  runtimeSnapshot.activePresentationGeneration == proposal.reservation.generation,
                  runtimeSnapshot.visiblyPresentedGeneration == proposal.reservation.generation,
                  presentationGenerationAuthority.isCurrent(
                    proposal.reservation, for: presentationProducer),
                  let target = session.geometry.projectedDesktopPoint(
                    at: proposal.descriptor.target),
                  nextPointerRequestGeneration < .max
            else {
                return (nil, preparePreviewCancellationLocked(session: press.session))
            }
            nextPointerRequestGeneration += 1
            let request = PointerEffectRequest(
                effectID: nextPointerEffectID(), session: session.token,
                generations: PointerEffectGenerations(
                    configuration: environment.configurationGeneration,
                    display: environment.displaySnapshot.generation,
                    desktopContext: environment.displaySnapshot.desktopContextGeneration,
                    capability: environment.capability.generation,
                    presentation: proposal.reservation.generation,
                    request: nextPointerRequestGeneration),
                plan: pointerEffectPlan(for: proposal.descriptor.action, target: target),
                completionPolicy: .continueContinuousGridSession,
                // A123. The repeat key's release committed this click.
                routedAt: admission.routedAt)
            session.pendingPointerEffect = request
            session.pointerEffectSubmissionValidity = PointerEffectSubmissionValidity(
                windowAuthority: session.windowAuthority)
            session.gridRepeatProposal?.requestEffectID = request.effectID
            return (request, nil)
        }
        if let transition = result.1 {
            if let generation = transition.generation { overlayPresenter.hide(generation: generation) }
            publishStatus(transition.delivery)
        }
        if let request = result.0 { submitPointerEffect(request) }
    }

    private func releasePreviewSelection(
        _ key: String,
        nowNanoseconds: UInt64,
        smartRelease: GuidedMoveRelease? = nil,
        admission: EarlyActionAdmission
    ) {
        guard lock.withLock({
            guard let session = activePreviewSession else { return false }
            return continuousInputIsCurrentLocked(admission, session: session)
        }) else { return }
        if releaseSmartCell(key, witness: smartRelease, committedAt: admission.routedAt) { return }
        if releaseNudgeIfDue(
            origin: .finalCoordinate(key),
            nowNanoseconds: nowNanoseconds,
            coordinatePress: admission.coordinatePress,
            committedAt: admission.routedAt
        ) {
            return
        }
        var guidanceWork: (frame: OverlayFrame, query: GuidedTargetQuery)?
        let result: (
            request: PointerEffectRequest?,
            transition: (
                generation: UInt64?,
                delivery: PendingRuntimeStatus
            )?
        ) = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let activePreviewSession,
                continuousInputIsCurrentLocked(admission, session: activePreviewSession),
                activePreviewSession.resolvedTarget?.triggerKey == key,
                let press = admission.coordinatePress,
                activePreviewSession.resolvedCoordinatePress == press,
                activePreviewSession.resolvedTriggerRelease == nil
            else {
                return (nil, nil)
            }
            activePreviewSession.resolvedTriggerRelease = RuntimeTriggerRelease(routedAt: admission.routedAt)
            if let activeGeneration = runtimeSnapshot
                .activePresentationGeneration,
               let transition = preparePresentationOwnershipLossLocked(
                   presentationGeneration: activeGeneration
               )
            {
                return (nil, transition)
            }
            if var guidance = activePreviewSession.guidance {
                // The release starts the search; it never clicks.
                guard guidance.phase == .awaitingTriggerRelease else {
                    return (nil, nil)
                }
                guidance.phase = .searching
                activePreviewSession.guidance = guidance
                switch presentGuidanceFrameLocked(activePreviewSession) {
                case .frame(let frame):
                    guidanceWork = (frame, guidance.query)
                    return (nil, nil)
                case .failed(let transition):
                    return (nil, transition)
                case .none:
                    return (nil, nil)
                }
            }
            guard let visibleGeneration = runtimeSnapshot.visiblyPresentedGeneration else {
                return (nil, nil)
            }
            if let request = makePointerEffectRequestIfReady(
                presentationGeneration: visibleGeneration
            ) {
                return (request, nil)
            }
            guard let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: visibleGeneration
            ) else {
                return (nil, nil)
            }
            return (nil, transition)
        }
        if let transition = result.transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
            return
        }
        if let guidanceWork {
            overlayPresenter.present(guidanceWork.frame) { [weak self] outcome in
                self?.presentationCompleted(outcome)
            }
            startGuidanceQuery(guidanceWork.query)
            return
        }
        if let request = result.request { submitPointerEffect(request) }
    }

    /// Read the current point outside the input lock. Free clicks and
    /// scrolling use that exact point through native preparation, even if
    /// the pointer crosses displays and comes back during the checks.
    private func bindFreePointer(_ request: PointerEffectRequest) -> PointerEffectRequest? {
        switch request.plan {
        case .click, .scrollOnly, .lineScrollOnly: break
        default: return request
        }
        let sample = lock.withLock { () -> ((@Sendable () throws -> DesktopPoint?), DisplayDescriptor,
                                             DesktopSpaceSnapshot)? in
            guard motionEffectInFlight == request, let session = activePreviewSession,
                  session.pendingPointerEffect == request,
                  let location = session.freeModeMotion?.configuration.pointerLocation,
                  let space = environment?.displaySnapshot else { return nil }
            return (location, session.geometry.display, space)
        }
        // Scroll-only simulators have no pointer provider.
        guard let (location, display, space) = sample else { return request }
        guard let point = try? location(), point.isFinite,
              display.effectiveActiveFrame?.contains(point) == true,
              space.selectedDisplay(at: point)?.id == display.id else { return nil }
        let bound = PointerEffectRequest(effectID: request.effectID, session: request.session,
            generations: request.generations, plan: request.plan, completionPolicy: request.completionPolicy,
            routedAt: request.routedAt, extendsSelection: request.extendsSelection, expectedPointerLocation: point)
        return lock.withLock {
            guard motionEffectInFlight == request, let session = activePreviewSession,
                  session.pendingPointerEffect == request, session.geometry.display == display,
                  let validity = session.pointerEffectSubmissionValidity, validity.isValid else { return nil }
            validity.scrollCancellation?.bindLocation(of: request, to: bound)
            session.pendingPointerEffect = bound
            motionEffectInFlight = bound
            return bound
        }
    }

    private func submitPointerEffect(_ original: PointerEffectRequest) {
        guard let request = bindFreePointer(original) else {
            cancelPreview(session: original.session)
            releaseUnsubmittedMotion(original)
            return
        }
        let submission: (
            reservation: OverlayPresentationGenerationAuthority.Reservation,
            validity: PointerEffectSubmissionValidity,
            motionOwned: Bool,
            continuationPermit: RuntimeReviewContinuationPermit?
        )? = lock.withLock {
            guard
                let activePreviewSession,
                activePreviewSession.pendingPointerEffect == request,
                let validity = activePreviewSession
                    .pointerEffectSubmissionValidity,
                let reservation = ownedPresentationReservation,
                reservation.generation == request.generations.presentation
            else {
                return nil
            }
            return (
                reservation,
                validity,
                motionEffectInFlight == request,
                activePreviewSession.reviewContinuationPermit
            )
        }
        guard let submission else {
            releaseUnsubmittedMotion(request)
            return
        }
        switch submission.validity.claimWindowPreparation() {
        case .waiting: return
        case .start:
            let target: DesktopPoint?
            switch request.plan {
            case .moveOnly(let value), .moveAndPrimaryClick(let value),
                 .moveAndClick(let value, _), .moveAndClickSequence(let value, _, _): target = value
            default: target = nil
            }
            guard let target, let authority = submission.validity.windowAuthority else {
                pointerEffectSubmissionFailed(request, reservation: submission.reservation)
                return
            }
            authority.prepareSubmission(target: target) { [weak self] proof in
                guard let self else { return }
                guard submission.validity.installWindowProof(proof) else {
                    self.pointerEffectSubmissionFailed(request, reservation: submission.reservation)
                    return
                }
                self.submitPointerEffect(request)
            }
            return
        case .unnecessary: break
        }
        if submission.motionOwned {
            let armed: Bool
            if let permit = submission.continuationPermit {
                let ready = lock.withLock {
                    activePreviewSession?.pendingPointerEffect == request &&
                        submission.validity.isValid &&
                        presentationGenerationAuthority.isCurrent(submission.reservation, for: presentationProducer)
                }
                // The internal continuation still runs the kernel's ordinary
                // checks, including its providers, without our lock held.
                armed = ready && armRuntimePointerEffect(request, continuationPermit: permit)
            } else {
                armed = lock.withLock {
                    guard activePreviewSession?.pendingPointerEffect == request,
                          submission.validity.isValid,
                          presentationGenerationAuthority.isCurrent(submission.reservation, for: presentationProducer)
                    else { return false }
                    return safetyKernel.armPointerEffect(request)
                }
            }
            guard armed else {
                pointerEffectSubmissionFailed(request, reservation: submission.reservation)
                releaseUnsubmittedMotion(request)
                return
            }
            _ = performRuntimePointerEffect(
                request,
                continuationPermit: submission.continuationPermit,
                scrollCancellation: submission.validity.scrollCancellation ?? submission.validity.moveCancellation,
                submissionAuthorization: { [weak self, presentationGenerationAuthority, presentationProducer] submit in
                    guard submission.validity.isValid else { return nil }
                    let result: PointerPrimitiveOutputResult? = presentationGenerationAuthority.performWhileCurrent(
                        submission.reservation, for: presentationProducer
                    ) {
                        guard submission.validity.isValid else { return nil }
                        return submit()
                    } ?? nil
                    // A lifecycle exit may have tried to hide while submission
                    // protected this reservation. Release that deferred hide
                    // now, outside both kernel and presentation locks.
                    self?.releaseProtectedPresentationIfInactive(request, reservation: submission.reservation)
                    return result
                },
                submissionProbe: { submission.validity.probesContextSubmission() },
                submissionIsCurrent: { [nudgeNowNanoseconds] in
                    submission.validity.permits(at: nudgeNowNanoseconds())
                        && submission.validity.permitsContextSubmission()
                },
                completion: { [weak self] acknowledgement in
                    self?.pointerEffectCompleted(acknowledgement)
                }
            )
            return
        }
        // A107. The initial reservation's protection covers the checks and
        // the kernel's arm. An operation checked at each primitive is
        // dispatched only after that protection ends: its first primitive
        // may run on the output queue at once and protect the same
        // reservation itself, which the authority grants to one holder at a
        // time. Between the two, a real change of reservation leaves the
        // armed request to the kernel, whose per-primitive check refuses it
        // with no output.
        let armUnderProtection = { [self] () -> ProtectedPointerArm in
            presentationGenerationAuthority.performWhileCurrent(
                submission.reservation,
                for: presentationProducer
            ) { [safetyKernel] () -> ProtectedPointerArm in
                guard submission.validity.isValid else { return .refused }
                // Guided targets recheck window ownership at the gate itself.
                guard submission.validity.permitsContextSubmission() else { return .refused }
                guard armRuntimePointerEffect(request, continuationPermit: submission.continuationPermit) else {
                    return .refused
                }
                guard submission.validity.isValid else {
                    safetyKernel.forceFailOpen()
                    return .refused
                }
                // A fast source move can be acknowledged before this caller
                // returns. Pickup must be free to replace the source frame
                // and protect its own frame before pressing the button. Use
                // the per-primitive gate for Toggle as we do for Hold.
                if case .continueDragPickup = request.completionPolicy { return .armedForContextDispatch }
                if submission.validity.requiresContextSubmissionCheck { return .armedForContextDispatch }
                _ = performRuntimePointerEffect(
                    request,
                    continuationPermit: submission.continuationPermit
                ) { [weak self] acknowledgement in
                    guard let self else { return }
                    if request.completionPolicy == .continueContinuousGridSession {
                        self.continuousPointerCompletionQueue.async { [weak self] in
                            self?.pointerEffectCompleted(acknowledgement)
                        }
                    } else {
                        self.pointerEffectCompleted(acknowledgement)
                    }
                }
                return .dispatched
            } ?? .refused
        }
        let protectedSubmit = { [self] () -> Bool in
            switch armUnderProtection() {
            case .refused: return false
            case .dispatched: return true
            case .armedForContextDispatch: break
            }
            _ = performRuntimePointerEffect(
                request,
                continuationPermit: submission.continuationPermit,
                submissionAuthorization: {
                    [weak self, presentationGenerationAuthority, presentationProducer] submit in
                    guard submission.validity.isValid,
                          submission.validity.permitsContextSubmission()
                    else {
                        submission.validity.noteAuthorizedSubmission(nil)
                        return nil
                    }
                    let result: PointerPrimitiveOutputResult? =
                        presentationGenerationAuthority.performWhileCurrent(
                            submission.reservation, for: presentationProducer
                        ) {
                            guard submission.validity.isValid,
                                  submission.validity.permitsContextSubmission()
                            else { return nil }
                            return submit()
                        } ?? nil
                    submission.validity.noteAuthorizedSubmission(result)
                    self?.releaseProtectedPresentationIfInactive(
                        request, reservation: submission.reservation
                    )
                    return result
                },
                submissionProbe: { submission.validity.probesContextSubmission() },
                submissionIsCurrent: { [nudgeNowNanoseconds] in
                    submission.validity.permits(at: nudgeNowNanoseconds())
                        && submission.validity.permitsContextSubmission()
                },
                completion: { [weak self] acknowledgement in
                    self?.pointerEffectCompleted(acknowledgement)
                }
            )
#if DEBUG
            afterContextCheckedDispatchForTesting?()
#endif
            return true
        }
        let didSubmit = request.completionPolicy == .continueContinuousGridSession
            ? continuousPointerCompletionQueue.sync(execute: protectedSubmit)
            : protectedSubmit()
        if didSubmit {
            releaseProtectedPresentationIfInactive(
                request,
                reservation: submission.reservation
            )
            return
        }
        pointerEffectSubmissionFailed(
            request,
            reservation: submission.reservation
        )
    }

    /// A107. What the protected phase of a submission did.
    private enum ProtectedPointerArm {
        /// A check or the kernel's arm refused it.
        case refused
        /// Armed and handed to the kernel (an operation not checked per
        /// primitive).
        case dispatched
        /// Armed; to be handed to the kernel after the protection ends.
        case armedForContextDispatch
    }

#if DEBUG
    /// A107. Runs on the submitting thread just after a context-checked
    /// operation (one whose every primitive is checked against its
    /// presentation) is handed to the kernel, with no runtime lock held.
    var afterContextCheckedDispatchForTesting: (@Sendable () -> Void)?
#endif

    private func armRuntimePointerEffect(
        _ request: PointerEffectRequest, continuationPermit: RuntimeReviewContinuationPermit?
    ) -> Bool {
        if let continuationPermit {
            return (safetyKernel as? any RuntimePointerDragControlling)?
                .armPointerEffect(request, continuationPermit: continuationPermit) == true
        }
        return safetyKernel.armPointerEffect(request)
    }

    /// Every route carries the same two-phase final check: the submission's
    /// live reads (`submissionProbe`) run in the kernel's blocking phase,
    /// and `submissionIsCurrent` reads only synchronized state after it.
    @discardableResult
    private func performRuntimePointerEffect(
        _ request: PointerEffectRequest,
        continuationPermit: RuntimeReviewContinuationPermit?,
        scrollCancellation: RuntimeFreeModeScrollCancellation? = nil,
        submissionAuthorization: PointerEffectSubmissionAuthorization? = nil,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionIsCurrent: (@Sendable () -> Bool)? = nil,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        if let scrollCancellation, let kernel = safetyKernel as? any RuntimeFreeModeScrollControlling {
            return kernel.performPointerEffect(
                request, scrollCancellation: scrollCancellation, continuationPermit: continuationPermit,
                submissionAuthorization: submissionAuthorization, submissionProbe: submissionProbe,
                submissionIsCurrent: submissionIsCurrent, completion: completion
            )
        }
        if let continuationPermit, let kernel = safetyKernel as? any RuntimePointerDragControlling {
            return kernel.performPointerEffect(
                request, continuationPermit: continuationPermit,
                submissionAuthorization: submissionAuthorization, submissionProbe: submissionProbe,
                submissionIsCurrent: submissionIsCurrent, completion: completion
            )
        }
        if let submissionAuthorization, let submissionIsCurrent {
            if let submissionProbe {
                return safetyKernel.performPointerEffect(
                    request, submissionAuthorization: submissionAuthorization,
                    submissionProbe: submissionProbe,
                    submissionIsCurrent: submissionIsCurrent, completion: completion
                )
            }
            return safetyKernel.performPointerEffect(
                request, submissionAuthorization: submissionAuthorization,
                submissionIsCurrent: submissionIsCurrent, completion: completion
            )
        }
        return safetyKernel.performPointerEffect(request, completion: completion)
    }

    private func releaseProtectedPresentationIfInactive(
        _ request: PointerEffectRequest,
        reservation: OverlayPresentationGenerationAuthority.Reservation
    ) {
        releaseProtectedPresentationIfInactive(session: request.session, reservation: reservation)
    }

    private func releaseProtectedPresentationIfInactive(
        session: ProvisionalSessionToken,
        reservation: OverlayPresentationGenerationAuthority.Reservation
    ) {
        let generation: UInt64? = lock.withLock {
            guard ownedPresentationReservation == reservation else {
                return nil
            }
            if runtimeSnapshot.phase == .previewing,
               activePreviewSession?.token == session
            {
                return nil
            }
            return releaseOwnedPresentationLocked()
        }
        if let generation {
            overlayPresenter.hide(generation: generation)
        }
    }

    private func releaseUnsubmittedMotion(_ request: PointerEffectRequest) {
        let released = lock.withLock {
            guard motionEffectInFlight == request else { return false }
            motionEffectInFlight = nil
            return true
        }
        if released { reconcileFreeModeMotion() }
    }

    private func pointerEffectSubmissionFailed(
        _ request: PointerEffectRequest,
        reservation: OverlayPresentationGenerationAuthority.Reservation
    ) {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus?
        )? = lock.withLock {
            if runtimeSnapshot.phase == .previewing,
               let activePreviewSession,
               activePreviewSession.pendingPointerEffect == request
            {
                let wasWindow = activePreviewSession.windowAuthority != nil
                // A117. Nothing was armed, so nothing was posted.
                let clickReason = clickRefusalReasonLocked(
                    activePreviewSession, request: request, acknowledgement: nil)
                _ = safetyKernel.endSession(activePreviewSession.token)
                safetyKernel.forceFailOpen()
                clearActivePreviewSessionLocked()
                let generation = releaseOwnedPresentationLocked()
                runtimeSnapshot = RuntimeSnapshot(phase: .ready)
                let status: RuntimeStatus = clickReason.map { .unavailable($0) }
                    ?? (wasWindow ? .unavailable(.activeWindow(.changed)) : .previewReady)
                return (generation, prepareStatusDeliveryLocked(status))
            }
            guard ownedPresentationReservation == reservation else {
                return nil
            }
            return (releaseOwnedPresentationLocked(), nil)
        }
        guard let transition else { return }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        if let delivery = transition.delivery {
            publishStatus(delivery)
        }
    }

    private func pointerEffectCompleted(
        _ acknowledgement: PointerEffectAcknowledgement
    ) {
        if modalPointerEffectCompleted(acknowledgement) { return }
        if completeDedicatedSourceMove(acknowledgement) { return }
        if completeSmartMove(acknowledgement) { return }
        let releasedMotion = lock.withLock {
            guard let request = motionEffectInFlight,
                  request.effectID == acknowledgement.effectID,
                  request.session.id == acknowledgement.sessionID,
                  request.session.safetyEpoch == acknowledgement.safetyEpoch,
                  request.generations == acknowledgement.generations
            else { return false }
            motionEffectInFlight = nil
            return true
        }
        if completeFreeModeMotion(acknowledgement) { return }
        if releasedMotion {
            if completeFreeModeClick(acknowledgement) { return }
            reconcileFreeModeMotion()
            return
        }
        var nextContinuousFrame: OverlayFrame?
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus
        )? = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let environment,
                let activePreviewSession,
                let request = activePreviewSession.pendingPointerEffect,
                request.effectID == acknowledgement.effectID,
                request.session.id == acknowledgement.sessionID,
                request.session.safetyEpoch == acknowledgement.safetyEpoch,
                request.generations == acknowledgement.generations,
                request.generations.configuration == environment.configurationGeneration,
                request.generations.display == environment.displaySnapshot.generation,
                request.generations.desktopContext == environment.displaySnapshot.desktopContextGeneration,
                request.generations.capability == environment.capability.generation,
                request.generations.presentation == runtimeSnapshot.activePresentationGeneration,
                (activePreviewSession.quickMode != nil ||
                    request.completionPolicy == .continueContinuousGridSession ||
                    activePreviewSession.interactionEngine.acknowledgePointerEffect(
                        acknowledgement
                    ))
            else {
                return nil
            }

            if request.completionPolicy == .continueQuickSession,
               acknowledgement.outcome == .committed, acknowledgement.certainty == .effectCompleted,
               let quick = activePreviewSession.quickMode, quick.continuous,
               let typing = quick.typing, !typing.namesAreProtected, quickSearchPermission(),
               activePreviewSession.windowAuthority?.isCurrent == true,
               let current = ownedPresentationReservation,
               current.generation == request.generations.presentation,
               presentationGenerationAuthority.isCurrent(current, for: presentationProducer) {
                activePreviewSession.pendingPointerEffect = nil
                activePreviewSession.pointerEffectSubmissionValidity?.invalidate()
                activePreviewSession.pointerEffectSubmissionValidity = nil
                quickModeProvider?.retireConfirmation(sessionGeneration: quick.generation)
                let reset = typing.readyForNextLabel()
                quick.typing = reset
                quick.previewFence = nil
                quick.catalogWasVisible = false
                quick.status = quickStatus(reset, session: activePreviewSession)
                guard let frame = presentQuickFrameLocked(activePreviewSession) else {
                    return preparePreviewFailureLocked(fallback: .noDisplay)
                }
                nextContinuousFrame = frame
                return nil
            }

            if request.completionPolicy == .continueContinuousGridSession,
               acknowledgement.outcome == .committed,
               acknowledgement.certainty == .effectCompleted {
                let repeated = activePreviewSession.gridRepeatProposal?
                    .requestEffectID == request.effectID
                let completedDescriptor = repeated
                    ? activePreviewSession.gridRepeatProposal?.descriptor
                    : activePreviewSession.resolvedTarget.flatMap {
                        committedGridClickDescriptor(request: request, target: $0.target)
                    }
                guard environment.capability.pointerEffects,
                      let current = ownedPresentationReservation,
                      current.generation == request.generations.presentation,
                      presentationGenerationAuthority.isCurrent(
                        current, for: presentationProducer),
                      activePreviewSession.hasCurrentGridAuthority,
                      activePreviewSession.freeModeEngine == nil,
                      activePreviewSession.dedicatedDrag == nil,
                      activePreviewSession.guidance == nil,
                      let snapshot = repeated
                        ? Optional(activePreviewSession.interactionEngine.snapshot)
                        : activePreviewSession.interactionEngine
                            .acknowledgeCommittedContinuousGrid(acknowledgement),
                      snapshot.isContinuousPreview,
                      snapshot.stage == .fullGrid,
                      let reservation = presentationGenerationAuthority
                        .reservePresentation(),
                      let frame = GridFrameFactory.makeGridFrame(
                        presentationGeneration: reservation.generation,
                        environment: environment,
                        geometry: activePreviewSession.geometry,
                        interaction: snapshot)
                else {
                    return preparePreviewFailureLocked(fallback: .noDisplay)
                }
                guard presentationGenerationAuthority.claim(
                    reservation, for: presentationProducer,
                    replacing: current) else {
                    return preparePreviewFailureLocked(fallback: .noDisplay)
                }
                activePreviewSession.pendingPointerEffect = nil
                activePreviewSession.gridRepeatProposal = nil
                activePreviewSession.lastCommittedGridClick = completedDescriptor
                activePreviewSession.pointerEffectSubmissionValidity?.invalidate()
                activePreviewSession.pointerEffectSubmissionValidity = nil
                activePreviewSession.resolvedTarget = nil
                activePreviewSession.resolvedPointerIntent = nil
                activePreviewSession.resolvedTriggerRelease = nil
                activePreviewSession.pendingNudgeHold = nil
                activePreviewSession.activeNudgeHold = nil
                ownedPresentationReservation = reservation
                runtimeSnapshot = RuntimeSnapshot(
                    phase: .previewing,
                    activePresentationGeneration: frame.presentationGeneration)
                nextContinuousFrame = frame.annotatingGridRepeatAvailable(
                    completedDescriptor == nil ? nil : idleInputPolicy(
                        for: environment).effectiveGridRepeatKey)
                return nil
            }

            if request.completionPolicy == .continueContinuousGridSession {
                _ = activePreviewSession.interactionEngine
                    .acknowledgePointerEffect(acknowledgement)
            }

            let clickReason = clickRefusalReasonLocked(
                activePreviewSession, request: request, acknowledgement: acknowledgement)
            _ = safetyKernel.endSession(activePreviewSession.token)
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            let generation = releaseOwnedPresentationLocked()
            // A62: an uncertain release reads the debt through the shared
            // gate, so a confirmed release later restores Ready. A117: so
            // does a refused Quick pick's reason.
            return (generation, prepareReadinessAfterReleaseOnlyFailureLocked(reason: clickReason))
        }
        if let frame = nextContinuousFrame {
            overlayPresenter.present(frame) { [weak self] outcome in
                self?.presentationCompleted(outcome)
            }
            return
        }
        guard let transition else { return }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
    }

    /// The session has retired, but the kernel still records a button that
    /// may be held. Ready would advertise a shortcut that now passes through.
    private func releaseUnconfirmedStatusLocked() -> RuntimeStatus {
        _ = advanceSafetyGenerationLocked()
        runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
        return .unavailable(.pointerReleaseUnconfirmed)
    }

    /// Returns true only for this runtime's exact pending continued request.
    /// Failed output is terminal, except an authenticated G handoff or a
    /// kernel-retired no-output scroll or move cancellation for this exact request.
    private func completeFreeModeMotion(_ acknowledgement: PointerEffectAcknowledgement) -> Bool {
        var handled = false
        var endedSession: ProvisionalSessionToken?
        var handoff: (ProvisionalSessionToken, GridModeHandoff)?
        var deferredOwnershipLoss: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        let result: (frame: OverlayFrame?, transition: (generation: UInt64?, delivery: PendingRuntimeStatus)?) = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  let motion = session.freeModeMotion,
                  let request = session.pendingPointerEffect,
                  request.completionPolicy == .continueFreeModeSession,
                  request.effectID == acknowledgement.effectID,
                  request.session.id == acknowledgement.sessionID,
                  request.session.safetyEpoch == acknowledgement.safetyEpoch,
                  request.generations == acknowledgement.generations
            else { return (nil, nil) }
            handled = true
            let validity = session.pointerEffectSubmissionValidity
            let cancelledScroll = (validity?.scrollCancellation?.didRetireWithoutOutput == true ||
                validity?.moveCancellation?.didRetireWithoutOutput == true) &&
                acknowledgement.outcome == .rejected(.staleLease) &&
                acknowledgement.certainty == .noOutputPosted
            session.pendingPointerEffect = nil
            session.pointerEffectSubmissionValidity?.invalidate()
            session.pointerEffectSubmissionValidity = nil
            // A grid handoff cannot re-arm over an unconfirmed release.
            if acknowledgement.outcome == .cleanupUncertain {
                motion.gridHandoff = nil
                endedSession = session.token
                return (nil, nil)
            }
            if let grant = motion.gridHandoff {
                handoff = (session.token, grant)
                motion.gridHandoff = nil
                return (nil, nil)
            }
            guard let environment,
                  request.generations.configuration == environment.configurationGeneration,
                  request.generations.display == environment.displaySnapshot.generation,
                  request.generations.desktopContext == environment.displaySnapshot.desktopContextGeneration,
                  request.generations.capability == environment.capability.generation,
                  request.generations.presentation == runtimeSnapshot.activePresentationGeneration,
                  request.generations.presentation == runtimeSnapshot.visiblyPresentedGeneration,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == request.generations.presentation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer),
                  cancelledScroll || (acknowledgement.outcome == .committed &&
                    acknowledgement.certainty == .effectCompleted)
            else { endedSession = session.token; return (nil, nil) }
            // A retired move never posted; keep the estimate at the real cursor.
            if !cancelledScroll { motion.confirmWholePointMove(effectID: request.effectID) }
            if motion.pendingClick != nil {
                motion.presentationPending = false
                return (nil, nil)
            }
            guard motion.presentationPending else { return (nil, nil) }
            guard let frame = makeFreeModeFrameLocked(
                session, environment: environment, replacing: reservation,
                deferredOwnershipLoss: &deferredOwnershipLoss
            )
            else { endedSession = session.token; return (nil, nil) }
            return (frame, nil)
        }
        deferredOwnershipLoss?.deliver()
        guard handled else { return false }
        if let endedSession {
            cancelPreview(
                session: endedSession,
                releaseUnconfirmed: acknowledgement.outcome == .cleanupUncertain
            )
            return true
        }
        if let (session, grant) = handoff {
            returnToGridMode(session: session, handoff: grant)
            return true
        }
        presentFreeModeResult(result)
        reconcileFreeModeMotion()
        return true
    }

    /// Free Mode terminal clicks never enter InteractionEngine's grid-effect
    /// state. Authenticate the exact motion-owned acknowledgement, then retire
    /// the session on every terminal outcome without manufacturing success.
    private func completeFreeModeClick(
        _ acknowledgement: PointerEffectAcknowledgement
    ) -> Bool {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus
        )? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession,
                  session.freeModeMotion != nil,
                  let request = session.pendingPointerEffect,
                  request.completionPolicy == .endSession,
                  request.effectID == acknowledgement.effectID,
                  request.session.id == acknowledgement.sessionID,
                  request.session.safetyEpoch == acknowledgement.safetyEpoch,
                  request.generations == acknowledgement.generations
            else { return nil }

            let reason = clickRefusalReasonLocked(session, request: request, acknowledgement: acknowledgement)
            session.pendingPointerEffect = nil
            session.pointerEffectSubmissionValidity?.invalidate()
            session.pointerEffectSubmissionValidity = nil
            let heartbeatOwnsTerminalCause =
                safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
            _ = safetyKernel.endSession(session.token)
            safetyKernel.forceFailOpen()
            clearActivePreviewSessionLocked()
            let generation = releaseOwnedPresentationLocked()
            if heartbeatOwnsTerminalCause {
                _ = advanceSafetyGenerationLocked()
                runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
                return (
                    generation,
                    prepareStatusDeliveryLocked(
                        .unavailable(.runtimeHeartbeatStalled)
                    )
                )
            }
            // A62: an uncertain release reads the debt through the shared
            // gate, so a confirmed release later restores Ready.
            return (generation, prepareReadinessAfterReleaseOnlyFailureLocked(reason: reason))
        }
        guard let transition else { return false }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
        return true
    }

    private func releaseOwnedPresentationLocked() -> UInt64? {
        guard let reservation = ownedPresentationReservation else {
            return nil
        }
        if let generation = presentationGenerationAuthority.releaseIfOwned(
            reservation,
            by: presentationProducer
        ) {
            ownedPresentationReservation = nil
            return generation
        }
        if !presentationGenerationAuthority.isCurrent(
            reservation,
            for: presentationProducer
        ) {
            ownedPresentationReservation = nil
        }
        return nil
    }

    private func preparePresentationOwnershipLossLocked(
        presentationGeneration: UInt64
    ) -> (
        generation: UInt64?,
        delivery: PendingRuntimeStatus
    )? {
        if let practice = activePracticeSession,
           runtimeSnapshot.phase == .previewing,
           runtimeSnapshot.activePresentationGeneration == presentationGeneration,
           practice.reservation.generation == presentationGeneration {
            guard presentationGenerationAuthority.isCurrent(
                practice.reservation, for: presentationProducer) else {
                if !practice.hasBeenVisible { pendingPracticeNotice = .startFailed }
                return endPracticeLocked()
            }
            return nil
        }
        guard
            runtimeSnapshot.phase == .previewing,
            runtimeSnapshot.activePresentationGeneration
                == presentationGeneration,
            let activePreviewSession
        else {
            return nil
        }
        let ownsExactPresentation: Bool
        if let reservation = ownedPresentationReservation,
           reservation.generation == presentationGeneration
        {
            ownsExactPresentation = presentationGenerationAuthority.isCurrent(
                reservation,
                for: presentationProducer
            )
        } else {
            ownsExactPresentation = false
        }
        guard !ownsExactPresentation else { return nil }

        _ = safetyKernel.endSession(activePreviewSession.token)
        let heartbeatOwnsTerminalCause =
            safetyKernel.claimRuntimeHeartbeatWatchdogTrip()
        safetyKernel.forceFailOpen()
        clearActivePreviewSessionLocked()
        let generation = releaseOwnedPresentationLocked()
        if heartbeatOwnsTerminalCause {
            _ = advanceSafetyGenerationLocked()
            runtimeSnapshot = RuntimeSnapshot(phase: .unavailable)
            return (
                generation,
                prepareStatusDeliveryLocked(
                    .unavailable(.runtimeHeartbeatStalled)
                )
            )
        }
        runtimeSnapshot = RuntimeSnapshot(phase: .ready)
        return (
            generation,
            prepareStatusDeliveryLocked(.previewReady)
        )
    }

    private func enqueuePresentationOwnershipLoss(
        _ reservation: OverlayPresentationGenerationAuthority.Reservation
    ) {
        presentationOwnershipLossScheduler.enqueue { [weak self] in
            self?.presentationOwnershipWasLost(reservation)
        }
    }

    private func presentationOwnershipWasLost(
        _ reservation: OverlayPresentationGenerationAuthority.Reservation
    ) {
        let transition: (
            generation: UInt64?,
            delivery: PendingRuntimeStatus
        )? = lock.withLock {
            guard ownedPresentationReservation == reservation else {
                return nil
            }
            return preparePresentationOwnershipLossLocked(
                presentationGeneration: reservation.generation
            )
        }
        guard let transition else { return }
        if let generation = transition.generation {
            overlayPresenter.hide(generation: generation)
        }
        publishStatus(transition.delivery)
    }

    private func clearActivePreviewSessionLocked(
        preservingPausedPractice: Bool = false
    ) {
        // F63. Every retirement of a preview session passes here, whichever
        // path ends it. The kernel alone decided whether a key clash closed
        // it; this only reports that decision, once.
        if let token = activePreviewSession?.token {
            pendingFreeModeKeyClash = (safetyKernel as? any RuntimeFreeModeScrollControlling)?
                .takeFreeModeKeyClash(for: token)
                .map { ($0, currentStatusDeliveryToken) }
        }
        if let activePracticeSession {
            activePracticeSession.cancelFreeMovementTick()
            _ = safetyKernel.endSession(activePracticeSession.token)
        }
        if armedPractice != nil, activePracticeSession == nil {
            pendingPracticeNotice = .startInterrupted
        }
        activePracticeSession = nil
        armedPractice = nil
        armedPracticeID = nil
        if !preservingPausedPractice { pausedPractice = nil }
        pendingPracticeCompletion = nil
        pendingEmergencyPracticeCompletion = nil
        if let modal = activePreviewSession?.modal {
            modal.deadlineWork?.cancel()
            modalProvider?.cancel(session: modal.identity)
        }
        if let quick = activePreviewSession?.quickMode {
            quick.revokeGesture()
            quick.confirmationNonce = nil
            quickModeProvider?.cancel(sessionGeneration: quick.generation)
        }
        pendingWindowActivation?.cancel()
        pendingWindowActivation = nil
        activePreviewSession?.windowAuthority?.cancel()
        activePreviewSession?.windowWork?.cancel()
        if let binding = reviewDragPreparation?.feedbackBinding {
            binding.withdrawHeldFeedback()
            let drag = activePreviewSession?.freeModeMotion?.drag
            let prior = reviewDragFeedbackSource?.snapshot
            if prior?.binding !== binding || prior?.state != .cleared {
                reviewDragFeedbackSource?.record(binding: binding,
                    state: drag == nil ? .inactive : .cleanupUnconfirmed,
                    owner: drag?.owner, frameAuthority: reviewFeedbackFrameAuthority)
            }
        }
        reviewFeedbackFrameAuthority = nil
        reviewDragFeedbackSource?.setFrameReservation(nil)
        reviewDragPreparation?.invalidate()
        reviewDragPreparation = nil
        safetyKernel.endNudgeInput()
        safetyKernel.setFreeModeInputActive(false)
        activePreviewSession?.freeModeMotion?.cancelTimer()
        activePreviewSession?.freeModeMotion?.resetMotion()
        activePreviewSession?.freeModeMotion?.resetScroll()
        activePreviewSession?.freeModeMotion?.autoOffAuthority.invalidate()
        activePreviewSession?.freeModeMotion?.drag?.pending?.validity.invalidate()
        activePreviewSession?.freeModeMotion = nil
        activePreviewSession?.freeModeAutoOffCancellation?.cancel()
        activePreviewSession?.freeModeAutoOffCancellation = nil
        activePreviewSession?.pointerEffectSubmissionValidity?.invalidate()
        if let activePreviewSession { retireGuidanceLocked(activePreviewSession) }
        activePreviewSession = nil
    }
}

private extension KernelInputIntent {
    var isDirectActionPress: Bool {
        if case .directActionPressed = self { return true }
        return false
    }
}

private extension InteractionEvent {
    /// Only normal grid resolution and early Space resolution acquire
    /// guidance. Held nudge, Free Mode and cycles never do.
    var startsAutomaticGuidance: Bool {
        switch self {
        // A direct release resolves a region exactly like Space, so Guided
        // keeps its search-then-confirm grammar; the release never clicks a
        // guided target and its one-shot selection is not kept.
        case .selectionKey, .earlyActionReleased, .directActionReleased: true
        case .cycleAction, .cycleButton, .cycleClickCount,
             .toggleContinuousPreview, .undo, .earlyActionPressed,
             .directActionPressed: false
        }
    }

    var isDirectActionRelease: Bool {
        if case .directActionReleased = self { return true }
        return false
    }
}

// MARK: - Guided selection

private enum GuidanceFramePresentation {
    case frame(OverlayFrame)
    case failed((generation: UInt64?, delivery: PendingRuntimeStatus))
}

extension AppRuntime {
    public var currentSelectionGuidanceMode: SelectionGuidanceMode {
        lock.withLock { selectionGuidanceMode }
    }

    /// Applies a changed preference. Any live selection is cancelled first,
    /// so pending guidance can never survive the change.
    public func setSelectionGuidanceMode(_ mode: SelectionGuidanceMode) {
        applyGuidanceChange {
            guard $0.selectionGuidanceMode != mode else { return false }
            $0.selectionGuidanceMode = mode
            return true
        }
    }

    public var currentGuidedAutomaticMove: Bool {
        lock.withLock { guidedAutomaticMove }
    }

    /// Turns Guided's automatic pointer move on or off. Like a mode change,
    /// it cancels any live selection first.
    public func setGuidedAutomaticMove(_ enabled: Bool) {
        applyGuidanceChange {
            guard $0.guidedAutomaticMove != enabled else { return false }
            $0.guidedAutomaticMove = enabled
            return true
        }
    }

    private func applyGuidanceChange(_ change: (AppRuntime) -> Bool) {
        let transition: (generation: UInt64?, delivery: PendingRuntimeStatus)? =
            lock.withLock {
            guard change(self) else { return nil }
            if pendingWindowActivation != nil {
                clearActivePreviewSessionLocked()
                safetyKernel.forceFailOpen()
                return (nil, prepareStatusDeliveryLocked(.previewReady))
            }
            guard runtimeSnapshot.phase == .previewing,
                  let activePreviewSession else { return nil }
            _ = safetyKernel.endSession(activePreviewSession.token)
            clearActivePreviewSessionLocked()
            safetyKernel.forceFailOpen()
            let generation = releaseOwnedPresentationLocked()
            runtimeSnapshot = RuntimeSnapshot(phase: .ready)
            return (generation, prepareStatusDeliveryLocked(.previewReady))
        }
        // Test seam at the public setter's former unlocked cancellation gap.
        modeChangeTransitionBarrier?()
        if let transition {
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
        }
    }
}

extension AppRuntime {
    fileprivate var selectionGuidanceIsEnabledLocked: Bool {
        guidedTargetProvider != nil && selectionGuidanceMode != .exactGrid
    }

    fileprivate func makeGuidanceQueryLocked(
        _ session: ActivePreviewSession,
        kind: GuidedTargetQueryKind,
        anchor: NormalizedGridPoint,
        region: NormalizedGridRect?
    ) -> GuidedTargetQuery? {
        guard
            guidedTargetProvider != nil,
            session.hasCurrentGridAuthority,
            nextGuidanceAttempt < .max,
            let desktopAnchor = session.geometry.projectedDesktopPoint(at: anchor),
            session.geometry.targetFrame.contains(desktopAnchor)
        else {
            return nil
        }
        var distance = GuidedTargetQuery.automaticEdgeDistance
        if let region,
           let origin = session.geometry.projectedDesktopPoint(
               at: NormalizedGridPoint(x: region.x, y: region.y)
           ),
           let corner = session.geometry.projectedDesktopPoint(
               at: NormalizedGridPoint(
                   x: region.x + region.width,
                   y: region.y + region.height
               )
           )
        {
            let dx = corner.x - origin.x
            let dy = corner.y - origin.y
            let halfDiagonal = (dx * dx + dy * dy).squareRoot() / 2
            if halfDiagonal.isFinite {
                distance = min(
                    GuidedTargetQuery.maximumManualDistance,
                    max(distance, halfDiagonal)
                )
            }
        }
        nextGuidanceAttempt += 1
        return GuidedTargetQuery(
            attempt: nextGuidanceAttempt,
            kind: kind,
            anchor: desktopAnchor,
            displayFrame: session.geometry.targetFrame,
            maximumEdgeDistance: distance,
            maximumTravel: kind == .automatic
                ? GuidedTargetQuery.automaticTravel
                : distance
        )
    }

    /// Drops guidance state and asks the provider to stop, without calling it
    /// under the runtime lock.
    fileprivate func retireGuidanceLocked(_ session: ActivePreviewSession) {
        retireSmartCellLocked(session)
        guard let guidance = session.guidance else { return }
        session.guidance = nil
        guard let provider = guidedTargetProvider else { return }
        let attempt = guidance.attempt
        provider.retireSynchronously(attempt: attempt)
        guidanceCancellationScheduler.enqueue {
            provider.cancel(attempt: attempt)
        }
    }

    fileprivate func guidanceAnnotationLocked(
        _ session: ActivePreviewSession,
        environment: RuntimeEnvironment
    ) -> OverlayGuidanceAnnotation? {
        guard let guidance = session.guidance else { return nil }
        let clickingAvailable = environment.capability.pointerEffects
        let clickKeyName = session.interactionEngine.actionBindings.clickKeyName
        switch guidance.phase {
        case .awaitingTriggerRelease:
            return OverlayGuidanceAnnotation(
                state: .awaitingRelease,
                clickingAvailable: clickingAvailable,
                clickKeyName: clickKeyName
            )
        case .searching:
            return OverlayGuidanceAnnotation(
                state: .searching,
                clickingAvailable: clickingAvailable,
                clickKeyName: clickKeyName
            )
        case .proposed(let proposal), .confirming(let proposal):
            return OverlayGuidanceAnnotation(
                // A visual suggestion is shown as a suggested spot, never as
                // a found button.
                state: proposal.isAdvisory ? .suggested : .proposed,
                proposedPoint: session.geometry.normalizedPoint(
                    for: proposal.target
                ),
                proposedControl: normalizedRect(
                    proposal.controlFrame,
                    in: session.geometry
                ),
                clickingAvailable: clickingAvailable,
                choiceNumber: guidance.choices == nil ? nil : guidance.selectedChoiceIndex + 1,
                choiceCount: guidance.choices?.count,
                clickKeyName: clickKeyName
            )
        case .settled(let state):
            return OverlayGuidanceAnnotation(
                state: state,
                clickingAvailable: clickingAvailable,
                clickKeyName: clickKeyName
            )
        }
    }

    private func normalizedRect(
        _ rect: DesktopRect,
        in geometry: ResolvedOverlayGeometry
    ) -> NormalizedGridRect? {
        guard
            let visible = rect.intersection(geometry.targetFrame),
            let origin = geometry.normalizedPoint(
                for: DesktopPoint(x: visible.x, y: visible.y)
            ),
            let corner = geometry.normalizedPoint(
                for: DesktopPoint(
                    x: visible.maxX.nextDown,
                    y: visible.maxY.nextDown
                )
            ),
            corner.x >= origin.x,
            corner.y >= origin.y
        else {
            return nil
        }
        return NormalizedGridRect(
            x: origin.x,
            y: origin.y,
            width: corner.x - origin.x,
            height: corner.y - origin.y
        )
    }

    /// Publishes the current guidance phase as a new owned frame.
    fileprivate func presentGuidanceFrameLocked(
        _ session: ActivePreviewSession
    ) -> GuidanceFramePresentation? {
        guard let environment else { return nil }
        guard
            let reservation = presentationGenerationAuthority
                .reservePresentation(),
            let frame = GridFrameFactory.makeGridFrame(
                presentationGeneration: reservation.generation,
                environment: environment,
                geometry: session.geometry,
                interaction: session.interactionEngine.snapshot
            )?.annotatingGuidance(guidanceAnnotationLocked(
                session,
                environment: environment
            )),
            presentationGenerationAuthority.claim(
                reservation,
                for: presentationProducer
            )
        else {
            return .failed(preparePreviewFailureLocked(fallback: .noDisplay))
        }
        ownedPresentationReservation = reservation
        session.guidance?.frameGeneration = frame.presentationGeneration
        session.guidance?.armedGeneration = nil
        runtimeSnapshot = RuntimeSnapshot(
            phase: .previewing,
            activePresentationGeneration: frame.presentationGeneration
        )
        return .frame(frame)
    }

    /// Returns the session only if `attempt` still owns its current, owned
    /// presentation; otherwise a late answer is dropped or ends the session.
    fileprivate func currentGuidanceSessionLocked(
        attempt: UInt64
    ) -> (
        session: ActivePreviewSession?,
        transition: (generation: UInt64?, delivery: PendingRuntimeStatus)?
    ) {
        guard
            runtimeSnapshot.phase == .previewing,
            environment != nil,
            let activePreviewSession,
            activePreviewSession.guidance?.attempt == attempt,
            activePreviewSession.freeModeEngine == nil,
            activePreviewSession.pendingPointerEffect == nil,
            activePreviewSession.activeNudgeHold == nil,
            activePreviewSession.hasCurrentGridAuthority,
            let activeGeneration = runtimeSnapshot.activePresentationGeneration
        else {
            return (nil, nil)
        }
        if let transition = preparePresentationOwnershipLossLocked(
            presentationGeneration: activeGeneration
        ) {
            return (nil, transition)
        }
        return (activePreviewSession, nil)
    }

    fileprivate func startGuidanceQuery(_ query: GuidedTargetQuery) {
        guard let provider = guidedTargetProvider else { return }
        provider.propose(query) { [weak self] outcome in
            self?.guidanceQueryCompleted(query, outcome: outcome)
        }
    }

    private func guidanceQueryCompleted(
        _ query: GuidedTargetQuery,
        outcome: GuidedTargetQueryOutcome
    ) {
        let presentation: GuidanceFramePresentation? = lock.withLock {
            let current = currentGuidanceSessionLocked(attempt: query.attempt)
            if let transition = current.transition { return .failed(transition) }
            guard
                let session = current.session,
                var guidance = session.guidance,
                guidance.query == query,
                guidance.phase == .searching
            else {
                return nil
            }
            switch outcome {
            case .proposed(let proposal):
                // Smart's whole-cell proof never accepts a visual suggestion.
                guidance.phase = proposal.attempt == query.attempt
                    && !(proposal.isAdvisory && query.kind == .singleTargetCell)
                    && query.admits(
                        target: proposal.target,
                        controlFrame: proposal.controlFrame
                    )
                    ? .proposed(proposal)
                    : .settled(.noCandidate)
            case .multiple:
                // Only the selected Smart main-cell route may present a set.
                guidance.phase = .settled(.incomplete)
            case .noCandidate: guidance.phase = .settled(.noCandidate)
            case .outsideActiveWindow: guidance.phase = .settled(.outsideActiveWindow)
            case .noSupportedButtons: guidance.phase = .settled(.noSupportedButtons)
            case .buttonTooFar: guidance.phase = .settled(.buttonTooFar)
            case .ambiguous: guidance.phase = .settled(.ambiguous)
            case .incomplete: guidance.phase = .settled(.incomplete)
            case .unavailable: guidance.phase = .settled(.unavailable)
            }
            session.guidance = guidance
            return presentGuidanceFrameLocked(session)
        }
        deliverGuidancePresentation(presentation)
    }

    private func deliverGuidancePresentation(
        _ presentation: GuidanceFramePresentation?
    ) {
        switch presentation {
        case .frame(let frame):
            overlayPresenter.present(frame) { [weak self] outcome in
                self?.presentationCompleted(outcome)
            }
        case .failed(let transition):
            if let generation = transition.generation {
                overlayPresenter.hide(generation: generation)
            }
            publishStatus(transition.delivery)
        case nil:
            break
        }
    }

    /// Records a new Space press only while the exact frame offering a
    /// choice is visibly presented. Any other press clears the arm.
    fileprivate func armGuidedConfirmationLocked(
        _ session: ActivePreviewSession, admission: EarlyActionAdmission,
        direct: DirectActionPress?
    ) {
        guard var guidance = session.guidance else { return }
        guidance.armedGeneration = nil
        guidance.armedGestureRevision = nil
        guidance.armedDirectPress = nil
        if
            let environment,
            environment.capability.pointerEffects,
            let generation = guidance.frameGeneration,
            runtimeSnapshot.activePresentationGeneration == generation,
            runtimeSnapshot.visiblyPresentedGeneration == generation,
            session.pendingPointerEffect == nil,
            session.resolvedTriggerReleased,
            !guidance.gestureRevisionExhausted
        {
            switch guidance.phase {
            case .proposed, .settled:
                guidance.armedGeneration = generation
                guidance.armedGestureRevision = admission.gestureRevision
                guidance.armedDirectPress = direct
            case .awaitingTriggerRelease, .searching, .confirming:
                break
            }
        }
        session.guidance = guidance
    }

    /// Handles a Space release while guided. Returns true whenever guidance
    /// owns the session, so the release can never reach the grid path.
    fileprivate func releaseGuidedConfirmation(
        admission: EarlyActionAdmission,
        direct: DirectActionPress?
    ) -> Bool {
        enum Work {
            case none
            case confirm(GuidedTargetQuery, GuidedTargetProposal, PointerSelection?)
            case submit(PointerEffectRequest)
            case transition((generation: UInt64?, delivery: PendingRuntimeStatus))
        }
        let work: Work? = lock.withLock {
            guard
                runtimeSnapshot.phase == .previewing,
                let activePreviewSession,
                var guidance = activePreviewSession.guidance,
                activePreviewSession.token == admission.session,
                guidance.attempt == admission.guidedAttempt
            else {
                return nil
            }
            guard guidance.frameGeneration == admission.eligibleGeneration,
                  guidance.gestureRevision == admission.gestureRevision,
                  guidance.armedGestureRevision == admission.gestureRevision,
                  // Only the same press kind and identity that armed it.
                  guidance.armedDirectPress == direct
            else { return Work.none }
            let armed = guidance.armedGeneration
            guidance.armedGeneration = nil
            guidance.armedGestureRevision = nil
            guidance.armedDirectPress = nil
            activePreviewSession.guidance = guidance
            guard
                let armed,
                armed == guidance.frameGeneration,
                runtimeSnapshot.activePresentationGeneration == armed,
                runtimeSnapshot.visiblyPresentedGeneration == armed,
                activePreviewSession.pendingPointerEffect == nil
            else {
                return Work.none
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: armed
            ) {
                return .transition(transition)
            }
            // A target may be resolved even when the selected action is
            // unsupported. Refuse that confirmation without consuming the
            // proposal; a fresh explicit click can still use its proof.
            guard InteractionEngine.plannedPointerAction(
                for: direct?.selection ?? activePreviewSession.interactionEngine.snapshot.pointerSelection,
                explicit: direct != nil,
                allowSelectedAuxiliaryClicks: !activePreviewSession.interactionEngine.actionBindings.isLegacyClickLayout
            ) != nil else { return Work.none }
            switch guidance.phase {
            case .proposed(let proposal):
                guidance.phase = .confirming(proposal)
                activePreviewSession.guidance = guidance
                return .confirm(guidance.query, proposal, direct?.selection)
            case .settled:
                // Explicit exact-grid choice after a fresh Space.
                guard let request = makePointerEffectRequestIfReady(
                    presentationGeneration: armed,
                    guidedConfirmation: true,
                    explicitSelection: direct?.selection,
                    guidedCommittedAt: admission.routedAt
                ) else {
                    return Work.none
                }
                return .submit(request)
            case .awaitingTriggerRelease, .searching, .confirming:
                return Work.none
            }
        }
        switch work {
        case nil:
            return false
        case .none?:
            return true
        case .confirm(let query, let proposal, let explicitSelection)?:
            guard let provider = guidedTargetProvider else { return true }
            // Provider confirmation only revalidates the target; the press's
            // selection is applied afterwards by the same request checks.
            // A123. This release commits the click: bound before the check.
            let committedAt = admission.routedAt
            provider.confirm(proposal) { [weak self] outcome in
                self?.guidanceConfirmationCompleted(
                    query,
                    proposal: proposal,
                    explicitSelection: explicitSelection,
                    committedAt: committedAt,
                    outcome: outcome
                )
            }
            return true
        case .submit(let request)?:
            submitPointerEffect(request)
            return true
        case .transition(let transition)?:
            deliverGuidancePresentation(.failed(transition))
            return true
        }
    }

    private func guidanceConfirmationCompleted(
        _ query: GuidedTargetQuery,
        proposal: GuidedTargetProposal,
        explicitSelection: PointerSelection? = nil,
        committedAt: UInt64?,
        outcome: GuidedTargetConfirmationOutcome
    ) {
        var request: PointerEffectRequest?
        let presentation: GuidanceFramePresentation? = lock.withLock {
            let current = currentGuidanceSessionLocked(attempt: query.attempt)
            if let transition = current.transition { return .failed(transition) }
            guard
                let session = current.session,
                var guidance = session.guidance,
                guidance.query == query,
                guidance.phase == .confirming(proposal),
                let generation = guidance.frameGeneration,
                runtimeSnapshot.activePresentationGeneration == generation,
                runtimeSnapshot.visiblyPresentedGeneration == generation
            else {
                return nil
            }
            switch outcome {
            case .confirmed(let confirmed):
                if confirmed.target == proposal.target,
                   query.admits(
                       target: confirmed.target,
                       controlFrame: proposal.controlFrame
                   ),
                   let made = makePointerEffectRequestIfReady(
                       presentationGeneration: generation,
                       guidedConfirmation: true,
                       guidedTarget: confirmed.target,
                       guidedSubmissionCheck: confirmed.submissionCheck,
                       guidedSubmissionProbe: confirmed.submissionProbe,
                       explicitSelection: explicitSelection,
                       guidedCommittedAt: committedAt
                   )
                {
                    request = made
                    return nil
                }
                guidance.phase = .settled(.changed)
            case .changed:
                guidance.phase = .settled(.changed)
            case .expired:
                guidance.phase = .settled(.expired)
            case .unavailable:
                guidance.phase = .settled(.unavailable)
            }
            session.guidance = guidance
            if query.kind == .singleTargetCell { return fallbackSmartGuidanceLocked(session) }
            return presentGuidanceFrameLocked(session)
        }
        if let request {
            submitPointerEffect(request)
            return
        }
        deliverGuidancePresentation(presentation)
    }

    /// C: query around the current selection. It never confirms or clicks,
    /// and works even when automatic guidance is off.
    /// A123. `committedAt` is the assist key's routing revision: where no
    /// guidance search can be made, the key resolves the selected cell and
    /// commits its click.
    fileprivate func requestManualGuidance(session token: ProvisionalSessionToken, committedAt: UInt64?) {
        var query: GuidedTargetQuery?
        let presentation: GuidanceFramePresentation? = lock.withLock {
            guard
                guidedTargetProvider != nil,
                runtimeSnapshot.phase == .previewing,
                let activePreviewSession,
                activePreviewSession.token == token,
                activePreviewSession.hasCurrentGridAuthority,
                activePreviewSession.freeModeEngine == nil,
                activePreviewSession.pendingPointerEffect == nil,
                activePreviewSession.activeNudgeHold == nil,
                activePreviewSession.interactionEngine.snapshot.nudge == nil,
                !activePreviewSession.interactionEngine.snapshot.isContinuousPreview,
                let activeGeneration = runtimeSnapshot.activePresentationGeneration
            else {
                return nil
            }
            if let transition = preparePresentationOwnershipLossLocked(
                presentationGeneration: activeGeneration
            ) {
                return .failed(transition)
            }
            if activePreviewSession.guidance?.query.kind == .singleTargetCell {
                return fallbackSmartGuidanceLocked(activePreviewSession)
            }
            retireSmartCellLocked(activePreviewSession)
            if let guidance = activePreviewSession.guidance {
                switch guidance.phase {
                case .proposed, .settled:
                    break
                case .awaitingTriggerRelease, .searching, .confirming:
                    return nil
                }
                guard nextGuidanceAttempt < .max else { return nil }
                retireGuidanceLocked(activePreviewSession)
                nextGuidanceAttempt += 1
                let old = guidance.query
                let retry = GuidedTargetQuery(
                    attempt: nextGuidanceAttempt,
                    kind: old.kind,
                    anchor: old.anchor,
                    displayFrame: old.displayFrame,
                    maximumEdgeDistance: old.maximumEdgeDistance,
                    maximumTravel: old.maximumTravel
                )
                activePreviewSession.guidance = RuntimeGuidance(
                    query: retry,
                    phase: .searching
                )
                query = retry
                return presentGuidanceFrameLocked(activePreviewSession)
            }
            let snapshot = activePreviewSession.interactionEngine.snapshot
            switch snapshot.stage {
            case .fullGrid:
                return nil
            case .resolved:
                // Exact-grid mode with a resolved target that has not clicked.
                guard
                    let target = activePreviewSession.resolvedTarget,
                    let made = makeGuidanceQueryLocked(
                        activePreviewSession,
                        kind: .manual,
                        anchor: target.target,
                        region: nil
                    )
                else {
                    return nil
                }
                let released = activePreviewSession.resolvedTriggerReleased
                activePreviewSession.guidance = RuntimeGuidance(
                    query: made,
                    phase: released ? .searching : .awaitingTriggerRelease
                )
                if released { query = made }
                return presentGuidanceFrameLocked(activePreviewSession)
            case .rowSelected, .cellSelected:
                guard let region = snapshot.selectedRegion else { return nil }
                // Resolve at the region center through the same early-action
                // grammar Space uses, then search around the whole region.
                let engine = activePreviewSession.interactionEngine
                guard engine.handle(.earlyActionPressed).accepted else {
                    return nil
                }
                let decision = engine.handle(.earlyActionReleased)
                guard decision.presentationChanged else { return nil }
                activePreviewSession.pendingNudgeHold = nil
                activePreviewSession.resolvedTarget = decision.resolvedTarget
                activePreviewSession.resolvedPointerIntent =
                    decision.pointerActionIntent
                // A guided proposal is clicked only by its own confirmation,
                // with its own routing revision. Without a search (below),
                // this key commits the resolved cell's click.
                activePreviewSession.resolvedTriggerRelease =
                    decision.resolvedTarget != nil ? RuntimeTriggerRelease(routedAt: committedAt) : nil
                if
                    let target = decision.resolvedTarget,
                    let made = makeGuidanceQueryLocked(
                        activePreviewSession,
                        kind: .manual,
                        anchor: target.target,
                        region: region
                    )
                {
                    activePreviewSession.guidance = RuntimeGuidance(
                        query: made,
                        phase: .searching
                    )
                    query = made
                    return presentGuidanceFrameLocked(activePreviewSession)
                }
                // No guidance query is available: keep the resolved grid.
                guard let environment else { return nil }
                guard
                    let reservation = presentationGenerationAuthority
                        .reservePresentation(),
                    let frame = GridFrameFactory.makeGridFrame(
                        presentationGeneration: reservation.generation,
                        environment: environment,
                        geometry: activePreviewSession.geometry,
                        interaction: decision.snapshot
                    )?.annotatingTargetRelease(intent: decision.pointerActionIntent, released: true),
                    presentationGenerationAuthority.claim(
                        reservation,
                        for: presentationProducer
                    )
                else {
                    return .failed(preparePreviewFailureLocked(fallback: .noDisplay))
                }
                ownedPresentationReservation = reservation
                runtimeSnapshot = RuntimeSnapshot(
                    phase: .previewing,
                    activePresentationGeneration: frame.presentationGeneration
                )
                return .frame(frame)
            }
        }
        if case .failed = presentation { query = nil }
        deliverGuidancePresentation(presentation)
        if let query { startGuidanceQuery(query) }
    }
}


// MARK: - Smart Guided complete-cell acceleration

extension AppRuntime {
    private func hasPendingSmartMoveAuthorityLocked(_ session: ActivePreviewSession) -> Bool {
        if let request = session.pendingPointerEffect,
           case .continueGuidedSelection = request.completionPolicy { return true }
        guard let guidance = session.guidance, guidance.query.kind == .singleTargetCell else { return false }
        if guidance.automaticMoveRelease != nil { return true }
        if case .confirming = guidance.phase { return true }
        return false
    }

    private func retireSmartCellLocked(_ session: ActivePreviewSession) {
        guard let cell = session.smartCell else { return }
        session.smartCell = nil
        if let provider = guidedTargetProvider {
            provider.retireSynchronously(attempt: cell.query.attempt)
            guidanceCancellationScheduler.enqueue { provider.cancel(attempt: cell.query.attempt) }
        }
    }

    private func makeSmartCellQueryLocked(_ session: ActivePreviewSession,
                                         region: NormalizedGridRect) -> GuidedTargetQuery? {
        guard guidedTargetProvider != nil, nextGuidanceAttempt < .max,
              session.hasCurrentGridAuthority, session.freeModeEngine == nil,
              session.pendingPointerEffect == nil, session.activeNudgeHold == nil,
              session.pendingNudgeHold == nil else { return nil }
        let frame = session.geometry.targetFrame
        let cell = DesktopRect(x: frame.x + region.x * frame.width,
                               y: frame.y + region.y * frame.height,
                               width: region.width * frame.width, height: region.height * frame.height)
        guard cell.isFiniteAndPositive, cell.intersection(frame) == cell else { return nil }
        nextGuidanceAttempt += 1
        return GuidedTargetQuery(attempt: nextGuidanceAttempt, kind: .singleTargetCell,
            anchor: .init(x: cell.x + cell.width / 2, y: cell.y + cell.height / 2),
            displayFrame: frame, maximumEdgeDistance: 0,
            maximumTravel: hypot(cell.width, cell.height), selectedCell: cell)
    }

    private func releaseSmartCell(_ key: String, witness: GuidedMoveRelease?, committedAt: UInt64?) -> Bool {
        var query: GuidedTargetQuery?
        let handled = lock.withLock {
            guard let session = activePreviewSession, var cell = session.smartCell,
                  cell.triggerKey == key else { return false }
            guard runtimeSnapshot.phase == .previewing, selectionGuidanceMode == .guided,
                  let witness, witness.session == session.token, cell.release == nil,
                  cell.generation == runtimeSnapshot.activePresentationGeneration,
                  session.interactionEngine.snapshot.stage == .cellSelected else {
                retireSmartCellLocked(session); return true
            }
            cell.release = witness; cell.releaseRoutedAt = committedAt
            session.smartCell = cell; query = cell.query
            return true
        }
        if let query {
            guidedTargetProvider?.propose(query) { [weak self] outcome in
                self?.smartCellCompleted(query, outcome: outcome)
            }
        }
        return handled
    }

    private func smartCellCompleted(_ query: GuidedTargetQuery, outcome: GuidedTargetQueryOutcome) {
        let presentation: GuidanceFramePresentation? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing, selectionGuidanceMode == .guided,
                  let session = activePreviewSession, let cell = session.smartCell,
                  cell.query == query, let release = cell.release, release.session == session.token,
                  cell.generation == runtimeSnapshot.activePresentationGeneration,
                  session.hasCurrentGridAuthority, session.freeModeEngine == nil,
                  session.pendingPointerEffect == nil, session.activeNudgeHold == nil,
                  session.interactionEngine.snapshot.stage == .cellSelected,
                  let generation = cell.generation else { return nil }
            if let transition = preparePresentationOwnershipLossLocked(presentationGeneration: generation) {
                return .failed(transition)
            }
            let proposal: GuidedTargetProposal
            let choices: [GuidedTargetProposal]?
            switch outcome {
            case .proposed(let single):
                proposal = single; choices = nil
            case .multiple(let ordered) where ordered.count > 1:
                proposal = ordered[0]; choices = ordered
            default:
                retireSmartCellLocked(session); return nil
            }
            guard (choices ?? [proposal]).allSatisfy({ choice in
                choice.attempt == query.attempt && !choice.isAdvisory &&
                query.admits(target: choice.target, controlFrame: choice.controlFrame)
            }),
            choices == nil || Set(choices!.compactMap(\.nativeToken)).count == choices!.count
            else { retireSmartCellLocked(session); return nil }
            // Promote only a successful proof. The normal subgrid stays live
            // throughout discovery; early action preserves Undo to that cell.
            let engine = session.interactionEngine
            guard engine.handle(.earlyActionPressed).accepted else {
                retireSmartCellLocked(session); return nil
            }
            let decision = engine.handle(.earlyActionReleased)
            guard let intent = decision.pointerActionIntent else {
                return .failed(preparePreviewFailureLocked(fallback: .noDisplay))
            }
            session.smartCell = nil
            session.resolvedTarget = decision.resolvedTarget
            session.resolvedPointerIntent = intent
            session.resolvedTriggerRelease = RuntimeTriggerRelease(routedAt: cell.releaseRoutedAt)
            session.guidance = RuntimeGuidance(query: query, phase: .proposed(proposal),
                choices: choices,
                automaticMoveRelease: choices == nil && guidedAutomaticMove
                    && environment?.capability.pointerEffects == true ? release : nil)
            return presentGuidanceFrameLocked(session)
        }
        deliverGuidancePresentation(presentation)
    }

    private func cycleGuidedCandidate(reverse: Bool, session token: ProvisionalSessionToken?) {
        var displacedOwnership: OverlayPresentationGenerationAuthority.DeferredOwnershipLoss?
        let presentation: GuidanceFramePresentation? = lock.withLock {
            guard runtimeSnapshot.phase == .previewing,
                  let session = activePreviewSession, session.token == token,
                  selectionGuidanceMode == .guided,
                  var guidance = session.guidance,
                  guidance.query.kind == .singleTargetCell,
                  case .proposed = guidance.phase,
                  let choices = guidance.choices, choices.count > 1,
                  guidance.automaticMoveRelease == nil,
                  session.pendingPointerEffect == nil,
                  let generation = guidance.frameGeneration,
                  runtimeSnapshot.activePresentationGeneration == generation,
                  runtimeSnapshot.visiblyPresentedGeneration == generation
            else { return nil }
            guard session.hasCurrentGridAuthority else {
                return .failed(preparePreviewFailureLocked(fallback: .noDisplay))
            }
            guard let owned = ownedPresentationReservation,
                  owned.generation == generation,
                  presentationGenerationAuthority.isCurrent(owned, for: presentationProducer)
            else {
                return preparePresentationOwnershipLossLocked(
                    presentationGeneration: generation).map { .failed($0) }
            }
#if DEBUG
            guidanceCycleBeforeClaimForTesting?()
#endif
            guidance.revokeGesture()
            guidance.selectedChoiceIndex = reverse
                ? (guidance.selectedChoiceIndex + choices.count - 1) % choices.count
                : (guidance.selectedChoiceIndex + 1) % choices.count
            guidance.phase = .proposed(choices[guidance.selectedChoiceIndex])
            session.guidance = guidance
            guard let environment,
                  let next = presentationGenerationAuthority.reservePresentation(),
                  let frame = GridFrameFactory.makeGridFrame(
                    presentationGeneration: next.generation,
                    environment: environment,
                    geometry: session.geometry,
                    interaction: session.interactionEngine.snapshot
                  )?.annotatingGuidance(guidanceAnnotationLocked(session, environment: environment))
            else { return .failed(preparePreviewFailureLocked(fallback: .noDisplay)) }
            guard let replacement = presentationGenerationAuthority.claimDeferringOwnershipLoss(
                next, for: presentationProducer, replacing: owned
            ) else {
                if let transition = preparePresentationOwnershipLossLocked(
                    presentationGeneration: generation
                ) { return .failed(transition) }
                return .failed(preparePreviewFailureLocked(fallback: .noDisplay))
            }
            displacedOwnership = replacement
            ownedPresentationReservation = next
            session.guidance?.frameGeneration = frame.presentationGeneration
            session.guidance?.armedGeneration = nil
            runtimeSnapshot = RuntimeSnapshot(
                phase: .previewing,
                activePresentationGeneration: frame.presentationGeneration
            )
            return .frame(frame)
        }
        displacedOwnership?.deliver()
        deliverGuidancePresentation(presentation)
    }

    private func startSmartMoveIfReady(generation: UInt64) {
        let work: (GuidedTargetQuery, GuidedTargetProposal, GuidedMoveRelease)? = lock.withLock {
            guard let session = activePreviewSession, var guidance = session.guidance,
                  guidance.query.kind == .singleTargetCell,
                  case .proposed(let proposal) = guidance.phase, !proposal.isAdvisory,
                  let release = guidance.automaticMoveRelease,
                  guidance.frameGeneration == generation,
                  runtimeSnapshot.visiblyPresentedGeneration == generation,
                  session.pendingPointerEffect == nil else { return nil }
            guidance.automaticMoveRelease = nil
            guidance.revokeGesture()
            guidance.phase = .confirming(proposal)
            session.guidance = guidance
            return (guidance.query, proposal, release)
        }
        guard let (query, proposal, release) = work else { return }
        guidedTargetProvider?.confirm(proposal) { [weak self] outcome in
            self?.smartMoveConfirmed(query, proposal: proposal, release: release, outcome: outcome)
        }
    }

    private func smartMoveConfirmed(_ query: GuidedTargetQuery, proposal: GuidedTargetProposal,
                                    release: GuidedMoveRelease, outcome: GuidedTargetConfirmationOutcome) {
        var request: PointerEffectRequest?
        let presentation: GuidanceFramePresentation? = lock.withLock {
            let current = currentGuidanceSessionLocked(attempt: query.attempt)
            if let transition = current.transition { return .failed(transition) }
            guard let session = current.session, let guidance = session.guidance,
                  guidance.query == query, guidance.phase == .confirming(proposal),
                  let environment, environment.capability.pointerEffects,
                  selectionGuidanceMode == .guided, guidedAutomaticMove,
                  session.token == release.session,
                  session.freeModeEngine == nil, session.freeModeMotion == nil,
                  session.activeNudgeHold == nil, session.pendingNudgeHold == nil,
                  dragEffectInFlight == nil, motionEffectInFlight == nil,
                  session.interactionEngine.snapshot.nudge == nil,
                  !session.interactionEngine.snapshot.isContinuousPreview,
                  let generation = guidance.frameGeneration,
                  runtimeSnapshot.activePresentationGeneration == generation,
                  runtimeSnapshot.visiblyPresentedGeneration == generation else { return nil }
            guard case .confirmed(let confirmed) = outcome,
                  confirmed.target == proposal.target,
                  query.admits(target: confirmed.target, controlFrame: proposal.controlFrame),
                  nextPointerRequestGeneration < .max else { return fallbackSmartGuidanceLocked(session) }
            nextPointerRequestGeneration += 1
            let made = PointerEffectRequest(
                effectID: "smart/\(nextPointerRequestGeneration)/\(nextPointerEffectID())",
                session: session.token,
                generations: .init(configuration: environment.configurationGeneration,
                    display: environment.displaySnapshot.generation,
                    desktopContext: environment.displaySnapshot.desktopContextGeneration,
                    capability: environment.capability.generation, presentation: generation,
                    request: nextPointerRequestGeneration),
                plan: .moveOnly(target: confirmed.target), completionPolicy: .continueGuidedSelection(release),
                // A123. The cell key's release committed this move.
                routedAt: session.resolvedTriggerRelease?.routedAt)
            session.pendingPointerEffect = made
            session.pointerEffectSubmissionValidity = PointerEffectSubmissionValidity(
                guidedSubmissionCheck: confirmed.submissionCheck,
                guidedSubmissionProbe: confirmed.submissionProbe, windowAuthority: session.windowAuthority)
            request = made
            return nil
        }
        if let request { submitPointerEffect(request) }
        deliverGuidancePresentation(presentation)
    }

    private func completeSmartMove(_ acknowledgement: PointerEffectAcknowledgement) -> Bool {
        var ended: ProvisionalSessionToken?
        let handled = lock.withLock {
            guard let session = activePreviewSession, let request = session.pendingPointerEffect,
                  case .continueGuidedSelection = request.completionPolicy,
                  request.effectID == acknowledgement.effectID,
                  request.session.id == acknowledgement.sessionID,
                  request.session.safetyEpoch == acknowledgement.safetyEpoch,
                  request.generations == acknowledgement.generations else { return false }
            session.pendingPointerEffect = nil
            session.pointerEffectSubmissionValidity?.invalidate()
            session.pointerEffectSubmissionValidity = nil
            guard acknowledgement.outcome == .committed, acknowledgement.certainty == .effectCompleted,
                  let environment, var guidance = session.guidance,
                  guidance.query.kind == .singleTargetCell, case .confirming(let proposal) = guidance.phase,
                  request.generations.configuration == environment.configurationGeneration,
                  request.generations.display == environment.displaySnapshot.generation,
                  request.generations.desktopContext == environment.displaySnapshot.desktopContextGeneration,
                  request.generations.capability == environment.capability.generation,
                  request.generations.presentation == runtimeSnapshot.activePresentationGeneration,
                  runtimeSnapshot.visiblyPresentedGeneration == request.generations.presentation,
                  session.hasCurrentGridAuthority else { ended = session.token; return true }
            guidance.phase = .proposed(proposal)
            guidance.revokeGesture()
            session.guidance = guidance
            return true
        }
        if let ended { cancelPreview(session: ended, releaseUnconfirmed: acknowledgement.outcome == .cleanupUncertain) }
        return handled
    }

    private func fallbackSmartGuidanceLocked(_ session: ActivePreviewSession) -> GuidanceFramePresentation? {
        retireGuidanceLocked(session)
        _ = session.interactionEngine.handle(.undo)
        session.resolvedTarget = nil
        session.resolvedPointerIntent = nil
        session.resolvedTriggerRelease = nil
        return presentGuidanceFrameLocked(session)
    }
}

// Dedicated drag uses the existing session, drag owner, posting ledger and
// bounded Free motion sampler. Only navigation and physical gesture state live here.
private extension AppRuntime {
    func dedicatedFrameLocked(_ session: ActivePreviewSession) -> OverlayFrame? {
        guard let environment, let drag = session.dedicatedDrag,
              let current = ownedPresentationReservation,
              session.hasCurrentGridAuthority,
              presentationGenerationAuthority.isCurrent(current, for: presentationProducer),
              let reservation = presentationGenerationAuthority.reservePresentation(),
              let frame = GridFrameFactory.makeGridFrame(
                presentationGeneration: reservation.generation, environment: environment,
                geometry: session.geometry, interaction: session.interactionEngine.snapshot,
                freeMode: drag.isFree ? session.freeModeEngine?.snapshot : nil),
              presentationGenerationAuthority.claim(reservation, for: presentationProducer, replacing: current)
        else { return nil }
        ownedPresentationReservation = reservation
        session.freeModeMotion?.presentationPending = false
        runtimeSnapshot = RuntimeSnapshot(phase: .previewing, activePresentationGeneration: reservation.generation)
        return frame.annotatingDedicatedDrag(drag.status)
    }

    func handleDedicatedDragInput(_ decision: KernelInputDecision, admission: EarlyActionAdmission,
                                  modified: Bool) -> Bool {
        // The pointer provider can perform native reads, so never call it under the runtime lock.
        let freeProvider = lock.withLock { () -> (@Sendable () throws -> DesktopPoint?)? in
            guard case .dedicatedDragPressed = decision.intent,
                  activePreviewSession?.dedicatedDrag == nil,
                  activePreviewSession?.freeModeEngine != nil else { return nil }
            return activePreviewSession?.freeModeMotion?.configuration.pointerLocation
        }
        let freeSource = try? freeProvider?()
        var handled = false
        var cancel: ProvisionalSessionToken?
        var cancellation: (generation: UInt64?, delivery: PendingRuntimeStatus)?
        let frame: OverlayFrame? = lock.withLock {
            guard let session = activePreviewSession, session.token == decision.session,
                  runtimeSnapshot.phase == .previewing else { return nil }
            if case .cancel = decision.intent { return nil }
            let pressed: DedicatedDragPress?
            if case .dedicatedDragPressed(let press) = decision.intent { pressed = press }
            else { pressed = nil }
            guard session.dedicatedDrag != nil || pressed != nil else { return nil }
            handled = true
            guard !modified, session.hasCurrentGridAuthority else { cancel = session.token; return nil }
            let currentGeneration = runtimeSnapshot.activePresentationGeneration
            let visible = currentGeneration != nil && currentGeneration == runtimeSnapshot.visiblyPresentedGeneration
            if let press = pressed {
                // A56. A new press of the Hold key while its earlier press
                // still holds the drag proves that release was hidden: stop.
                if let state = session.dedicatedDrag, state.control.gesture == .hold,
                   let held = state.holdOrigin, held != press {
                    cancel = session.token; return nil
                }
                guard session.dedicatedPhysicalOrigin == press,
                      admission.dragGeneration == currentGeneration, visible,
                      session.pendingPointerEffect == nil, dragEffectInFlight == nil,
                      motionEffectInFlight == nil, motionProviderInFlight == nil,
                      session.freeModeMotion?.sampling == nil else { return nil }
                if session.dedicatedDrag == nil {
                    guard environment?.capability.pointerEffects == true,
                          (safetyKernel as? any RuntimePointerDragControlling)?.supportsRuntimeDrag == true,
                          session.freeModeMotion?.drag == nil,
                          session.activeNudgeHold == nil,
                          let kernel = safetyKernel as? any RuntimeDedicatedDragControlling,
                          kernel.prepareDedicatedDrag(press) else { return nil }
                    let state = RuntimeDedicatedDrag(control: press.control)
                    state.isFree = session.freeModeEngine != nil
                    if state.isFree {
                        guard let point = freeSource ?? nil, session.geometry.targetFrame.contains(point) else {
                            cancel = session.token; return nil
                        }
                        state.target = point
                        state.phase = .sourceReady
                    } else if session.guidance == nil, session.resolvedTriggerReleased,
                              let target = session.resolvedTarget,
                              let point = session.geometry.projectedDesktopPoint(at: target.target) {
                        state.target = point
                        state.phase = .sourceReady
                    } else {
                        session.interactionEngine.resetDedicatedDragTarget()
                        session.resolvedTarget = nil
                        session.resolvedTriggerRelease = nil
                    }
                    retireGuidanceLocked(session)
                    session.resolvedPointerIntent = nil
                    session.directActionOrigin = nil
                    session.configuredConfirmationHeld = false
                    session.pendingNudgeHold = nil
                    safetyKernel.endNudgeInput()
                    session.dedicatedDrag = state
                    // The ordinary Free inactivity deadline must not silently
                    // drop a latched button. The kernel heartbeat remains live.
                    session.freeModeAutoOffCancellation?.cancel()
                    session.freeModeAutoOffCancellation = nil
                    session.freeModeAutoOffDeadline = nil
                    session.freeModeAutoOffTimer = nil
                    session.freeModeAutoOffEngine = nil
                    if session.freeModeMotion == nil {
                        let configured = environment?.freeModeConfiguration?.configuration ?? freeModeMotionConfiguration
                        let fallback = RuntimeFreeModeMotionConfiguration(
                            policy: FreeModeMotionPolicy(baseLogicalUnitsPerSecond: 900,
                                easeInMilliseconds: 0, slowMultiplier: 0.25, maximumElapsedSeconds: 0.05)!,
                            tickNanoseconds: 16_000_000, pointerLocation: nil, schedule: nil)!
                        session.freeModeMotion = RuntimeFreeModeMotion(configuration: configured ?? fallback, autoOffDeadline: nil)
                    }
                    session.freeModeMotion?.cancelTimer()
                    session.freeModeMotion?.resetMotion()
                    session.freeModeMotion?.autoOffAuthority.renew(deadline: nil)
                    // A106. The kernel dropped every scroll origin as it
                    // admitted the drag, and a line queued before the drag
                    // key can no longer pass its final claim (A104). Retire
                    // the queue with them. The engine takes the kernel's
                    // keys at the first Held frame (`completeDedicatedDrag`).
                    session.freeModeMotion?.pendingLineScrolls.removeAll()
                }
                guard let state = session.dedicatedDrag else { return nil }
                let purpose: RuntimeDedicatedDrag.GesturePurpose
                switch state.phase {
                case .choosingSource: purpose = .enter
                case .sourceReady: purpose = .pickup
                case .held:
                    guard state.control.gesture == .toggle else { return nil }
                    purpose = .drop
                case .movingSource, .pickingUp, .movingDestination, .dropping: return nil
                }
                session.freeModeMotion?.cancelTimer()
                state.gesture = .init(press: press, purpose: purpose, generation: currentGeneration!)
                if purpose == .pickup, state.control.gesture == .hold {
                    state.holdOrigin = press
                    guard beginDedicatedPickupLocked(session, press: press) else { cancel = session.token; return nil }
                    state.gesture = nil
                    return dedicatedFrameLocked(session)
                }
                // First choosing-source press only reveals the exact grid.
                if purpose == .enter { return dedicatedFrameLocked(session) }
                return nil
            }
            guard let state = session.dedicatedDrag else { return nil }
            switch decision.intent {
            case .dedicatedDragReleased(let press):
                if state.holdOrigin == press {
                    state.holdOrigin = nil
                    state.releaseRequested = true
                    session.freeModeMotion?.drag?.releaseRequested = true
                    if state.phase == .movingSource || state.phase == .pickingUp {
                        cancellation = preparePreviewCancellationLocked(session: session.token)
                        return nil
                    }
                    // A primer ACK leaves no move pending while the exact
                    // destination waits for its frame. Release wins there too.
                    if state.phase == .held || (state.phase == .movingDestination
                        && session.pendingPointerEffect == nil && dragEffectInFlight == nil
                        && session.freeModeMotion?.drag?.pending == nil) {
                        state.phase = .dropping
                        return dedicatedFrameLocked(session)
                    }
                    return nil // Begin/move acknowledgement settles before up.
                }
                guard let gesture = state.gesture, gesture.press == press else { return nil }
                state.gesture = nil
                if gesture.purpose == .enter { return nil }
                // A119. A Free source is where the pointer was at this tap's
                // down, and nothing shows it. A tap that cannot pick up there
                // leaves no source for a later tap to reuse: the drag ends
                // here, before any output.
                let freePickup = gesture.purpose == .pickup && state.isFree
                guard visible, gesture.generation == currentGeneration,
                      session.pendingPointerEffect == nil, dragEffectInFlight == nil else {
                    if freePickup { cancel = session.token }
                    return nil
                }
                switch gesture.purpose {
                case .enter: return nil
                case .pickup:
                    guard state.phase == .sourceReady, beginDedicatedPickupLocked(session, press: press) else {
                        if freePickup { cancel = session.token }
                        return nil
                    }
                case .drop:
                    guard state.phase == .held else { return nil }
                    // An acknowledged partial row or cell drops at its visible
                    // center; root, exact and Free drop at the carried pointer.
                    if !state.isFree, session.resolvedTarget == nil,
                       let region = session.interactionEngine.snapshot.selectedRegion,
                       let point = session.geometry.projectedDesktopPoint(at: NormalizedGridPoint(
                           x: region.x + region.width / 2, y: region.y + region.height / 2)) {
                        state.target = point
                        state.dropAtTarget = true
                        state.phase = .movingDestination
                    } else {
                        state.releaseRequested = true
                        state.phase = .dropping
                    }
                }
                return dedicatedFrameLocked(session)
            case .selectionKey(let key):
                guard !state.isFree, state.gesture == nil,
                      state.phase == .choosingSource || state.phase == .sourceReady || state.phase == .held,
                      session.freeModeMotion?.drag?.pending == nil else { return nil }
                let result = session.interactionEngine.handle(.selectionKey(key))
                guard result.presentationChanged else { return nil }
                session.resolvedTarget = result.resolvedTarget
                session.resolvedTriggerRelease = nil
                state.target = nil
                if state.phase == .sourceReady { state.phase = .choosingSource }
                return dedicatedFrameLocked(session)
            case .selectionKeyRelease(let key):
                guard !state.isFree, state.gesture == nil,
                      state.phase == .choosingSource || state.phase == .held,
                      let target = session.resolvedTarget, target.triggerKey == key,
                      let point = session.geometry.projectedDesktopPoint(at: target.target) else { return nil }
                session.resolvedTriggerRelease = RuntimeTriggerRelease(routedAt: decision.routedAt)
                state.target = point
                state.phase = state.phase == .held ? .movingDestination : .sourceReady
                return dedicatedFrameLocked(session)
            case .undo:
                guard !state.isFree, state.gesture == nil,
                      state.phase == .choosingSource || state.phase == .sourceReady || state.phase == .held else { return nil }
                guard session.interactionEngine.handle(.undo).presentationChanged else { return nil }
                session.resolvedTarget = nil
                session.resolvedTriggerRelease = nil
                state.target = nil
                if state.phase == .sourceReady { state.phase = .choosingSource }
                return dedicatedFrameLocked(session)
            case .enterFreeMode, .returnToGridMode:
                guard state.phase == .held, state.gesture == nil,
                      session.freeModeMotion?.drag?.pending == nil,
                      motionProviderInFlight == nil, session.freeModeMotion?.sampling == nil,
                      let kernel = safetyKernel as? any RuntimeDedicatedDragControlling else { return nil }
                let free: Bool
                if case .enterFreeMode = decision.intent { free = true } else { free = false }
                if free {
                    guard session.freeModeMotion?.configuration.pointerLocation != nil,
                          session.freeModeMotion?.configuration.schedule != nil else { return nil }
                }
                guard kernel.setDedicatedDragNavigation(free: free, session: session.token) else { cancel = session.token; return nil }
                session.freeModeMotion?.cancelTimer()
                session.freeModeMotion?.resetMotion()
                state.isFree = free
                if free { var engine = FreeModeEngine(); _ = engine.enter(); session.freeModeEngine = engine }
                else { session.freeModeEngine = nil; session.interactionEngine.resetDedicatedDragTarget() }
                session.resolvedTarget = nil
                session.resolvedTriggerRelease = nil
                return dedicatedFrameLocked(session)
            case .freeModeDirection, .freeModeSpeed:
                // A72. While pickup owns the frame and output, a press or
                // release changes only the kernel's record; the first Held
                // frame takes the kernel's live keys (completeDedicatedDrag).
                guard state.isFree, state.phase == .held else { return nil }
                handled = false // Existing bounded sampler, with this same owner.
                return nil
            default: return nil
            }
        }
        deliverGuidancePresentation(cancellation.map { .failed($0) })
        if let cancel { cancelPreview(session: cancel) }
        if let frame { presentFreeModeResult((frame, nil)) }
        if handled { reconcileFreeModeMotion() }
        if handled, case .dedicatedDragPressed = decision.intent, let session = decision.session {
            armHeldInputCheck(session: session)
        }
        return handled
    }

    func beginDedicatedPickupLocked(_ session: ActivePreviewSession, press: DedicatedDragPress) -> Bool {
        guard let state = session.dedicatedDrag, let source = state.target,
              let startup = DedicatedDragEagerPickup.points(from: source, in: session.geometry.targetFrame),
              (safetyKernel as? any RuntimeDedicatedDragControlling)?.authorizeDedicatedPickup(press) == true else { return false }
        state.startupPoints = startup
        state.startupIndex = 0
        state.sourcePress = press
        state.phase = .movingSource
        state.lastPoint = state.target
        return true
    }

    /// Returns true when dedicated targeting owns reconciliation; a settled
    /// Free hold alone may continue through the existing bounded sampler.
    func reconcileDedicatedDrag() -> Bool {
        var cancel: ProvisionalSessionToken?
        var pointer: PointerEffectRequest?
        var work: RuntimeFreeModeDragSubmission?
        let owns = lock.withLock { () -> Bool in
            guard let session = activePreviewSession, let state = session.dedicatedDrag else { return false }
            guard runtimeSnapshot.phase == .previewing, session.hasCurrentGridAuthority,
                  let environment, environment.capability.pointerEffects,
                  let motion = session.freeModeMotion,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == runtimeSnapshot.activePresentationGeneration,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
            else { cancel = session.token; return true }
            guard runtimeSnapshot.visiblyPresentedGeneration == reservation.generation,
                  session.pendingPointerEffect == nil, dragEffectInFlight == nil,
                  motionEffectInFlight == nil, motionProviderInFlight == nil,
                  motion.sampling == nil else { return true }
            if state.phase == .movingSource {
                guard let press = state.sourcePress, let target = state.target,
                      nextPointerRequestGeneration < .max else { cancel = session.token; return true }
                // A56. A Hold pickup's source move depends on its Hold key.
                let held = heldAuthorizationLocked(
                    session: session.token,
                    owner: state.control.gesture == .hold ? .dedicated(press) : nil,
                    motion: HeldContributions(), withholds: false)
                if held.required, held.authorization == nil { return true }
                nextPointerRequestGeneration += 1
                let request = PointerEffectRequest(effectID: "drag-source/\(UUID())", session: session.token,
                    generations: PointerEffectGenerations(configuration: environment.configurationGeneration,
                        display: environment.displaySnapshot.generation,
                        desktopContext: environment.displaySnapshot.desktopContextGeneration,
                        capability: environment.capability.generation, presentation: reservation.generation,
                        request: nextPointerRequestGeneration),
                    plan: .moveOnly(target: target), completionPolicy: .continueDragPickup(press))
                session.pendingPointerEffect = request
                session.pointerEffectSubmissionValidity = PointerEffectSubmissionValidity(
                    windowAuthority: session.windowAuthority, heldInput: held.authorization)
                pointer = request
                return true
            }
            let operation: PointerDragOperation
            switch state.phase {
            case .pickingUp:
                guard !state.releaseRequested else { cancel = session.token; return true }
                if let owner = motion.drag?.owner {
                    guard state.startupIndex < state.startupPoints.count else { cancel = session.token; return true }
                    operation = .move(owner: owner, target: state.startupPoints[state.startupIndex])
                } else {
                    if motion.drag == nil { motion.drag = RuntimeFreeModeDrag(button: .primary) }
                    operation = .begin(button: .primary)
                }
            case .movingDestination:
                guard let owner = motion.drag?.owner, let target = state.target else { cancel = session.token; return true }
                state.primer = state.startupMoved ? nil
                    : state.lastPoint.flatMap { DedicatedDragStartupPrimer.point(from: $0, toward: target) }
                if state.primer == nil, state.arrival == nil {
                    state.arrival = state.lastPoint.flatMap { DedicatedDragStartupPrimer.point(from: target, toward: $0) }
                    operation = .move(owner: owner, target: state.arrival ?? target)
                } else {
                    operation = .move(owner: owner, target: state.primer ?? target)
                }
            case .dropping:
                guard let owner = motion.drag?.owner else { cancel = session.token; return true }
                operation = .release(owner: owner)
            case .held:
                return !state.isFree || state.gesture != nil
            case .choosingSource, .sourceReady, .movingSource: return true
            }
            guard let drag = motion.drag else { cancel = session.token; return true }
            // A56. Pickup, startup and Grid destination moves of a Hold drag
            // depend on its Hold key; without its current press, nothing is
            // made, and the hold's own release or check decides what follows.
            let held = dragHeldInputLocked(operation, session: session)
            if held.refused { return true }
            motion.cancelTimer()
            work = makeDragSubmissionLocked(operation: operation, session: session,
                motion: motion, drag: drag, environment: environment, reservation: reservation,
                heldInput: held.authorization)
            if work == nil { cancel = session.token }
            return true
        }
        if let cancel { cancelPreview(session: cancel) }
        if let pointer { submitPointerEffect(pointer) }
        if let work { submitFreeModeDrag(work) }
        return owns
    }

    func completeDedicatedSourceMove(_ acknowledgement: PointerEffectAcknowledgement) -> Bool {
        var handled = false
        var cancel: ProvisionalSessionToken?
        let frame: OverlayFrame? = lock.withLock {
            guard let session = activePreviewSession, let state = session.dedicatedDrag,
                  let request = session.pendingPointerEffect,
                  case .continueDragPickup(let press) = request.completionPolicy,
                  request.effectID == acknowledgement.effectID,
                  request.session.id == acknowledgement.sessionID,
                  request.session.safetyEpoch == acknowledgement.safetyEpoch,
                  request.generations == acknowledgement.generations else { return nil }
            handled = true
            session.pendingPointerEffect = nil
            let valid = session.pointerEffectSubmissionValidity?.isValid == true
            session.pointerEffectSubmissionValidity?.invalidate()
            session.pointerEffectSubmissionValidity = nil
            guard valid, state.phase == .movingSource, state.sourcePress == press,
                  !state.releaseRequested, session.hasCurrentGridAuthority,
                  acknowledgement.outcome == .committed, acknowledgement.certainty == .effectCompleted,
                  runtimeSnapshot.activePresentationGeneration == request.generations.presentation,
                  runtimeSnapshot.visiblyPresentedGeneration == request.generations.presentation,
                  let reservation = ownedPresentationReservation,
                  reservation.generation == request.generations.presentation,
                  presentationGenerationAuthority.isCurrent(reservation, for: presentationProducer)
            else { cancel = session.token; return nil }
            state.phase = .pickingUp
            return dedicatedFrameLocked(session)
        }
        if let cancel { cancelPreview(session: cancel, releaseUnconfirmed: acknowledgement.outcome == .cleanupUncertain) }
        if let frame { presentFreeModeResult((frame, nil)) }
        if handled { reconcileFreeModeMotion() }
        return handled
    }

    func completeDedicatedDrag(_ acknowledgement: PointerDragAcknowledgement) -> Bool {
        var handled = false
        var cancel: ProvisionalSessionToken?
        let frame: OverlayFrame? = lock.withLock {
            guard let session = activePreviewSession, let state = session.dedicatedDrag,
                  let motion = session.freeModeMotion, let drag = motion.drag,
                  let work = drag.pending, work.request == acknowledgement.request,
                  dragEffectInFlight == acknowledgement.request else { return nil }
            handled = true
            dragEffectInFlight = nil
            drag.pending = nil
            defer { work.validity.invalidate() }
            if work.wasWithheldForHold(acknowledgement), session.hasCurrentGridAuthority {
                // A59. A withheld Free navigation move continues the drag
                // until its key's release or check. A56. A pickup or Grid
                // destination move withheld for the Hold key drops here if
                // its release was seen, and otherwise stops safely.
                // A87. Input that changed a Free step while it waited is
                // shown now.
                if state.phase == .held {
                    return motion.presentationPending ? dedicatedFrameLocked(session) : nil
                }
                guard state.releaseRequested, state.phase == .movingDestination
                else { cancel = session.token; return nil }
                state.phase = .dropping
                state.primer = nil
                state.target = nil
                state.arrival = nil
                session.resolvedTarget = nil
                session.resolvedTriggerRelease = nil
                if !state.isFree { session.interactionEngine.resetDedicatedDragTarget() }
                return dedicatedFrameLocked(session)
            }
            guard work.validity.permits(at: nudgeNowNanoseconds()), session.hasCurrentGridAuthority,
                  acknowledgement.certainty == .effectCompleted,
                  runtimeSnapshot.activePresentationGeneration == work.reservation.generation,
                  runtimeSnapshot.visiblyPresentedGeneration == work.reservation.generation,
                  presentationGenerationAuthority.isCurrent(work.reservation, for: presentationProducer)
            else { cancel = session.token; return nil }
            switch (work.request.operation, acknowledgement.outcome) {
            case (.begin, .held(let owner)):
                guard owner.session == session.token, owner.button == .primary,
                      owner.generations == work.request.generations else { cancel = session.token; return nil }
                guard state.phase == .pickingUp, !state.releaseRequested,
                      !state.startupPoints.isEmpty else { cancel = session.token; return nil }
                drag.owner = owner
                return nil // Reconcile immediately on the same visible Picking-up reservation.
            case (.move(let owner, let point), .moved(let result)) where owner == result && drag.owner == owner:
                motion.confirmWholePointMove(effectID: work.request.effectID)
                if state.lastPoint != point { state.startupMoved = true }
                state.lastPoint = point
                if state.phase == .pickingUp {
                    guard !state.releaseRequested, state.startupIndex < state.startupPoints.count,
                          point == state.startupPoints[state.startupIndex] else { cancel = session.token; return nil }
                    state.startupIndex += 1
                    if state.startupIndex < state.startupPoints.count { return nil }
                    state.startupPoints = []
                }
                let intermediate = point == state.primer || point == state.arrival
                state.primer = nil
                // The exact target follows on its own visible frame; a requested
                // release instead drops here without the final move.
                if intermediate, state.phase == .movingDestination, !state.releaseRequested {
                    return dedicatedFrameLocked(session)
                }
            case (.release(let owner), .released(let result)) where owner == result && drag.owner == owner:
                motion.drag = nil
                cancel = session.token // Finishes only after the kernel clears the owner ledger.
                return nil
            default: cancel = session.token; return nil
            }
            if state.dropAtTarget { state.releaseRequested = true }
            state.phase = state.releaseRequested ? .dropping : .held
            if state.phase == .held, state.isFree { matchFreeEngineToLiveKeysLocked(session) }
            state.target = nil
            state.arrival = nil
            session.resolvedTarget = nil
            session.resolvedTriggerRelease = nil
            if !state.isFree { session.interactionEngine.resetDedicatedDragTarget() }
            return dedicatedFrameLocked(session)
        }
        if let cancel { retirePreviewAfterDrag(session: cancel) }
        if let frame { presentFreeModeResult((frame, nil)) }
        if handled { reconcileFreeModeMotion() }
        return handled
    }

    /// A72. The one place a Free dedicated drag's engine is matched to the
    /// keys at its first Held frame. Pickup left key changes to the kernel,
    /// so the engine takes exactly the kernel's live presses: a key pressed
    /// meanwhile counts at once, and one let go or read as not down is gone.
    /// The kernel lock nests under the runtime lock, in the usual order.
    func matchFreeEngineToLiveKeysLocked(_ session: ActivePreviewSession) {
        guard var engine = session.freeModeEngine else { return }
        let live = (safetyKernel as? any RuntimeHeldInputConfirming)?
            .heldContributions(for: session.token) ?? HeldContributions()
        let held = engine.snapshot
        for direction in held.heldDirections.subtracting(live.directions) { engine.release(direction) }
        for direction in live.directions.subtracting(held.heldDirections) { engine.hold(direction) }
        for direction in held.heldScrollDirections.subtracting(live.scrollDirections) {
            engine.releaseScroll(direction)
        }
        for direction in live.scrollDirections.subtracting(held.heldScrollDirections) {
            engine.holdScroll(direction)
        }
        for speed in held.heldSpeedModifiers.subtracting(live.speeds) { engine.releaseSpeed(speed) }
        for speed in live.speeds.subtracting(held.heldSpeedModifiers) { engine.holdSpeed(speed) }
        session.freeModeEngine = engine
    }

    /// F67. The one place a mouse-button key's drag matches the engine's
    /// scroll holds to the kernel's, when its down is acknowledged: the
    /// kernel dropped the scroll keys held from before as it confirmed the
    /// down (`SafetyKernel.freeModeButtonDownIsConfirmedLocked`). Every
    /// engine scroll hold the kernel no longer supports is let go at once,
    /// so none is left to give a direction later (one at a time, a held-key
    /// check would) or to take the first line from that key's next press.
    /// It never adds a hold: a press routed since reaches the engine through
    /// its own intent, with its first line (A118). The kernel lock nests
    /// under the runtime lock, in the usual order.
    func releaseFreeEngineScrollHoldsKernelDroppedLocked(_ session: ActivePreviewSession) {
        guard var engine = session.freeModeEngine,
              let live = (safetyKernel as? any RuntimeHeldInputConfirming)?.heldContributions(for: session.token)
        else { return }
        for direction in engine.snapshot.heldScrollDirections.subtracting(live.scrollDirections) {
            engine.releaseScroll(direction)
        }
        session.freeModeEngine = engine
    }
}

#if DEBUG
extension AppRuntime {
    /// A119. Test seam: presents a new frame for the dedicated drag now, as
    /// any genuine change between the edges of a drag-key tap would.
    func replaceDedicatedDragFrameForTests() {
        let frame = lock.withLock { () -> OverlayFrame? in
            guard runtimeSnapshot.phase == .previewing, let session = activePreviewSession,
                  session.dedicatedDrag != nil else { return nil }
            return dedicatedFrameLocked(session)
        }
        if let frame { presentFreeModeResult((frame, nil)) }
    }

    /// A123. Test seam: spends every guidance attempt, so no guidance query
    /// can be made and the assist key resolves a selected cell directly.
    func exhaustGuidanceAttemptsForTests() {
        lock.withLock { nextGuidanceAttempt = .max }
    }
}
#endif

#if DEBUG
/// Runtime and kernel safety state sampled together under the runtime lock,
/// with the kernel nested under it in the same order as disconnection.
@_spi(TapDisableDiagnostics)
public struct AppRuntimeTapDisableDiagnosticState: Equatable, Sendable {
    public let runtimeIdentity: ObjectIdentifier
    public let phase: RuntimePhase
    public let safetyGeneration: UInt64
    public let safetyGenerationExhausted: Bool
    /// Whether the queried tap run's input start token is still current.
    public let inputStartTokenCurrent: Bool
    public let disconnectSequence: UInt64
    /// Nil unless the runtime owns the production `SafetyKernel`.
    public let kernel: SafetyKernelTapDisableDiagnosticState?
    public let sampledUptimeNanoseconds: UInt64
}

/// Opaque, runtime-minted expectation that the next input-stream disconnection
/// on the arming thread belongs to one diagnostic case. It has no public
/// initializer and authorizes nothing; it only labels the actual call.
@_spi(TapDisableDiagnostics)
public struct AppRuntimeTapDisableCausalityTicket: Equatable, Sendable {
    public let nonce: UInt64
    public let runtimeIdentity: ObjectIdentifier
    public let kernelIdentity: ObjectIdentifier
    public let safetyGeneration: UInt64
    public let disconnectSequence: UInt64
    public let kernelState: SafetyKernelTapDisableDiagnosticState
    fileprivate let threadIdentity: ObjectIdentifier
}

/// What the actual `inputStreamDisconnected` call did, recorded inside its
/// own runtime lock hold. Only that call can create one.
@_spi(TapDisableDiagnostics)
public struct AppRuntimeTapDisableDisconnectRecord: Equatable, Sendable {
    public let ticket: AppRuntimeTapDisableCausalityTicket
    public let failure: RuntimeSafetyFailure
    /// System uptime when the disconnection acquired the runtime lock.
    public let entryUptimeNanoseconds: UInt64
    public let phaseBefore: RuntimePhase
    public let terminalCause: RuntimeUnavailableReason
    public let terminalCauseOwned: Bool
    public let safetyGenerationBefore: UInt64
    public let safetyGenerationAfter: UInt64
    public let generationAdvanced: Bool
    public let disconnectSequence: UInt64
    public let kernelBefore: SafetyKernelTapDisableDiagnosticState?
    public let kernelTransition: SafetyKernelTapDisableDisconnectTransition?

    /// Fails closed unless this exact call, with no intervening disconnection
    /// since arming, advanced the runtime generation and revoked the same
    /// kernel's session, lease, armed effect and consumed origins.
    public var provesCausalRevocation: Bool {
        guard
            failure == .tapFailure,
            terminalCauseOwned,
            generationAdvanced,
            safetyGenerationBefore < .max,
            ticket.disconnectSequence < .max,
            safetyGenerationBefore == ticket.safetyGeneration,
            safetyGenerationAfter == safetyGenerationBefore + 1,
            disconnectSequence == ticket.disconnectSequence + 1,
            let kernelBefore,
            let kernelTransition,
            kernelBefore.kernelIdentity == ticket.kernelIdentity,
            kernelBefore.hasSameCaseState(as: ticket.kernelState),
            kernelTransition.before.hasSameCaseState(as: kernelBefore),
            kernelTransition.recordingThread == ticket.threadIdentity,
            kernelTransition.isSingleRevokingStep,
            kernelTransition.after.sampledUptimeNanoseconds >= entryUptimeNanoseconds
        else { return false }
        return true
    }
}

extension AppRuntime {
    /// Capture/drain paths never wait for a contended runtime or kernel lock.
    @_spi(TapDisableDiagnostics)
    public func tryTapDisableDiagnosticState(
        permitting inputStartToken: RuntimeInputStartToken
    ) -> AppRuntimeTapDisableDiagnosticState? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        let kernelState: SafetyKernelTapDisableDiagnosticState?
        if let kernel = safetyKernel as? SafetyKernel {
            guard let sampled = kernel.tryTapDisableDiagnosticState() else { return nil }
            kernelState = sampled
        } else {
            kernelState = nil
        }
        return AppRuntimeTapDisableDiagnosticState(
            runtimeIdentity: ObjectIdentifier(self), phase: runtimeSnapshot.phase,
            safetyGeneration: safetyGeneration, safetyGenerationExhausted: safetyGenerationExhausted,
            inputStartTokenCurrent: !safetyGenerationExhausted && inputStartToken.safetyGeneration == safetyGeneration,
            disconnectSequence: tapDisableDisconnectSequence, kernel: kernelState,
            sampledUptimeNanoseconds: DispatchTime.now().uptimeNanoseconds)
    }

    @_spi(TapDisableDiagnostics)
    public func tapDisableDiagnosticState(
        permitting inputStartToken: RuntimeInputStartToken
    ) -> AppRuntimeTapDisableDiagnosticState {
        lock.withLock {
            AppRuntimeTapDisableDiagnosticState(
                runtimeIdentity: ObjectIdentifier(self),
                phase: runtimeSnapshot.phase,
                safetyGeneration: safetyGeneration,
                safetyGenerationExhausted: safetyGenerationExhausted,
                inputStartTokenCurrent: !safetyGenerationExhausted &&
                    inputStartToken.safetyGeneration == safetyGeneration,
                disconnectSequence: tapDisableDisconnectSequence,
                kernel: (safetyKernel as? SafetyKernel)?.tapDisableDiagnosticState(),
                sampledUptimeNanoseconds: DispatchTime.now().uptimeNanoseconds
            )
        }
    }

    /// Arms one expectation bound to the calling thread, the current safety
    /// generation and disconnect count. Refuses while another expectation or
    /// untaken record exists, outside a live phase, or without the production
    /// kernel. It never disconnects anything itself.
    @_spi(TapDisableDiagnostics)
    public func armTapDisableDisconnectCausality(
        expected: AppRuntimeTapDisableDiagnosticState
    ) -> AppRuntimeTapDisableCausalityTicket? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        guard tapDisableCausalityExpectation == nil,
              tapDisableCausalityRecord == nil,
              !safetyGenerationExhausted,
              runtimeSnapshot.phase == .ready || runtimeSnapshot.phase == .previewing,
              let kernel = safetyKernel as? SafetyKernel,
              nextTapDisableCausalityNonce < .max,
              tapDisableDisconnectSequence < .max,
              expected.runtimeIdentity == ObjectIdentifier(self),
              expected.phase == runtimeSnapshot.phase,
              expected.safetyGeneration == safetyGeneration,
              expected.disconnectSequence == tapDisableDisconnectSequence,
              expected.inputStartTokenCurrent,
              let expectedKernel = expected.kernel
        else { return nil }
        guard let kernelState = kernel.tryTapDisableDiagnosticState(),
              kernelState.hasSameCaseState(as: expectedKernel),
              kernelState.started, !kernelState.shuttingDown,
              kernelState.safetyEpoch < .max,
              kernelState.inputStreamDisconnectSequence < .max else { return nil }
        nextTapDisableCausalityNonce += 1
        let ticket = AppRuntimeTapDisableCausalityTicket(
            nonce: nextTapDisableCausalityNonce,
            runtimeIdentity: ObjectIdentifier(self),
            kernelIdentity: ObjectIdentifier(kernel),
            safetyGeneration: safetyGeneration,
            disconnectSequence: tapDisableDisconnectSequence,
            kernelState: kernelState,
            threadIdentity: Self.tapDisableCurrentThreadIdentity()
        )
        tapDisableCausalityExpectation = ticket
        return ticket
    }

    /// Single use: returns this ticket's record once, and disarms an
    /// unconsumed expectation so it cannot label a later disconnection. On
    /// contention it returns nil without waiting; the case remains unproven.
    @_spi(TapDisableDiagnostics)
    public func takeTapDisableDisconnectRecord(
        _ ticket: AppRuntimeTapDisableCausalityTicket
    ) -> AppRuntimeTapDisableDisconnectRecord? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        if tapDisableCausalityExpectation == ticket {
            tapDisableCausalityExpectation = nil
        }
        guard let record = tapDisableCausalityRecord, record.ticket == ticket
        else { return nil }
        tapDisableCausalityRecord = nil
        return record
    }

    /// Consumes the expectation only on its arming thread, so a concurrent
    /// disconnection elsewhere stays unlabelled and shows up as a sequence gap.
    fileprivate func claimTapDisableCausalityLocked() -> AppRuntimeTapDisableCausalityTicket? {
        guard let expectation = tapDisableCausalityExpectation,
              expectation.threadIdentity == Self.tapDisableCurrentThreadIdentity()
        else { return nil }
        tapDisableCausalityExpectation = nil
        return expectation
    }

    fileprivate static func tapDisableCurrentThreadIdentity() -> ObjectIdentifier {
        ObjectIdentifier(Thread.current)
    }
}
#endif
