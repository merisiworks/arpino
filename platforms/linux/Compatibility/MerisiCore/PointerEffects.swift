import Foundation

/// The only accepted magnitude domain for configured discrete line scrolling.
/// Pixel scrolling has an independent mapping and must not reuse this policy.
public enum FreeModeLineScrollPolicy {
    public static let stepRange = 1...100

    public static func accepts(step: Int) -> Bool {
        stepRange.contains(step)
    }

    public static func accepts(axis: Int32) -> Bool {
        let maximum = Int32(stepRange.upperBound)
        return (-maximum...maximum).contains(axis)
    }
}

public struct PointerEffectGenerations: Equatable, Sendable {
    public let configuration: UInt64
    public let display: UInt64
    public let desktopContext: UInt64
    public let capability: UInt64
    public let presentation: UInt64
    public let request: UInt64

    public init(
        configuration: UInt64,
        display: UInt64,
        desktopContext: UInt64,
        capability: UInt64,
        presentation: UInt64,
        request: UInt64
    ) {
        self.configuration = configuration
        self.display = display
        self.desktopContext = desktopContext
        self.capability = capability
        self.presentation = presentation
        self.request = request
    }
}

public struct PointerEffectLease: Equatable, Sendable {
    public let session: ProvisionalSessionToken
    public let configurationGeneration: UInt64
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64
    public let capabilityGeneration: UInt64

    public init(
        session: ProvisionalSessionToken,
        configurationGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        capabilityGeneration: UInt64
    ) {
        self.session = session
        self.configurationGeneration = configurationGeneration
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.capabilityGeneration = capabilityGeneration
    }

    public func matches(_ request: PointerEffectRequest) -> Bool {
        request.session == session &&
            request.generations.configuration == configurationGeneration &&
            request.generations.display == displayGeneration &&
            request.generations.desktopContext == desktopContextGeneration &&
            request.generations.capability == capabilityGeneration
    }
}

/// A signed continuous pixel-scroll request in Core Graphics axis order.
///
/// The locked pointer-fidelity protocol requires line and pixel scrolling to
/// be proved separately. W3 uses the continuous pixel/delta path so the
/// receiver observes the same precise native event class used by free-mode
/// scrolling. Line scrolling uses a distinct type so the two evidence classes
/// cannot be pooled or silently converted.
public struct PointerPixelScrollDelta: Equatable, Sendable {
    public let horizontal: Int32
    public let vertical: Int32

    public init(horizontal: Int32, vertical: Int32) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    public var isZero: Bool { horizontal == 0 && vertical == 0 }
}

/// Signed discrete line counts. Axis signs are caller-supplied contract data,
/// not an approved native direction mapping. No pixel conversion exists.
public struct PointerLineScrollDelta: Equatable, Sendable {
    public let horizontal: Int32
    public let vertical: Int32

    public init(horizontal: Int32, vertical: Int32) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    public var isZero: Bool { horizontal == 0 && vertical == 0 }

    /// Each nonzero axis uses the configured lineStep domain.
    /// Validate before admission, without abs() overflowing on Int32.min.
    var isValid: Bool {
        !isZero && FreeModeLineScrollPolicy.accepts(axis: horizontal)
            && FreeModeLineScrollPolicy.accepts(axis: vertical)
    }
}

public enum PointerEffectPlan: Equatable, Sendable {
    case moveOnly(target: DesktopPoint)
    /// A balanced primary click at the pointer location captured by the
    /// platform adapter when the plan begins.
    case primaryClick
    /// A balanced single click of the specified button at the pointer
    /// location captured by the platform adapter when the plan begins.
    case click(button: PointerButton)
    case scrollOnly(PointerPixelScrollDelta)
    case lineScrollOnly(PointerLineScrollDelta)
    case moveAndPrimaryClick(target: DesktopPoint)
    case moveAndClick(target: DesktopPoint, button: PointerButton)
    /// A finite, balanced click sequence. The count is closed to the three
    /// click states Quartz understands, so callers cannot construct an
    /// unbounded or unsupported native sequence.
    case moveAndClickSequence(
        target: DesktopPoint,
        button: PointerButton,
        clickCount: PointerClickCount
    )

    public var primitives: [PointerEffectPrimitive] {
        switch self {
        case .moveOnly(let target):
            [.move(to: target)]
        case .primaryClick:
            [
                .buttonDown(.primary),
                .buttonUp(.primary),
            ]
        case .click(let button):
            [.buttonDown(button), .buttonUp(button)]
        case .scrollOnly(let delta):
            [.scroll(delta)]
        case .lineScrollOnly(let delta):
            [.lineScroll(delta)]
        case .moveAndPrimaryClick(let target):
            [
                .move(to: target),
                .buttonDown(.primary),
                .buttonUp(.primary),
            ]
        case .moveAndClick(let target, let button):
            [.move(to: target), .buttonDown(button), .buttonUp(button)]
        case .moveAndClickSequence(let target, let button, let clickCount):
            [.move(to: target)] + (1...clickCount.rawValue).flatMap { _ in
                [.buttonDown(button), .buttonUp(button)]
            }
        }
    }
}

/// The only multi-click counts the interaction contract exposes. Keeping the
/// domain closed rejects unsupported counts before a pointer plan is armed.
public enum PointerClickCount: Int, Equatable, Sendable {
    case one = 1
    case two = 2
    case three = 3
}

public enum PointerButton: Equatable, Hashable, Sendable {
    case primary
    case secondary
    case middle
    case back
    case forward
}

public enum PointerEffectPrimitive: Equatable, Sendable {
    case move(to: DesktopPoint)
    case buttonDown(PointerButton)
    case buttonUp(PointerButton)
    case scroll(PointerPixelScrollDelta)
    case lineScroll(PointerLineScrollDelta)
}

public enum PointerEffectCompletionPolicy: Equatable, Sendable {
    case endSession
    /// Retains the accepted Quick session after a committed effect.
    case continueQuickSession
    /// Retains an already accepted Free Mode session only after a proven,
    /// finite move-only or nonzero scroll-only effect. This never grants
    /// posting or session authority.
    case continueFreeModeSession
    /// Retains an owned grid session after a balanced, committed click so a
    /// newly presented zero-depth grid can accept the next physical gesture.
    case continueContinuousGridSession
    /// MOVE only, tied to a fresh physical coordinate release.
    case continueGuidedSelection(GuidedMoveRelease)
    /// A finite source move preceding a separately acknowledged primary pickup.
    case continueDragPickup(DedicatedDragPress)
}

public struct PointerEffectRequest: Equatable, Sendable {
    public let effectID: String
    public let session: ProvisionalSessionToken
    public let generations: PointerEffectGenerations
    public let plan: PointerEffectPlan
    public let completionPolicy: PointerEffectCompletionPolicy
    /// A123. The routing revision of the input that committed this effect
    /// (`KernelInputDecision.routedAt`), bound before any asynchronous work.
    /// The kernel judges the effect's presses against input routed after it.
    /// Nil only where no input commits the effect; the kernel then takes its
    /// own revision when it accepts the effect.
    public let routedAt: UInt64?
    /// Requests Shift on the primary click of a final Quick selection.
    public let extendsSelection: Bool
    /// For a click or scroll at the current pointer, the point the caller
    /// checked. Preparation and the last live read must resolve to that
    /// output point. A release never depends on the pointer staying there.
    public let expectedPointerLocation: DesktopPoint?

    public init(
        effectID: String,
        session: ProvisionalSessionToken,
        generations: PointerEffectGenerations,
        plan: PointerEffectPlan,
        completionPolicy: PointerEffectCompletionPolicy = .endSession,
        routedAt: UInt64? = nil,
        extendsSelection: Bool = false,
        expectedPointerLocation: DesktopPoint? = nil
    ) {
        self.effectID = effectID
        self.session = session
        self.generations = generations
        self.plan = plan
        self.completionPolicy = completionPolicy
        self.routedAt = routedAt
        self.extendsSelection = extendsSelection
        self.expectedPointerLocation = expectedPointerLocation
    }
}

public enum PointerEffectRejection: Equatable, Sendable {
    case staleLease
    case invalidRequest
    case capabilityUnavailable
}

public enum PointerEffectTerminalOutcome: Equatable, Sendable {
    case rejected(PointerEffectRejection)
    case committed
    case failedAndCleaned
    /// Bounded recovery could not confirm a release. The effect is terminal
    /// for its session, but the kernel keeps the button ledger quarantined.
    case cleanupUncertain
}

public enum PointerEffectOutcomeCertainty: Equatable, Sendable {
    case noOutputPosted
    case effectCompleted
    case partialOutputMayHaveOccurred
}

public struct PointerEffectAcknowledgement: Equatable, Sendable {
    public let effectID: String
    public let sessionID: String
    public let safetyEpoch: UInt64
    public let generations: PointerEffectGenerations
    public let outcome: PointerEffectTerminalOutcome
    public let certainty: PointerEffectOutcomeCertainty
    /// F75. Evidence for the notice only. Never grants posting authority.
    var refusedByShortcut = false

    public var requestGeneration: UInt64 { generations.request }

    public init(
        effectID: String,
        sessionID: String,
        safetyEpoch: UInt64,
        generations: PointerEffectGenerations,
        outcome: PointerEffectTerminalOutcome,
        certainty: PointerEffectOutcomeCertainty
    ) {
        self.effectID = effectID
        self.sessionID = sessionID
        self.safetyEpoch = safetyEpoch
        self.generations = generations
        self.outcome = outcome
        self.certainty = certainty
    }

    public init(
        request: PointerEffectRequest,
        outcome: PointerEffectTerminalOutcome,
        certainty: PointerEffectOutcomeCertainty
    ) {
        self.init(
            effectID: request.effectID,
            sessionID: request.session.id,
            safetyEpoch: request.session.safetyEpoch,
            generations: request.generations,
            outcome: outcome,
            certainty: certainty
        )
    }
}

public enum PointerEffectSubmission: Equatable, Sendable {
    case accepted
    case duplicate
}

public enum PointerPrimitiveOutputResult: Equatable, Sendable {
    case posted
    case failedBeforePosting
    case postedButUnconfirmed
    /// A95. A planned drag move refused by its holds alone. Only a drag
    /// adapter returns it, and only when every check of its own passed on
    /// both sides of the hold decision and it kept that owner's held state
    /// exactly as it was; the kernel's early hold refusal, made before the
    /// adapter is entered, is the only other source. Nothing was posted.
    /// Every other refusal is `.failedBeforePosting`, and the kernel then
    /// releases the owner.
    case withheld
}

/// Minted only by the kernel after reserving one drag lifecycle. Clients receive
/// a usable claim only in a confirmed held acknowledgement.
public struct PointerDragOwner: Equatable, Sendable {
    let identity: UUID
    public let session: ProvisionalSessionToken
    public let button: PointerButton
    public let generations: PointerEffectGenerations

    init(session: ProvisionalSessionToken, button: PointerButton, generations: PointerEffectGenerations) {
        identity = UUID()
        self.session = session
        self.button = button
        self.generations = generations
    }

    func matches(_ request: PointerDragRequest) -> Bool {
        session == request.session &&
            generations.configuration == request.generations.configuration &&
            generations.display == request.generations.display &&
            generations.desktopContext == request.generations.desktopContext &&
            generations.capability == request.generations.capability &&
            generations.presentation == request.generations.presentation
    }
}

public enum PointerDragOperation: Equatable, Sendable {
    case begin(button: PointerButton)
    case move(owner: PointerDragOwner, target: DesktopPoint)
    case release(owner: PointerDragOwner)
}

public struct PointerDragRequest: Equatable, Sendable {
    public let effectID: String
    public let session: ProvisionalSessionToken
    public let generations: PointerEffectGenerations
    public let operation: PointerDragOperation
    /// A123. For a held drag's down: the routing revision of the press that
    /// began the drag. Nil for every other operation.
    public let routedAt: UInt64?

    public init(effectID: String, session: ProvisionalSessionToken,
                generations: PointerEffectGenerations, operation: PointerDragOperation,
                routedAt: UInt64? = nil) {
        self.effectID = effectID
        self.session = session
        self.generations = generations
        self.operation = operation
        self.routedAt = routedAt
    }
}

public enum PointerDragOutcome: Equatable, Sendable {
    case held(PointerDragOwner)
    case moved(PointerDragOwner)
    case released(PointerDragOwner)
    /// A59 and A95. The kernel kept this owner's drag after a move its
    /// holds alone refused: nothing was posted and the button is still held.
    /// The kernel decides it from the adapter's own `.withheld` answer, or
    /// from its own hold refusal before the adapter was entered.
    case withheld(PointerDragOwner)
    case rejected(PointerEffectRejection)
    case failedAndCleaned
    case cleanupUncertain
}

public struct PointerDragAcknowledgement: Equatable, Sendable {
    public let request: PointerDragRequest
    public let outcome: PointerDragOutcome
    public let certainty: PointerEffectOutcomeCertainty
    /// F75. Evidence for the notice only. Never grants posting authority.
    var refusedByShortcut = false
}

public enum PointerDragPrimitive: Equatable, Sendable {
    case buttonDown
    case move(to: DesktopPoint)
    case buttonUp
}

/// Separate opt-in for stateful output. Shipping composition does not use it.
/// An implementation must atomically enforce owner identity, report submission
/// before blocking validation, and preserve uncertain release responsibility.
/// Recovery location is an adapter concern, never the drag's motion state.
public protocol PointerDragOutput: PointerEffectOutput {
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult
    /// Planned output must check once after blocking preparation, immediately
    /// before submission. No caller lock is held while preparing or posting.
    /// Recovery releases use their separate owner-bound method instead.
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult
    /// The two-phase form of the final check. `submissionProbe` is a live
    /// system read that can block; it runs first, after the adapter's own
    /// permission query. `submissionIsCurrent` and every bounded adapter
    /// check (slot, takeover, deadlines) follow it, so nothing that can block
    /// runs between the last bounded check and native submission.
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  submissionProbe: @escaping @Sendable () -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult
    /// A63. The final check with the physical holds a down or move depends
    /// on kept apart. `holdIsCurrent` is bounded and is evaluated after
    /// `submissionIsCurrent` and every bounded adapter check. It is the one
    /// check whose answer can turn from no to yes (a click's own key-up), so
    /// A85: the adapter then judges each of its own bounded checks again,
    /// slot and takeover included, and refuses outright if one no longer
    /// holds. When `holdIsCurrent` alone refuses a move of a held drag,
    /// nothing is posted, the adapter keeps that held owner, its last
    /// location and its observation index exactly as they were, and (A95)
    /// it answers `.withheld`, so the next valid step continues the drag.
    /// Every other refusal answers `.failedBeforePosting`: the adapter's
    /// own hold of the button is then uncertain and the kernel releases the
    /// owner. The kernel never infers a withheld move from its own hold
    /// check; this answer is the adapter's to give.
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  submissionProbe: @escaping @Sendable () -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  holdIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult
    /// A102. The A63 form for a down that must land on one exact point: a
    /// dedicated pickup's down, which the kernel binds to the target of its
    /// acknowledged source move. An adapter that reads the pointer for a
    /// down posts it only if every read it takes for it resolves to the
    /// output point `boundLocation` resolves to; otherwise, or if a read
    /// fails, it posts nothing, never re-aims, and answers
    /// `.failedBeforePosting`. `boundLocation` is nil for every other down;
    /// a move or an up never has one.
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  boundLocation: DesktopPoint?,
                  submissionProbe: @escaping @Sendable () -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  holdIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult
    func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult
}

public extension PointerDragOutput {
    /// Compatibility for existing synchronous adapters. An adapter that does
    /// blocking preparation must override this and move the check after it.
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult {
        guard submissionIsCurrent() else { return .failedBeforePosting }
        return postDrag(primitive, owner: owner, didSubmit: didSubmit)
    }

    /// Compatibility: the probe runs first, inside the one final check.
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  submissionProbe: @escaping @Sendable () -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult {
        postDrag(primitive, owner: owner,
                 submissionIsCurrent: { submissionProbe() && submissionIsCurrent() }, didSubmit: didSubmit)
    }

    /// Compatibility for adapters that keep no drag state of their own: the
    /// hold check is simply the last part of the one final check. Nothing of
    /// theirs is judged after it, so a move the holds alone refused is
    /// withheld (A95).
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  submissionProbe: @escaping @Sendable () -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  holdIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult {
        let holdRefusal = PointerDragHoldRefusal()
        let result = postDrag(primitive, owner: owner, submissionProbe: submissionProbe, submissionIsCurrent: {
            guard submissionIsCurrent() else { return false }
            guard holdIsCurrent() else { holdRefusal.record(); return false }
            return true
        }, didSubmit: didSubmit)
        if case .move = primitive, result == .failedBeforePosting, holdRefusal.recorded { return .withheld }
        return result
    }

    /// Compatibility for adapters that never read the pointer for a down,
    /// such as the simulation: they choose no location for it, so there is
    /// nothing of theirs to compare. An adapter that reads the pointer for
    /// a down must implement this form (`MacPointerEffectOutput` does).
    func postDrag(_ primitive: PointerDragPrimitive, owner: PointerDragOwner,
                  boundLocation: DesktopPoint?,
                  submissionProbe: @escaping @Sendable () -> Bool,
                  submissionIsCurrent: @escaping @Sendable () -> Bool,
                  holdIsCurrent: @escaping @Sendable () -> Bool,
                  didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult {
        postDrag(primitive, owner: owner, submissionProbe: submissionProbe,
                 submissionIsCurrent: submissionIsCurrent, holdIsCurrent: holdIsCurrent, didSubmit: didSubmit)
    }
}

/// A95. Whether the hold check alone refused a stateless adapter's step.
private final class PointerDragHoldRefusal: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    func record() { lock.withLock { stored = true } }
    var recorded: Bool { lock.withLock { stored } }
}

public enum PointerEffectPreparationResult: Equatable, Sendable {
    case ready
    case staleAuthority
    case unavailable
}

/// Hosts that must physically depress Shift before a Quick Mode range
/// click need a separate authorization for that key edge. The button will
/// still get a fresh probe and authorization after the modifier is ready.
/// The adapter owns the modifier until button release, recovery or finish.
/// Hosts with per-event modifier flags do not need this step.
public protocol PointerSelectionModifierPreparing: Sendable {
    func prepareSelectionModifier(for request: PointerEffectRequest,
                                  submissionIsCurrent: @escaping @Sendable () -> Bool) -> Bool
}

/// The exclusive native/simulated posting boundary used by `SafetyKernel`.
/// The kernel deliberately posts one primitive at a time so it can revalidate
/// the active lease between primitives and balance its own button ledger.
public protocol PointerEffectOutput: AnyObject, Sendable {
    var isAvailable: Bool { get }
    func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult
    func post(_ primitive: PointerEffectPrimitive) -> PointerPrimitiveOutputResult
    /// Calls `didSubmit` immediately after native submission, before any
    /// delivery validation that can block. This lets the kernel claim cleanup
    /// responsibility as soon as a button-down may be held.
    func post(
        _ primitive: PointerEffectPrimitive,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult
    /// Checks once after any blocking preparation and immediately before the
    /// planned native submission. The predicate is synchronous and lock-only;
    /// adapters must not retain it. Recovery does not use this authority.
    func post(
        _ primitive: PointerEffectPrimitive,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult
    /// The two-phase form of the final check. `submissionProbe` is a live
    /// system read that can block; it runs first, after any permission
    /// query. `submissionIsCurrent` and every bounded adapter check follow
    /// it, so nothing that can block runs between the last bounded check and
    /// native submission. Each is called at most once.
    func post(
        _ primitive: PointerEffectPrimitive,
        submissionProbe: @escaping @Sendable () -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult
    /// Attempts a compensating release independently of the active plan and
    /// primitive sequence. Native adapters must resolve release location from
    /// current system state rather than reuse the planned target.
    /// Owner binding prevents stale cleanup work from releasing a button
    /// subsequently held by a newer effect.
    func releaseForRecovery(
        _ button: PointerButton,
        expectedOwner: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult
    func finish(effectID: String)
}

public extension PointerEffectOutput {
    /// Source compatibility for existing adapters with no preparation seam.
    /// This cannot fence blocking work inside their old `post` implementation;
    /// native adapters must override it and check at their actual post gate.
    func post(
        _ primitive: PointerEffectPrimitive,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        guard submissionIsCurrent() else { return .failedBeforePosting }
        return post(primitive, didSubmit: didSubmit)
    }

    /// Compatibility: the probe runs first, inside the one final check.
    func post(
        _ primitive: PointerEffectPrimitive,
        submissionProbe: @escaping @Sendable () -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        post(primitive, submissionIsCurrent: { submissionProbe() && submissionIsCurrent() }, didSubmit: didSubmit)
    }

    func post(
        _ primitive: PointerEffectPrimitive,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        let result = post(primitive)
        if result != .failedBeforePosting {
            didSubmit()
        }
        return result
    }

    func finish(effectID: String) {}
}

public final class UnavailablePointerEffectOutput: PointerEffectOutput, Sendable {
    public init() {}

    public var isAvailable: Bool { false }

    public func begin(
        _ request: PointerEffectRequest
    ) -> PointerEffectPreparationResult {
        .unavailable
    }

    public func post(
        _ primitive: PointerEffectPrimitive
    ) -> PointerPrimitiveOutputResult {
        .failedBeforePosting
    }

    public func releaseForRecovery(
        _ button: PointerButton,
        expectedOwner: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult {
        .failedBeforePosting
    }
}

/// Deterministic test adapter for the production output seam. It models the
/// strict primitive prefix. It never posts operating-system events.
public final class SimulatedPointerEffectOutput: PointerDragOutput, @unchecked Sendable {
    private let lock = NSLock()
    private let failBeforePrimitiveAtIndex: Int?
    private var postedPrimitives: [PointerEffectPrimitive] = []
    private var postedButtons: Set<PointerButton> = []
    private var postedButtonOwners: [PointerButton: PointerEffectRequest] = [:]
    private var activeRequest: PointerEffectRequest?
    private var attemptedPrimitiveCount = 0
    private var injectedFailureOccurred = false
    private var dragOwner: PointerDragOwner?
    private var releasedDragOwner: PointerDragOwner?

    public init(failBeforePrimitiveAtIndex: Int? = nil) {
        self.failBeforePrimitiveAtIndex = failBeforePrimitiveAtIndex
    }

    public var isAvailable: Bool { true }

    public func begin(
        _ request: PointerEffectRequest
    ) -> PointerEffectPreparationResult {
        lock.withLock {
            guard activeRequest == nil, postedButtons.isEmpty else {
                return .unavailable
            }
            activeRequest = request
            return .ready
        }
    }

    public var successfullyPostedPrimitives: [PointerEffectPrimitive] {
        lock.withLock { postedPrimitives }
    }

    public var heldButtons: Set<PointerButton> {
        lock.withLock { postedButtons }
    }

    public func post(
        _ primitive: PointerEffectPrimitive
    ) -> PointerPrimitiveOutputResult {
        lock.withLock {
            guard dragOwner == nil else { return .failedBeforePosting }
            if case .lineScroll(let delta) = primitive, !delta.isValid {
                return .failedBeforePosting
            }
            defer { attemptedPrimitiveCount += 1 }
            if !injectedFailureOccurred,
               attemptedPrimitiveCount == failBeforePrimitiveAtIndex
            {
                injectedFailureOccurred = true
                return .failedBeforePosting
            }
            postLocked(primitive)
            return .posted
        }
    }

    public func releaseForRecovery(
        _ button: PointerButton,
        expectedOwner: PointerEffectRequest
    ) -> PointerPrimitiveOutputResult {
        lock.withLock {
            guard postedButtonOwners[button] == expectedOwner else {
                return .failedBeforePosting
            }
            defer { attemptedPrimitiveCount += 1 }
            if !injectedFailureOccurred,
               attemptedPrimitiveCount == failBeforePrimitiveAtIndex
            {
                injectedFailureOccurred = true
                return .failedBeforePosting
            }
            postLocked(.buttonUp(button))
            return .posted
        }
    }

    private func postLocked(_ primitive: PointerEffectPrimitive) {
        postedPrimitives.append(primitive)
        switch primitive {
        case .move, .scroll, .lineScroll:
            break
        case .buttonDown(let button):
            postedButtons.insert(button)
            if let activeRequest {
                postedButtonOwners[button] = activeRequest
            }
        case .buttonUp(let button):
            postedButtons.remove(button)
            postedButtonOwners.removeValue(forKey: button)
        }
    }

    public func finish(effectID: String) {
        lock.withLock {
            if activeRequest?.effectID == effectID {
                activeRequest = nil
            }
        }
    }

    public func postDrag(
        _ primitive: PointerDragPrimitive,
        owner: PointerDragOwner,
        didSubmit: @escaping @Sendable () -> Void
    ) -> PointerPrimitiveOutputResult {
        let result: PointerPrimitiveOutputResult = lock.withLock {
            guard activeRequest == nil else { return .failedBeforePosting }
            switch primitive {
            case .buttonDown:
                guard dragOwner == nil, postedButtons.isEmpty else { return .failedBeforePosting }
            case .move(let target):
                guard dragOwner == owner, postedButtons == [owner.button], target.isFinite
                else { return .failedBeforePosting }
            case .buttonUp:
                if dragOwner == nil, releasedDragOwner == owner { return .posted }
                guard dragOwner == owner, postedButtons == [owner.button] else { return .failedBeforePosting }
            }
            defer { attemptedPrimitiveCount += 1 }
            if !injectedFailureOccurred, attemptedPrimitiveCount == failBeforePrimitiveAtIndex {
                injectedFailureOccurred = true
                return .failedBeforePosting
            }
            switch primitive {
            case .buttonDown:
                dragOwner = owner
                releasedDragOwner = nil
                postLocked(.buttonDown(owner.button))
            case .move(let target):
                postLocked(.move(to: target))
            case .buttonUp:
                postLocked(.buttonUp(owner.button))
                dragOwner = nil
                releasedDragOwner = owner
            }
            return .posted
        }
        if result != .failedBeforePosting { didSubmit() }
        return result
    }

    public func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult {
        postDrag(.buttonUp, owner: owner, didSubmit: {})
    }

}
