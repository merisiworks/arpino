import Foundation

private struct NudgeInputState: Equatable {
    let originKey: String
    let permitsWASD: Bool
}

private enum PostedPointerOwner: Equatable {
    case effect(PointerEffectRequest)
    case drag(PointerDragOwner)

    var session: ProvisionalSessionToken {
        switch self {
        case .effect(let request): return request.session
        case .drag(let owner): return owner.session
        }
    }
}

private enum KernelDragPhase { case starting, held, releasing, cleanupUncertain }
private struct KernelDragLifecycle {
    let owner: PointerDragOwner
    var phase: KernelDragPhase
}
private struct KernelDragRecord {
    let request: PointerDragRequest
    // A retained outcome must not outlive its authorization requirement.
    let requiresReviewAuthorization: Bool
    var completions: [@Sendable (PointerDragAcknowledgement) -> Void]
    var acknowledgement: PointerDragAcknowledgement?
    var downWasSubmitted = false
    var refusedByShortcut = false
}

/// Opt-in runtime seam: shipping outputs do not acquire drag capability.
protocol RuntimePointerDragControlling: AnyObject {
    var supportsRuntimeDrag: Bool { get }
    func reviewDragSessionWitness() -> RuntimeReviewDragSessionWitness?
    func refreshReviewDragWitness(_ witness: RuntimeReviewDragSessionWitness) -> Bool
    func reserveReviewDrag(
        _ context: RuntimeReviewDragContext, witness: RuntimeReviewDragSessionWitness
    ) -> Bool
    func reviewContinuationPermit(
        after acknowledgement: PointerDragAcknowledgement
    ) -> RuntimeReviewContinuationPermit?
    func armPointerEffect(
        _ request: PointerEffectRequest, continuationPermit: RuntimeReviewContinuationPermit?
    ) -> Bool
    func performPointerEffect(
        _ request: PointerEffectRequest,
        continuationPermit: RuntimeReviewContinuationPermit,
        submissionAuthorization: PointerEffectSubmissionAuthorization?,
        submissionProbe: (@Sendable () -> Bool)?,
        submissionIsCurrent: (@Sendable () -> Bool)?,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission
    func setRuntimeDragInputPending(_ pending: Bool, for session: ProvisionalSessionToken)
    func performDrag(
        _ request: PointerDragRequest,
        reviewWitness: RuntimeReviewDragSessionWitness?,
        continuationPermit: RuntimeReviewContinuationPermit?,
        heldInput: RuntimeHeldInputAuthorization?,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void
    ) -> PointerEffectSubmission
    func invalidateDrag(_ owner: PointerDragOwner, completion: @escaping @Sendable (Bool) -> Void)
    func setObservationDragRetirementObserver(_ observer: (@Sendable (PointerDragOwner) -> Void)?)
}

/// A runtime-owned cancellation for one continued Free Mode pixel scroll,
/// line scroll or move request. Each cell is bound to one exact request and
/// one plan kind: `init(request:)` binds pixel scroll only,
/// `init(lineRequest:)` binds line scroll only (A96), `init(moveRequest:)`
/// binds move only. The small state lock arbitrates cancellation at the
/// adapter's final post gate; it is never held through native validation or
/// posting. A submission that wins that boundary keeps ordinary output
/// custody and cannot be retracted. Cancellation confers no posting or
/// session authority.
///
/// A104. A scroll cell also carries the kernel's claim for its step (see
/// `FreeModeScrollClaim`); the kernel judges it at the final claim. A scroll
/// cell without a claim never posts.
final class RuntimeFreeModeScrollCancellation: @unchecked Sendable {
    private enum State { case pending, cancelled, denied, submitting, retired }
    fileprivate enum Kind { case scroll, line, move }
    private let lock = NSLock()
    private var request: PointerEffectRequest
    fileprivate let kind: Kind
    fileprivate let claim: FreeModeScrollClaim?
    private var state = State.pending

    init(request: PointerEffectRequest, claim: FreeModeScrollClaim? = nil) {
        self.request = request; kind = .scroll; self.claim = claim
    }
    init(lineRequest request: PointerEffectRequest, claim: FreeModeScrollClaim? = nil) {
        self.request = request; kind = .line; self.claim = claim
    }
    init(moveRequest request: PointerEffectRequest, claim: FreeModeScrollClaim? = nil) {
        self.request = request; kind = .move; self.claim = claim
    }

    /// Bind the pending claim once, before dispatch. Cancellation may
    /// already have been requested and must remain in force.
    func bindLocation(of original: PointerEffectRequest, to bound: PointerEffectRequest) {
        lock.withLock {
            guard request == original, request.expectedPointerLocation == nil,
                  let point = bound.expectedPointerLocation, point.isFinite,
                  bound == PointerEffectRequest(effectID: original.effectID, session: original.session,
                    generations: original.generations, plan: original.plan,
                    completionPolicy: original.completionPolicy, routedAt: original.routedAt,
                    extendsSelection: original.extendsSelection, expectedPointerLocation: point)
            else { return }
            request = bound
        }
    }

    fileprivate func matches(_ request: PointerEffectRequest) -> Bool {
        guard lock.withLock({ self.request == request }),
              request.completionPolicy == .continueFreeModeSession else { return false }
        switch (kind, request.plan) {
        case (.scroll, .scrollOnly), (.line, .lineScrollOnly), (.move, .moveOnly): return true
        default: return false
        }
    }

    func cancel() { lock.withLock { if state == .pending { state = .cancelled } } }
    fileprivate var deniedSubmission: Bool { lock.withLock { state == .denied } }
    var didRetireWithoutOutput: Bool { lock.withLock { state == .retired } }

    fileprivate func beginSubmission() -> Bool {
        lock.withLock {
            if state == .cancelled { state = .denied }
            guard state == .pending else { return false }
            state = .submitting
            return true
        }
    }

    fileprivate func retireWithoutOutput() {
        lock.withLock { if state == .denied { state = .retired } }
    }
}

/// A104. What one Free Mode scroll step was made for. The kernel names it,
/// under its lock, when it names the step's holds, and judges it again under
/// that same lock at the step's final claim. Routing records every key under
/// that lock too, so a key routed before the claim always counts, even while
/// its handler still has work to do. The runtime only carries it.
struct FreeModeScrollClaim: Equatable, Sendable {
    fileprivate enum Basis: Equatable, Sendable {
        /// A line step owed to this exact scroll press (A96).
        case line(HeldPress)
        /// A pixel step for this vector, made at this vector revision.
        case pixel(FreeModeScrollVector, vectorRevision: UInt64)
        /// A112. A tick's pointer or drag move, made for exactly these held
        /// directions and speeds.
        case motion(HeldContributions)
    }
    fileprivate let basis: Basis
    /// The held-press clock when the step's basis began. A pointer-button
    /// press routed after it means the step was made before that press.
    fileprivate let since: UInt64
    /// The routing revision when the step was approved for planning.
    fileprivate let routedAt: UInt64
}

/// Round 13, item 1 (A111, A112). The classes of routed input that can
/// change what a pending output should do.
enum RoutedInputClass: CaseIterable, Sendable {
    /// A fresh Escape or other cancelling decision. It ends its session, so
    /// it refuses that session's planned output whenever it was planned.
    case cancel
    /// A change of the held movement directions or speed (A112).
    case motion
    /// A fresh pointer-button or drag-key press (A103, A104).
    case button
    /// A change of the held scroll vector (A103, A104).
    case scroll
    /// A fresh G or M: a change of mode.
    case scope
    /// A fresh key press with a modifier held.
    case modifier
}

/// One routing revision. Routing advances it under the kernel lock for every
/// input of a class above, before any handler runs, and records it for that
/// class. A planned output captures it when approved for planning; its final
/// decision, under the same lock, refuses the output if a relevant input was
/// routed since. A key routed before that decision therefore counts even
/// while its handler still has work to do. A123: an output that an input
/// commits (a click, a held drag's down) is approved at that input, so it
/// carries the revision that input was routed at through every asynchronous
/// step before the kernel accepts it.
struct RoutedInputRevisions: Sendable {
    private(set) var current: UInt64 = 0
    private var last: [RoutedInputClass: UInt64] = [:]
    mutating func record(_ input: RoutedInputClass) {
        current &+= 1
        last[input] = current
    }
    func routed(_ classes: Set<RoutedInputClass>, since revision: UInt64) -> Bool {
        classes.contains { (last[$0] ?? 0) > revision }
    }
}

/// The one relevance table: which routed input refuses each kind of planned
/// output at its final decision. Nothing refuses a release: an up is owed.
enum PlannedPointerOutput: Sendable {
    /// A planned down, or a planned move that aims one: clicks, a held
    /// drag's down, and pickup and Grid moves made as pointer effects. A
    /// refusal fails the output. (A Toggle pickup's down: see
    /// `dragRoutedInputAdmitsLocked`.)
    case press
    /// A tick's pointer or drag move, made for a direction and speed. A
    /// refusal withholds it: a drag keeps its owner and position.
    case motionStep
    /// A pixel scroll step, made for the held scroll vector (A104). A
    /// refusal withholds it.
    case pixelStep
    /// A line step, owed to its own scroll press (A96, A104) whatever other
    /// scroll keys do. A refusal withholds it.
    case lineStep
    /// Any up.
    case release

    var refusedBy: Set<RoutedInputClass> {
        switch self {
        case .press: [.cancel, .scope, .modifier]
        case .motionStep: [.cancel, .motion, .scope]
        case .pixelStep: [.cancel, .button, .scroll, .scope]
        case .lineStep: [.cancel, .button, .scope]
        case .release: []
        }
    }
}

/// Internal runtime seam; cancellation confers no posting or session authority.
protocol RuntimeFreeModeScrollControlling: AnyObject {
    /// F63. Hands on, once, why this session's Free Mode closed, if a key
    /// clash closed it. An explanation only (`FreeModeKeyClash`).
    func takeFreeModeKeyClash(for session: ProvisionalSessionToken) -> FreeModeKeyClash?
    /// R14. The runtime found a scroll direction beside a drag whose
    /// release it still owes (its key already let go, its output still in
    /// flight) and is about to close the session. This kernel decides
    /// whether that is a key clash, from its own routed keys, and if so
    /// ends the session through its one clash path. Returns the clash, or
    /// nil (then nothing here changed and the runtime's close goes on as
    /// before, unexplained).
    func failOpenForKeyClashWhileReleaseOwed(_ session: ProvisionalSessionToken) -> FreeModeKeyClash?
    func performPointerEffect(
        _ request: PointerEffectRequest,
        scrollCancellation: RuntimeFreeModeScrollCancellation,
        continuationPermit: RuntimeReviewContinuationPermit?,
        submissionAuthorization: PointerEffectSubmissionAuthorization?,
        submissionProbe: (@Sendable () -> Bool)?,
        submissionIsCurrent: (@Sendable () -> Bool)?,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission
}

/// Kernel-minted continuation of an already accepted runtime session after
/// its reviewed hold is positively released. Never exposed by review handles.
final class RuntimeReviewContinuationPermit: @unchecked Sendable {
    fileprivate let session: ProvisionalSessionToken
    fileprivate let lease: PointerEffectLease

    fileprivate init(session: ProvisionalSessionToken, lease: PointerEffectLease) {
        self.session = session
        self.lease = lease
    }
}

/// A revocable observation of the actual accepted kernel session and lease.
/// Reading this cell never enters the kernel or calls an injected provider.
final class RuntimeReviewDragSessionWitness: @unchecked Sendable {
    let session: ProvisionalSessionToken
    let lease: PointerEffectLease
    private let lock = NSLock()
    private var current = true
    private var reservation: RuntimeReviewDragContext?
    private var consumed = false

    init(session: ProvisionalSessionToken, lease: PointerEffectLease) {
        self.session = session
        self.lease = lease
    }

    var isCurrent: Bool { lock.withLock { current } }
    func invalidate() { lock.withLock { current = false } }

    func reserve(_ context: RuntimeReviewDragContext) -> Bool {
        lock.withLock {
            guard current, reservation == nil, context.session == session,
                  context.generations.configuration == lease.configurationGeneration,
                  context.generations.display == lease.displayGeneration,
                  context.generations.desktopContext == lease.desktopContextGeneration,
                  context.generations.capability == lease.capabilityGeneration
            else { return false }
            reservation = context
            return true
        }
    }

    func consume(_ context: RuntimeReviewDragContext) -> Bool {
        lock.withLock {
            guard current, !consumed, reservation == context else { return false }
            consumed = true
            return true
        }
    }

    func permits(_ request: PointerDragRequest) -> Bool {
        lock.withLock {
            guard current, consumed, let context = reservation,
                  context.session == request.session else { return false }
            switch request.operation {
            case .begin(let button):
                return button == context.button && request.generations == context.generations
            case .move(let owner, _), .release(let owner):
                return owner.session == context.session && owner.button == context.button &&
                    owner.generations == context.generations && owner.matches(request)
            }
        }
    }
}

protocol RuntimeDedicatedDragControlling: AnyObject {
    func prepareDedicatedDrag(_ press: DedicatedDragPress) -> Bool
    func authorizeDedicatedPickup(_ press: DedicatedDragPress) -> Bool
    func setDedicatedDragNavigation(free: Bool, session: ProvisionalSessionToken) -> Bool
}

/// A49. What the platform reads about one key right now.
public enum PhysicalKeyState: Equatable, Sendable {
    case down
    case up
    /// The key cannot be read, for example because it has no key code.
    case unknown
}

/// A49. The outcome of checking, before a tick that renews output from held
/// keys, that each key the tick relies on is still physically down.
struct HeldInputConfirmation: Equatable, Sendable {
    /// Release intents for movement, scroll and speed keys that are no longer
    /// positively down. The runtime applies them as it would their key-ups.
    var releases: [KernelInputIntent] = []
    /// A pointer-button or hold-to-drag key is no longer positively down. The
    /// kernel has already failed open; the runtime ends the session. No click
    /// or drop is made from a release nobody saw.
    var endsSession = false
    /// A57. Every read raced a key edge, so none was trusted and nothing was
    /// applied. The caller makes no output from it and checks again soon.
    var deferred = false
}

/// A56 and A71. When the next check of held keys is due, on the kernel
/// clock: within the stationary interval while any held key needs checking,
/// and no later than the earliest owner cutoff.
struct HeldInputCheckSchedule: Equatable, Sendable {
    /// From now; zero when a cutoff has already passed.
    var delayNanoseconds: UInt64
    /// The kernel clock time the check is due, to compare two schedules.
    var dueNanoseconds: UInt64
}

/// A57. The held directions, scroll directions and speeds that current
/// presses of the current interaction support.
struct HeldContributions: Equatable, Sendable {
    var directions: Set<FreeModeDirection> = []
    var scrollDirections: Set<FreeModeScrollDirection> = []
    var speeds: Set<FreeModeSpeedModifier> = []
}

/// A56. The hold that owns a pointer button, when an output depends on it.
enum HeldOwnerQuery: Equatable, Sendable {
    /// A Free Mode pointer-button key. With `clickable`, a press whose
    /// release was already seen still permits its own down: that is a click.
    case button(FreeModeButton, clickable: Bool)
    /// A dedicated drag's Hold key; a Toggle press owns nothing.
    case dedicated(DedicatedDragPress)
}

/// Internal runtime seam for A49, A56, A57 and A59. It grants no posting or
/// session authority; it can only refuse or withhold output.
protocol RuntimeHeldInputConfirming: AnyObject {
    func confirmHeldInput(for session: ProvisionalSessionToken) -> HeldInputConfirmation
    /// Whether this press still begins the current hold of its key.
    func isHeldPressCurrent(_ press: HeldPress, session: ProvisionalSessionToken) -> Bool
    /// What current presses support, or nil when the session is not accepted.
    func heldContributions(for session: ProvisionalSessionToken) -> HeldContributions?
    /// Names the current presses an output depends on, for its final check.
    func heldInputAuthorization(
        for session: ProvisionalSessionToken, owner: HeldOwnerQuery?,
        motion: HeldContributions, withholds: Bool
    ) -> HeldInputAuthorizationDecision
    /// A96. Names the one scroll press a line step is owed to, for its final
    /// check, or `.notHeld` once that exact press has ended or a check has
    /// read it as up. Its step is withheld, never failed.
    func heldInputAuthorization(
        for session: ProvisionalSessionToken, scrollPress: HeldPress
    ) -> HeldInputAuthorizationDecision
    /// When the next check of held keys is due, or nil when no live read is
    /// installed or no held key needs checking. It calls nothing else.
    func heldInputCheckSchedule(
        for session: ProvisionalSessionToken, periodicNanoseconds: UInt64
    ) -> HeldInputCheckSchedule?
    /// A81 and A94. `dueNanoseconds` as an absolute deadline on the kernel
    /// clock: its remaining time is read whenever the timer asks, takes no
    /// lock and calls nothing else.
    func heldInputCheckDeadline(until dueNanoseconds: UInt64) -> RuntimeDeadline
}

/// A56 and A59. Whether an output may be made from the holds it depends on.
enum HeldInputAuthorizationDecision {
    /// Every hold has a current press; they are checked again at the end.
    case authorized(RuntimeHeldInputAuthorization)
    /// A hold has no current press: the output is not made.
    case notHeld
    /// The session is no longer accepted. Holds decide nothing; the kernel
    /// refuses any output of that session and its usual failure ends it.
    case sessionInactive
}

/// A59. The current presses, published by the kernel under its lock at every
/// change and read by final checks that must not take the kernel lock.
///
/// A64. It is also the one record of which current presses a check has read
/// as not down. Every check records here, without the kernel lock and as
/// soon as each read is made (A70): the kernel's tick and stationary checks
/// and each output's final probe. Every decision to make, apply or admit
/// hold-dependent output consults it. A suspension lasts until the press
/// itself ends: no later read clears it.
///
/// A71. It also owns each suspended press's one cutoff: its first read as
/// not down plus the owner grace. Every decision that an owner's hidden
/// release ended its press (a check, its own routed release, the next
/// check's due time) compares the kernel clock, read after the cutoff, with
/// this cutoff. Its lock is a leaf: nothing is called while it is held.
///
/// A78. It also keeps the one positive record a click's down may follow:
/// the press of a pointer-button key whose own key-up the kernel routed
/// before its cutoff. Any other end of a press (cancellation, a re-press,
/// a late key-up, a hidden release, a mode change) leaves none, and every
/// fail-open or session end erases those already kept.
final class HeldPressLedger: @unchecked Sendable {
    private let lock = NSLock()
    private var current: [String: UInt64] = [:]
    /// The cutoff of each current press a check has read as not down.
    private var cutoffs: [HeldPress: UInt64] = [:]
    /// A78. Per key, the latest press its own timely key-up ended.
    private var released: [String: UInt64] = [:]
    func publish(_ presses: [String: UInt64]) {
        lock.withLock {
            current = presses
            cutoffs = cutoffs.filter { presses[$0.key.key] == $0.key.revision }
        }
    }
    /// `released`: ended by its own key-up, routed before its cutoff, with
    /// no fail-open or session end since. `ended`: any other end.
    enum PressState { case ended, released, live, suspended }
    func state(_ press: HeldPress) -> PressState {
        lock.withLock {
            guard current[press.key] == press.revision else {
                return released[press.key] == press.revision ? .released : .ended
            }
            return cutoffs[press] == nil ? .live : .suspended
        }
    }
    /// Current, and no check has read it as not down.
    func isLive(_ press: HeldPress) -> Bool { state(press) == .live }
    /// A78. Called by the kernel, under its lock, when it routes this
    /// press's own key-up before its cutoff. It replaces the key's earlier
    /// record; a press that is still current records nothing.
    func markReleased(_ press: HeldPress) {
        lock.withLock {
            guard current[press.key] != press.revision else { return }
            released[press.key] = press.revision
        }
    }
    /// A78. Cancellation: called by the kernel, under its lock, whenever
    /// its accepted session changes (every session end, fail-open, handoff
    /// and acceptance).
    func invalidateReleases() { lock.withLock { released.removeAll() } }
    /// A93. A fresh press of this key: the earlier press it ends, even one
    /// its own timely key-up already ended, keeps no release to click with.
    func forgetRelease(of key: String) { lock.withLock { _ = released.removeValue(forKey: key) } }
    /// A64 and A71. Records a read of this press as not down, made at
    /// `time` (the kernel clock read after the key was read). The earliest
    /// read sets the cutoff; an ended press records nothing.
    func suspend(_ press: HeldPress, at time: UInt64) {
        let (sum, overflow) = time.addingReportingOverflow(SafetyKernel.ownerReleaseGraceNanoseconds)
        let cutoff = overflow ? UInt64.max : sum
        lock.withLock {
            guard current[press.key] == press.revision else { return }
            if let recorded = cutoffs[press], recorded <= cutoff { return }
            cutoffs[press] = cutoff
        }
    }
    /// A71. When this current press's hidden release ends it, if a check
    /// has read it as not down.
    func cutoff(_ press: HeldPress) -> UInt64? { lock.withLock { cutoffs[press] } }
}

/// A56 and A59. The presses one output depends on, named when it is made and
/// checked again at its final live check: live reads in the blocking phase,
/// then the published presses in the bounded phase. It can only refuse.
final class RuntimeHeldInputAuthorization: @unchecked Sendable {
    private let lock = NSLock()
    let owner: HeldPress?
    let ownerIsClickable: Bool
    let motion: [HeldPress]
    /// Movement and scrolling are withheld without failing anything; a
    /// refused down or source move instead fails as any refusal does.
    let withholds: Bool
    /// A104. For a line or pixel step: what it was made for, which the
    /// runtime hands to the step's cancellation cell for the final claim.
    let scrollClaim: FreeModeScrollClaim?
    /// A112. For a tick's pointer or drag move: the directions and speeds it
    /// was made for, judged with the routed input at its final decision.
    let motionClaim: FreeModeScrollClaim?
    /// The routing revision when this output was approved for planning.
    let routedAt: UInt64
    private let ledger: HeldPressLedger
    private let physicalKeyState: (@Sendable (String) -> PhysicalKeyState)?
    /// The kernel's clock, which other kernel work also calls off its lock.
    private let now: () -> UInt64
    private var ownerReadUp = false
    private var motionReadUp = false

    init(owner: HeldPress?, ownerIsClickable: Bool, motion: [HeldPress], withholds: Bool,
         scrollClaim: FreeModeScrollClaim? = nil, motionClaim: FreeModeScrollClaim? = nil,
         routedAt: UInt64 = 0,
         ledger: HeldPressLedger, physicalKeyState: (@Sendable (String) -> PhysicalKeyState)?,
         now: @escaping () -> UInt64) {
        self.owner = owner
        self.ownerIsClickable = ownerIsClickable
        self.motion = motion
        self.withholds = withholds
        self.scrollClaim = scrollClaim
        self.motionClaim = motionClaim
        self.routedAt = routedAt
        self.ledger = ledger
        self.physicalKeyState = physicalKeyState
        self.now = now
    }

    /// Blocking phase: one live read of each key. A key that is not
    /// positively down is remembered, and (A64) recorded in the shared
    /// ledger, so every other output of that press is refused too. A70:
    /// each such read is recorded as soon as it is made, before the next
    /// key is read. This phase never refuses by itself.
    func probe() {
        guard let read = physicalKeyState else { return }
        var ownerUp = false
        var motionUp = false
        for press in (owner.map { [$0] } ?? []) + motion where read(press.key) != .down {
            ledger.suspend(press, at: now())
            if press == owner { ownerUp = true } else { motionUp = true }
        }
        lock.withLock {
            ownerReadUp = ownerReadUp || ownerUp
            motionReadUp = motionReadUp || motionUp
        }
    }

    /// Bounded phase: the published presses, every check's reads of them
    /// (A64) and this check's own reads. A change of the movement a step was
    /// made for (A87, A112) is judged by the kernel with its motion claim.
    func admits() -> Bool {
        let (ownerUp, motionUp) = lock.withLock { (ownerReadUp, motionReadUp) }
        var admitted = true
        if let owner {
            // A78. Only this press's own key-up, routed before its cutoff,
            // is its click's up. A press any check has read as up before
            // that key-up was routed refuses, and so does a press that
            // ended any other way: a missed click is preferable to a click
            // the person cancelled.
            switch ledger.state(owner) {
            case .released: admitted = ownerIsClickable
            case .live: admitted = !ownerUp
            case .suspended, .ended: admitted = false
            }
        }
        if admitted { admitted = !motionUp && motion.allSatisfy(ledger.isLive) }
        // A95. A refusal is only this check's answer. Whether a drag move it
        // refused was withheld is the adapter's answer (`.withheld`), which
        // the kernel and runtime consult; neither keeps a copy here.
        return admitted
    }
}

extension SafetyKernel: RuntimeHeldInputConfirming {}

public final class SafetyKernel: RuntimeDedicatedDragControlling, SafetyKernelControlling, RuntimePointerDragControlling, RuntimeFreeModeScrollControlling, @unchecked Sendable {
    private let monotonicNowNanoseconds: () -> UInt64
    private let nextSessionID: () -> String
    private let pointerEffectOutput: PointerEffectOutput
    private let operationalAuthority: @Sendable () -> OperationalAuthority
    /// Live read of a protected input context, such as macOS secure input,
    /// in which keys stop reaching Arpino. Read only where a session would
    /// open or be accepted, never on ordinary keys. Set once by the platform.
    private var protectedInputIsActive: (@Sendable () -> Bool)?
    private let personalPointerDiagnostic: (@Sendable (String) -> Void)?
    private let shutdownTimeoutNanoseconds: UInt64
    private let runtimeHeartbeatTimeoutNanoseconds: UInt64
    private let pointerOutputQueue = DispatchQueue(
        label: "works.merisi.arpino.pointer-output"
    )
    private let pointerCleanupQueue = DispatchQueue(
        label: "works.merisi.arpino.pointer-cleanup",
        qos: .userInteractive
    )
    private let pointerAcknowledgementQueue = DispatchQueue(
        label: "works.merisi.arpino.pointer-acknowledgement"
    )
    /// Serializes the final admission check with the native-post call. Settings
    /// preparation acquires this barrier before invalidating the safety epoch,
    /// so a stale output task cannot cross the cleanup proof boundary.
    private let pointerSubmissionBarrier = NSLock()
    private let lock = NSLock()

    private var started = false
    private var shuttingDown = false
    private var installedPolicy: IdleInputPolicy?
    private var safetyEpoch: UInt64 = 1
    private var provisionalSession: ProvisionalSessionToken? {
        didSet {
            // A48: every new pending session (chord, menu or gesture) starts
            // a new key-routing interaction. Its acceptance and a grid mode
            // handoff stay inside it.
            if let provisionalSession, provisionalSession != oldValue {
                keyRoutingInteraction &+= 1
            }
            // A66: a release belongs only to the session minted for it.
            provisionalGestureRelease = nil
        }
    }
    /// A66. The gesture release the pending session was minted for, if any.
    /// Acceptance rechecks its display after the protected-input read, and
    /// that no input followed it (A80).
    private var provisionalGestureRelease: ModifierGestureRelease?
    private var acceptedSession: ProvisionalSessionToken? {
        didSet {
            if acceptedSession != oldValue {
                // A78. The one place a release a click could follow is
                // erased: every session end, fail-open, handoff and new
                // acceptance passes here, so a release is only ever read
                // in the session that routed it.
                heldPressLedger.invalidateReleases()
                exitClickKey = nil
                practiceContainmentSession = nil
                quickSearchSession = nil
                lastGuidedMoveRelease = nil
                guidedMoveRequestID = nil
                invalidateReviewDragWitnessLocked()
                reservedReviewDragWitness = nil
            }
        }
    }
    /// The Quick Mode session that is searching by name, if any. While it is,
    /// letters and digits are search text and keep no other meaning.
    private var quickSearchSession: ProvisionalSessionToken?
    private var pendingGridModeHandoff: GridModeHandoff?
    private var pointerEffectLease: PointerEffectLease? {
        didSet {
            if pointerEffectLease != oldValue { invalidateReviewDragWitnessLocked() }
        }
    }
    private var reviewDragWitness: RuntimeReviewDragSessionWitness?
    // Retained as a session fence even after cancellation or lease loss.
    // Reconstructed public requests cannot escape by changing generations.
    private var reservedReviewDragWitness: RuntimeReviewDragSessionWitness?
    private var runtimeReviewContinuationPermit: RuntimeReviewContinuationPermit?
    private var armedPointerEffect: PointerEffectRequest?
    /// Bounded freshness for the accepted session, independent of outcome-cache
    /// eviction and lease rebinding. Only a newly accepted session resets it.
    private var highestArmedPointerRequestGeneration: UInt64 = 0
    private var dedicatedDragSession: ProvisionalSessionToken?
    /// F63. The session a key clash closed, and which clash. Written only by
    /// `failOpenForKeyClashLocked`; taken once by that session's retirement.
    /// Nothing that decides output reads it.
    private var freeModeKeyClash: (session: ProvisionalSessionToken, clash: FreeModeKeyClash)?
    private var dedicatedDragOrigin: DedicatedDragPress? {
        didSet {
            if let press = dedicatedDragOrigin, press != oldValue {
                mintHeldPressLocked(press.control.key)
                lastPointerButtonPressRevision = lastHeldPressRevision
                routedInput.record(.button)
            }
            publishHeldPressesLocked()
        }
    }
    private var latestDedicatedDragPress: DedicatedDragPress?
    private var dedicatedPickupPress: DedicatedDragPress?
    private var dedicatedPickupRequestID: String?
    /// True while an accepted stateless continuation retains its session and lease.
    private var pointerMoveContinuationActive = false
    private var activationAwaitingRelease = false
    private var activationOrigin: String?
    private var provisionalActivationConsumed = false
    private var consumedRoutingOrigins: Set<String> = []
    private var dialogOrigins: [String: ProvisionalSessionToken] = [:]
    private var earlyActionReleaseOrigins: Set<String> = []
    /// Keyed by physical key; each value is the immutable press origin its
    /// release must carry back, never a fresh lookup in current bindings.
    private var directActionOrigins: [String: DirectActionPress] = [:]
    private var gridRepeatOrigin: GridRepeatPress?
    private var nudgeDirectionOrigins: Set<String> = []
    // A57. Every change to a held key's routing state passes through these
    // observers: a new or changed hold mints a new press, and the current
    // presses are published for final checks that run without the lock.
    private var freeModeDirectionOrigins: [String: FreeModeDirection] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: freeModeDirectionOrigins)
            if freeModeDirectionOrigins != oldValue { routedInput.record(.motion) }
        }
    }
    private var freeModeScrollDirectionOrigins: [String: FreeModeScrollDirection] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: freeModeScrollDirectionOrigins)
            let vector = Self.freeModeScrollVector(of: Set(freeModeScrollDirectionOrigins.values))
            if vector != effectiveScrollVector {
                effectiveScrollVector = vector
                scrollVectorRevision &+= 1
                routedInput.record(.scroll)
            }
        }
    }
    private var exitClickKey: String?
    private var freeModeButtonOrigins: [String: FreeModeButton] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: freeModeButtonOrigins)
            if freeModeButtonOrigins.contains(where: { oldValue[$0.key] != $0.value }) {
                lastPointerButtonPressRevision = lastHeldPressRevision
                routedInput.record(.button)
            }
        }
    }
    /// A103, A104 and A106. The scroll vector the held scroll origins make
    /// (opposed keys cancel), and a revision that changes whenever that
    /// vector changes, even if it later returns. Only the origins' observer
    /// writes them, so every routed scroll key is counted under this lock.
    private var effectiveScrollVector: FreeModeScrollVector?
    private var scrollVectorRevision: UInt64 = 0
    /// A104. The held-press revision of the latest routed press that can
    /// begin a pointer down: a Free Mode pointer-button key or the dedicated
    /// drag key. A scroll step whose basis is older never posts.
    private var lastPointerButtonPressRevision: UInt64 = 0
    /// Round 13, item 1. The one routing revision (`RoutedInputRevisions`).
    private var routedInput = RoutedInputRevisions()
    /// A111. The latest session a fresh cancel was routed for. None of its
    /// planned output passes a final decision after that; owed ups still do.
    private var cancelRoutedSession: ProvisionalSessionToken?
    /// Keeps a second gesture out until the runtime has processed the exact
    /// first owner's release, including the post-up/pre-acknowledgement gap.
    /// This is only an input fence; it grants no posting or heartbeat authority.
    // The press is needed earlier than an adapter owner exists, including
    // while the first frame waits. Its up stops waiting on the begin or a
    // step when the kernel takes the release. Keep the session fence until
    // the runtime handles that release's acknowledgement (A118).
    private var runtimeDragInput: (session: ProvisionalSessionToken, press: HeldPress?)?
    private var freeModeSpeedOrigins: [String: FreeModeSpeedModifier] = [:] {
        didSet {
            reviseHeldPressesLocked(from: oldValue, to: freeModeSpeedOrigins)
            if freeModeSpeedOrigins != oldValue {
                routedInput.record(.motion)
                // A prepared pixel must not inherit a different held speed.
                if effectiveScrollVector != nil {
                    scrollVectorRevision &+= 1
                    routedInput.record(.scroll)
                }
            }
        }
    }
    /// A57. The revision of the press that began each held key's current
    /// routing state. Only `mintHeldPressLocked` writes it.
    private var heldPressRevisions: [String: UInt64] = [:]
    private var lastHeldPressRevision: UInt64 = 0
    private var freeModeButtonReleaseDebt: Set<String> = []
    private var nudgeInputState: NudgeInputState?
    private var guidedMoveRequestID: String?
    private var lastGuidedMoveRelease: GuidedMoveRelease?
    private var freeModeInputActive = false
    /// The one accepted Practice session whose opaque stage owns input.
    /// Cleared whenever the accepted session changes, including fail-open.
    private var practiceContainmentSession: ProvisionalSessionToken?
    private var freeModeMotionPrepared = false
    private var inputAdmissionSuppressed = false
    private var passedThroughHeldKeys: Set<String> = []
    /// Where a key's routing state began. `.settled` marks state kept only
    /// to balance a release already known to have happened (A49).
    private enum KeyOrigin: Equatable {
        case interaction(UInt64)
        case settled
    }
    /// A48. Advanced by every new pending session; the idle interval after an
    /// interaction keeps its number until the next one begins.
    private var keyRoutingInteraction: UInt64 = 0
    /// The interaction in which each key believed held got its routing
    /// state. Kept only for those keys.
    private var keyOrigins: [String: KeyOrigin] = [:]
    /// A49. Counts eligible key events, so a live key read taken outside
    /// the lock can tell that no edge arrived while it ran.
    private var keyEventSequence: UInt64 = 0
    /// A49. The live state of a key, by name. Nil until the platform
    /// installs it; the app does so at launch.
    private var physicalKeyState: (@Sendable (String) -> PhysicalKeyState)?
    /// A59. The current presses, for final checks made without this lock.
    let heldPressLedger = HeldPressLedger()
    /// Counts protected gaps, detected or proven by a hidden release, so the
    /// modifier-gesture monitor can rebuild its held-input baseline.
    private var protectedGapSequence: UInt64 = 0
    private var sessionOutcomes: [
        ProvisionalSessionToken: SessionOperationOutcomes
    ] = [:]
    private var sessionOutcomeOrder: [ProvisionalSessionToken] = []
    private var pointerEffectRecords: [String: PointerEffectRecord] = [:]
    private var pointerEffectOutcomeOrder: [String] = []
    private var postedPointerButtonOwners: [
        PointerButton: PostedPointerOwner
    ] = [:] {
        didSet {
            pointerReleaseDebtSequence &+= 1
            // Every mutation is under `lock`; the observer runs off it.
            guard !oldValue.isEmpty, postedPointerButtonOwners.isEmpty else { return }
            pointerReleaseDebtMaySettleLocked()
        }
    }
    /// Press submissions admitted and not yet returned from the adapter. A
    /// press may already be posted natively before it is recorded above, so
    /// release debt is settled only when this is zero and the ledger empty.
    private var unresolvedPointerPressSubmissions = 0 {
        didSet {
            pointerReleaseDebtSequence &+= 1
            guard oldValue > 0, unresolvedPointerPressSubmissions == 0 else { return }
            pointerReleaseDebtMaySettleLocked()
        }
    }
    /// A61. Advances under `lock` on every change to the release debt (the
    /// ledger or the unresolved presses), so two reads can tell whether
    /// debt came and went between them.
    private var pointerReleaseDebtSequence: UInt64 = 0
    private var pointerReleaseConfirmationObserver: (@Sendable () -> Void)?
    private var observationDragRetirementObserver: (@Sendable (PointerDragOwner) -> Void)?
    private var dragLifecycle: KernelDragLifecycle?
    private var dragRequestInFlight: PointerDragRequest?
    private var dragReleaseReservation: UUID?
    private var dragRecords: [String: KernelDragRecord] = [:]
    private var dragOutcomeOrder: [String] = []
    private var inFlightPointerSubmissions = 0
    private var pointerCleanupReleasesInFlight = 0
    private var runtimeHeartbeatDeadlineNanoseconds: UInt64?
    /// True from the moment a session is accepted, or a grid mode handoff is
    /// pending, until it ends or fails open. Only then does the heartbeat
    /// lease matter: every freshness check first requires that accepted
    /// session or pending handoff. Changed only under `lock`, and every
    /// change is announced to the observer.
    private var runtimeHeartbeatExposureActive = false {
        didSet {
            guard oldValue != runtimeHeartbeatExposureActive else { return }
            runtimeHeartbeatExposureObserver?(runtimeHeartbeatExposureActive)
        }
    }
    private var runtimeHeartbeatExposureObserver: (@Sendable (Bool) -> Void)?
    private var runtimeHeartbeatTripped = false
    private var runtimeHeartbeatTripNotificationPending = false
#if DEBUG
    /// Counts each production input-stream disconnection under `lock`, so a
    /// tap-disable diagnostic can bind its before/after proof to one step.
    private var tapDisableDisconnectSequence: UInt64 = 0
    private var tapDisableLastDisconnect: SafetyKernelTapDisableDisconnectTransition?
#endif

    private static let maximumRecordedSessionOutcomes = 2_048
    private static let maximumCleanupRecoveryAttempts = 3

    public init(
        monotonicNowNanoseconds: @escaping () -> UInt64,
        nextSessionID: @escaping () -> String,
        pointerEffectOutput: PointerEffectOutput = UnavailablePointerEffectOutput(),
        operationalAuthority: @escaping @Sendable () -> OperationalAuthority,
        personalPointerDiagnostic: (@Sendable (String) -> Void)? = nil,
        shutdownTimeoutNanoseconds: UInt64 = 250_000_000,
        runtimeHeartbeatWatchdogTiming: RuntimeHeartbeatWatchdogTiming =
            .production
    ) {
        self.monotonicNowNanoseconds = monotonicNowNanoseconds
        self.nextSessionID = nextSessionID
        self.pointerEffectOutput = pointerEffectOutput
        self.operationalAuthority = operationalAuthority
        self.personalPointerDiagnostic = personalPointerDiagnostic
        self.shutdownTimeoutNanoseconds = shutdownTimeoutNanoseconds
        self.runtimeHeartbeatTimeoutNanoseconds =
            runtimeHeartbeatWatchdogTiming.timeoutNanoseconds
    }

    /// Read-only evidence surface for validation harnesses and shutdown tests.
    /// Stateless terminal delivery is gated on an empty ledger. A confirmed
    /// drag hold intentionally retains its owner-bound entry until release.
    /// The runtime reports each Quick Mode typing change, so key routing and the
    /// visible search state cannot disagree. A stale session is ignored.
    public func setQuickSearchActive(_ active: Bool, for session: ProvisionalSessionToken) {
        lock.withLock {
            if active {
                if acceptedSession == session { quickSearchSession = session }
            } else if quickSearchSession == session {
                quickSearchSession = nil
            }
        }
    }

    public var pointerButtonCleanupLedgerIsEmpty: Bool {
        lock.withLock { postedPointerButtonOwners.isEmpty }
    }

    public var pointerReleaseDebtIsSettled: Bool {
        lock.withLock { pointerReleaseDebtIsSettledLocked }
    }

    private var pointerReleaseDebtIsSettledLocked: Bool {
        postedPointerButtonOwners.isEmpty && unresolvedPointerPressSubmissions == 0
    }

    /// A61. The release debt and its change count, read together.
    public struct ReleaseDebtSnapshot: Equatable, Sendable {
        public let isSettled: Bool
        public let sequence: UInt64
    }

    /// A61. One read of the release debt, for judging an interruption
    /// across the moment output closes.
    public var pointerReleaseDebtSnapshot: ReleaseDebtSnapshot {
        lock.withLock {
            ReleaseDebtSnapshot(
                isSettled: pointerReleaseDebtIsSettledLocked,
                sequence: pointerReleaseDebtSequence
            )
        }
    }

    /// Called on the acknowledgement queue, never under the kernel lock,
    /// each time the release debt settles: whichever cleanup pass or release
    /// empties the ledger with no press unresolved, or whichever press
    /// resolves last with the ledger empty, including a refused one that
    /// never posted.
    public func setPointerReleaseConfirmationObserver(_ observer: (@Sendable () -> Void)?) {
        lock.withLock { pointerReleaseConfirmationObserver = observer }
    }

    private func pointerReleaseDebtMaySettleLocked() {
        guard pointerReleaseDebtIsSettledLocked,
              let observer = pointerReleaseConfirmationObserver else { return }
        pointerAcknowledgementQueue.async { observer() }
    }

#if DEBUG
    private var permissionReturnRetryDecidedHook: (@Sendable () -> Void)?

    /// Test seam: runs once, with no kernel lock held, after the
    /// permission-return retry has decided to run and before its cleanup
    /// pass is queued.
    func onPermissionReturnRetryDecidedForTests(_ hook: @escaping @Sendable () -> Void) {
        lock.withLock { permissionReturnRetryDecidedHook = hook }
    }

    /// Waits for every cleanup pass queued so far.
    func drainPointerCleanupForTests() {
        pointerCleanupQueue.sync {}
    }

    /// Waits for every pointer effect and drag step queued so far, then for
    /// the cleanup and acknowledgement work they queued.
    func drainPointerOutputForTests() {
        pointerOutputQueue.sync {}
        pointerCleanupQueue.sync {}
        pointerAcknowledgementQueue.sync {}
    }

    /// Waits for every acknowledgement and notification queued so far.
    func drainPointerAcknowledgementsForTests() {
        pointerAcknowledgementQueue.sync {}
    }

    /// A118. Test seam: holds every acknowledgement and notification queued
    /// after this call until the returned release runs, so a test can act
    /// between the kernel's own accounting of an output (an up already
    /// removed from the ledger) and the runtime's handling of it.
    func holdPointerAcknowledgementsForTests() -> @Sendable () -> Void {
        let held = DispatchSemaphore(value: 0)
        pointerAcknowledgementQueue.async { held.wait() }
        return { held.signal() }
    }

    private var retirementDecidedHook: (@Sendable () -> Void)?

    /// Test seam: runs once, with no kernel lock held, after a retirement
    /// (fail-open, protected input, watchdog, stream loss, stop or admission
    /// suppression) froze its cleanup targets and before the pass is queued.
    func onRetirementDecidedForTests(_ hook: @escaping @Sendable () -> Void) {
        lock.withLock { retirementDecidedHook = hook }
    }

    private var failedDragCleanupHook: (@Sendable () -> Void)?
    private var failOpenCleanupPassHook: (@Sendable () -> Void)?

    /// A92. Test seam: runs once on the output queue, with no kernel lock
    /// held, after a failed drag step froze its cleanup targets, and any
    /// fail-open it caused queued its own pass, before its own bounded
    /// cleanup runs.
    func onFailedDragCleanupForTests(_ hook: (@Sendable () -> Void)?) {
        lock.withLock { failedDragCleanupHook = hook }
    }

    /// A92. Test seam: runs once on the cleanup queue, with no kernel lock
    /// held, when a cleanup pass queued by fail-open starts, before it
    /// releases anything.
    func onFailOpenCleanupPassForTests(_ hook: (@Sendable () -> Void)?) {
        lock.withLock { failOpenCleanupPassHook = hook }
    }

    private var plannedPrimitiveResultHook: (
        @Sendable (PointerEffectPrimitive, PointerPrimitiveOutputResult) -> Void
    )?

    /// Test seam: runs on the output queue, with no kernel lock held, after
    /// the adapter returned a planned click primitive's result and before
    /// the kernel accounts for it.
    func onPlannedPrimitiveResultForTests(
        _ hook: (@Sendable (PointerEffectPrimitive, PointerPrimitiveOutputResult) -> Void)?
    ) {
        lock.withLock { plannedPrimitiveResultHook = hook }
    }

    private var awaitingPointerOutputSettlementHook: (@Sendable () -> Void)?

    /// A108. Test seam: runs once on the cleanup queue, with no kernel lock
    /// held, when Settings preparation or shutdown found that the output
    /// queue still owes a release's result and is about to wait for it.
    func onAwaitingPointerOutputSettlementForTests(_ hook: (@Sendable () -> Void)?) {
        lock.withLock { awaitingPointerOutputSettlementHook = hook }
    }

    /// A127. The two cleanup passes of Settings preparation and shutdown.
    enum SettlementPassForTests: Sendable { case first, second }

    private var settlementPassHook: (@Sendable (SettlementPassForTests) -> Void)?

    /// A127. Test seam: runs on the cleanup queue, with no kernel lock held,
    /// as each pass of Settings preparation or shutdown starts, before it
    /// takes its targets. Stays installed until replaced.
    func onSettlementPassForTests(_ hook: (@Sendable (SettlementPassForTests) -> Void)?) {
        lock.withLock { settlementPassHook = hook }
    }

    private func settlementPassStartsForTests(_ pass: SettlementPassForTests) {
        lock.withLock { settlementPassHook }?(pass)
    }

    private var interactiveSettingsTimeoutForTests: (@Sendable () -> Void)?

    /// A127. Test seam: runs the latest Settings preparation's timer now,
    /// the same work its bounded timer does when it fires.
    func fireInteractiveSettingsTimeoutForTests() {
        lock.withLock { interactiveSettingsTimeoutForTests }?()
    }
#endif

    /// Installs the live protected-input read. While it reports true no
    /// session opens, from a key, a modifier gesture or a menu command, and
    /// none is accepted, and no planned press, move or scroll is posted: the
    /// last check before each post reads it too. Retiring an open session
    /// promptly is the platform's job, through its guard and the runtime.
    public func setProtectedInputProbe(_ probe: @escaping @Sendable () -> Bool) {
        lock.withLock { protectedInputIsActive = probe }
    }

    /// A positive read also marks a protected gap: protection may be hiding
    /// releases of keys believed held.
    private func protectedInputActiveLocked() -> Bool {
        guard protectedInputIsActive?() == true else { return false }
        markProtectedGapLocked()
        return true
    }

    /// The live protected-input read for pointer output, taken without the
    /// kernel lock: the read can block on the system, and cancellation,
    /// Pause, Emergency and Quit must never wait for it. A positive read
    /// marks the protected gap, as `protectedInputActiveLocked` does.
    private func protectedInputReadsActive() -> Bool {
        guard let probe = lock.withLock({ protectedInputIsActive }), probe() else { return false }
        lock.withLock { markProtectedGapLocked() }
        return true
    }

    /// The protected-input read before a planned click press, move or scroll
    /// is posted. Protection found here (it can begin between the platform
    /// guard's polls) revokes the session and nothing is posted. The
    /// revocation applies only while the request is still executable, so a
    /// request already retired stops there and a newer session is never
    /// revoked by an old read; the failed request's own completion releases
    /// anything held. Releases never come here: a button that may be held is
    /// always let go. Drags refuse through the same read and revoke in
    /// `executeDrag`.
    private func protectedInputRevokesPlannedOutput(_ request: PointerEffectRequest) -> Bool {
        guard protectedInputReadsActive() else { return false }
        lock.withLock {
            if isExecutablePointerEffectRequest(request) { forceFailOpenLocked() }
        }
        return true
    }

    /// Lets the platform run its watchdog and safety polls at full pace
    /// exactly while a session is exposed, and slowly otherwise.
    ///
    /// The observer is called under the kernel's lock, on whichever thread
    /// changed the exposure, in the order the changes happened. It must
    /// return at once and must never call back into the kernel: rearm a timer
    /// or queue work, nothing more. It is told the current state when set.
    /// Set once, before `start`.
    public func setRuntimeHeartbeatExposureObserver(
        _ observer: (@Sendable (Bool) -> Void)?
    ) {
        lock.withLock {
            runtimeHeartbeatExposureObserver = observer
            observer?(runtimeHeartbeatExposureActive)
        }
    }

    public func start() {
        let cleanupTargets = lock.withLock { () -> [PointerButton: PostedPointerOwner]? in
            guard !shuttingDown else { return nil }
            if !started {
                runtimeHeartbeatTripped = false
                runtimeHeartbeatTripNotificationPending = false
                runtimeHeartbeatExposureActive = false
                runtimeHeartbeatDeadlineNanoseconds = runtimeHeartbeatDeadline(
                    after: monotonicNowNanoseconds()
                )
            }
            started = true
            return postedPointerButtonOwners.isEmpty ? nil : pointerCleanupTargetsLocked()
        }
        if let cleanupTargets { schedulePointerCleanupRecovery(targets: cleanupTargets) }
    }

    public func installIdlePolicy(_ policy: IdleInputPolicy) {
        lock.withLock {
            if (dedicatedDragSession != nil || dragLifecycle != nil || freeModeMotionPrepared || pointerMoveContinuationActive || pendingGridModeHandoff != nil), installedPolicy != policy {
                forceFailOpenLocked()
            }
            if installedPolicy?.freeActivation != policy.freeActivation, provisionalSession?.opensFreeMode == true {
                forceFailOpenLocked()
            }
            if installedPolicy?.freeActivation != policy.freeActivation || installedPolicy?.activation != policy.activation || installedPolicy?.windowActivation != policy.windowActivation || installedPolicy?.quickActivation != policy.quickActivation || installedPolicy?.dialogActivation != policy.dialogActivation || installedPolicy?.activationGestures != policy.activationGestures {
                // The old origin keeps its routing custody until key-up. A
                // newly installed chord cannot inherit its release intent.
                activationAwaitingRelease = false
                dialogOrigins.removeAll()
            }
            installedPolicy = policy
        }
    }

    public func setInputAdmissionSuppressed(_ isSuppressed: Bool) {
        guard isSuppressed else {
            lock.withLock { inputAdmissionSuppressed = false }
            return
        }
        retireAndScheduleCleanup {
            inputAdmissionSuppressed = true
            forceFailOpenLocked()
            passedThroughHeldKeys.formUnion(consumedRoutingOrigins)
            consumedRoutingOrigins.removeAll(keepingCapacity: true)
        }
    }

    public func prepareForInteractiveSettings(
        completion: @escaping @Sendable (
            SafetyKernelInteractiveSettingsPreparationResult
        ) -> Void
    ) {
        let gate = InteractiveSettingsPreparationResultGate(
            completion: completion
        )
        // A127. Retire now, and remember where this retirement ends. Both
        // cleanup passes of this preparation release only holds of sessions
        // retired by then. A session admitted later (after the timer has
        // answered and an explicit recovery, or after Resume) has a newer
        // epoch, so a pass that runs late never retires it and never sends a
        // recovery up for its click or drag.
        let retiredBefore = lock.withLock { () -> UInt64 in
            forceFailOpenLocked()
            return safetyEpoch
        }
        pointerCleanupQueue.async { [weak self] in
            guard let self else {
                gate.resolve(.cleanupUncertain)
                return
            }
#if DEBUG
            self.settlementPassStartsForTests(.first)
#endif
            // A submission admitted before the retirement finishes, and
            // records its owner, before this barrier is free.
            self.pointerSubmissionBarrier.lock()
            let cleanupTargets = self.lock.withLock {
                self.pointerCleanupTargetsLocked(retiredBefore: retiredBefore)
            }
            self.pointerSubmissionBarrier.unlock()
            self.runPointerCleanupRecovery(targets: cleanupTargets)
            self.decideAfterPointerCleanup(
                retiredBefore: retiredBefore,
                isSafeLocked: { $0.interactiveSettingsIsSafeLocked() }
            ) { safe in
                gate.resolve(safe ? .safeToProceed : .cleanupUncertain)
            }
        }
        let boundedDelay = Int(min(
            shutdownTimeoutNanoseconds,
            UInt64(Int.max)
        ))
        let timeout: @Sendable () -> Void = { gate.resolve(.cleanupUncertain) }
#if DEBUG
        lock.withLock { interactiveSettingsTimeoutForTests = timeout }
#endif
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + .nanoseconds(boundedDelay),
            execute: timeout
        )
    }

    public func beginNudgeInput(
        originKey: String,
        permitsWASD: Bool
    ) -> Bool {
        lock.withLock {
            guard
                started,
                acceptedSession != nil,
                !originKey.isEmpty,
                consumedRoutingOrigins.contains(originKey)
            else {
                return false
            }
            nudgeInputState = NudgeInputState(
                originKey: originKey,
                permitsWASD: permitsWASD
            )
            return true
        }
    }

    public func endNudgeInput() {
        lock.withLock { nudgeInputState = nil }
    }

    public func setFreeModeInputActive(_ isActive: Bool) {
        lock.withLock { setFreeModeInputActiveLocked(isActive) }
    }

    public func setPracticeInputContainment(for token: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            guard started, !shuttingDown, !inputAdmissionSuppressed,
                  !runtimeHeartbeatTripped,
                  acceptedSession == token,
                  token.safetyEpoch == safetyEpoch,
                  token.activationScope == .pointerSelectedDisplay,
                  token.launchMode == .grid,
                  operationalAuthority().permitsPointerPosting
            else { return false }
            practiceContainmentSession = token
            return true
        }
    }

    /// Function keys keep their system meaning and still end Practice.
    private static let practiceUncontainedKeys: Set<String> = Set((1...12).map { "F\($0)" })

    /// Practice-only: only reached where this accepted session would pass a
    /// key to the app hidden behind its opaque stage. Shortcuts with Command,
    /// Control, Option or Function, and every earlier pass-through (secure
    /// input, permission loss, suppression, held keys) are unchanged. The
    /// consumed origin keeps the release balanced.
    private func practiceContainedDecisionLocked(
        _ event: NormalizedInputEvent, session: ProvisionalSessionToken
    ) -> KernelInputDecision? {
        guard practiceContainmentSession == session,
              event.phase == .down,
              event.modifiers.isSubset(of: [.shift]),
              !Self.practiceUncontainedKeys.contains(event.physicalKey)
        else { return nil }
        consumedRoutingOrigins.insert(event.physicalKey)
        return KernelInputDecision(
            routing: .consume,
            intent: event.isRepeat ? .none : .practiceContainedKey,
            session: session)
    }

    /// Marks an already admitted, explicitly opted-in runtime session as
    /// requiring authenticated mode handoff, even before its first move arms.
    /// This does not enable input admission or any output capability.
    public func prepareFreeModeMotion(for token: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            guard started, !shuttingDown, !inputAdmissionSuppressed,
                  acceptedSession == token, pointerEffectLease?.session == token,
                  token.safetyEpoch == safetyEpoch,
                  operationalAuthority().permitsPointerPosting,
                  runtimeHeartbeatIsFreshLocked(at: monotonicNowNanoseconds())
            else { return false }
            freeModeMotionPrepared = true
            return true
        }
    }

    private func setFreeModeInputActiveLocked(_ isActive: Bool) {
        if !isActive, pointerMoveContinuationActive || dragLifecycle != nil {
            forceFailOpenLocked()
            return
        }
        freeModeInputActive = isActive
        if !isActive {
            invalidateReviewDragWitnessLocked()
            freeModeMotionPrepared = false
            runtimeDragInput = nil
        }
        if isActive { nudgeInputState = nil }
    }

    func setRuntimeDragInputPending(_ pending: Bool, for session: ProvisionalSessionToken) {
        lock.withLock {
            if pending {
                guard acceptedSession == session, freeModeInputActive else { return }
                let press = freeModeButtonOrigins.keys.first.flatMap(currentHeldPressLocked)
                runtimeDragInput = (session, press)
            } else if runtimeDragInput?.session == session {
                runtimeDragInput = nil
            }
        }
    }

    func prepareDedicatedDrag(_ press: DedicatedDragPress) -> Bool {
        lock.withLock {
            guard latestDedicatedDragPress == press, acceptedSession == press.session,
                  press.session.launchMode == .grid, pointerEffectLease?.session == press.session,
                  installedPolicy?.inOverlayActions.dragControl == press.control,
                  !inputAdmissionSuppressed, !shuttingDown,
                  dragLifecycle == nil, armedPointerEffect == nil,
                  postedPointerButtonOwners.isEmpty,
                  operationalAuthority().permitsPointerPosting else { return false }
            // A106. Scroll ownership is settled before any pickup output. A
            // live Free Mode scroll direction refuses the drag (routing has
            // already closed Free Mode if the drag key is still down). Every
            // other scroll origin, a neutral pair or one left from before
            // Grid, is dropped: the drag never reads it, and no key-up can
            // later give it a direction that drops the item.
            guard !(freeModeInputActive && effectiveScrollVector != nil) else { return false }
            freeModeScrollDirectionOrigins.removeAll(keepingCapacity: true)
            dedicatedDragSession = press.session
            nudgeInputState = nil
            return true
        }
    }

    func authorizeDedicatedPickup(_ press: DedicatedDragPress) -> Bool {
        lock.withLock {
            guard dedicatedDragSession == press.session, latestDedicatedDragPress == press,
                  acceptedSession == press.session, pointerEffectLease?.session == press.session,
                  dragLifecycle == nil, armedPointerEffect == nil,
                  postedPointerButtonOwners.isEmpty, dedicatedPickupPress == nil,
                  operationalAuthority().permitsPointerPosting else { return false }
            dedicatedPickupPress = press
            return true
        }
    }

    func setDedicatedDragNavigation(free: Bool, session: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            guard dedicatedDragSession == session, acceptedSession == session,
                  dragRequestInFlight == nil, armedPointerEffect == nil else { return false }
            // Explicit same-owner navigation; never invokes ordinary G handoff.
            freeModeInputActive = free
            freeModeDirectionOrigins.removeAll()
            freeModeSpeedOrigins.removeAll()
            return true
        }
    }

    public func observeInput(_ event: NormalizedInputEvent) -> KernelInputDecision {
        // A123. Every decision leaves stamped with the routing revision once
        // it was routed, after what routing recorded for it, so an output it
        // commits is judged against every relevant key routed after it.
        lock.withLock { observeInputLocked(event).routed(at: routedInput.current) }
    }

    private func observeInputLocked(_ event: NormalizedInputEvent) -> KernelInputDecision {
        guard event.eligibility == .eligibleSessionInput else {
            return .passThrough
        }
        let key = event.physicalKey
        keyEventSequence &+= 1
        // A93. A second press of a key cancels a click of that key whose
        // down is not posted yet, however the press itself is routed
        // (to the app, while the first gesture still owns the runtime).
        if event.phase == .down, !event.isRepeat {
            heldPressLedger.forgetRelease(of: key)
            // From admission until completion, any other command revokes
            // Return's authority, even if the runtime has yet to see it.
            if let exitClickKey, let session = acceptedSession {
                heldPressLedger.forgetRelease(of: exitClickKey)
                self.exitClickKey = nil
                // Preserve ownership of every pending release. The next
                // foreground key passes through unless already consumed.
                let consumed = consumedRoutingOrigins.contains(key) || key == "Escape"
                if consumed { consumedRoutingOrigins.insert(key) }
                else { passedThroughHeldKeys.insert(key) }
                let cancellation = KernelInputDecision(routing: consumed ? .consume : .passThrough,
                                                       intent: .cancel, session: session)
                recordRoutedInputLocked(event, cancellation)
                return cancellation
            }
        }

        // A49. This key read as up before a tick and its release was
        // applied then. A late release or repeat of that hold only
        // balances it: consumed, with no second meaning. A mark left
        // after its balance was cleared elsewhere means nothing.
        if keyOrigins[key] == .settled, event.phase == .up || event.isRepeat {
            if keyHistoryBelievesHeldLocked(key) {
                if event.phase == .up { dropKeyHistoryLocked(key) }
                return KernelInputDecision(routing: .consume)
            }
            keyOrigins.removeValue(forKey: key)
        }

        // A fresh (non-repeat) press of a key still believed held proves
        // that its release was hidden, for example by secure input while
        // nothing watches for it, whenever that state is inherited: the
        // kernel is idle, or the state began in an earlier interaction
        // (an ended session or the idle interval before this one), or its
        // release is already known (A49). No gap marker or positive
        // reading is needed: the old balance is dropped, the proof counts
        // as a gap, and this press routes as new, so the first Escape of a
        // new grid always cancels it (A48). A repeat or a release keeps the
        // balance of a key really held. A second press of a key pressed in
        // this same interaction is handled below (A64, A70).
        if event.phase == .down, !event.isRepeat, keyHistoryBelievesHeldLocked(key),
           keyHistoryIsIdleLocked || keyOrigins[key] != .interaction(keyRoutingInteraction) {
            markProtectedGapLocked()
            dropKeyHistoryLocked(key)
        }
        // A64 and A70. A fresh press of a key whose current press is
        // still believed held proves that press's release was hidden.
        // The old press is never continued by the new one. An owner
        // (pointer button or Hold drag) is retired whether or not a
        // check has read its release yet, so a check that is still
        // reading cannot lose that release to this press: the session
        // ends and its button gets the owner-bound cleanup up; this press
        // starts nothing and its own release stays consumed.
        //
        // A79 and A86. A movement, scroll or speed key in Free Mode input
        // ends its old press too, whether or not a check has read it as
        // up yet: its routing state is dropped and this press is routed
        // as any new press is, under the same eligibility. The one
        // routing decision therefore owns both cases:
        // - An ordinary press of the key (no modifier, not a repeat)
        //   begins the same hold again with a new press. A read of the
        //   old press, recorded before or after this, never ends it,
        //   and the runtime applies the hold again only if it was
        //   released: no second step, scroll or speed (A79).
        // - Any other press, such as Command+A, is not a movement,
        //   scroll or speed command and begins nothing. It goes where
        //   policy sends any such press, normally to the foreground app
        //   with its own release, and the old hold is released in the
        //   runtime as its hidden key-up would have released it (A86).
        //   A dedicated drag instead cancels with owner-bound cleanup.
        // Outside Free Mode input a held key drives no output; one whose
        // press a check has read as up drops its old hold and routes as
        // new, as before.
        //
        // A122. A Toggle drag key's press is outstanding until its own
        // key-up: that tap's up picks up or drops. A fresh press of the
        // key before that proves the up was lost, so the gesture is
        // revoked here, as an owner's is, before the consumed-key route
        // could pass the new tap's up to the old press. The runtime
        // discards the saved source with the session, a held item gets
        // only its owner-bound release, and this tap's up only balances
        // its key. A repeat keeps the press; a tap after a complete one
        // routes as new (a latched drag's drop).
        var endedHold: (release: KernelInputIntent, session: ProvisionalSessionToken)?
        if event.phase == .down, !event.isRepeat, let press = currentHeldPressLocked(key) {
            if heldOwnerKeysLocked().contains(key) || dedicatedDragOrigin?.control.key == key {
                markProtectedGapLocked()
                let session = acceptedSession
                consumedRoutingOrigins.insert(key)
                forceFailOpenLocked()
                return KernelInputDecision(routing: .consume, intent: .cancel, session: session)
            }
            if let session = acceptedSession, freeModeInputActive,
               let release = heldMotionIntentLocked(key).flatMap(Self.releaseOfHeldMotion) {
                // As before, only a press a check has read as up counts
                // as a gap; a second press of a live one proves nothing.
                if !heldPressLedger.isLive(press) { markProtectedGapLocked() }
                dropKeyHistoryLocked(key)
                endedHold = (release, session)
            } else if !heldPressLedger.isLive(press) {
                markProtectedGapLocked()
                dropKeyHistoryLocked(key)
            }
        }
        // A71. An owner's own release routed at or after its cutoff
        // grants nothing: no click or drop. The session ends first, so
        // its button gets only the owner-bound cleanup up, and the
        // release then only balances its key.
        let lateOwnerRelease = event.phase == .up && ownerCutoffHasPassedLocked(key)
        let lateOwnerSession = acceptedSession
        if lateOwnerRelease { forceFailOpenLocked() }
        // A78. The pointer-button press this key-up may end.
        let buttonPress = event.phase == .up && freeModeButtonOrigins[key] != nil
            ? currentHeldPressLocked(key) : nil
        let heldBefore = keyHistoryBelievesHeldLocked(key)
        let decision = routeInputLocked(event)
        recordRoutedInputLocked(event, decision)
        // Stamp new routing state with this interaction; keep an older
        // stamp while the same hold continues; forget it on release.
        if !keyHistoryBelievesHeldLocked(key) {
            keyOrigins.removeValue(forKey: key)
        } else if !heldBefore || keyOrigins[key] == nil {
            keyOrigins[key] = .interaction(keyRoutingInteraction)
        }
        if lateOwnerRelease {
            return KernelInputDecision(routing: decision.routing, intent: .cancel, session: lateOwnerSession)
        }
        // A103, A106 and F63. This is the one place a held pointer-button
        // key or dedicated drag key and a live scroll vector are found
        // together, whichever came first and however (a press, a key-up
        // that ends an opposing pair, or a hidden release). It is decided here, under this
        // lock, so the press counts before any down or step that is
        // still preparing reaches its final check: the session ends,
        // that down or step is refused, and a posted down gets its one
        // owner-bound release where the pointer is (`forceFailOpenLocked`).
        // F67: once a mouse-button key's down is confirmed, routing
        // records no scroll origin until the button key is released.
        if let session = acceptedSession, let clash = pointerButtonMeetsScrollLocked() {
            failOpenForKeyClashLocked(clash, session: session)
            return KernelInputDecision(routing: decision.routing, intent: .cancel, session: session)
        }
        // A78. This press's own key-up, routed before its cutoff in its
        // accepted session, is the one positive release its click's
        // down may follow.
        if let buttonPress, case .freeModeButton(_, false) = decision.intent {
            heldPressLedger.markReleased(buttonPress)
            return decision.carrying(buttonPress)
        }
        // A86. A press that did not begin its key's ended hold again
        // carries that hold's release, unless its own meaning already
        // ends the session (cancellation) or the session is gone.
        if let endedHold, heldPressBegunLocked(by: decision, key: key) == nil,
           acceptedSession == endedHold.session,
           decision.intent == .none || decision.intent == .practiceContainedKey {
            return KernelInputDecision(routing: decision.routing, intent: endedHold.release,
                                       session: endedHold.session)
        }
        // A57. A held down names the exact press it began, so the
        // runtime can refuse it once that press has ended.
        if let press = heldPressBegunLocked(by: decision, key: key) { return decision.carrying(press) }
        return decision
    }

    /// Routes one eligible event, under `lock`. Only `observeInput` calls it,
    /// so every route shares the origin check and stamp above.
    private func routeInputLocked(_ event: NormalizedInputEvent) -> KernelInputDecision {
        do {
            if event.phase == .down || !event.modifiers.isEmpty {
                lastGuidedMoveRelease = nil
            }

            if inputAdmissionSuppressed {
                if event.phase == .down {
                    passedThroughHeldKeys.insert(event.physicalKey)
                } else {
                    passedThroughHeldKeys.remove(event.physicalKey)
                }
                return .passThrough
            }

            guard operationalAuthority().permitsPointerPosting else {
                inputStreamDisconnectedLocked()
                if event.phase == .down {
                    passedThroughHeldKeys.insert(event.physicalKey)
                }
                return .passThrough
            }

            if let provisionalSession,
               monotonicNowNanoseconds() > provisionalSession.expiresAtNanoseconds
            {
                forceFailOpenLocked()
            }

            if event.phase == .up,
               consumedRoutingOrigins.remove(event.physicalKey) != nil {
                if let press = dedicatedDragOrigin, press.control.key == event.physicalKey {
                    dedicatedDragOrigin = nil
                    guard acceptedSession == press.session else { return KernelInputDecision(routing: .consume) }
                    return KernelInputDecision(routing: .consume,
                        intent: .dedicatedDragReleased(press), session: press.session)
                }
                let releasesNudgeOrigin = nudgeInputState?.originKey
                    == event.physicalKey
                let releasesEarlyAction = earlyActionReleaseOrigins.remove(
                    event.physicalKey
                ) != nil
                let releasedDirectAction = directActionOrigins.removeValue(
                    forKey: event.physicalKey
                )
                let releasedGridRepeat: GridRepeatPress?
                if gridRepeatOrigin?.physicalKey == event.physicalKey {
                    releasedGridRepeat = gridRepeatOrigin
                    gridRepeatOrigin = nil
                } else {
                    releasedGridRepeat = nil
                }
                let releasesNudgeDirection = nudgeDirectionOrigins.remove(
                    event.physicalKey
                ) != nil
                let releasedFreeModeDirection = freeModeDirectionOrigins.removeValue(
                    forKey: event.physicalKey
                )
                let releasedFreeModeScrollDirection =
                    freeModeScrollDirectionOrigins.removeValue(
                        forKey: event.physicalKey
                    )
                let releasedFreeModeButton = freeModeButtonOrigins.removeValue(
                    forKey: event.physicalKey
                )
                let releasedFreeModeSpeed = freeModeSpeedOrigins.removeValue(
                    forKey: event.physicalKey
                )
                let releasesFreeModeButtonDebt = freeModeButtonReleaseDebt.remove(
                    event.physicalKey
                ) != nil
                if activationAwaitingRelease,
                   event.physicalKey == activationOrigin,
                   acceptedSession != nil || provisionalSession != nil
                {
                    activationAwaitingRelease = false
                    dialogOrigins.removeAll()
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .activationRelease
                    )
                }
                if let origin = dialogOrigins.removeValue(forKey: event.physicalKey) {
                    return KernelInputDecision(routing: .consume,
                        intent: acceptedSession == origin ? .dialogKey(event.physicalKey) : .none,
                        session: acceptedSession == origin ? origin : nil)
                }
                if let releasedGridRepeat {
                    guard acceptedSession == releasedGridRepeat.session,
                          event.modifiers.isEmpty, !event.isRepeat,
                          !freeModeInputActive else {
                        return KernelInputDecision(routing: .consume)
                    }
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .gridRepeatReleased(releasedGridRepeat),
                        session: releasedGridRepeat.session
                    )
                }
                if acceptedSession != nil, releasesNudgeOrigin {
                    nudgeInputState = nil
                    if let releasedDirectAction {
                        guard acceptedSession == releasedDirectAction.session,
                              !freeModeInputActive else {
                            return KernelInputDecision(routing: .consume)
                        }
                        return KernelInputDecision(
                            routing: .consume,
                            intent: .directActionReleased(releasedDirectAction),
                            session: releasedDirectAction.session
                        )
                    }
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .nudgeOriginRelease(event.physicalKey)
                    )
                }
                if acceptedSession != nil, releasesEarlyAction {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .earlyActionReleased,
                        session: acceptedSession
                    )
                }
                if let releasedDirectAction {
                    // Only the exact admitting grid session may complete it;
                    // otherwise the release settles its consumed debt only.
                    guard acceptedSession == releasedDirectAction.session,
                          !freeModeInputActive
                    else {
                        return KernelInputDecision(routing: .consume)
                    }
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .directActionReleased(releasedDirectAction),
                        session: releasedDirectAction.session
                    )
                }
                if acceptedSession != nil, releasesNudgeDirection {
                    return KernelInputDecision(routing: .consume)
                }
                if let acceptedSession, let releasedFreeModeDirection {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .freeModeDirection(
                            releasedFreeModeDirection,
                            isHeld: false
                        ),
                        session: acceptedSession
                    )
                }
                if let acceptedSession, let releasedFreeModeScrollDirection {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .freeModeScrollDirection(
                            releasedFreeModeScrollDirection,
                            isHeld: false
                        ),
                        session: acceptedSession
                    )
                }
                if let acceptedSession, let releasedFreeModeButton {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .freeModeButton(releasedFreeModeButton, isHeld: false),
                        session: acceptedSession
                    )
                }
                if let acceptedSession, let releasedFreeModeSpeed {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .freeModeSpeed(releasedFreeModeSpeed, isHeld: false),
                        session: acceptedSession
                    )
                }
                if releasesFreeModeButtonDebt {
                    return KernelInputDecision(routing: .consume)
                }
                if acceptedSession != nil,
                   installedPolicy?.selectionKeys.contains(
                       event.physicalKey
                   ) == true
                {
                    let release: GuidedMoveRelease?
                    if let session = acceptedSession, session.launchMode == .grid,
                       !freeModeInputActive, !event.isRepeat, event.modifiers.isEmpty,
                       consumedRoutingOrigins.isEmpty, passedThroughHeldKeys.isEmpty {
                        release = GuidedMoveRelease(identity: UUID(), session: session)
                    } else { release = nil }
                    guidedMoveRequestID = nil
                    lastGuidedMoveRelease = release
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .selectionKeyRelease(event.physicalKey),
                        session: acceptedSession, guidedMoveRelease: release
                    )
                }
                return KernelInputDecision(routing: .consume)
            }

            if event.phase == .up {
                passedThroughHeldKeys.remove(event.physicalKey)
                return .passThrough
            }

            if started, let policy = installedPolicy, let pending = provisionalSession,
               !event.isRepeat, event.physicalKey == policy.cancellationKey,
               !consumedRoutingOrigins.contains(event.physicalKey),
               !passedThroughHeldKeys.contains(event.physicalKey) {
                consumedRoutingOrigins.insert(event.physicalKey)
                forceFailOpenLocked()
                return KernelInputDecision(routing: .consume, intent: .cancel, session: pending)
            }

            if started, let policy = installedPolicy,
               let handoff = pendingGridModeHandoff,
               event.phase == .down, !event.isRepeat,
               event.physicalKey == policy.cancellationKey,
               !consumedRoutingOrigins.contains(event.physicalKey),
               !passedThroughHeldKeys.contains(event.physicalKey) {
                // G has revoked acceptedSession, but its pending grant is
                // still cancellable authority. Bind cancellation to the old
                // runtime session and retain Escape's balanced release debt.
                consumedRoutingOrigins.insert(event.physicalKey)
                forceFailOpenLocked()
                return KernelInputDecision(
                    routing: .consume, intent: .cancel, session: handoff.source
                )
            }

            // A current drag may admit the same bounded Free Mode input set.
            // Cleanup debt and stateless effects still suppress all new input.
            let admitsDragInput = dragLifecycle.map {
                $0.phase != .cleanupUncertain && acceptedSession == $0.owner.session &&
                    (freeModeInputActive || dedicatedDragSession == $0.owner.session) && postedPointerButtonOwners == [$0.owner.button: .drag($0.owner)]
            } ?? false
            if !postedPointerButtonOwners.isEmpty && !admitsDragInput {
                if dragLifecycle != nil, consumedRoutingOrigins.contains(event.physicalKey) {
                    return KernelInputDecision(routing: .consume)
                }
                if let drag = dragLifecycle, let policy = installedPolicy,
                   event.phase == .down, !event.isRepeat,
                   event.physicalKey == policy.cancellationKey,
                   !passedThroughHeldKeys.contains(event.physicalKey) {
                    consumedRoutingOrigins.insert(event.physicalKey)
                    forceFailOpenLocked()
                    return KernelInputDecision(routing: .consume, intent: .cancel, session: drag.owner.session)
                }
                // A121. A fresh Escape while the accepted session's own click
                // holds its button (a down posted, its up not yet recorded)
                // cancels that session. The key stays with the app, as every
                // key does while a click holds the button: it and its
                // release pass through. The cancel is still routed, so the
                // final decision refuses every later down of the click
                // (`plannedOutputStandsLocked`); an up is never refused. A
                // hold of a retired session is not this session's, and
                // Escape then only passes through.
                let cancelsHeldClick: ProvisionalSessionToken?
                if let session = acceptedSession, let policy = installedPolicy,
                   event.phase == .down, !event.isRepeat,
                   event.physicalKey == policy.cancellationKey,
                   !passedThroughHeldKeys.contains(event.physicalKey),
                   postedPointerButtonOwners.values.contains(where: {
                       if case .effect(let request) = $0 { return request.session == session }
                       return false
                   }) {
                    cancelsHeldClick = session
                } else {
                    cancelsHeldClick = nil
                }
                if event.phase == .down {
                    passedThroughHeldKeys.insert(event.physicalKey)
                }
                if let cancelsHeldClick {
                    return KernelInputDecision(routing: .passThrough, intent: .cancel, session: cancelsHeldClick)
                }
                return .passThrough
            }

            guard started, let policy = installedPolicy else {
                return .passThrough
            }

            if event.phase == .down,
               consumedRoutingOrigins.contains(event.physicalKey)
            {
                if let session = acceptedSession, session.launchMode == .dialog,
                   dialogOrigins[event.physicalKey] == session {
                    return KernelInputDecision(routing: .consume, intent: .dialogKey(event.physicalKey), session: session)
                }
                if
                    event.isRepeat,
                    let policy = installedPolicy,
                    let nudgeInputState,
                    nudgeDirectionOrigins.contains(event.physicalKey),
                    let direction = nudgeDirection(
                        for: event,
                        policy: policy,
                        state: nudgeInputState
                    )
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .nudge(direction)
                    )
                }
                return KernelInputDecision(routing: .consume)
            }

            if event.phase == .down,
               passedThroughHeldKeys.contains(event.physicalKey)
            {
                return .passThrough
            }

            if let acceptedSession {
                guard event.phase == .down else {
                    return .passThrough
                }

                if acceptedSession.launchMode == .dialog {
                    // Dialog owns a separate key route. No direct, drag, nudge,
                    // Assist or mode-switch handler may interpret its labels.
                    consumedRoutingOrigins.insert(event.physicalKey)
                    dialogOrigins[event.physicalKey] = acceptedSession
                    guard event.modifiers.isEmpty else {
                        forceFailOpenLocked()
                        return KernelInputDecision(routing: .consume, intent: .cancel, session: acceptedSession)
                    }
                    return KernelInputDecision(routing: .consume,
                        intent: event.isRepeat ? .none : .dialogKey(event.physicalKey), session: acceptedSession)
                }

                if event.physicalKey == policy.cancellationKey {
                    consumedRoutingOrigins.insert(event.physicalKey)
                    setFreeModeInputActiveLocked(false)
                    return KernelInputDecision(
                        routing: .consume,
                        intent: event.isRepeat ? .none : .cancel,
                        session: acceptedSession
                    )
                }

                // Search text comes before every other key meaning, including the
                // drag key, so any letter or digit can be typed into a name.
                if acceptedSession.launchMode == .quick, quickSearchSession == acceptedSession,
                   event.modifiers.isEmpty, QuickModeSearch.belongsToSearch(event.physicalKey) {
                    consumedRoutingOrigins.insert(event.physicalKey)
                    guard !event.isRepeat else { return KernelInputDecision(routing: .consume) }
                    return KernelInputDecision(routing: .consume,
                                               intent: .selectionKey(event.physicalKey),
                                               session: acceptedSession)
                }

                if let control = policy.inOverlayActions.dragControl,
                   event.physicalKey == control.key {
                    consumedRoutingOrigins.insert(event.physicalKey)
                    guard acceptedSession.launchMode == .grid, !event.isRepeat,
                          event.modifiers.isEmpty, dedicatedDragOrigin == nil,
                          directActionOrigins.isEmpty, earlyActionReleaseOrigins.isEmpty,
                          freeModeButtonOrigins.isEmpty else { return KernelInputDecision(routing: .consume) }
                    let press = DedicatedDragPress(session: acceptedSession, control: control)
                    dedicatedDragOrigin = press
                    latestDedicatedDragPress = press
                    return KernelInputDecision(routing: .consume, intent: .dedicatedDragPressed(press), session: acceptedSession)
                }
                if dedicatedDragSession == acceptedSession {
                    consumedRoutingOrigins.insert(event.physicalKey)
                    guard !event.isRepeat else { return KernelInputDecision(routing: .consume) }
                    guard event.modifiers.isEmpty else {
                        forceFailOpenLocked()
                        return KernelInputDecision(routing: .consume, intent: .cancel, session: acceptedSession)
                    }
                    if freeModeInputActive {
                        if event.physicalKey == policy.gridModeKey {
                            return KernelInputDecision(routing: .consume, intent: .returnToGridMode, session: acceptedSession)
                        }
                        if let direction = policy.freeModeDirectionKeys[event.physicalKey] {
                            freeModeDirectionOrigins[event.physicalKey] = direction
                            return KernelInputDecision(routing: .consume, intent: .freeModeDirection(direction, isHeld: true), session: acceptedSession)
                        }
                        if let speed = policy.freeModeSpeedKeys[event.physicalKey] {
                            freeModeSpeedOrigins[event.physicalKey] = speed
                            return KernelInputDecision(routing: .consume, intent: .freeModeSpeed(speed, isHeld: true), session: acceptedSession)
                        }
                    } else {
                        if event.physicalKey == policy.freeModeKey {
                            return KernelInputDecision(routing: .consume, intent: .enterFreeMode, session: acceptedSession)
                        }
                        if policy.selectionKeys.contains(event.physicalKey) {
                            return KernelInputDecision(routing: .consume, intent: .selectionKey(event.physicalKey), session: acceptedSession)
                        }
                        if event.physicalKey == policy.undoKey {
                            return KernelInputDecision(routing: .consume, intent: .undo, session: acceptedSession)
                        }
                    }
                    return KernelInputDecision(routing: .consume)
                }
                if acceptedSession.launchMode == .quick {
                    let key = event.physicalKey
                    let bindings = policy.inOverlayActions
                    // Search text, or the key that starts a search. Slash starts
                    // one only where it has no other meaning. Modified keys keep
                    // their existing routing below.
                    let searching = quickSearchSession == acceptedSession
                    let routesToSearch = searching
                        ? QuickModeSearch.belongsToSearch(key)
                        : key == QuickModeSearch.startKey
                            && !policy.selectionKeys.contains(key)
                            && bindings.command(forPhysicalKey: key) == nil
                    if !searching, event.modifiers.isEmpty,
                       (key == "Tab" || key == policy.continuousToggleKey),
                       !policy.selectionKeys.contains(key), bindings.command(forPhysicalKey: key) == nil {
                        let fresh = consumedRoutingOrigins.insert(key).inserted
                        guard fresh, !event.isRepeat else { return KernelInputDecision(routing: .consume) }
                        return KernelInputDecision(routing: .consume, intent: .selectionKey(key), session: acceptedSession)
                    }
                    if routesToSearch, event.modifiers.isEmpty {
                        consumedRoutingOrigins.insert(key)
                        guard !event.isRepeat else { return KernelInputDecision(routing: .consume) }
                        return KernelInputDecision(routing: .consume, intent: .selectionKey(key),
                                                   session: acceptedSession)
                    }
                    if !bindings.isLegacyClickLayout {
                        // Hint labels use only selection keys, which no
                        // binding may take, so every bound key keeps one
                        // meaning. Confirmation and direct keys carry the
                        // same press/release origin as grid sessions.
                        let command = bindings.command(forPhysicalKey: key)
                        guard key == "Delete" || policy.selectionKeys.contains(key) || command != nil else {
                            return .passThrough
                        }
                        consumedRoutingOrigins.insert(key)
                        guard !event.isRepeat, event.modifiers.isEmpty else {
                            return KernelInputDecision(routing: .consume)
                        }
                        if key == "Delete" {
                            return KernelInputDecision(routing: .consume, intent: .undo,
                                                       session: acceptedSession)
                        }
                        guard let command else {
                            return KernelInputDecision(routing: .consume,
                                                       intent: .selectionKey(key),
                                                       session: acceptedSession)
                        }
                        switch command {
                        case .drag: return KernelInputDecision(routing: .consume)
                        case .confirmSelected:
                            guard directActionOrigins.isEmpty else {
                                return KernelInputDecision(routing: .consume)
                            }
                            earlyActionReleaseOrigins.insert(key)
                            return KernelInputDecision(routing: .consume,
                                                       intent: .earlyActionPressed,
                                                       session: acceptedSession)
                        case .actionCycle:
                            return KernelInputDecision(routing: .consume, intent: .cycleAction,
                                                       session: acceptedSession)
                        case .buttonCycle:
                            return KernelInputDecision(routing: .consume, intent: .cycleButton,
                                                       session: acceptedSession)
                        case .clickCountCycle:
                            return KernelInputDecision(routing: .consume, intent: .cycleClickCount,
                                                       session: acceptedSession)
                        case .primarySingle, .primaryDouble, .middleSingle:
                            guard
                                let selection = command.explicitSelection,
                                directActionOrigins.isEmpty,
                                earlyActionReleaseOrigins.isEmpty
                            else {
                                return KernelInputDecision(routing: .consume)
                            }
                            let press = DirectActionPress(
                                command: command,
                                selection: selection,
                                physicalKey: key,
                                session: acceptedSession
                            )
                            directActionOrigins[key] = press
                            return KernelInputDecision(routing: .consume,
                                                       intent: .directActionPressed(press),
                                                       session: acceptedSession)
                        }
                    }
                    guard key == "Space" || key == "Delete" || policy.selectionKeys.contains(key) else {
                        return .passThrough
                    }
                    consumedRoutingOrigins.insert(key)
                    guard !event.isRepeat, event.modifiers.isEmpty else {
                        return KernelInputDecision(routing: .consume)
                    }
                    if key == "Space" {
                        earlyActionReleaseOrigins.insert(key)
                        return KernelInputDecision(routing: .consume,
                                                   intent: .earlyActionPressed,
                                                   session: acceptedSession)
                    }
                    if key == "Delete" {
                        return KernelInputDecision(routing: .consume, intent: .undo,
                                                   session: acceptedSession)
                    }
                    return KernelInputDecision(routing: .consume,
                                               intent: .selectionKey(key),
                                               session: acceptedSession)
                }

                if freeModeInputActive {
                    if !event.isRepeat,
                       event.modifiers.isEmpty,
                       event.physicalKey == policy.gridModeKey
                    {
                        consumedRoutingOrigins.insert(event.physicalKey)
                        freeModeButtonReleaseDebt.formUnion(
                            freeModeButtonOrigins.keys
                        )
                        freeModeButtonOrigins.removeAll(keepingCapacity: true)
                        let needsHandoff = freeModeMotionPrepared || pointerMoveContinuationActive
                        let handoff = needsHandoff
                            ? makeGridModeHandoffLocked(from: acceptedSession, policy: policy) : nil
                        if !needsHandoff { setFreeModeInputActiveLocked(false) }
                        return KernelInputDecision(
                            routing: .consume,
                            intent: needsHandoff && handoff == nil ? .cancel : .returnToGridMode,
                            session: acceptedSession,
                            gridModeHandoff: handoff
                        )
                    }
                    if event.modifiers.isEmpty, practiceContainmentSession == nil,
                       event.physicalKey == FreeModeButtonBindings.clickAndExitKey(in: policy) {
                        let fresh = consumedRoutingOrigins.insert(event.physicalKey).inserted
                        guard freeModeMotionPrepared, fresh, !event.isRepeat, consumedRoutingOrigins.count == 1,
                              passedThroughHeldKeys.isEmpty, freeModeButtonOrigins.isEmpty,
                              freeModeSpeedOrigins.isEmpty, freeModeDirectionOrigins.isEmpty,
                              freeModeScrollDirectionOrigins.isEmpty, runtimeDragInput == nil,
                              dedicatedDragSession == nil, dragLifecycle == nil,
                              dragRequestInFlight == nil, postedPointerButtonOwners.isEmpty
                        else { return KernelInputDecision(routing: .consume) }
                        exitClickKey = event.physicalKey
                        freeModeButtonOrigins[event.physicalKey] = .primary
                        return KernelInputDecision(routing: .consume,
                            intent: .freeModeButton(.primary, isHeld: true), session: acceptedSession)
                    }
                    if !event.isRepeat,
                       event.modifiers.isEmpty,
                       let button = policy.freeModeButtonKeys[event.physicalKey],
                       freeModeButtonOrigins.isEmpty,
                       runtimeDragInput == nil,
                       dragLifecycle == nil
                    {
                        consumedRoutingOrigins.insert(event.physicalKey)
                        freeModeButtonOrigins[event.physicalKey] = button
                        return KernelInputDecision(
                            routing: .consume,
                            intent: .freeModeButton(button, isHeld: true),
                            session: acceptedSession
                        )
                    }
                    if policy.freeModeButtonKeys[event.physicalKey] != nil {
                        // A competing gesture belongs to the foreground app,
                        // including its repeats/up after a later mode handoff.
                        passedThroughHeldKeys.insert(event.physicalKey)
                        return .passThrough
                    }
                    if !event.isRepeat,
                       event.modifiers.isEmpty,
                       let speed = policy.freeModeSpeedKeys[event.physicalKey]
                    {
                        consumedRoutingOrigins.insert(event.physicalKey)
                        freeModeSpeedOrigins[event.physicalKey] = speed
                        return KernelInputDecision(
                            routing: .consume,
                            intent: .freeModeSpeed(speed, isHeld: true),
                            session: acceptedSession
                        )
                    }
                    if !event.isRepeat,
                       event.modifiers.isEmpty,
                       let direction = policy.freeModeDirectionKeys[
                           event.physicalKey
                       ]
                    {
                        consumedRoutingOrigins.insert(event.physicalKey)
                        freeModeDirectionOrigins[event.physicalKey] = direction
                        return KernelInputDecision(
                            routing: .consume,
                            intent: .freeModeDirection(direction, isHeld: true),
                            session: acceptedSession
                        )
                    }
                    if !event.isRepeat,
                       event.modifiers.isEmpty,
                       let direction = policy.freeModeScrollDirectionKeys[
                           event.physicalKey
                       ]
                    {
                        consumedRoutingOrigins.insert(event.physicalKey)
                        // F67. During a drag held with a mouse-button key
                        // whose down is confirmed, a scroll key is ignored,
                        // as during a dedicated drag: no origin and no
                        // intent, so nothing scrolls and nothing clashes.
                        // Its repeats and its key-up stay consumed; it does
                        // nothing until pressed again after the drag.
                        if freeModeButtonDownIsConfirmedLocked() {
                            return KernelInputDecision(routing: .consume)
                        }
                        freeModeScrollDirectionOrigins[event.physicalKey] = direction
                        return KernelInputDecision(
                            routing: .consume,
                            intent: .freeModeScrollDirection(
                                direction,
                                isHeld: true
                            ),
                            session: acceptedSession
                        )
                    }
                    if let contained = practiceContainedDecisionLocked(event, session: acceptedSession) {
                        return contained
                    }
                    return .passThrough
                }

                if let nudgeInputState {
                    if !event.isRepeat,
                       let direction = nudgeDirection(
                        for: event,
                        policy: policy,
                        state: nudgeInputState
                    ) {
                        consumedRoutingOrigins.insert(event.physicalKey)
                        nudgeDirectionOrigins.insert(event.physicalKey)
                        return KernelInputDecision(
                            routing: .consume,
                            intent: .nudge(direction)
                        )
                    }
                    if policy.nudgeArrowKeys[event.physicalKey] != nil {
                        if let contained = practiceContainedDecisionLocked(event, session: acceptedSession) {
                            return contained
                        }
                        passedThroughHeldKeys.insert(event.physicalKey)
                        return .passThrough
                    }
                }

                if policy.nudgeArrowKeys[event.physicalKey] != nil {
                    if let contained = practiceContainedDecisionLocked(event, session: acceptedSession) {
                        return contained
                    }
                    passedThroughHeldKeys.insert(event.physicalKey)
                    return .passThrough
                }

                let bindings = policy.inOverlayActions
                let usesLegacyActionKeys = bindings.isLegacyClickLayout
                guard policy.activeKeys.contains(event.physicalKey) ||
                    policy.effectiveGridRepeatKey == event.physicalKey ||
                    (!usesLegacyActionKeys && bindings.boundKeys.contains(event.physicalKey))
                else {
                    return practiceContainedDecisionLocked(event, session: acceptedSession)
                        ?? .passThrough
                }
                // A legacy profile keeps the policy's own keys exactly. Any
                // other profile takes every action key from the validated
                // bindings, so a replaced legacy key loses its old meaning.
                let actionCycleKey = usesLegacyActionKeys
                    ? policy.actionCycleKey : bindings.actionCycleKey
                let buttonCycleKey = usesLegacyActionKeys
                    ? policy.buttonCycleKey : bindings.buttonCycleKey
                let clickCountCycleKey = usesLegacyActionKeys
                    ? policy.clickCountCycleKey : bindings.clickCountCycleKey
                let earlyActionKey = usesLegacyActionKeys
                    ? policy.earlyActionKey : bindings.confirmKey

                let freshPress = consumedRoutingOrigins.insert(event.physicalKey).inserted
                if !event.isRepeat,
                   event.physicalKey == "Tab",
                   (event.modifiers.isEmpty || event.modifiers == [.shift]) {
                    let repeatPress: GridRepeatPress?
                    if freshPress, event.modifiers.isEmpty,
                       consumedRoutingOrigins.count == 1,
                       passedThroughHeldKeys.isEmpty,
                       policy.effectiveGridRepeatKey == event.physicalKey {
                        let press = GridRepeatPress(
                            session: acceptedSession, physicalKey: event.physicalKey)
                        gridRepeatOrigin = press
                        repeatPress = press
                    } else {
                        repeatPress = nil
                    }
                    return KernelInputDecision(
                        routing: .consume,
                        intent: freshPress
                            ? .cycleGuidedCandidate(reverse: event.modifiers == [.shift]) : .none,
                        session: acceptedSession,
                        gridRepeatPress: repeatPress
                    )
                }
                if freshPress, !event.isRepeat, event.modifiers.isEmpty,
                   consumedRoutingOrigins.count == 1,
                   passedThroughHeldKeys.isEmpty,
                   policy.effectiveGridRepeatKey == event.physicalKey {
                    let press = GridRepeatPress(
                        session: acceptedSession, physicalKey: event.physicalKey)
                    gridRepeatOrigin = press
                    return KernelInputDecision(
                        routing: .consume, intent: .gridRepeatPressed(press),
                        session: acceptedSession)
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    let direction = policy.displayCycleKeys[event.physicalKey]
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .displayCycle(direction),
                        session: acceptedSession
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == policy.undoKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .undo
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == actionCycleKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .cycleAction
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == buttonCycleKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .cycleButton
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == clickCountCycleKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .cycleClickCount
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == policy.continuousToggleKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .toggleContinuousPreview,
                        session: acceptedSession
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == policy.freeModeKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .enterFreeMode,
                        session: acceptedSession
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == policy.assistKey
                {
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .assistQuery,
                        session: acceptedSession
                    )
                }
                if
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    event.physicalKey == earlyActionKey,
                    usesLegacyActionKeys || directActionOrigins.isEmpty
                {
                    earlyActionReleaseOrigins.insert(event.physicalKey)
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .earlyActionPressed,
                        session: acceptedSession
                    )
                }
                if
                    !usesLegacyActionKeys,
                    let command = bindings.command(forPhysicalKey: event.physicalKey),
                    let selection = command.explicitSelection
                {
                    // Repeats and modified presses were consumed above
                    // without arming; only a fresh plain press records an
                    // origin, and at most one direct press is live.
                    guard
                        !event.isRepeat,
                        event.modifiers.isEmpty,
                        directActionOrigins.isEmpty,
                        earlyActionReleaseOrigins.isEmpty
                    else {
                        return KernelInputDecision(routing: .consume)
                    }
                    let press = DirectActionPress(
                        command: command,
                        selection: selection,
                        physicalKey: event.physicalKey,
                        session: acceptedSession
                    )
                    directActionOrigins[event.physicalKey] = press
                    return KernelInputDecision(
                        routing: .consume,
                        intent: .directActionPressed(press),
                        session: acceptedSession
                    )
                }
                guard
                    !event.isRepeat,
                    event.modifiers.isEmpty,
                    policy.selectionKeys.contains(event.physicalKey)
                else {
                    return KernelInputDecision(routing: .consume)
                }
                return KernelInputDecision(
                    routing: .consume,
                    intent: .selectionKey(event.physicalKey)
                )
            }

            let chord = InputChord(physicalKey: event.physicalKey, modifiers: event.modifiers)
            // A gesture-bound mode's chord is inactive and never opens it.
            let gestures = policy.activationGestures
            let displayChord: InputChord? = gestures.display == nil ? policy.activation : nil
            let windowChord = gestures.window == nil ? policy.windowActivation : nil
            let quickChord = gestures.quick == nil ? policy.quickActivation : nil
            let dialogChord = gestures.dialog == nil ? policy.dialogActivation : nil
            let freeChord = policy.freeActivation
            if chord == displayChord || chord == windowChord || chord == quickChord || chord == dialogChord || chord == freeChord {
                // Ambiguous bindings are never allowed to choose an authority.
                let bindings = [displayChord, windowChord, quickChord, dialogChord, freeChord]
                    .compactMap { $0 }
                guard Set(bindings.map { "\($0.physicalKey):\($0.modifiers.subtracting([.function]).map(\.rawValue).sorted())" }).count == bindings.count else {
                    forceFailOpenLocked()
                    passedThroughHeldKeys.insert(event.physicalKey)
                    return .passThrough
                }
                guard !event.isRepeat else {
                    passedThroughHeldKeys.insert(event.physicalKey)
                    return .passThrough
                }
                if pendingGridModeHandoff != nil || provisionalSession != nil { forceFailOpenLocked() }
                let protected = !runtimeHeartbeatTripped && protectedInputActiveLocked()
                guard !runtimeHeartbeatTripped, !protected else {
                    // Its release may be hidden too: its next fresh press
                    // settles that (see the top of `observeInput`).
                    passedThroughHeldKeys.insert(event.physicalKey)
                    return .passThrough
                }
                let expiration = monotonicNowNanoseconds().addingReportingOverflow(
                    policy.provisionalSessionLifetimeNanoseconds
                )
                guard !expiration.overflow else {
                    forceFailOpenLocked()
                    return .passThrough
                }

                var token = ProvisionalSessionToken(
                    id: nextSessionID(),
                    policyGeneration: policy.generation,
                    safetyEpoch: safetyEpoch,
                    expiresAtNanoseconds: expiration.partialValue,
                    activationScope: (chord == displayChord || chord == freeChord) ? .pointerSelectedDisplay : .activeWindow,
                    launchMode: chord == dialogChord ? .dialog : chord == quickChord ? .quick : .grid
                )
                token.opensFreeMode = chord == freeChord
                provisionalSession = token
                provisionalActivationConsumed = false
                activationAwaitingRelease = true
                activationOrigin = event.physicalKey
                consumedRoutingOrigins.insert(event.physicalKey)
                return KernelInputDecision(
                    routing: .consume,
                    intent: .provisionalActivation(token)
                )
            }

            // Track every passed key, including one that a later generation
            // chooses for activation while the physical key is still held.
            passedThroughHeldKeys.insert(event.physicalKey)
            return .passThrough
        }
    }

    /// Explicit menu/recovery entry. It grants no physical key origin and
    /// cannot bypass operational authority, held-key custody or cleanup debt.
    public func beginExplicitTargeting(_ mode: SessionLaunchMode,
                                       gestureRelease: ModifierGestureRelease?) -> ProvisionalSessionToken? {
        lock.withLock {
            guard started, !shuttingDown, !inputAdmissionSuppressed, let policy = installedPolicy,
                  operationalAuthority().permitsPointerPosting, !runtimeHeartbeatTripped,
                  pointerReleaseDebtIsSettledLocked, acceptedSession == nil,
                  provisionalSession == nil, pendingGridModeHandoff == nil,
                  mode != .dialog || policy.dialogActivation != nil,
                  !protectedInputActiveLocked(),
                  let expiry = provisionalExpiryLocked(policy: policy, release: gestureRelease)
            else { return nil }
            let token = ProvisionalSessionToken(id: nextSessionID(), policyGeneration: policy.generation,
                safetyEpoch: safetyEpoch, expiresAtNanoseconds: expiry,
                activationScope: .activeWindow, launchMode: mode)
            provisionalSession = token
            provisionalGestureRelease = gestureRelease
            provisionalActivationConsumed = true
            return token
        }
    }

    /// A66. The single clock of gesture admission. Read without the lock:
    /// the clock is immutable and safe on any thread.
    public func activationClockNanoseconds() -> UInt64 { monotonicNowNanoseconds() }

    /// A66. Whether a session could still be minted for this release now.
    /// The runtime asks this before it displaces an open grid (A73).
    public func modifierGestureReleaseIsCurrent(_ release: ModifierGestureRelease) -> Bool {
        lock.withLock {
            guard let policy = installedPolicy else { return false }
            return gestureAdmissionLocked(release, policy: policy) != nil
        }
    }

    /// A66, A73, A80. The one decision on a gesture's release: the release
    /// display is read first (on a Mac that read builds an event and asks
    /// for a display, and can be slow), then whether any input reached the
    /// listener after the release, then the clock, once. Every caller has
    /// already made its other external reads (the protected-input probe),
    /// so time spent in any of them counts. Returns that clock sample and the
    /// gesture's deadline (its release plus the activation budget), or nil
    /// once the deadline has passed, the pointer has left the release
    /// display, later input has arrived, or the sum overflows.
    private func gestureAdmissionLocked(_ release: ModifierGestureRelease,
                                        policy: IdleInputPolicy) -> (now: UInt64, deadline: UInt64)? {
        guard gestureReleaseStandsLocked(release) else { return nil }
        let now = monotonicNowNanoseconds()
        let end = release.observedAtNanoseconds
            .addingReportingOverflow(policy.provisionalSessionLifetimeNanoseconds)
        guard !end.overflow, now <= end.partialValue else { return nil }
        return (now, end.partialValue)
    }

    /// A66, A73, A80. The reads every decision on a gesture's release makes
    /// before its clock sample. The pointer is still on the release display
    /// (that read can be slow). Then no input has reached the listener since
    /// the release: the listener numbers each event before any work or lock
    /// wait, so an event still waiting to reach the runtime has already
    /// counted, including one that arrived during the display read. The input
    /// number is read here, inside this lock, and every input's own routing
    /// also needs this lock: an input numbered after this read is routed
    /// after the decision takes effect, so it belongs to the session.
    private func gestureReleaseStandsLocked(_ release: ModifierGestureRelease) -> Bool {
        if let onReleaseDisplay = release.pointerIsOnReleaseDisplay, !onReleaseDisplay() { return false }
        if gestureReleaseSupersededLocked(release) { return false }
        return true
    }

    /// A80, A89. Input has reached the gesture's listener since its release.
    /// The one reading of "later input" for every decision on a release.
    private func gestureReleaseSupersededLocked(_ release: ModifierGestureRelease) -> Bool {
        if let input = release.input, !input.isLatest { return true }
        return false
    }

    /// A89. The pending (not yet accepted) session minted for a gesture,
    /// retired because input has reached its listener since its release.
    /// The refusal is recorded as a yield, so the opening's own later
    /// failure paths can tell it from a window failure.
    private func retireSupersededGestureSessionLocked() -> ProvisionalSessionToken? {
        guard let token = provisionalSession, acceptedSession == nil,
              let release = provisionalGestureRelease,
              gestureReleaseSupersededLocked(release) else { return nil }
        rememberSessionOutcome(token, acceptance: false, yieldedToLaterInput: true)
        forceFailOpenLocked()
        return token
    }

    public func retireSupersededGestureSession() -> ProvisionalSessionToken? {
        lock.withLock { retireSupersededGestureSessionLocked() }
    }

    public func gestureSessionYieldedToLaterInput(_ token: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            if token == provisionalSession, retireSupersededGestureSessionLocked() == token { return true }
            return sessionOutcomes[token]?.yieldedToLaterInput == true
        }
    }

    /// A pending session's expiry: the activation budget from now, never
    /// later than its gesture's own deadline (A66). The clock is read after
    /// every external read, so time spent in them counts (A73).
    private func provisionalExpiryLocked(policy: IdleInputPolicy,
                                         release: ModifierGestureRelease?) -> UInt64? {
        guard let release else {
            let end = monotonicNowNanoseconds()
                .addingReportingOverflow(policy.provisionalSessionLifetimeNanoseconds)
            return end.overflow ? nil : end.partialValue
        }
        guard let admission = gestureAdmissionLocked(release, policy: policy) else { return nil }
        let end = admission.now.addingReportingOverflow(policy.provisionalSessionLifetimeNanoseconds)
        guard !end.overflow else { return nil }
        return min(end.partialValue, admission.deadline)
    }

    /// A passive listener can only take over once the entire opening
    /// shortcut has reached the desktop, including every release. As with
    /// a modifier tap it must never acquire a consumed key origin.
    private func releasedShortcutLocked(_ chord: InputChord) -> (mode: SessionLaunchMode, free: Bool)? {
        guard let policy = installedPolicy, ActivationShortcut.isSupported(chord) else { return nil }
        let gestures = policy.activationGestures
        let display = gestures.display == nil && chord == policy.activation
        let quick = gestures.quick == nil && chord == policy.quickActivation
        let free = chord == policy.freeActivation
        guard [display, quick, free].filter({ $0 }).count == 1,
              gestures.window != nil || chord != policy.windowActivation,
              gestures.dialog != nil || chord != policy.dialogActivation else { return nil }
        return (quick ? .quick : .grid, free)
    }

    func recognizesReleasedShortcut(_ chord: InputChord) -> Bool {
        lock.withLock { releasedShortcutLocked(chord) != nil }
    }

    func beginReleasedShortcut(_ chord: InputChord, release: ModifierGestureRelease) -> ProvisionalSessionToken? {
        lock.withLock {
            guard started, !shuttingDown, !inputAdmissionSuppressed, let policy = installedPolicy,
                  let entry = releasedShortcutLocked(chord),
                  operationalAuthority().permitsPointerPosting, !runtimeHeartbeatTripped,
                  pointerReleaseDebtIsSettledLocked, acceptedSession == nil,
                  provisionalSession == nil, pendingGridModeHandoff == nil,
                  passedThroughHeldKeys.isEmpty, consumedRoutingOrigins.isEmpty,
                  !protectedInputActiveLocked(),
                  let expiry = provisionalExpiryLocked(policy: policy, release: release)
            else { return nil }
            var token = ProvisionalSessionToken(id: nextSessionID(), policyGeneration: policy.generation,
                safetyEpoch: safetyEpoch, expiresAtNanoseconds: expiry,
                activationScope: entry.mode == .quick ? .activeWindow : .pointerSelectedDisplay,
                launchMode: entry.mode)
            token.opensFreeMode = entry.free
            provisionalSession = token
            provisionalGestureRelease = release
            provisionalActivationConsumed = true
            return token
        }
    }

    /// Typed modifier-gesture entry under the same admission as a chord:
    /// installed generation, safety epoch, operational authority, heartbeat,
    /// suppression and cleanup debt. The modifier events were passed through,
    /// so no held key origin or consumed release is recorded.
    public func beginModifierGestureActivation(_ gesture: ModifierActivationGesture,
                                               release: ModifierGestureRelease) -> ProvisionalSessionToken? {
        lock.withLock {
            guard started, !shuttingDown, !inputAdmissionSuppressed, let policy = installedPolicy,
                  let mode = policy.activationGestures.mode(for: gesture),
                  operationalAuthority().permitsPointerPosting, !runtimeHeartbeatTripped,
                  postedPointerButtonOwners.isEmpty, acceptedSession == nil,
                  provisionalSession == nil, pendingGridModeHandoff == nil,
                  mode != .dialog || policy.dialogActivation != nil,
                  !protectedInputActiveLocked(),
                  let expiry = provisionalExpiryLocked(policy: policy, release: release)
            else { return nil }
            let token = ProvisionalSessionToken(id: nextSessionID(), policyGeneration: policy.generation,
                safetyEpoch: safetyEpoch, expiresAtNanoseconds: expiry,
                activationScope: mode == .display ? .pointerSelectedDisplay : .activeWindow,
                launchMode: mode == .dialog ? .dialog : mode == .quick ? .quick : .grid)
            provisionalSession = token
            provisionalGestureRelease = release
            provisionalActivationConsumed = true
            return token
        }
    }

    public func commitProvisionalActivationConsumption(_ token: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            guard started, token == provisionalSession,
                  token.activationScope == .activeWindow,
                  token.policyGeneration == installedPolicy?.generation,
                  token.safetyEpoch == safetyEpoch,
                  !runtimeHeartbeatTripped,
                  monotonicNowNanoseconds() <= token.expiresAtNanoseconds else { return false }
            provisionalActivationConsumed = true
            return true
        }
    }

    /// Every fresh session, from a key chord, a modifier gesture or the menu,
    /// is accepted here. Like Ready (A46), acceptance needs the whole release
    /// debt settled: no recorded owner and no press posted but not yet
    /// recorded, which the ledger alone cannot show.
    public func acceptProvisionalSession(_ token: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            if dragLifecycle != nil { return acceptedSession == token }
            if let outcome = sessionOutcomes[token]?.acceptance {
                return outcome
            }
            func reject(yieldedToLaterInput: Bool = false) -> Bool {
                rememberSessionOutcome(token, acceptance: false, yieldedToLaterInput: yieldedToLaterInput)
                forceFailOpenLocked()
                return false
            }
            guard
                started,
                operationalAuthority().permitsPointerPosting,
                pointerReleaseDebtIsSettledLocked,
                !runtimeHeartbeatTripped,
                !protectedInputActiveLocked(),
                token == provisionalSession,
                token.policyGeneration == installedPolicy?.generation,
                token.safetyEpoch == safetyEpoch
            else { return reject() }
            // A66: a gesture's session also needs the pointer still on the
            // display of its release. A73: that read, like the protected-
            // input probe above, can be slow, so both finish before the one
            // clock sample that decides. A lifetime that ends during either
            // is seen, and the heartbeat deadline below starts from the
            // accepted time. A80: and no input after the release reached
            // the listener, up to this decision, whatever acquisition or
            // read came between (the same reads as every gesture decision).
            // A89: a refusal because later input reached the listener is a
            // yield to that input, not a failure of the opening.
            if let release = provisionalGestureRelease, !gestureReleaseStandsLocked(release) {
                return reject(yieldedToLaterInput: gestureReleaseSupersededLocked(release))
            }
            let nowNanoseconds = monotonicNowNanoseconds()
            guard nowNanoseconds <= token.expiresAtNanoseconds else { return reject() }
            provisionalSession = nil
            provisionalActivationConsumed = false
            pendingGridModeHandoff = nil
            acceptedSession = token
            pointerEffectLease = nil
            armedPointerEffect = nil
            highestArmedPointerRequestGeneration = 0
            pointerMoveContinuationActive = false
            runtimeDragInput = nil
            freeModeInputActive = false
            freeModeMotionPrepared = false
            runtimeHeartbeatExposureActive = true
            runtimeHeartbeatDeadlineNanoseconds = runtimeHeartbeatDeadline(
                after: nowNanoseconds
            )
            rememberSessionOutcome(token, acceptance: true)
            return true
        }
    }

    public func endSession(_ token: ProvisionalSessionToken) -> Bool {
        lock.withLock {
            if let outcome = sessionOutcomes[token]?.end {
                return outcome
            }
            guard started, acceptedSession == token else {
                rememberSessionOutcome(token, end: false)
                return false
            }
            guard runtimeHeartbeatIsFreshLocked(
                at: monotonicNowNanoseconds()
            ) else {
                rememberSessionOutcome(token, end: false)
                return false
            }
            if pointerMoveContinuationActive || dragLifecycle != nil {
                forceFailOpenLocked()
                rememberSessionOutcome(token, end: true)
                return true
            }
            acceptedSession = nil
            gridRepeatOrigin = nil
            pointerEffectLease = nil
            armedPointerEffect = nil
            nudgeDirectionOrigins.removeAll(keepingCapacity: true)
            nudgeInputState = nil
            runtimeHeartbeatExposureActive = false
            rememberSessionOutcome(token, end: true)
            return true
        }
    }

    private func makeGridModeHandoffLocked(
        from source: ProvisionalSessionToken,
        policy: IdleInputPolicy
    ) -> GridModeHandoff? {
        guard started, !shuttingDown, !inputAdmissionSuppressed,
              acceptedSession == source, source.safetyEpoch == safetyEpoch,
              source.policyGeneration == policy.generation,
              operationalAuthority().permitsPointerPosting else {
            forceFailOpenLocked()
            return nil
        }
        // A73: the clock that decides is read after the external read.
        let now = monotonicNowNanoseconds()
        guard runtimeHeartbeatIsFreshLocked(at: now), safetyEpoch < .max else {
            forceFailOpenLocked()
            return nil
        }
        let expiry = now.addingReportingOverflow(policy.provisionalSessionLifetimeNanoseconds)
        guard !expiry.overflow else { forceFailOpenLocked(); return nil }
        // Revoke old queued/armed work before AppRuntime can handle this G.
        // Routing-origin debt survives fail-open so held ups remain balanced.
        forceFailOpenLocked()
        let handoff = GridModeHandoff(
            id: UUID(), source: source,
            destination: ProvisionalSessionToken(
                id: nextSessionID(), policyGeneration: policy.generation,
                safetyEpoch: safetyEpoch, expiresAtNanoseconds: expiry.partialValue
            )
        )
        pendingGridModeHandoff = handoff
        // Retain the original deadline: a mode handoff is not a heartbeat.
        runtimeHeartbeatExposureActive = true
        return handoff
    }

    public func acceptGridModeHandoff(_ handoff: GridModeHandoff) -> ProvisionalSessionToken? {
        lock.withLock {
            guard pendingGridModeHandoff == handoff else { return nil }
            pendingGridModeHandoff = nil
            let token = handoff.destination
            guard started, !shuttingDown, !inputAdmissionSuppressed,
                  operationalAuthority().permitsPointerPosting,
                  !protectedInputActiveLocked(),
                  pointerReleaseDebtIsSettledLocked,
                  acceptedSession == nil, provisionalSession == nil,
                  token.safetyEpoch == safetyEpoch,
                  token.policyGeneration == installedPolicy?.generation
            else { forceFailOpenLocked(); return nil }
            // Read after the possibly slow probe, as in acceptance.
            let now = monotonicNowNanoseconds()
            guard now <= token.expiresAtNanoseconds,
                  runtimeHeartbeatIsFreshLocked(at: now)
            else { forceFailOpenLocked(); return nil }
            // Already set when the handoff was made. Set here too, so an
            // accepted session is exposed by this function alone.
            runtimeHeartbeatExposureActive = true
            acceptedSession = token
            highestArmedPointerRequestGeneration = 0
            rememberSessionOutcome(token, acceptance: true)
            return token
        }
    }

    public func bindPointerEffectLease(_ lease: PointerEffectLease) -> Bool {
        lock.withLock {
            if dragLifecycle != nil { return pointerEffectLease == lease && acceptedSession == lease.session }
            guard
                started,
                postedPointerButtonOwners.isEmpty,
                acceptedSession == lease.session,
                lease.session.safetyEpoch == safetyEpoch,
                lease.configurationGeneration == installedPolicy?.generation,
                lease.configurationGeneration == lease.session.policyGeneration,
                lease.displayGeneration > 0,
                lease.desktopContextGeneration > 0,
                lease.capabilityGeneration > 0,
                !pointerMoveContinuationActive || pointerEffectLease == lease
            else {
                if !runtimeHeartbeatTripped { forceFailOpenLocked() }
                return false
            }
            guard runtimeHeartbeatIsFreshLocked(
                at: monotonicNowNanoseconds()
            ) else {
                return false
            }
            pointerEffectLease = lease
            return true
        }
    }

    public func armPointerEffect(_ request: PointerEffectRequest) -> Bool {
        armPointerEffect(request, continuationPermit: nil)
    }

    func armPointerEffect(
        _ request: PointerEffectRequest, continuationPermit: RuntimeReviewContinuationPermit?
    ) -> Bool {
        lock.withLock {
            guard reservedReviewDragWitness?.session != request.session ||
                permitsReviewContinuationLocked(continuationPermit, session: request.session)
            else { return false }
            guard dragLifecycle == nil else { return false }
            if armedPointerEffect == request {
                guard isValidPointerEffectRequest(request) else {
                    if !runtimeHeartbeatTripped { forceFailOpenLocked() }
                    return false
                }
                return true
            }
            guard
                armedPointerEffect == nil,
                postedPointerButtonOwners.isEmpty,
                pointerEffectRecords[request.effectID] == nil,
                request.generations.request > highestArmedPointerRequestGeneration,
                isValidPointerEffectPlan(request.plan),
                isValidPointerEffectLeaseRequest(request)
            else {
                if !runtimeHeartbeatTripped { forceFailOpenLocked() }
                return false
            }
            armedPointerEffect = request
            if case .continueGuidedSelection = request.completionPolicy { guidedMoveRequestID = request.effectID }
            if case .continueDragPickup = request.completionPolicy { dedicatedPickupRequestID = request.effectID }
            highestArmedPointerRequestGeneration = request.generations.request
            if request.completionPolicy != .endSession {
                pointerMoveContinuationActive = true
            }
            return true
        }
    }

    /// Dormant stateful seam. Only an explicitly drag-capable output can run it;
    /// ordinary/native outputs remain on their existing balanced-plan contract.
    var supportsRuntimeDrag: Bool { pointerEffectOutput is any PointerDragOutput }

    func reviewDragSessionWitness() -> RuntimeReviewDragSessionWitness? {
        // These providers may be injected. AppRuntime calls this boundary
        // before taking its own lock, and neither provider runs under ours.
        let authority = operationalAuthority()
        // Sample time after potentially caller-provided authority work.
        let now = monotonicNowNanoseconds()
        return lock.withLock {
            guard supportsRuntimeDrag, started, !shuttingDown,
                  !inputAdmissionSuppressed, freeModeInputActive,
                  freeModeMotionPrepared, !runtimeHeartbeatTripped,
                  authority.permitsPointerPosting,
                  let deadline = runtimeHeartbeatDeadlineNanoseconds, now < deadline,
                  let session = acceptedSession, let lease = pointerEffectLease,
                  lease.session == session, session.safetyEpoch == safetyEpoch,
                  armedPointerEffect == nil, dragLifecycle == nil,
                  dragRequestInFlight == nil, postedPointerButtonOwners.isEmpty
            else { return nil }
            if let reviewDragWitness, reviewDragWitness.isCurrent { return reviewDragWitness }
            let witness = RuntimeReviewDragSessionWitness(session: session, lease: lease)
            reviewDragWitness = witness
            return witness
        }
    }

    private func invalidateReviewDragWitnessLocked() {
        reviewDragWitness?.invalidate()
        reviewDragWitness = nil
        runtimeReviewContinuationPermit = nil
    }

    /// Refreshes a captured or consumed witness without renewing the
    /// heartbeat, tripping the watchdog, or scheduling any pointer cleanup.
    /// Callers must not hold the runtime lock across these injected reads.
    func refreshReviewDragWitness(_ witness: RuntimeReviewDragSessionWitness) -> Bool {
        let authority = operationalAuthority()
        // Authority reads must not consume the freshness interval unchecked.
        let now = monotonicNowNanoseconds()
        return lock.withLock {
            guard reviewDragWitness === witness, witness.isCurrent,
                  started, !shuttingDown, !inputAdmissionSuppressed,
                  freeModeInputActive, freeModeMotionPrepared,
                  !runtimeHeartbeatTripped, authority.permitsPointerPosting,
                  let deadline = runtimeHeartbeatDeadlineNanoseconds, now < deadline,
                  acceptedSession == witness.session,
                  witness.session.safetyEpoch == safetyEpoch,
                  pointerEffectLease == witness.lease
            else {
                witness.invalidate()
                return false
            }
            return true
        }
    }

    func reserveReviewDrag(
        _ context: RuntimeReviewDragContext, witness: RuntimeReviewDragSessionWitness
    ) -> Bool {
        guard refreshReviewDragWitness(witness) else { return false }
        return lock.withLock {
            guard reviewDragWitness === witness, witness.isCurrent,
                  acceptedSession == context.session, pointerEffectLease == witness.lease,
                  freeModeInputActive, freeModeMotionPrepared,
                  dragLifecycle == nil, dragRequestInFlight == nil,
                  armedPointerEffect == nil, postedPointerButtonOwners.isEmpty,
                  context.generations.request > highestArmedPointerRequestGeneration,
                  witness.reserve(context) else { return false }
            reservedReviewDragWitness = witness
            runtimeReviewContinuationPermit = nil
            return true
        }
    }

    func reviewContinuationPermit(
        after acknowledgement: PointerDragAcknowledgement
    ) -> RuntimeReviewContinuationPermit? {
        lock.withLock {
            guard acknowledgement.certainty == .effectCompleted,
                  case .release(let requestedOwner) = acknowledgement.request.operation,
                  case .released(let owner) = acknowledgement.outcome,
                  owner == requestedOwner,
                  dragRecords[acknowledgement.request.effectID]?.acknowledgement == acknowledgement,
                  let witness = reservedReviewDragWitness,
                  witness.permits(acknowledgement.request),
                  acceptedSession == owner.session, pointerEffectLease == witness.lease,
                  freeModeInputActive, freeModeMotionPrepared,
                  dragLifecycle == nil, dragRequestInFlight == nil,
                  postedPointerButtonOwners.isEmpty
            else { return nil }
            if let runtimeReviewContinuationPermit { return runtimeReviewContinuationPermit }
            let permit = RuntimeReviewContinuationPermit(session: owner.session, lease: witness.lease)
            runtimeReviewContinuationPermit = permit
            return permit
        }
    }

    private func permitsReviewContinuationLocked(
        _ permit: RuntimeReviewContinuationPermit?, session: ProvisionalSessionToken
    ) -> Bool {
        guard let permit, runtimeReviewContinuationPermit === permit else { return false }
        return permit.session == session && acceptedSession == session &&
            pointerEffectLease == permit.lease && freeModeInputActive && freeModeMotionPrepared
    }

    @discardableResult
    public func performDrag(
        _ request: PointerDragRequest,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        performDrag(request, submissionAuthorization: { $0() },
                    submissionIsCurrent: { true }, completion: completion)
    }

    @discardableResult
    func performDrag(
        _ request: PointerDragRequest,
        reviewWitness: RuntimeReviewDragSessionWitness? = nil,
        continuationPermit: RuntimeReviewContinuationPermit? = nil,
        heldInput: RuntimeHeldInputAuthorization? = nil,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerDragAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        var rejection = PointerEffectRejection.invalidRequest
        var replay: PointerDragAcknowledgement?
        var duplicate = false
        var conflictingIdentity = false
        var boundDownLocation: DesktopPoint?
        let owner: PointerDragOwner? = lock.withLock {
            let requiresReviewAuthorization = reservedReviewDragWitness?.session == request.session ||
                dragRecords[request.effectID]?.requiresReviewAuthorization == true
            let hasReviewWitness = reviewWitness === reservedReviewDragWitness &&
                reviewWitness?.permits(request) == true
            if requiresReviewAuthorization, !hasReviewWitness,
               !permitsReviewContinuationLocked(continuationPermit, session: request.session) {
                // This check precedes replay: public reconstruction cannot
                // retrieve a real owner, even after its session is retired.
                replay = PointerDragAcknowledgement(
                    request: request, outcome: .rejected(.staleLease), certainty: .noOutputPosted
                )
                return nil
            }
            if var record = dragRecords[request.effectID] {
                duplicate = true
                guard record.request == request else {
                    conflictingIdentity = true
                    return nil
                }
                if let acknowledgement = record.acknowledgement { replay = acknowledgement }
                else {
                    record.completions.append(completion)
                    dragRecords[request.effectID] = record
                }
                return nil
            }
            var admitted = false
            defer {
                if !admitted {
                    let acknowledgement = PointerDragAcknowledgement(
                        request: request, outcome: .rejected(rejection), certainty: .noOutputPosted
                    )
                    dragRecords[request.effectID] = KernelDragRecord(
                        request: request, requiresReviewAuthorization: requiresReviewAuthorization,
                        completions: [], acknowledgement: acknowledgement
                    )
                    rememberDragOutcomeLocked(request.effectID)
                    replay = acknowledgement
                }
            }
            guard pointerEffectOutput is any PointerDragOutput else {
                rejection = .capabilityUnavailable
                return nil
            }
            guard dragRequestInFlight == nil, armedPointerEffect == nil,
                  inFlightPointerSubmissions == 0,
                  request.generations.request > highestArmedPointerRequestGeneration
            else { return nil }
            let owner: PointerDragOwner
            switch request.operation {
            case .begin(let button):
                if dedicatedDragSession == request.session {
                    // A102. The pickup's down is bound to the target of its
                    // own acknowledged source move; the adapter presses
                    // only there.
                    guard button == .primary, let id = dedicatedPickupRequestID,
                          let record = pointerEffectRecords[id],
                          let acknowledgement = record.acknowledgement,
                          acknowledgement.outcome == .committed,
                          acknowledgement.certainty == .effectCompleted,
                          case .moveOnly(let source) = record.request.plan else { return nil }
                    boundDownLocation = source
                }
                guard dragLifecycle == nil, postedPointerButtonOwners.isEmpty,
                      pointerEffectRecords.values.allSatisfy({ $0.acknowledgement != nil }) else { return nil }
                owner = PointerDragOwner(session: request.session, button: button, generations: request.generations)
            case .move(let claim, let target):
                guard target.isFinite, dragLifecycle?.phase == .held,
                      dragLifecycle?.owner == claim,
                      postedPointerButtonOwners[claim.button] == .drag(claim) else { return nil }
                owner = claim
            case .release(let claim):
                guard dragLifecycle?.phase == .held, dragLifecycle?.owner == claim,
                      postedPointerButtonOwners[claim.button] == .drag(claim) else { return nil }
                owner = claim
            }
            guard owner.matches(request), !request.effectID.isEmpty else {
                rejection = .staleLease
                return nil
            }
            guard dragAuthorityIsCurrentLocked(request, owner: owner) else {
                rejection = .staleLease
                if dragLifecycle?.owner == owner { forceFailOpenLocked() }
                return nil
            }
            let phase: KernelDragPhase
            switch request.operation {
            case .begin: phase = .starting
            case .move: phase = .held
            case .release:
                phase = .releasing
                if runtimeDragInput?.session == request.session { runtimeDragInput?.press = nil }
            }
            dragLifecycle = KernelDragLifecycle(owner: owner, phase: phase)
            dragRequestInFlight = request
            highestArmedPointerRequestGeneration = request.generations.request
            dragRecords[request.effectID] = KernelDragRecord(
                request: request, requiresReviewAuthorization: requiresReviewAuthorization,
                completions: [completion]
            )
            admitted = true
            return owner
        }
        if let owner {
            let boundDownLocation = boundDownLocation
            pointerOutputQueue.async { [weak self] in
                self?.executeDrag(request, owner: owner, heldInput: heldInput, boundDownLocation: boundDownLocation,
                    submissionAuthorization: submissionAuthorization, submissionIsCurrent: submissionIsCurrent)
            }
            return .accepted
        }
        if let replay {
            pointerAcknowledgementQueue.async { completion(replay) }
        } else if conflictingIdentity {
            let acknowledgement = PointerDragAcknowledgement(
                request: request, outcome: .rejected(rejection), certainty: .noOutputPosted
            )
            pointerAcknowledgementQueue.async { completion(acknowledgement) }
        }
        return duplicate ? .duplicate : .accepted
    }

    /// Ownership loss must identify the exact hold; a late observer cannot
    /// revoke a replacement drag or release its button.
    public func invalidateDrag(
        _ owner: PointerDragOwner,
        completion: @escaping @Sendable (Bool) -> Void = { _ in }
    ) {
        lock.withLock {
            guard dragLifecycle?.owner == owner, dragLifecycle?.phase != .cleanupUncertain else { return }
            forceFailOpenLocked()
        }
        pointerCleanupQueue.async { [weak self] in
            guard let self else { completion(false); return }
            let safe = self.lock.withLock {
                self.postedPointerButtonOwners[owner.button] != .drag(owner) &&
                    !(self.dragLifecycle?.owner == owner && self.dragRequestInFlight != nil)
            }
            completion(safe)
        }
    }

    /// A45. The pointer observer retired this exact drag owner: physical
    /// pointer input arrived during the drag, or observation was lost. The
    /// observer has already refused the owner's planned output; this
    /// invalidates the drag here at once and tells the runtime, which owns
    /// the presentation and Ready.
    public func pointerObservationRetiredDrag(_ owner: PointerDragOwner) {
        invalidateDrag(owner)
        // After the invalidation, so the runtime's release-debt read sees
        // this owner's retirement; on the acknowledgement queue, never under
        // the kernel lock. The runtime matches the exact owner, so a late
        // delivery after a replacement changes nothing.
        guard let observer = lock.withLock({ observationDragRetirementObserver }) else { return }
        pointerAcknowledgementQueue.async { observer(owner) }
    }

    public func setObservationDragRetirementObserver(
        _ observer: (@Sendable (PointerDragOwner) -> Void)?
    ) {
        lock.withLock { observationDragRetirementObserver = observer }
    }

    private func dragAuthorityIsCurrentLocked(_ request: PointerDragRequest, owner: PointerDragOwner) -> Bool {
        guard started, !shuttingDown, !inputAdmissionSuppressed,
              (freeModeInputActive || dedicatedDragSession == request.session),
              acceptedSession == request.session, request.session.safetyEpoch == safetyEpoch,
              owner.matches(request), !request.effectID.isEmpty,
              request.generations.request > 0, request.generations.presentation > 0,
              request.generations.configuration == installedPolicy?.generation,
              request.generations.configuration == request.session.policyGeneration,
              let lease = pointerEffectLease, lease.session == request.session,
              lease.configurationGeneration == request.generations.configuration,
              lease.displayGeneration == request.generations.display,
              lease.desktopContextGeneration == request.generations.desktopContext,
              lease.capabilityGeneration == request.generations.capability,
              operationalAuthority().permitsPointerPosting,
              runtimeHeartbeatIsFreshLocked(at: monotonicNowNanoseconds())
        else { return false }
        return true
    }

    private func dragRequestIsCurrentLocked(_ request: PointerDragRequest, owner: PointerDragOwner) -> Bool {
        dragRequestInFlight == request && dragLifecycle?.owner == owner &&
            dragLifecycle?.phase != .cleanupUncertain && dragAuthorityIsCurrentLocked(request, owner: owner)
    }

    private func executeDrag(
        _ request: PointerDragRequest, owner: PointerDragOwner,
        heldInput: RuntimeHeldInputAuthorization?,
        boundDownLocation: DesktopPoint?,
        submissionAuthorization: PointerEffectSubmissionAuthorization,
        submissionIsCurrent: @escaping @Sendable () -> Bool
    ) {
        let attempt = PointerPrimitiveSubmissionAttempt()
        _ = submissionAuthorization { [self] in
            attempt.perform {
                self.submitDrag(request, owner: owner, heldInput: heldInput,
                                boundDownLocation: boundDownLocation, submissionIsCurrent: submissionIsCurrent)
            }
        }
        let result = attempt.close()
        let submissionRemainsCurrent = submissionIsCurrent()
        // A59 and A95. A move is withheld only on the adapter's own answer,
        // `.withheld` (its holds alone refused it, every adapter check passed
        // on both sides of that decision, and the adapter still holds this
        // owner as before), or on this kernel's hold refusal made before the
        // adapter was entered (`submitDrag`). The kernel adds only what is
        // its own: whether this step may be withheld at all, and its
        // currency (this request, the runtime deadline and a held lifecycle).
        // Nothing was posted and the button stays held; the runtime settles
        // the hold. Every other refusal fails the drag and releases the owner.
        var withheld = false
        if case .move = request.operation, result == .withheld, heldInput?.withholds == true {
            withheld = lock.withLock {
                submissionRemainsCurrent && dragRequestIsCurrentLocked(request, owner: owner) &&
                    dragLifecycle?.phase == .held
            }
        }
        // On failure, the owners to clean are frozen with that decision.
        let failureTargets: [PointerButton: PostedPointerOwner]? = withheld ? nil : lock.withLock {
            guard result == .posted, submissionRemainsCurrent,
                  dragRequestIsCurrentLocked(request, owner: owner) else {
                if dragLifecycle?.owner == owner {
                    dragLifecycle?.phase = .cleanupUncertain
                    if request.session.safetyEpoch == safetyEpoch { forceFailOpenLocked() }
                }
                return pointerCleanupTargetsLocked()
            }
            switch request.operation {
            case .begin, .move: dragLifecycle?.phase = .held
            case .release: dragLifecycle = nil
            }
            // F67. This is where a mouse-button key's down becomes
            // confirmed. Scroll keys held from before (only a neutral pair
            // can be; a live direction has already ended the session, A103)
            // are dropped now, as a dedicated drag drops them (A106): they
            // neither scroll nor give a direction later, and do nothing
            // until pressed again.
            if case .begin = request.operation, freeModeButtonDownIsConfirmedLocked() {
                freeModeScrollDirectionOrigins.removeAll(keepingCapacity: true)
            }
            return nil
        }
        let completed = failureTargets == nil && !withheld
#if DEBUG
        if failureTargets != nil {
            let hook = lock.withLock { () -> (@Sendable () -> Void)? in
                defer { failedDragCleanupHook = nil }
                return failedDragCleanupHook
            }
            hook?()
        }
#endif
        // A fail-open above may have queued its own pass for the same owner.
        // Whichever pass holds the release reports it; if that is the other
        // one, this step is acknowledged as `.cleanupUncertain` and the
        // ledger keeps new authority closed until the release is confirmed.
        let cleaned = failureTargets.map { runPointerCleanupRecovery(targets: $0) } ?? true
        var acknowledgement: PointerDragAcknowledgement
        if withheld {
            acknowledgement = PointerDragAcknowledgement(
                request: request, outcome: .withheld(owner), certainty: .noOutputPosted
            )
        } else if completed {
            let outcome: PointerDragOutcome
            switch request.operation {
            case .begin: outcome = .held(owner)
            case .move: outcome = .moved(owner)
            case .release: outcome = .released(owner)
            }
            acknowledgement = PointerDragAcknowledgement(request: request, outcome: outcome, certainty: .effectCompleted)
        } else {
            acknowledgement = PointerDragAcknowledgement(request: request,
                outcome: cleaned ? .failedAndCleaned : .cleanupUncertain,
                certainty: result == .posted || result == .postedButUnconfirmed
                    ? .partialOutputMayHaveOccurred : .noOutputPosted)
        }
        let completions: [@Sendable (PointerDragAcknowledgement) -> Void] = lock.withLock {
            guard var record = dragRecords[request.effectID], record.request == request,
                  record.acknowledgement == nil else { return [] }
            acknowledgement.refusedByShortcut = record.refusedByShortcut && !record.downWasSubmitted
            record.acknowledgement = acknowledgement
            let completions = record.completions
            record.completions = []
            dragRecords[request.effectID] = record
            if dragRequestInFlight == request { dragRequestInFlight = nil }
            retireCleanedDragLocked()
            rememberDragOutcomeLocked(request.effectID)
            return completions
        }
        for completion in completions { pointerAcknowledgementQueue.async { [acknowledgement] in completion(acknowledgement) } }
    }

    private func rememberDragOutcomeLocked(_ effectID: String) {
        dragOutcomeOrder.append(effectID)
        if dragOutcomeOrder.count > Self.maximumRecordedSessionOutcomes {
            dragRecords.removeValue(forKey: dragOutcomeOrder.removeFirst())
        }
    }

    private func submitDrag(
        _ request: PointerDragRequest, owner: PointerDragOwner,
        heldInput: RuntimeHeldInputAuthorization?,
        boundDownLocation: DesktopPoint?,
        submissionIsCurrent: @escaping @Sendable () -> Bool
    ) -> PointerPrimitiveOutputResult? {
        guard let output = pointerEffectOutput as? any PointerDragOutput, output.isAvailable else { return nil }
        pointerSubmissionBarrier.lock()
        defer { pointerSubmissionBarrier.unlock() }
        let isRelease: Bool
        if case .release = request.operation { isRelease = true } else { isRelease = false }
        let isPress: Bool
        if case .begin = request.operation { isPress = true } else { isPress = false }
        guard submissionIsCurrent(), lock.withLock({ dragRequestIsCurrentLocked(request, owner: owner) })
        else { return nil }
        // A95. Holds that already refuse leave the adapter unentered, so its
        // held state is exactly as the last step left it: a move is withheld
        // and `executeDrag` adds only its own currency. A refused down fails.
        if !isRelease, heldInput?.admits() == false {
            if case .move = request.operation { return .withheld }
            return nil
        }
        guard isRelease || !protectedInputReadsActive(),
              lock.withLock({ () -> Bool in
                  guard dragRequestIsCurrentLocked(request, owner: owner) else { return false }
                  inFlightPointerSubmissions += 1
                  if isPress { unresolvedPointerPressSubmissions += 1 }
                  return true
              }) else { return nil }
        defer {
            lock.withLock {
                inFlightPointerSubmissions -= 1
                if isPress { unresolvedPointerPressSubmissions -= 1 }
            }
        }
        // Protection found at the last check refuses a planned down or move.
        // `executeDrag` then revokes the session once, as for any refusal,
        // and its cleanup releases the hold. A release is never refused.
        // The protected-input read can block, so the adapter runs it first;
        // this request's currency, the runtime deadline and the adapter's
        // own owner, slot and takeover checks follow it.
        // A56 and A59. The holds this down or move depends on are read live
        // in the same blocking phase and checked again last, after every
        // other bounded check. A release depends on no hold. A63: the hold
        // check is handed to the adapter separately so it runs after the
        // adapter's own checks too; a move it alone refuses keeps the drag.
        let admission = PointerPrimitiveSubmissionAdmission()
        let nativeSubmissionProbe: @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            guard isRelease || !self.protectedInputReadsActive() else { return false }
            if !isRelease { heldInput?.probe() }
            return true
        }
        let nativeSubmissionIsCurrent: @Sendable () -> Bool = { [weak self] in
            admission.check(probe: nativeSubmissionProbe) {
                guard let self,
                      self.lock.withLock({ self.dragRequestIsCurrentLocked(request, owner: owner) })
                else { return false }
                return submissionIsCurrent()
            }
        }
        // Bounded: this check's own reads, latched by the probe above, and
        // the published presses. Never called before `nativeSubmissionIsCurrent`.
        // A78. The last decision: this request, its session and epoch, and
        // the holds are judged together under the kernel lock, which also
        // orders every key event, so a re-press, Escape or late key-up that
        // ends the press cannot fall between them. A release is never held
        // back. A move refused here for a request that ended is failed by
        // `executeDrag`, never treated as withheld. A85: the adapter judges
        // its observation slot and takeover again after this answer, so a
        // timely key-up can never stand in for a slot already withdrawn.
        let nativeHoldIsCurrent: @Sendable () -> Bool = { [weak self] in
            if isRelease { return true }
            guard let self, !admission.wasDenied else { return false }
            return self.lock.withLock {
                self.dragRequestIsCurrentLocked(request, owner: owner) && heldInput?.admits() != false &&
                    self.dragRoutedInputAdmitsLocked(request, heldInput: heldInput)
            }
        }
        let primitive: PointerDragPrimitive
        switch request.operation {
        case .begin: primitive = .buttonDown
        case .move(_, let target): primitive = .move(to: target)
        case .release: return releasePostedDrag(owner, recovery: false,
            submissionIsCurrent: nativeSubmissionIsCurrent)
        }
        let result = output.postDrag(primitive, owner: owner,
            boundLocation: primitive == .buttonDown ? boundDownLocation : nil, submissionProbe: {
            admission.probe(nativeSubmissionProbe)
        }, submissionIsCurrent: nativeSubmissionIsCurrent, holdIsCurrent: nativeHoldIsCurrent) { [weak self] in
            guard let self, primitive == .buttonDown else { return }
            let needsCleanup = self.lock.withLock {
                guard self.dragRequestInFlight == request, self.dragLifecycle?.owner == owner,
                      self.dragRecords[request.effectID]?.downWasSubmitted == false else { return false }
                self.dragRecords[request.effectID]?.downWasSubmitted = true
                self.postedPointerButtonOwners[owner.button] = .drag(owner)
                return self.dragLifecycle?.phase == .cleanupUncertain || owner.session.safetyEpoch != self.safetyEpoch
            }
            // A late down of a retired drag is released as that exact owner
            // only; never as whatever else is recorded by then.
            if needsCleanup {
                self.schedulePointerCleanupRecovery(targets: [owner.button: .drag(owner)])
            }
        }
        if primitive == .buttonDown, result == .posted || result == .postedButUnconfirmed {
            lock.withLock {
                // A cleanup may already have confirmed this owner's release
                // while validation was blocked; never recreate that debt.
                if dragRequestInFlight == request, dragLifecycle?.owner == owner,
                   dragRecords[request.effectID]?.downWasSubmitted == false {
                    dragRecords[request.effectID]?.downWasSubmitted = true
                    postedPointerButtonOwners[owner.button] = .drag(owner)
                }
            }
        }
        return result
    }

    private func pointerCleanupTargetsLocked() -> [PointerButton: PostedPointerOwner] {
        postedPointerButtonOwners.filter { _, owner in
            if case .drag(let claim) = owner,
               dragLifecycle?.owner == claim, dragLifecycle?.phase != .cleanupUncertain { return false }
            return true
        }
    }

    /// A127. The holds of sessions retired before `epoch`: a retirement
    /// advances the epoch, and every later session carries a newer one.
    private func pointerCleanupTargetsLocked(
        retiredBefore epoch: UInt64
    ) -> [PointerButton: PostedPointerOwner] {
        pointerCleanupTargetsLocked().filter { $0.value.session.safetyEpoch < epoch }
    }

    private func releasePostedDrag(
        _ owner: PointerDragOwner, recovery: Bool = true,
        submissionIsCurrent: @escaping @Sendable () -> Bool = { true }
    ) -> PointerPrimitiveOutputResult {
        guard let output = pointerEffectOutput as? any PointerDragOutput else { return .failedBeforePosting }
        let reservation = UUID()
        let admitted = lock.withLock {
            guard postedPointerButtonOwners[owner.button] == .drag(owner), dragReleaseReservation == nil
            else { return false }
            if recovery { dragReleaseReservation = reservation }
            return true
        }
        guard admitted else { return .failedBeforePosting }
        let result = recovery ? output.releaseDragForRecovery(owner: owner)
            : output.postDrag(.buttonUp, owner: owner, submissionIsCurrent: submissionIsCurrent) { [weak self] in
                guard let self else { return }
                self.lock.withLock {
                    // Preparation can be superseded by recovery. The adapter owns
                    // the atomic submission fence; reserve here through validation.
                    guard self.postedPointerButtonOwners[owner.button] == .drag(owner),
                          self.dragReleaseReservation == nil else { return }
                    self.dragReleaseReservation = reservation
                }
            }
        lock.withLock {
            if result == .posted, postedPointerButtonOwners[owner.button] == .drag(owner) {
                postedPointerButtonOwners.removeValue(forKey: owner.button)
            }
            if dragReleaseReservation == reservation { dragReleaseReservation = nil }
            retireCleanedDragLocked()
        }
        return result
    }

    private func retireCleanedDragLocked() {
        guard let drag = dragLifecycle, drag.phase == .cleanupUncertain,
              dragRequestInFlight == nil, dragReleaseReservation == nil,
              postedPointerButtonOwners[drag.owner.button] != .drag(drag.owner) else { return }
        dragLifecycle = nil
    }

    @discardableResult
    public func performPointerEffect(
        _ request: PointerEffectRequest,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        enqueuePointerEffect(request, submissionAuthorization: nil, submissionIsCurrent: nil, completion: completion)
    }

    @discardableResult
    public func performPointerEffect(
        _ request: PointerEffectRequest,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        enqueuePointerEffect(request, submissionAuthorization: submissionAuthorization,
                             submissionProbe: nil,
                             submissionIsCurrent: submissionIsCurrent, completion: completion)
    }

    @discardableResult
    public func performPointerEffect(
        _ request: PointerEffectRequest,
        submissionAuthorization: @escaping PointerEffectSubmissionAuthorization,
        submissionProbe: @escaping @Sendable () -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        enqueuePointerEffect(request, submissionAuthorization: submissionAuthorization,
                             submissionProbe: submissionProbe,
                             submissionIsCurrent: submissionIsCurrent, completion: completion)
    }

    func performPointerEffect(
        _ request: PointerEffectRequest,
        continuationPermit: RuntimeReviewContinuationPermit,
        submissionAuthorization: PointerEffectSubmissionAuthorization?,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionIsCurrent: (@Sendable () -> Bool)?,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        enqueuePointerEffect(request, continuationPermit: continuationPermit,
                             submissionAuthorization: submissionAuthorization,
                             submissionProbe: submissionProbe,
                             submissionIsCurrent: submissionIsCurrent, completion: completion)
    }

    func performPointerEffect(
        _ request: PointerEffectRequest,
        scrollCancellation: RuntimeFreeModeScrollCancellation,
        continuationPermit: RuntimeReviewContinuationPermit?,
        submissionAuthorization: PointerEffectSubmissionAuthorization?,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionIsCurrent: (@Sendable () -> Bool)?,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        enqueuePointerEffect(request, continuationPermit: continuationPermit,
                             submissionAuthorization: submissionAuthorization,
                             submissionProbe: submissionProbe,
                             submissionIsCurrent: submissionIsCurrent,
                             scrollCancellation: scrollCancellation, completion: completion)
    }

    private func enqueuePointerEffect(
        _ request: PointerEffectRequest,
        continuationPermit: RuntimeReviewContinuationPermit? = nil,
        submissionAuthorization: PointerEffectSubmissionAuthorization?,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionIsCurrent: (@Sendable () -> Bool)?,
        scrollCancellation: RuntimeFreeModeScrollCancellation? = nil,
        completion: @escaping @Sendable (PointerEffectAcknowledgement) -> Void
    ) -> PointerEffectSubmission {
        enum SubmissionWork {
            case execute
            case joined
            case replay(PointerEffectAcknowledgement)
            case rejectConflict([PointerButton: PostedPointerOwner])
            case rejectDrag
            case rejectReview
        }

        let work: SubmissionWork = lock.withLock {
            // Both public overloads enter here. A caller-provided submission
            // closure is not the opaque review permit, including for replay.
            if reservedReviewDragWitness?.session == request.session,
               !permitsReviewContinuationLocked(continuationPermit, session: request.session) {
                return .rejectReview
            }
            if var record = pointerEffectRecords[request.effectID] {
                guard record.request == request else {
                    if dragLifecycle != nil { return .rejectDrag }
                    rememberSessionOutcome(request.session, end: true)
                    forceFailOpenLocked()
                    return .rejectConflict(pointerCleanupTargetsLocked())
                }
                if let acknowledgement = record.acknowledgement {
                    return .replay(acknowledgement)
                }
                record.completions.append(completion)
                pointerEffectRecords[request.effectID] = record
                return .joined
            }
            if dragLifecycle != nil { return .rejectDrag }

            var record = PointerEffectRecord(
                request: request,
                submissionAuthorization: submissionAuthorization,
                submissionProbe: submissionProbe,
                submissionIsCurrent: submissionIsCurrent,
                scrollCancellation: scrollCancellation?.matches(request) == true ? scrollCancellation : nil,
                completions: [completion]
            )
            // A123. Judged from the input that committed the effect, bound
            // before the runtime's asynchronous work (a control check, a
            // window proof): a key routed since then counts even though it
            // arrived before this acceptance. Never later than now.
            record.routedAt = min(request.routedAt ?? routedInput.current, routedInput.current)
            pointerEffectRecords[request.effectID] = record
            return .execute
        }

        switch work {
        case .execute:
            pointerOutputQueue.async { [weak self] in
                self?.executePointerEffect(request)
            }
            return .accepted
        case .joined:
            return .duplicate
        case .replay(let acknowledgement):
            pointerAcknowledgementQueue.async {
                completion(acknowledgement)
            }
            return .duplicate
        case .rejectConflict(let targets):
            pointerOutputQueue.async { [weak self] in
                guard let self else { return }
                guard self.cleanupPostedPointerButtons(targets: targets) else {
                    // A deferred exhaustion report may be waiting on this release.
                    self.schedulePointerCleanupRecovery(targets: targets)
                    return
                }
                // This release may have been the one a deferred exhaustion
                // report was waiting on; that effect completes here.
                self.deliverAllPendingPointerEffects()
                let acknowledgement = PointerEffectAcknowledgement(
                    request: request,
                    outcome: .rejected(.invalidRequest),
                    certainty: .noOutputPosted
                )
                self.pointerAcknowledgementQueue.async {
                    completion(acknowledgement)
                }
            }
            return .duplicate
        case .rejectDrag, .rejectReview:
            let acknowledgement = PointerEffectAcknowledgement(
                request: request, outcome: .rejected(.invalidRequest), certainty: .noOutputPosted
            )
            pointerAcknowledgementQueue.async { completion(acknowledgement) }
            return .accepted
        }
    }

    public func forceFailOpen() {
        retireAndScheduleCleanup { forceFailOpenLocked() }
    }

    public func protectedInputDidBegin() {
        retireAndScheduleCleanup {
            forceFailOpenLocked()
            markProtectedGapLocked()
        }
    }

    /// Retires work under the kernel lock and, in that same lock, freezes
    /// the exact owners its cleanup may release. A hold recorded after this
    /// decision (a new session's click or drag, even on the same button) is
    /// never a target, however late the pass runs; the pass also skips any
    /// frozen owner that is no longer recorded by then.
    private func retireAndScheduleCleanup(_ retire: () -> Void) {
        let targets = lock.withLock { () -> [PointerButton: PostedPointerOwner] in
            retire()
            return pointerCleanupTargetsLocked()
        }
#if DEBUG
        let hook = lock.withLock { () -> (@Sendable () -> Void)? in
            defer { retirementDecidedHook = nil }
            return retirementDecidedHook
        }
        hook?()
#endif
        schedulePointerCleanupRecovery(targets: targets)
    }

    public var protectedInputGapSequence: UInt64 {
        lock.withLock { protectedGapSequence }
    }

    /// A protected context can hide key edges. Key history needs no marker
    /// for that: a key's next event settles it (see `observeInput`). The
    /// count tells the modifier-gesture monitor that held input it has not
    /// seen may exist.
    private func markProtectedGapLocked() {
        protectedGapSequence &+= 1
    }

    /// No session, pending activation, mode handoff, drag or posted button:
    /// nothing could act on a key's old routing state.
    private var keyHistoryIsIdleLocked: Bool {
        acceptedSession == nil && provisionalSession == nil && pendingGridModeHandoff == nil &&
            dragLifecycle == nil && postedPointerButtonOwners.isEmpty
    }

    /// Whether any routing state still expects this key's release.
    private func keyHistoryBelievesHeldLocked(_ key: String) -> Bool {
        consumedRoutingOrigins.contains(key) || passedThroughHeldKeys.contains(key) ||
            freeModeButtonReleaseDebt.contains(key) || dialogOrigins[key] != nil ||
            earlyActionReleaseOrigins.contains(key) || directActionOrigins[key] != nil ||
            nudgeDirectionOrigins.contains(key) || freeModeDirectionOrigins[key] != nil ||
            freeModeScrollDirectionOrigins[key] != nil || freeModeButtonOrigins[key] != nil ||
            freeModeSpeedOrigins[key] != nil || gridRepeatOrigin?.physicalKey == key ||
            dedicatedDragOrigin?.control.key == key
    }

    /// Settles a release that was hidden: nothing still waits for this key.
    /// Called only for inherited state (idle, an earlier interaction, or a
    /// release already known) and, in Free Mode input, for a movement,
    /// scroll or speed hold whose key a fresh press shows was let go (A79,
    /// A86); never for an owner or any other hold of the current interaction.
    private func dropKeyHistoryLocked(_ key: String) {
        keyOrigins.removeValue(forKey: key)
        if activationOrigin == key {
            // A stale activation release must not claim this new press's up.
            activationAwaitingRelease = false
            activationOrigin = nil
        }
        if nudgeInputState?.originKey == key { nudgeInputState = nil }
        consumedRoutingOrigins.remove(key)
        passedThroughHeldKeys.remove(key)
        freeModeButtonReleaseDebt.remove(key)
        dialogOrigins.removeValue(forKey: key)
        earlyActionReleaseOrigins.remove(key)
        directActionOrigins.removeValue(forKey: key)
        nudgeDirectionOrigins.remove(key)
        freeModeDirectionOrigins.removeValue(forKey: key)
        freeModeScrollDirectionOrigins.removeValue(forKey: key)
        freeModeButtonOrigins.removeValue(forKey: key)
        freeModeSpeedOrigins.removeValue(forKey: key)
        if gridRepeatOrigin?.physicalKey == key { gridRepeatOrigin = nil }
        if dedicatedDragOrigin?.control.key == key { dedicatedDragOrigin = nil }
    }

    /// A49. Installs the live key read used before each tick that renews
    /// output from held keys. Without it that check is skipped.
    public func setPhysicalKeyStateProbe(
        _ probe: @escaping @Sendable (String) -> PhysicalKeyState
    ) {
        lock.withLock { physicalKeyState = probe }
    }

    /// A56 and A71. How long an owner key may read as not down, from the
    /// first such read, before its release counts as hidden: that read plus
    /// this grace is the press's cutoff. Its output is refused from the
    /// first read; the grace only lets an in-flight key-up arrive and click
    /// or drop normally instead of ending the session. A key-up the kernel
    /// handles at or after the cutoff grants nothing. The cutoff is judged
    /// on the kernel clock when the kernel handles that key-up, not by the
    /// time macOS stamped on it.
    static let ownerReleaseGraceNanoseconds: UInt64 = 30_000_000

    /// A49. The keys whose hold output relies on: movement, scroll and speed
    /// keys, a held pointer-button key, and a dedicated Hold-drag key. A
    /// Toggle drag is latched and relies on no continuing key.
    private func heldTickKeysLocked() -> Set<String> {
        var keys = Set(freeModeDirectionOrigins.keys)
        keys.formUnion(freeModeScrollDirectionOrigins.keys)
        keys.formUnion(freeModeSpeedOrigins.keys)
        keys.formUnion(freeModeButtonOrigins.keys)
        if let press = dedicatedDragOrigin, press.control.gesture == .hold { keys.insert(press.control.key) }
        return keys
    }

    /// A57. Every key with held routing state, whatever its gesture.
    private func heldOriginKeysLocked() -> Set<String> {
        var keys = Set(freeModeDirectionOrigins.keys)
        keys.formUnion(freeModeScrollDirectionOrigins.keys)
        keys.formUnion(freeModeSpeedOrigins.keys)
        keys.formUnion(freeModeButtonOrigins.keys)
        if let press = dedicatedDragOrigin { keys.insert(press.control.key) }
        return keys
    }

    private func reviseHeldPressesLocked<Value: Equatable>(
        from old: [String: Value], to new: [String: Value]
    ) {
        for (key, value) in new where old[key] != value { mintHeldPressLocked(key) }
        publishHeldPressesLocked()
    }

    private func mintHeldPressLocked(_ key: String) {
        lastHeldPressRevision &+= 1
        heldPressRevisions[key] = lastHeldPressRevision
    }

    private func publishHeldPressesLocked() {
        var current: [String: UInt64] = [:]
        for key in heldOriginKeysLocked() {
            if let revision = heldPressRevisions[key] { current[key] = revision }
        }
        heldPressLedger.publish(current)
    }

    private func currentHeldPressLocked(_ key: String) -> HeldPress? {
        guard heldOriginKeysLocked().contains(key), let revision = heldPressRevisions[key] else { return nil }
        return HeldPress(key: key, revision: revision)
    }

    private func heldPressIsCurrentLocked(_ press: HeldPress) -> Bool {
        currentHeldPressLocked(press.key) == press
    }

    /// A64. The current press of this key, unless a check has read it as
    /// not down. Only a live press may begin, apply or support output.
    private func liveHeldPressLocked(_ key: String) -> HeldPress? {
        guard let press = currentHeldPressLocked(key), heldPressLedger.isLive(press) else { return nil }
        return press
    }

    /// A79. The held intent of this key's movement, scroll or speed origin.
    private func heldMotionIntentLocked(_ key: String) -> KernelInputIntent? {
        if let direction = freeModeDirectionOrigins[key] { return .freeModeDirection(direction, isHeld: true) }
        if let direction = freeModeScrollDirectionOrigins[key] { return .freeModeScrollDirection(direction, isHeld: true) }
        if let speed = freeModeSpeedOrigins[key] { return .freeModeSpeed(speed, isHeld: true) }
        return nil
    }

    /// A86. What the key-up of a held movement, scroll or speed intent
    /// reports: the same intent, released.
    private static func releaseOfHeldMotion(_ hold: KernelInputIntent) -> KernelInputIntent? {
        switch hold {
        case .freeModeDirection(let direction, true): .freeModeDirection(direction, isHeld: false)
        case .freeModeScrollDirection(let direction, true): .freeModeScrollDirection(direction, isHeld: false)
        case .freeModeSpeed(let speed, true): .freeModeSpeed(speed, isHeld: false)
        default: nil
        }
    }

    /// A78. The most recent press of any key of this pointer button, current
    /// or not. Revisions only grow, so the highest is the latest.
    private func latestButtonPressLocked(_ button: FreeModeButton) -> HeldPress? {
        guard let policy = installedPolicy else { return nil }
        var keys = Array(policy.freeModeButtonKeys.filter { $0.value == button }.keys)
        if button == .primary, let exitKey = FreeModeButtonBindings.clickAndExitKey(in: policy) {
            keys.append(exitKey)
        }
        return keys
            .compactMap { key in heldPressRevisions[key].map { HeldPress(key: key, revision: $0) } }
            .max { $0.revision < $1.revision }
    }

    /// A64. Owner keys: a held pointer-button key and a Hold drag key.
    private func heldOwnerKeysLocked() -> Set<String> {
        var keys = Set(freeModeButtonOrigins.keys)
        if let press = dedicatedDragOrigin, press.control.gesture == .hold { keys.insert(press.control.key) }
        return keys
    }

    /// A71. Whether this owner key's current press has reached its cutoff.
    /// The cutoff is read first and the clock after it, so a read recorded
    /// meanwhile can never make the press look older than it is.
    private func ownerCutoffHasPassedLocked(_ key: String) -> Bool {
        guard heldOwnerKeysLocked().contains(key), let press = currentHeldPressLocked(key),
              let cutoff = heldPressLedger.cutoff(press) else { return false }
        return monotonicNowNanoseconds() >= cutoff
    }

    /// The press a routed held down began, if its routing state stands.
    private func heldPressBegunLocked(by decision: KernelInputDecision, key: String) -> HeldPress? {
        switch decision.intent {
        case .freeModeDirection(_, true), .freeModeScrollDirection(_, true),
             .freeModeSpeed(_, true), .freeModeButton(_, true):
            break
        case .dedicatedDragPressed(let press):
            guard dedicatedDragOrigin == press else { return nil }
            return currentHeldPressLocked(press.control.key)
        default:
            return nil
        }
        // The routed key is the one whose origin the route just recorded.
        return currentHeldPressLocked(key)
    }

    /// Whether the key's routing state began in the current interaction.
    private func isCurrentInteractionLocked(_ key: String) -> Bool {
        keyOrigins[key] == .interaction(keyRoutingInteraction)
    }

    func isHeldPressCurrent(_ press: HeldPress, session: ProvisionalSessionToken) -> Bool {
        lock.withLock { acceptedSession == session && liveHeldPressLocked(press.key) == press }
    }

    func heldContributions(for session: ProvisionalSessionToken) -> HeldContributions? {
        lock.withLock {
            guard acceptedSession == session else { return nil }
            var contributions = HeldContributions()
            func supports(_ key: String) -> Bool {
                isCurrentInteractionLocked(key) && liveHeldPressLocked(key) != nil
            }
            for (key, direction) in freeModeDirectionOrigins where supports(key) {
                contributions.directions.insert(direction)
            }
            for (key, direction) in freeModeScrollDirectionOrigins where supports(key) {
                contributions.scrollDirections.insert(direction)
            }
            for (key, speed) in freeModeSpeedOrigins where supports(key) {
                contributions.speeds.insert(speed)
            }
            return contributions
        }
    }

    func heldInputAuthorization(
        for session: ProvisionalSessionToken, owner: HeldOwnerQuery?,
        motion: HeldContributions, withholds: Bool
    ) -> HeldInputAuthorizationDecision {
        lock.withLock {
            guard acceptedSession == session else { return .sessionInactive }
            func presses<Value: Hashable>(_ values: Set<Value>, in origins: [String: Value]) -> [HeldPress]? {
                var result: [HeldPress] = []
                for value in values {
                    let matching = origins.keys.sorted().filter {
                        origins[$0] == value && isCurrentInteractionLocked($0)
                    }.compactMap(liveHeldPressLocked)
                    guard !matching.isEmpty else { return nil }
                    result += matching
                }
                return result
            }
            guard let directions = presses(motion.directions, in: freeModeDirectionOrigins),
                  let scrolls = presses(motion.scrollDirections, in: freeModeScrollDirectionOrigins),
                  let speeds = presses(motion.speeds, in: freeModeSpeedOrigins) else { return .notHeld }
            // A104. A pixel step is made only for the vector the routed scroll
            // keys give now, even if a key's handler has not yet run, and is
            // claimed for that vector at this revision.
            var scrollClaim: FreeModeScrollClaim?
            if owner == nil, !motion.scrollDirections.isEmpty {
                guard Set(freeModeSpeedOrigins.values) == motion.speeds,
                      let vector = Self.freeModeScrollVector(of: motion.scrollDirections),
                      vector == effectiveScrollVector else { return .notHeld }
                scrollClaim = FreeModeScrollClaim(
                    basis: .pixel(vector, vectorRevision: scrollVectorRevision), since: lastHeldPressRevision,
                    routedAt: routedInput.current)
            }
            // A112. A tick's move is claimed for exactly the directions and
            // speeds it was made from, at this routing revision.
            let motionClaim: FreeModeScrollClaim? = motion.directions.isEmpty ? nil : FreeModeScrollClaim(
                basis: .motion(HeldContributions(directions: motion.directions, speeds: motion.speeds)),
                since: lastHeldPressRevision, routedAt: routedInput.current)
            var ownerPress: HeldPress?
            var clickable = false
            switch owner {
            case nil:
                break
            case .button(let button, let isClickable)?:
                clickable = isClickable
                let key = freeModeButtonOrigins.keys.sorted().first { freeModeButtonOrigins[$0] == button }
                ownerPress = key.flatMap(currentHeldPressLocked)
                // A press a check has read as up permits nothing (A64).
                if let press = ownerPress, !heldPressLedger.isLive(press) { return .notHeld }
                // A78. A click whose key-up was already routed names that
                // exact press, the latest of its button, and only while the
                // ledger keeps its own timely release.
                if ownerPress == nil, isClickable, let press = latestButtonPressLocked(button),
                   heldPressLedger.state(press) == .released {
                    ownerPress = press
                }
                if ownerPress == nil { return .notHeld }
            case .dedicated(let press)?:
                guard press.control.gesture == .hold, dedicatedDragOrigin == press,
                      let live = liveHeldPressLocked(press.control.key) else { return .notHeld }
                ownerPress = live
            }
            return .authorized(RuntimeHeldInputAuthorization(
                owner: ownerPress, ownerIsClickable: clickable, motion: directions + scrolls + speeds,
                withholds: withholds, scrollClaim: scrollClaim, motionClaim: motionClaim,
                routedAt: routedInput.current, ledger: heldPressLedger,
                physicalKeyState: physicalKeyState, now: monotonicNowNanoseconds
            ))
        }
    }

    func heldInputAuthorization(
        for session: ProvisionalSessionToken, scrollPress press: HeldPress
    ) -> HeldInputAuthorizationDecision {
        lock.withLock {
            guard acceptedSession == session else { return .sessionInactive }
            // A104. A pointer-button press routed after this press owes it
            // nothing more, even while that press's handler still waits.
            guard freeModeScrollDirectionOrigins[press.key] != nil, isCurrentInteractionLocked(press.key),
                  liveHeldPressLocked(press.key) == press,
                  lastPointerButtonPressRevision < press.revision else { return .notHeld }
            return .authorized(RuntimeHeldInputAuthorization(
                owner: nil, ownerIsClickable: false, motion: [press], withholds: true,
                scrollClaim: FreeModeScrollClaim(basis: .line(press), since: press.revision,
                                                 routedAt: routedInput.current),
                routedAt: routedInput.current,
                ledger: heldPressLedger, physicalKeyState: physicalKeyState, now: monotonicNowNanoseconds
            ))
        }
    }

    /// A56 and A71. The next check is due within `periodicNanoseconds` while
    /// a held key needs checking, and no later than the earliest owner
    /// cutoff, so the timer waits only for what is left of a grace. The
    /// cutoffs are read first and the clock after them; the delay never
    /// underflows. Nothing else is called while the lock is held.
    func heldInputCheckSchedule(
        for session: ProvisionalSessionToken, periodicNanoseconds: UInt64
    ) -> HeldInputCheckSchedule? {
        lock.withLock {
            guard physicalKeyState != nil, acceptedSession == session, !heldTickKeysLocked().isEmpty else { return nil }
            let cutoff = heldOwnerKeysLocked().compactMap(currentHeldPressLocked).compactMap(heldPressLedger.cutoff).min()
            let now = monotonicNowNanoseconds()
            var delay = periodicNanoseconds
            if let cutoff { delay = min(delay, cutoff > now ? cutoff - now : 0) }
            let (due, overflow) = now.addingReportingOverflow(delay)
            return HeldInputCheckSchedule(delayNanoseconds: delay, dueNanoseconds: overflow ? .max : due)
        }
    }

    /// A81 and A94. The runtime installs a check's wake some time after its
    /// schedule was taken. The timer gets the due time itself, bound to this
    /// clock, and measures what is left of it only at its own anchor.
    func heldInputCheckDeadline(until dueNanoseconds: UInt64) -> RuntimeDeadline {
        RuntimeDeadline(dueNanoseconds: dueNanoseconds) { [self] in monotonicNowNanoseconds() }
    }

    /// A49. Before a tick renews output from held keys, each key it relies on
    /// must read as down now. A key event alone cannot show a release that
    /// was hidden, for example by secure input between two clear samples.
    /// The read runs outside the lock, so key events and cancellation never
    /// wait for it; if an edge arrives while it runs, it reads again. A read
    /// that raced an edge every time is never trusted (A57): the result is
    /// deferred and applies nothing.
    ///
    /// A70. Each read names the exact press it read. A read of a press as
    /// not down is recorded in the shared ledger as soon as it is made,
    /// whether or not this batch is later applied, so an edge that makes the
    /// check read again cannot erase it. The ledger keeps it for that press
    /// only; a later press of the key never inherits it.
    func confirmHeldInput(for session: ProvisionalSessionToken) -> HeldInputConfirmation {
        for _ in 0..<3 {
            guard let (probe, presses, sequence) = lock.withLock({
                () -> (@Sendable (String) -> PhysicalKeyState, [HeldPress], UInt64)? in
                guard let probe = physicalKeyState, acceptedSession == session else { return nil }
                return (probe, heldTickKeysLocked().sorted().compactMap(currentHeldPressLocked), keyEventSequence)
            }), !presses.isEmpty else { return HeldInputConfirmation() }
            for press in presses where probe(press.key) != .down {
                heldPressLedger.suspend(press, at: monotonicNowNanoseconds())
            }
            let result: HeldInputConfirmation? = lock.withLock {
                guard acceptedSession == session else { return HeldInputConfirmation() }
                guard keyEventSequence == sequence else { return nil }
                return settleUnconfirmedHeldInputLocked()
            }
            if let result { return result }
        }
        return HeldInputConfirmation(deferred: true)
    }

    /// A49. Releases what depends on keys that are no longer down. Each key
    /// keeps its consumed balance, so a late release or repeat of a hold the
    /// read missed is still swallowed, and is marked settled: its next fresh
    /// press routes as new (see `observeInput`).
    ///
    /// A64. Each read of a press as not down, by this check or by any
    /// output's final probe, is recorded once in the shared ledger and is
    /// never cleared by a later read. A movement, scroll or speed press is
    /// released at once. An owner key (pointer button or Hold drag) refuses
    /// all output from that first read; its own key-up, if it arrives, still
    /// releases it normally. Otherwise the first check at or after its
    /// cutoff ends the session, whatever the key reads by then (A56, A71).
    /// The cutoffs are read before the clock (A71): a read another check
    /// records meanwhile is left for the next check, never misjudged.
    private func settleUnconfirmedHeldInputLocked() -> HeldInputConfirmation {
        var confirmation = HeldInputConfirmation()
        let ownerKeys = heldOwnerKeysLocked()
        var suspended: [(key: String, cutoff: UInt64)] = []
        for key in heldTickKeysLocked().sorted() {
            guard let press = currentHeldPressLocked(key), let cutoff = heldPressLedger.cutoff(press) else { continue }
            suspended.append((key, cutoff))
        }
        let now = monotonicNowNanoseconds()
        let heldOutput = suspended.contains { ownerKeys.contains($0.key) && now >= $0.cutoff }
        for (key, _) in suspended where !ownerKeys.contains(key) || heldOutput {
            if let direction = freeModeDirectionOrigins.removeValue(forKey: key) {
                confirmation.releases.append(.freeModeDirection(direction, isHeld: false))
            }
            if let direction = freeModeScrollDirectionOrigins.removeValue(forKey: key) {
                confirmation.releases.append(.freeModeScrollDirection(direction, isHeld: false))
            }
            if let speed = freeModeSpeedOrigins.removeValue(forKey: key) {
                confirmation.releases.append(.freeModeSpeed(speed, isHeld: false))
            }
            if keyHistoryBelievesHeldLocked(key) { keyOrigins[key] = .settled }
        }
        // A103. A scroll key read as up can leave its opposing key alone, a
        // live vector beside a held pointer button: that ends the session
        // exactly as routing it would.
        let clash = pointerButtonMeetsScrollLocked()
        if heldOutput || clash != nil {
            // A held button is released by the fail-open cleanup, not by a
            // click or drop made from a release nobody saw. F63: an owner key
            // past its cutoff is a missed key-up, not a clash, and is not
            // explained as one.
            if !heldOutput, let clash, let session = acceptedSession {
                failOpenForKeyClashLocked(clash, session: session)
            } else {
                forceFailOpenLocked()
            }
            confirmation.releases.removeAll()
            confirmation.endsSession = true
        }
        return confirmation
    }

    /// F63. The one way a key clash ends a session: exactly the fail-open
    /// every other end uses, then a record of which clash, for that
    /// session's retirement to report once. The record is written after the
    /// fail-open, so it cannot delay or change what closes.
    private func failOpenForKeyClashLocked(_ clash: FreeModeKeyClash, session: ProvisionalSessionToken) {
        forceFailOpenLocked()
        freeModeKeyClash = (session, clash)
    }

    func failOpenForKeyClashWhileReleaseOwed(_ session: ProvisionalSessionToken) -> FreeModeKeyClash? {
        lock.withLock {
            guard acceptedSession == session,
                  let clash = pointerButtonMeetsScrollLocked(releaseOwedBy: session) else { return nil }
            failOpenForKeyClashLocked(clash, session: session)
            return clash
        }
    }

    func takeFreeModeKeyClash(for session: ProvisionalSessionToken) -> FreeModeKeyClash? {
        lock.withLock {
            guard let record = freeModeKeyClash, record.session == session else { return nil }
            freeModeKeyClash = nil
            return record.clash
        }
    }

    /// A103, A106 and F63, kept on purpose: in Free Mode a held
    /// pointer-button key, or the dedicated drag key, and a live scroll
    /// vector never stand together. A neutral pair of opposing scroll keys
    /// makes no vector, so a button may go down beside it; a later change
    /// that gives it a direction ends the session. A dedicated drag drops
    /// every scroll origin as it begins (`prepareDedicatedDrag`), so its
    /// key can meet a vector only before then. F67: a mouse-button key's
    /// drag drops them when its down is confirmed, and ignores scroll keys
    /// from then on (`freeModeButtonDownIsConfirmedLocked`), so its key can
    /// meet a vector only before that.
    ///
    /// F63. It also names the clash: a held mouse-button key is a click
    /// clash, even with the drag key down too; otherwise the drag key's.
    ///
    /// R14 (owner decision 2026-12-12). `releaseOwedBy` is given only by
    /// the runtime, when its drag's key is already let go but the release
    /// cannot be submitted yet and a scroll direction has come live
    /// (`failOpenForKeyClashWhileReleaseOwed`). No key is held then, so the
    /// clash is named by the drag: the dedicated drag key's if that
    /// session's drag came from it, otherwise a mouse-button key's.
    private func pointerButtonMeetsScrollLocked(
        releaseOwedBy session: ProvisionalSessionToken? = nil
    ) -> FreeModeKeyClash? {
        guard effectiveScrollVector != nil else { return nil }
        if !freeModeButtonOrigins.isEmpty { return .scrollAndClick }
        // A130. A timely tap still permits its down. Include that exact
        // released press until its release can take over, even if the scroll
        // key is up again before either handler or the adapter returns.
        // A second press of the same key forgets the timely release (A93)
        // and leaves the press `.ended`; it still counts (R15 review S1).
        if let pending = runtimeDragInput, pending.session == acceptedSession,
           let press = pending.press, [.released, .ended].contains(heldPressLedger.state(press)) {
            return .scrollAndClick
        }
        if freeModeInputActive && dedicatedDragOrigin != nil { return .scrollAndDrag }
        guard let session else { return nil }
        return dedicatedDragSession == session ? .scrollAndDrag : .scrollAndClick
    }

    /// F67 (owner decision 2026-12-12). The one test of "the button is
    /// already down" during a drag held with a Free Mode mouse-button key:
    /// its key is still held, and this kernel has the adapter's own answer
    /// that the drag's down posted. That answer is `.posted` for a begin
    /// that was still current when it came back, which moved the drag to
    /// `.held` (`executeDrag`); the Mac adapter gives it only once it has
    /// seen its own down event and still holds that owner. The down is then
    /// recorded as this drag's owner. From that moment until the key's
    /// release, scroll keys are ignored. Before it (the down waiting for its
    /// final check, or posted with its answer not yet back) a scroll
    /// direction that goes live still ends the session (A103).
    private func freeModeButtonDownIsConfirmedLocked() -> Bool {
        guard let session = acceptedSession, freeModeInputActive,
              dedicatedDragSession != session, !freeModeButtonOrigins.isEmpty,
              let drag = dragLifecycle, drag.owner.session == session, drag.phase == .held,
              postedPointerButtonOwners[drag.owner.button] == .drag(drag.owner)
        else { return false }
        return true
    }

    /// A104. Whether a line or pixel step still stands at its final claim:
    /// no pointer-button press was routed after its basis began; a line's
    /// own press is current and live; a pixel step's vector is the one the
    /// routed keys give and has not changed since the step was made, even if
    /// it changed back. A scroll step with no claim never stands. A withheld
    /// step is retired without output and Free Mode continues.
    /// Round 13, item 1. Records a fresh routed cancel, mode change or
    /// modified press. Motion, button and scroll changes are recorded by the
    /// observers of their origins, which routing alone writes while it runs.
    private func recordRoutedInputLocked(_ event: NormalizedInputEvent, _ decision: KernelInputDecision) {
        guard event.phase == .down, !event.isRepeat else { return }
        switch decision.intent {
        case .cancel:
            routedInput.record(.cancel)
            if let session = decision.session ?? acceptedSession { cancelRoutedSession = session }
        case .returnToGridMode, .enterFreeMode:
            routedInput.record(.scope)
        default:
            break
        }
        if !event.modifiers.isEmpty, acceptedSession != nil { routedInput.record(.modifier) }
    }

    /// The movement the routed keys give now: what a tick's move must still
    /// have been made for at its final decision.
    private func routedMotionLocked() -> HeldContributions {
        var routed = HeldContributions()
        for (key, direction) in freeModeDirectionOrigins
        where isCurrentInteractionLocked(key) && liveHeldPressLocked(key) != nil {
            routed.directions.insert(direction)
        }
        for (key, speed) in freeModeSpeedOrigins
        where isCurrentInteractionLocked(key) && liveHeldPressLocked(key) != nil {
            routed.speeds.insert(speed)
        }
        return routed
    }

    /// The one judgement of routed input at a final decision, under the
    /// kernel lock: a cancel routed for the output's session, any relevant
    /// input routed since the output was approved for planning, or (A112) a
    /// movement other than the one a tick's move was made for, refuses it.
    private func plannedOutputStandsLocked(
        _ output: PlannedPointerOutput, session: ProvisionalSessionToken,
        routedAt: UInt64, motion: HeldContributions? = nil,
        onShortcut: () -> Void = {}
    ) -> Bool {
        let refusing = output.refusedBy
        if refusing.contains(.cancel), cancelRoutedSession == session { return false }
        if routedInput.routed(refusing.subtracting([.cancel]), since: routedAt) {
            // For a press the remaining vetoes are a mode key and a
            // modified press. A session cancel above always wins.
            if case .press = output { onShortcut() }
            return false
        }
        if let motion, motion != routedMotionLocked() { return false }
        return true
    }

    private func routedInputAdmitsLocked(
        _ request: PointerEffectRequest, cancellation: RuntimeFreeModeScrollCancellation?
    ) -> Bool {
        let accepted = pointerEffectRecords[request.effectID]?.routedAt ?? 0
        guard let cancellation else {
            return plannedOutputStandsLocked(.press, session: request.session, routedAt: accepted) {
                pointerEffectRecords[request.effectID]?.refusedByShortcut = true
            }
        }
        let routedAt = cancellation.claim?.routedAt ?? accepted
        switch cancellation.kind {
        case .move:
            var motion: HeldContributions?
            if case .motion(let basis)? = cancellation.claim?.basis { motion = basis }
            return plannedOutputStandsLocked(.motionStep, session: request.session,
                                             routedAt: routedAt, motion: motion)
        case .scroll:
            return plannedOutputStandsLocked(.pixelStep, session: request.session, routedAt: routedAt)
        case .line:
            return plannedOutputStandsLocked(.lineStep, session: request.session, routedAt: routedAt)
        }
    }

    /// A drag's down made with held input (a Free button key or a Hold drag
    /// key) is judged as a press, a tick's move as a motion step. A Toggle
    /// pickup's down and source, startup and destination moves carry no held
    /// input and are not judged here: for them routing itself ends or revokes
    /// the session when a refusing key arrives, because a pickup keeps a
    /// move continuation and then a drag (Escape fails open in
    /// `setFreeModeInputActiveLocked`, a modified press in a dedicated drag
    /// fails open, and G hands off or fails open). Every release stays
    /// independent of routed input.
    private func dragRoutedInputAdmitsLocked(
        _ request: PointerDragRequest, heldInput: RuntimeHeldInputAuthorization?
    ) -> Bool {
        guard let heldInput else { return true }
        switch request.operation {
        case .begin:
            // A123. From the press that began the drag, if it came first.
            let routedAt = min(request.routedAt ?? heldInput.routedAt, heldInput.routedAt)
            return plannedOutputStandsLocked(.press, session: request.session, routedAt: routedAt) {
                if dedicatedDragSession != request.session {
                    dragRecords[request.effectID]?.refusedByShortcut = true
                }
            }
        case .move:
            guard let claim = heldInput.motionClaim, case .motion(let basis) = claim.basis else { return true }
            return plannedOutputStandsLocked(.motionStep, session: request.session,
                                             routedAt: claim.routedAt, motion: basis)
        default:
            return true
        }
    }

    private func scrollClaimStandsLocked(_ cancellation: RuntimeFreeModeScrollCancellation) -> Bool {
        if cancellation.kind == .move { return true }
        guard let claim = cancellation.claim, lastPointerButtonPressRevision <= claim.since else { return false }
        switch (cancellation.kind, claim.basis) {
        case (.line, .line(let press)):
            return freeModeScrollDirectionOrigins[press.key] != nil && liveHeldPressLocked(press.key) == press
        case (.scroll, .pixel(let vector, let revision)):
            return scrollVectorRevision == revision && effectiveScrollVector == vector
        default:
            return false
        }
    }

    /// The vector these held scroll directions make, as the Free Mode
    /// engine resolves it: opposed keys cancel.
    static func freeModeScrollVector(of directions: Set<FreeModeScrollDirection>) -> FreeModeScrollVector? {
        guard !directions.isEmpty else { return nil }
        var engine = FreeModeEngine()
        _ = engine.enter()
        for direction in directions { _ = engine.holdScroll(direction) }
        return engine.snapshot.scrollDirection
    }

    @discardableResult
    public func renewRuntimeHeartbeat() -> Bool {
        lock.withLock {
            guard started, !shuttingDown, !runtimeHeartbeatTripped else {
                return false
            }
            let nowNanoseconds = monotonicNowNanoseconds()
            if runtimeHeartbeatExposureActive,
               runtimeHeartbeatHasExpired(at: nowNanoseconds)
            {
                tripRuntimeHeartbeatLocked()
                return false
            }
            runtimeHeartbeatDeadlineNanoseconds = runtimeHeartbeatDeadline(
                after: nowNanoseconds
            )
            return true
        }
    }

    @discardableResult
    public func runtimeHeartbeatWatchdogTick(
    ) -> RuntimeHeartbeatWatchdogTickResult {
        lock.withLock {
            guard
                started,
                !shuttingDown,
                !runtimeHeartbeatTripped,
                runtimeHeartbeatExposureActive
            else {
                return .inactive
            }
            let nowNanoseconds = monotonicNowNanoseconds()
            guard runtimeHeartbeatHasExpired(at: nowNanoseconds) else {
                return .healthy
            }
            tripRuntimeHeartbeatLocked()
            return .tripped
        }
    }

    @discardableResult
    public func recoverRuntimeHeartbeatAfterExplicitRestart() -> Bool {
        let authority = operationalAuthority()
        return lock.withLock {
            guard
                started,
                !shuttingDown,
                authority.permitsPointerPosting,
                postedPointerButtonOwners.isEmpty,
                inFlightPointerSubmissions == 0,
                provisionalSession == nil,
                acceptedSession == nil,
                pointerEffectLease == nil,
                armedPointerEffect == nil
            else {
                return false
            }
            runtimeHeartbeatTripped = false
            runtimeHeartbeatTripNotificationPending = false
            runtimeHeartbeatExposureActive = false
            runtimeHeartbeatDeadlineNanoseconds = runtimeHeartbeatDeadline(
                after: monotonicNowNanoseconds()
            )
            return true
        }
    }

    @discardableResult
    public func claimRuntimeHeartbeatWatchdogTrip() -> Bool {
        lock.withLock {
            guard
                runtimeHeartbeatTripped,
                runtimeHeartbeatTripNotificationPending
            else {
                return false
            }
            runtimeHeartbeatTripNotificationPending = false
            return true
        }
    }

    public func runtimeHeartbeatWatchdogIsTripped() -> Bool {
        lock.withLock { runtimeHeartbeatTripped }
    }

    public func pointerEffectWatchdogFired() {
        retireAndScheduleCleanup { forceFailOpenLocked() }
    }

    public func pointerEffectCapabilityDidRecover() {
        schedulePointerCleanupRecovery(targets: lock.withLock { pointerCleanupTargetsLocked() })
    }

    /// Called by an off-input permission monitor after it has refreshed the
    /// cached authority. The authority read is lock-only; no native permission
    /// API is reachable from this boundary.
    public func operationalAuthorityDidRefresh() {
        guard operationalAuthority().permitsPointerPosting else {
            forceFailOpen()
            return
        }
        // Permission is back. A release macOS refused while it was away gets
        // one fresh pass on the serial cleanup queue. Only holds left by a
        // retired session qualify; a live session keeps its own. The exact
        // owners are taken under the same lock as that decision: a hold
        // created after it (a new session's click or drag, even on the same
        // button) is never a target, and the pass skips any owner no longer
        // recorded when it runs.
        let targets = lock.withLock { () -> [PointerButton: PostedPointerOwner]? in
            guard acceptedSession == nil, provisionalSession == nil,
                  armedPointerEffect == nil, inFlightPointerSubmissions == 0 else { return nil }
            let retired = pointerCleanupTargetsLocked()
            return retired.isEmpty ? nil : retired
        }
        guard let targets else { return }
#if DEBUG
        let hook = lock.withLock { () -> (@Sendable () -> Void)? in
            defer { permissionReturnRetryDecidedHook = nil }
            return permissionReturnRetryDecidedHook
        }
        hook?()
#endif
        pointerCleanupQueue.async { [weak self] in
            self?.runPointerCleanupRecovery(targets: targets)
        }
    }

    public func inputStreamDisconnected() {
        retireAndScheduleCleanup {
#if DEBUG
            let before = tapDisableDiagnosticStateLocked()
#endif
            inputStreamDisconnectedLocked()
#if DEBUG
            tapDisableDisconnectSequence &+= 1
            tapDisableLastDisconnect = SafetyKernelTapDisableDisconnectTransition(
                before: before, after: tapDisableDiagnosticStateLocked(),
                recordingThread: ObjectIdentifier(Thread.current))
#endif
        }
    }

    public func prepareForShutdown(
        completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void
    ) {
        let retiredBefore = lock.withLock { () -> UInt64 in
            forceFailOpenLocked()
            started = false
            shuttingDown = true
            runtimeHeartbeatDeadlineNanoseconds = nil
            return safetyEpoch
        }

        let gate = ShutdownResultGate(completion: completion)
        pointerCleanupQueue.async { [weak self] in
            guard let self else {
                gate.resolve(.unsafeToTerminate)
                return
            }
#if DEBUG
            self.settlementPassStartsForTests(.first)
#endif
            self.runPointerCleanupRecovery(targets: self.lock.withLock {
                self.pointerCleanupTargetsLocked(retiredBefore: retiredBefore)
            })
            self.decideAfterPointerCleanup(
                retiredBefore: retiredBefore,
                isSafeLocked: { $0.shutdownIsSafeLocked() }
            ) { safe in
                gate.resolve(safe ? .safeToTerminate : .unsafeToTerminate)
            }
        }

        let boundedDelay = Int(min(
            shutdownTimeoutNanoseconds,
            UInt64(Int.max)
        ))
        DispatchQueue.global(qos: .userInitiated).asyncAfter(
            deadline: .now() + .nanoseconds(boundedDelay)
        ) {
            gate.resolve(.unsafeToTerminate)
        }
    }

    private func shutdownIsSafeLocked() -> Bool {
        postedPointerButtonOwners.isEmpty &&
            inFlightPointerSubmissions == 0 &&
            provisionalSession == nil &&
            acceptedSession == nil &&
            armedPointerEffect == nil &&
            !started
    }

    private func interactiveSettingsIsSafeLocked() -> Bool {
        postedPointerButtonOwners.isEmpty &&
            inFlightPointerSubmissions == 0 &&
            provisionalSession == nil &&
            acceptedSession == nil &&
            pointerEffectLease == nil &&
            armedPointerEffect == nil &&
            !runtimeHeartbeatTripped
    }

    /// A108. The one rule by which Settings preparation and shutdown decide,
    /// on the cleanup queue, after their own cleanup pass. Every other
    /// release of a posted button runs on the output queue: a click's
    /// planned up, and the cleanup that a click's completion, a failed drag
    /// step or a conflicting request runs. Such a release clears its owner
    /// in the ledger only after the adapter returns, and until then a retry
    /// from here is refused because the adapter no longer holds the button.
    /// The output queue owns that result; this consults it. While that queue
    /// still owes one, wait once for the work it already has, then clean up
    /// again and decide. The caller's deadline bounds the wait, and a state
    /// still unsafe after it stays uncertain. A127: both passes release only
    /// holds of sessions the caller retired (`retiredBefore`), never those of
    /// a session admitted after its decision, however late they run.
    private func decideAfterPointerCleanup(
        retiredBefore: UInt64,
        isSafeLocked: @escaping @Sendable (SafetyKernel) -> Bool,
        decide: @escaping @Sendable (Bool) -> Void
    ) {
        let (isSafe, outputOwesSettlement) = lock.withLock {
            (isSafeLocked(self), pointerOutputOwesSettlementLocked())
        }
        guard !isSafe, outputOwesSettlement else {
            decide(isSafe)
            return
        }
#if DEBUG
        let hook = lock.withLock { () -> (@Sendable () -> Void)? in
            defer { awaitingPointerOutputSettlementHook = nil }
            return awaitingPointerOutputSettlementHook
        }
        hook?()
#endif
        pointerOutputQueue.async { [weak self] in
            guard let self else {
                decide(false)
                return
            }
            self.pointerCleanupQueue.async { [weak self] in
                guard let self else {
                    decide(false)
                    return
                }
#if DEBUG
                self.settlementPassStartsForTests(.second)
#endif
                self.runPointerCleanupRecovery(targets: self.lock.withLock {
                    self.pointerCleanupTargetsLocked(retiredBefore: retiredBefore)
                })
                decide(self.lock.withLock { isSafeLocked(self) })
            }
        }
    }

    /// True while the output queue may still settle a primitive it handed to
    /// the adapter: one is being submitted, a drag is executing, a click
    /// effect has not reached its terminal result yet, or a cleanup release
    /// has not been recorded yet. Read on the cleanup queue after its own
    /// pass, whose releases are all recorded by then, so a cleanup release
    /// still counted here runs on the output queue.
    private func pointerOutputOwesSettlementLocked() -> Bool {
        inFlightPointerSubmissions > 0 || dragRequestInFlight != nil ||
            pointerCleanupReleasesInFlight > 0 ||
            pointerEffectRecords.values.contains {
                $0.acknowledgement == nil && $0.pendingTerminal == nil
            }
    }

    public func stop() {
        retireAndScheduleCleanup {
            forceFailOpenLocked()
            inputAdmissionSuppressed = true
            started = false
            shuttingDown = true
            runtimeHeartbeatDeadlineNanoseconds = nil
        }
    }

    private func executePointerEffect(_ request: PointerEffectRequest) {
        guard lock.withLock({ isExecutablePointerEffectRequest(request) }) else {
            completePointerEffect(
                request,
                outcome: .rejected(.staleLease),
                certainty: .noOutputPosted
            )
            return
        }
        guard operationalAuthority().permitsPointerPosting else {
            completePointerEffect(
                request,
                outcome: .rejected(.capabilityUnavailable),
                certainty: .noOutputPosted
            )
            return
        }
        guard pointerEffectOutput.isAvailable else {
            completePointerEffect(
                request,
                outcome: .rejected(.capabilityUnavailable),
                certainty: .noOutputPosted
            )
            return
        }
        guard isValidPointerEffectPlan(request.plan) else {
            completePointerEffect(
                request,
                outcome: .rejected(.invalidRequest),
                certainty: .noOutputPosted
            )
            return
        }
        switch pointerEffectOutput.begin(request) {
        case .ready:
            break
        case .staleAuthority:
            revokeGridHandoffAfterOutputFailure(request)
            completePointerEffect(
                request,
                outcome: .rejected(.staleLease),
                certainty: .noOutputPosted
            )
            return
        case .unavailable:
            revokeGridHandoffAfterOutputFailure(request)
            completePointerEffect(
                request,
                outcome: .rejected(.capabilityUnavailable),
                certainty: .noOutputPosted
            )
            return
        }

        guard operationalAuthority().permitsPointerPosting else {
            completePointerEffect(
                request,
                outcome: .rejected(.capabilityUnavailable),
                certainty: .noOutputPosted
            )
            return
        }

        var outputWasPosted = false
        for primitive in request.plan.primitives {
            guard lock.withLock({ isExecutablePointerEffectRequest(request) }) else {
                if outputWasPosted { personalPointerDiagnostic?("kernel_before_step:request_stale") }
                completePointerEffect(
                    request,
                    outcome: outputWasPosted
                        ? .failedAndCleaned
                        : .rejected(.staleLease),
                    certainty: outputWasPosted
                        ? .partialOutputMayHaveOccurred
                        : .noOutputPosted
                )
                return
            }
            guard operationalAuthority().permitsPointerPosting else {
                if outputWasPosted { personalPointerDiagnostic?("kernel_before_step:authority_stale") }
                completePointerEffect(
                    request,
                    outcome: outputWasPosted
                        ? .failedAndCleaned
                        : .rejected(.capabilityUnavailable),
                    certainty: outputWasPosted
                        ? .partialOutputMayHaveOccurred
                        : .noOutputPosted
                )
                return
            }
            guard pointerEffectOutput.isAvailable else {
                if outputWasPosted { personalPointerDiagnostic?("kernel_before_step:output_unavailable") }
                completePointerEffect(
                    request,
                    outcome: outputWasPosted
                        ? .failedAndCleaned
                        : .rejected(.capabilityUnavailable),
                    certainty: outputWasPosted
                        ? .partialOutputMayHaveOccurred
                        : .noOutputPosted
                )
                return
            }
            if case .buttonDown = primitive,
               !lock.withLock({ postedPointerButtonOwners.isEmpty })
            {
                if outputWasPosted { personalPointerDiagnostic?("kernel_before_step:button_owner_held") }
                completePointerEffect(
                    request,
                    outcome: .failedAndCleaned,
                    certainty: outputWasPosted
                        ? .partialOutputMayHaveOccurred
                        : .noOutputPosted
                )
                return
            }

            let authorization = lock.withLock {
                pointerEffectRecords[request.effectID]?.submissionAuthorization
            }
            let submissionIsCurrent = lock.withLock {
                pointerEffectRecords[request.effectID]?.submissionIsCurrent
            }
            let submissionProbe = lock.withLock {
                pointerEffectRecords[request.effectID]?.submissionProbe
            }
            let submit: @Sendable () -> PointerPrimitiveOutputResult? = { [self] in
                submitPointerPrimitive(primitive, request: request, submissionProbe: submissionProbe,
                                       submissionIsCurrent: submissionIsCurrent)
            }
            let submitted: PointerPrimitiveOutputResult?
            if let authorization {
                let attempt = PointerPrimitiveSubmissionAttempt()
                _ = authorization { attempt.perform(submit) }
                submitted = attempt.close()
            } else { submitted = submit() }
            guard let result = submitted else {
                if outputWasPosted { personalPointerDiagnostic?("kernel_before_step:submission_declined") }
                // Only a denial at the cancellation boundary can retain the
                // session. A concurrent cancellation cannot mask another
                // authorization failure or adapter preparation rejection.
                let cancelledScroll = !outputWasPosted && lock.withLock {
                    pointerEffectRecords[request.effectID]?.scrollCancellation?.deniedSubmission == true
                }
                completePointerEffect(
                    request,
                    outcome: outputWasPosted
                        ? .failedAndCleaned
                        : .rejected(.staleLease),
                    certainty: outputWasPosted
                        ? .partialOutputMayHaveOccurred
                        : .noOutputPosted,
                    cancelledScroll: cancelledScroll
                )
                return
            }
#if DEBUG
            if let hook = lock.withLock({ plannedPrimitiveResultHook }) {
                hook(primitive, result)
            }
#endif
            switch result {
            case .posted:
                outputWasPosted = true
                lock.withLock {
                    // A confirmed release is positive evidence for this exact
                    // owner, so it clears that owner even after a
                    // cancellation or Quit advanced the epoch meanwhile. The
                    // adapter already dropped its hold, so no later recovery
                    // could clear it. The request stays failed below.
                    if case .buttonUp(let button) = primitive {
                        if postedPointerButtonOwners[button] == .effect(request) {
                            postedPointerButtonOwners.removeValue(forKey: button)
                        }
                        return
                    }
                    guard request.session.safetyEpoch == safetyEpoch else {
                        return
                    }
                    recordPostedPointerPrimitiveLocked(primitive, request: request)
                }
                guard lock.withLock({
                    isExecutablePointerEffectRequest(request)
                }) else {
                    personalPointerDiagnostic?("kernel_after_step:request_stale")
                    completePointerEffect(
                        request,
                        outcome: .failedAndCleaned,
                        certainty: .partialOutputMayHaveOccurred
                    )
                    return
                }
            case .failedBeforePosting, .withheld:
                personalPointerDiagnostic?("kernel_step:failed_before_posting")
                revokeGridHandoffAfterOutputFailure(request)
                completePointerEffect(
                    request,
                    outcome: .failedAndCleaned,
                    certainty: outputWasPosted
                        ? .partialOutputMayHaveOccurred
                        : .noOutputPosted
                )
                return
            case .postedButUnconfirmed:
                personalPointerDiagnostic?("kernel_step:posted_unconfirmed")
                revokeGridHandoffAfterOutputFailure(request)
                outputWasPosted = true
                lock.withLock {
                    guard request.session.safetyEpoch == safetyEpoch else {
                        return
                    }
                    recordPossiblyPostedPointerPrimitiveLocked(
                        primitive,
                        request: request
                    )
                }
                completePointerEffect(
                    request,
                    outcome: .failedAndCleaned,
                    certainty: .partialOutputMayHaveOccurred
                )
                return
            }
        }

        completePointerEffect(
            request,
            outcome: .committed,
            certainty: .effectCompleted
        )
    }

    private func submitPointerPrimitive(
        _ primitive: PointerEffectPrimitive,
        request: PointerEffectRequest,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionIsCurrent: (@Sendable () -> Bool)?
    ) -> PointerPrimitiveOutputResult? {
        pointerSubmissionBarrier.lock()
        defer { pointerSubmissionBarrier.unlock() }
        let isRelease: Bool
        if case .buttonUp = primitive { isRelease = true } else { isRelease = false }
        let isPress: Bool
        if case .buttonDown = primitive { isPress = true } else { isPress = false }
        guard lock.withLock({
                  isExecutablePointerEffectRequest(request) && operationalAuthority().permitsPointerPosting
              }),
              isRelease || !protectedInputRevokesPlannedOutput(request),
              lock.withLock({ () -> Bool in
                  guard isExecutablePointerEffectRequest(request),
                        operationalAuthority().permitsPointerPosting else { return false }
                  inFlightPointerSubmissions += 1
                  if isPress { unresolvedPointerPressSubmissions += 1 }
                  return true
              }) else { return nil }
        defer {
            lock.withLock {
                inFlightPointerSubmissions -= 1
                if isPress { unresolvedPointerPressSubmissions -= 1 }
            }
        }
        // Check time-dependent runtime authority after permission/lease reads,
        // immediately before posting. This predicate reads only independent
        // synchronized state; it must not call back into runtime/kernel locks.
        guard submissionIsCurrent?() != false else { return nil }
        let scrollCancellation = lock.withLock {
            pointerEffectRecords[request.effectID]?.scrollCancellation
        }
        let admission = PointerPrimitiveSubmissionAdmission()
        // The final check has two phases. Every live read can block, so the
        // adapter runs them first: the kernel's protected-input read, then
        // the runtime's own (a named Quick control's secure-input reads).
        // The bounded checks follow: the heartbeat, posting authority,
        // cancellation, then the runtime's synchronized state and clocks
        // (deadline, window and control proofs, name latches), then the
        // adapter's generations, click interval and live observation slot,
        // the slot clock read under its own lock.
        let probe: @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            guard isRelease || !self.protectedInputRevokesPlannedOutput(request) else { return false }
            return submissionProbe?() != false
        }
        let authorize: @Sendable (PointerPrimitiveSubmissionAdmission) -> Bool = { [weak self] admission in
            admission.check(probe: probe) {
                // A failed request's own completion releases anything held.
                guard let self,
                      self.lock.withLock({
                          self.isExecutablePointerEffectRequest(request) &&
                              self.operationalAuthority().permitsPointerPosting
                      }), submissionIsCurrent?() != false
                else { return false }
                // A104. The last decision and the claim are one section under
                // the kernel lock, which also orders every routed key: a key
                // routed first is judged here; one routed later finds the step
                // already claimed and posted before it. Cancellation can still
                // win while native preparation blocks.
                return self.lock.withLock {
                    guard self.isExecutablePointerEffectRequest(request),
                          self.operationalAuthority().permitsPointerPosting else { return false }
                    // Round 13, item 1. Routed input, judged once by the one
                    // relevance table. A refused step is withheld through its
                    // cancellation cell; anything else simply does not post.
                    let admitted = isRelease ||
                        self.routedInputAdmitsLocked(request, cancellation: scrollCancellation)
                    guard let scrollCancellation else { return admitted }
                    if !admitted || !self.scrollClaimStandsLocked(scrollCancellation) { scrollCancellation.cancel() }
                    return scrollCancellation.beginSubmission()
                }
            }
        }
        if isPress, request.extendsSelection,
           let adapter = pointerEffectOutput as? any PointerSelectionModifierPreparing {
            // Depressing Shift is itself output. Never borrow the subsequent
            // button's single-use permission or rely on a pre-Shift hit test.
            let modifier = PointerPrimitiveSubmissionAdmission()
            guard adapter.prepareSelectionModifier(for: request, submissionIsCurrent: { authorize(modifier) })
            else { return modifier.wasDenied ? nil : .failedBeforePosting }
        }
        let result = pointerEffectOutput.post(primitive, submissionProbe: {
            admission.probe(probe)
        }, submissionIsCurrent: { authorize(admission) }) { [weak self] in
            guard let self else { return }
            // A late submission of a retired request is released as that
            // exact request only; never as whatever else is recorded by then.
            let ownTargets = self.lock.withLock { () -> [PointerButton: PostedPointerOwner]? in
                self.recordNativeSubmissionLocked(primitive, request: request)
                guard request.session.safetyEpoch != self.safetyEpoch else { return nil }
                return self.postedPointerButtonOwners.filter { $0.value == .effect(request) }
            }
            if let ownTargets { self.schedulePointerCleanupRecovery(targets: ownTargets) }
        }
        // Preserve the no-output cancellation path and its optional scroll or
        // move retirement; an adapter preparation failure is still a real failure.
        return admission.wasDenied && result == .failedBeforePosting ? nil : result
    }

    private func revokeGridHandoffAfterOutputFailure(_ request: PointerEffectRequest) {
        lock.withLock {
            if pendingGridModeHandoff?.source == request.session {
                forceFailOpenLocked()
            }
        }
    }

    private func completePointerEffect(
        _ request: PointerEffectRequest,
        outcome: PointerEffectTerminalOutcome,
        certainty: PointerEffectOutcomeCertainty,
        cancelledScroll: Bool = false
    ) {
        var terminalOutcome = outcome
        var terminalCertainty = certainty
        let cleanupTargets = lock.withLock { () -> [PointerButton: PostedPointerOwner] in
            if terminalOutcome == .committed,
               !isExecutablePointerEffectRequest(request)
            {
                terminalOutcome = .failedAndCleaned
                terminalCertainty = .partialOutputMayHaveOccurred
            }
            let continuesCancelledScroll = cancelledScroll &&
                terminalOutcome == .rejected(.staleLease) && terminalCertainty == .noOutputPosted &&
                pointerEffectRecords[request.effectID]?.scrollCancellation?.deniedSubmission == true &&
                isValidPointerEffectRequest(request)
            if var record = pointerEffectRecords[request.effectID],
               record.request == request,
               record.acknowledgement == nil,
               record.pendingTerminal == nil
            {
                record.pendingTerminal = PendingPointerEffectTerminal(
                    outcome: terminalOutcome,
                    certainty: terminalCertainty,
                    continuesCancelledScroll: continuesCancelledScroll
                )
                pointerEffectRecords[request.effectID] = record
            }
            let continuesSession = continuesCancelledScroll || (terminalOutcome == .committed &&
                terminalCertainty == .effectCompleted &&
                request.completionPolicy != .endSession)
            // Continued stateless effects remain armed until adapter
            // finalization. Do not cache any endSession result or change the
            // heartbeat deadline.
            if !continuesSession {
                rememberSessionOutcome(request.session, end: true)
                if terminalOutcome == .committed {
                    if acceptedSession == request.session {
                        acceptedSession = nil
                    }
                    pointerEffectLease = nil
                    armedPointerEffect = nil
                    pointerMoveContinuationActive = false
                    runtimeHeartbeatExposureActive = false
                } else if !runtimeHeartbeatTripped,
                          request.session.safetyEpoch == safetyEpoch {
                    forceFailOpenLocked()
                }
            }
            // Frozen with the terminal decision above.
            return pointerCleanupTargetsLocked()
        }

        guard cleanupPostedPointerButtons(targets: cleanupTargets) else {
            schedulePointerCleanupRecovery(targets: cleanupTargets)
            return
        }

        deliverPendingPointerEffect(request)
    }

    /// After bounded recovery is exhausted, the acknowledgement is still
    /// delivered so the runtime can retire its session and overlay. It reports
    /// `.cleanupUncertain` while the ledger keeps new pointer authority closed.
    private func deliverPendingPointerEffect(
        _ request: PointerEffectRequest,
        cleanupExhausted: Bool = false
    ) {
        let shouldFinish = lock.withLock {
            guard cleanupExhausted || postedPointerButtonOwners.isEmpty else { return false }
            guard
                var record = pointerEffectRecords[request.effectID],
                record.request == request,
                record.acknowledgement == nil,
                record.pendingTerminal != nil,
                !record.isFinalizing
            else {
                return false
            }
            record.isFinalizing = true
            pointerEffectRecords[request.effectID] = record
            return true
        }
        guard shouldFinish else { return }
        pointerEffectOutput.finish(effectID: request.effectID)

        let delivery: PointerEffectDelivery? = lock.withLock {
            guard
                var record = pointerEffectRecords[request.effectID],
                record.request == request,
                record.acknowledgement == nil,
                let pendingTerminal = record.pendingTerminal
            else { return nil }
            var outcome = pendingTerminal.outcome
            var certainty = pendingTerminal.certainty
            if cleanupExhausted, !postedPointerButtonOwners.isEmpty {
                outcome = .cleanupUncertain
                certainty = .partialOutputMayHaveOccurred
            }
            if request.completionPolicy != .endSession,
               outcome == .committed || pendingTerminal.continuesCancelledScroll
            {
                if !isValidPointerEffectRequest(request) {
                    if !pendingTerminal.continuesCancelledScroll {
                        outcome = .failedAndCleaned
                        certainty = .partialOutputMayHaveOccurred
                    }
                    rememberSessionOutcome(request.session, end: true)
                    if !runtimeHeartbeatTripped,
                       request.session.safetyEpoch == safetyEpoch
                    {
                        forceFailOpenLocked()
                    }
                } else if armedPointerEffect == request {
                    armedPointerEffect = nil
                    if pendingTerminal.continuesCancelledScroll {
                        record.scrollCancellation?.retireWithoutOutput()
                    }
                }
            }
            var acknowledgement = PointerEffectAcknowledgement(
                request: request,
                outcome: outcome,
                certainty: certainty
            )
            if record.refusedByShortcut, !record.downWasSubmitted {
                acknowledgement.refusedByShortcut = request.plan.primitives.contains {
                    if case .buttonDown = $0 { true } else { false }
                }
            }
            record.acknowledgement = acknowledgement
            record.submissionAuthorization = nil
            record.submissionProbe = nil
            record.submissionIsCurrent = nil
            record.scrollCancellation = nil
            record.pendingTerminal = nil
            let completions = record.completions
            record.completions.removeAll(keepingCapacity: false)
            pointerEffectRecords[request.effectID] = record
            rememberPointerEffectOutcomeID(request.effectID)
            return PointerEffectDelivery(
                acknowledgement: acknowledgement,
                completions: completions
            )
        }
        guard let delivery else { return }
        for completion in delivery.completions {
            pointerAcknowledgementQueue.async {
                completion(delivery.acknowledgement)
            }
        }
    }

    /// Callers freeze `targets` under the lock that made the decision.
    private func schedulePointerCleanupRecovery(targets: [PointerButton: PostedPointerOwner]) {
        pointerCleanupQueue.async { [weak self] in
            self?.runPointerCleanupRecovery(targets: targets)
        }
    }

    /// A127. Every pass is given its targets: the owners frozen under the
    /// lock that made its decision, or, for a Settings or shutdown pass, the
    /// holds of the sessions its caller retired. No pass ever takes a hold of
    /// a session admitted after that decision.
    @discardableResult
    private func runPointerCleanupRecovery(
        targets: [PointerButton: PostedPointerOwner]
    ) -> Bool {
        for _ in 0..<Self.maximumCleanupRecoveryAttempts {
            if cleanupPostedPointerButtons(targets: targets) {
                deliverAllPendingPointerEffects()
                return true
            }
        }
        let (cleaned, otherReleaseInFlight) = lock.withLock {
            (targets.allSatisfy { postedPointerButtonOwners[$0.key] != $0.value },
             pointerCleanupReleasesInFlight > 0)
        }
        // A concurrent release may still confirm; its owner reports instead.
        // Otherwise the ledger stays uncertain and only the session retires.
        if cleaned {
            deliverAllPendingPointerEffects()
        } else if !otherReleaseInFlight {
            deliverAllPendingPointerEffects(cleanupExhausted: true)
        }
        return cleaned
    }

    private func deliverAllPendingPointerEffects(cleanupExhausted: Bool = false) {
        let requests = lock.withLock {
            pointerEffectRecords.values.compactMap { record in
                record.pendingTerminal == nil ? nil : record.request
            }
        }
        for request in requests {
            if request.completionPolicy != .endSession {
                // Continued stateless effects share an adapter session. Its
                // finalization stays ordered with begin/post on the output queue,
                // even when cleanup discovers a pending terminal first.
                pointerOutputQueue.async { [weak self] in
                    self?.deliverPendingPointerEffect(request, cleanupExhausted: cleanupExhausted)
                }
            } else {
                deliverPendingPointerEffect(request, cleanupExhausted: cleanupExhausted)
            }
        }
    }

    @discardableResult
    private func cleanupPostedPointerButtons(
        targets: [PointerButton: PostedPointerOwner]
    ) -> Bool {
        for (button, owner) in targets {
            guard lock.withLock({
                postedPointerButtonOwners[button] == owner
            }) else {
                continue
            }
            let result: PointerPrimitiveOutputResult
            lock.withLock { pointerCleanupReleasesInFlight += 1 }
            defer { lock.withLock { pointerCleanupReleasesInFlight -= 1 } }
            switch owner {
            case .effect(let request):
                result = pointerEffectOutput.releaseForRecovery(button, expectedOwner: request)
            case .drag(let claim):
                result = releasePostedDrag(claim)
            }
            if case .posted = result {
                lock.withLock {
                    guard postedPointerButtonOwners[button] == owner else {
                        return
                    }
                    postedPointerButtonOwners.removeValue(forKey: button)
                }
            }
        }
        return lock.withLock {
            targets.allSatisfy { postedPointerButtonOwners[$0.key] != $0.value }
        }
    }

    private func recordPostedPointerPrimitiveLocked(
        _ primitive: PointerEffectPrimitive,
        request: PointerEffectRequest
    ) {
        switch primitive {
        case .move, .scroll, .lineScroll:
            break
        case .buttonDown:
            recordNativeSubmissionLocked(primitive, request: request)
        case .buttonUp(let button):
            if postedPointerButtonOwners[button] == .effect(request) {
                postedPointerButtonOwners.removeValue(forKey: button)
            }
        }
    }

    private func recordNativeSubmissionLocked(
        _ primitive: PointerEffectPrimitive,
        request: PointerEffectRequest
    ) {
        if case .buttonDown(let button) = primitive {
            pointerEffectRecords[request.effectID]?.downWasSubmitted = true
            postedPointerButtonOwners[button] = .effect(request)
        }
    }

    private func recordPossiblyPostedPointerPrimitiveLocked(
        _ primitive: PointerEffectPrimitive,
        request: PointerEffectRequest
    ) {
        switch primitive {
        case .move, .scroll, .lineScroll:
            break
        case .buttonDown:
            recordNativeSubmissionLocked(primitive, request: request)
        case .buttonUp:
            // An unconfirmed release does not discharge the ledger. Cleanup
            // must keep retrying until a release is positively observed.
            break
        }
    }

    private func runtimeHeartbeatDeadline(after nowNanoseconds: UInt64) -> UInt64 {
        let deadline = nowNanoseconds.addingReportingOverflow(
            runtimeHeartbeatTimeoutNanoseconds
        )
        return deadline.overflow ? .max : deadline.partialValue
    }

    private func runtimeHeartbeatHasExpired(at nowNanoseconds: UInt64) -> Bool {
        guard let runtimeHeartbeatDeadlineNanoseconds else { return true }
        return nowNanoseconds >= runtimeHeartbeatDeadlineNanoseconds
    }

    private func runtimeHeartbeatIsFreshLocked(
        at nowNanoseconds: UInt64
    ) -> Bool {
        guard !runtimeHeartbeatTripped else { return false }
        guard !runtimeHeartbeatHasExpired(at: nowNanoseconds) else {
            tripRuntimeHeartbeatLocked()
            return false
        }
        return true
    }

    private func tripRuntimeHeartbeatLocked() {
        guard !runtimeHeartbeatTripped else { return }
        let cleanupTargets = postedPointerButtonOwners
        runtimeHeartbeatTripped = true
        runtimeHeartbeatTripNotificationPending = true
        runtimeHeartbeatDeadlineNanoseconds = nil
        runtimeHeartbeatExposureActive = false
        forceFailOpenLocked()
        guard !cleanupTargets.isEmpty else { return }
        pointerCleanupQueue.async { [weak self] in
            self?.runPointerCleanupRecovery(targets: cleanupTargets)
        }
    }

    private func inputStreamDisconnectedLocked() {
        forceFailOpenLocked()
        consumedRoutingOrigins.removeAll(keepingCapacity: true)
        earlyActionReleaseOrigins.removeAll(keepingCapacity: true)
        directActionOrigins.removeAll(keepingCapacity: true)
        gridRepeatOrigin = nil
        freeModeDirectionOrigins.removeAll(keepingCapacity: true)
        freeModeScrollDirectionOrigins.removeAll(keepingCapacity: true)
        freeModeButtonOrigins.removeAll(keepingCapacity: true)
        freeModeSpeedOrigins.removeAll(keepingCapacity: true)
        freeModeButtonReleaseDebt.removeAll(keepingCapacity: true)
        freeModeInputActive = false
        passedThroughHeldKeys.removeAll(keepingCapacity: true)
    }

    private func nudgeDirection(
        for event: NormalizedInputEvent,
        policy: IdleInputPolicy,
        state: NudgeInputState
    ) -> NudgeDirection? {
        guard event.modifiers.isEmpty else { return nil }
        if let direction = policy.nudgeArrowKeys[event.physicalKey] {
            return direction
        }
        guard
            state.permitsWASD,
            policy.enableWASDWhileHoldingSpace
        else {
            return nil
        }
        return policy.nudgeWASDKeys[event.physicalKey]
    }

    private func forceFailOpenLocked() {
        if dragLifecycle != nil { dragLifecycle?.phase = .cleanupUncertain }
        // A continued stream may hand off to an ordinary terminal click.
        // Newly introduced mode/policy/end invalidations must recover any
        // submitted down without waiting for that output call to return.
        let continuationCleanupTargets = pointerMoveContinuationActive || dragLifecycle != nil
            ? postedPointerButtonOwners : [:]
        if provisionalSession != nil, acceptedSession == nil, activationAwaitingRelease,
           !provisionalActivationConsumed,
           let activationKey = activationOrigin
        {
            consumedRoutingOrigins.remove(activationKey)
            passedThroughHeldKeys.insert(activationKey)
        }
        safetyEpoch &+= 1
        provisionalSession = nil
        provisionalActivationConsumed = false
        acceptedSession = nil
        dedicatedDragSession = nil
        dedicatedDragOrigin = nil
        latestDedicatedDragPress = nil
        dedicatedPickupPress = nil
        dedicatedPickupRequestID = nil
        pendingGridModeHandoff = nil
        pointerEffectLease = nil
        armedPointerEffect = nil
        pointerMoveContinuationActive = false
        earlyActionReleaseOrigins.removeAll(keepingCapacity: true)
        directActionOrigins.removeAll(keepingCapacity: true)
        gridRepeatOrigin = nil
        nudgeDirectionOrigins.removeAll(keepingCapacity: true)
        freeModeDirectionOrigins.removeAll(keepingCapacity: true)
        freeModeScrollDirectionOrigins.removeAll(keepingCapacity: true)
        freeModeButtonReleaseDebt.formUnion(freeModeButtonOrigins.keys)
        freeModeButtonOrigins.removeAll(keepingCapacity: true)
        freeModeSpeedOrigins.removeAll(keepingCapacity: true)
        nudgeInputState = nil
        runtimeDragInput = nil
        freeModeInputActive = false
        activationAwaitingRelease = false
        dialogOrigins.removeAll()
        activationOrigin = nil
        freeModeMotionPrepared = false
        runtimeHeartbeatExposureActive = false
        if !continuationCleanupTargets.isEmpty {
            // Teardown may release the last external kernel owner before this
            // runs. Retain its bounded, owner-bound cleanup until it finishes.
            pointerCleanupQueue.async { [self] in
#if DEBUG
                let hook = self.lock.withLock { () -> (@Sendable () -> Void)? in
                    defer { self.failOpenCleanupPassHook = nil }
                    return self.failOpenCleanupPassHook
                }
                hook?()
#endif
                self.runPointerCleanupRecovery(targets: continuationCleanupTargets)
            }
        }
    }

    private func rememberSessionOutcome(
        _ token: ProvisionalSessionToken,
        acceptance: Bool? = nil,
        end: Bool? = nil,
        yieldedToLaterInput: Bool = false
    ) {
        var outcomes = sessionOutcomes[token] ?? SessionOperationOutcomes()
        if outcomes.acceptance == nil, let acceptance {
            outcomes.acceptance = acceptance
            // A89: only the refusal itself says why it was refused.
            outcomes.yieldedToLaterInput = !acceptance && yieldedToLaterInput
        }
        if outcomes.end == nil, let end {
            outcomes.end = end
        }
        if sessionOutcomes[token] == nil {
            sessionOutcomeOrder.append(token)
        }
        sessionOutcomes[token] = outcomes

        while sessionOutcomeOrder.count > Self.maximumRecordedSessionOutcomes {
            let evicted = sessionOutcomeOrder.removeFirst()
            sessionOutcomes.removeValue(forKey: evicted)
        }
    }

    private func isValidPointerEffectRequest(
        _ request: PointerEffectRequest
    ) -> Bool {
        armedPointerEffect == request && isValidPointerEffectLeaseRequest(request)
    }

    private func isExecutablePointerEffectRequest(
        _ request: PointerEffectRequest
    ) -> Bool {
        guard
            pointerEffectRecords[request.effectID]?.request == request,
            pointerEffectRecords[request.effectID]?.acknowledgement == nil,
            pointerEffectRecords[request.effectID]?.pendingTerminal == nil
        else {
            return false
        }
        return isValidPointerEffectRequest(request)
    }

    private func isValidPointerEffectLeaseRequest(
        _ request: PointerEffectRequest
    ) -> Bool {
        guard
            started,
            acceptedSession == request.session,
            pointerEffectLease?.matches(request) == true,
            request.session.safetyEpoch == safetyEpoch,
            request.generations.configuration == installedPolicy?.generation,
            request.generations.configuration == request.session.policyGeneration,
            request.generations.display > 0,
            request.generations.desktopContext > 0,
            request.generations.capability > 0,
            request.generations.presentation > 0,
            request.generations.request > 0,
            !request.effectID.isEmpty,
            isValidPointerEffectCompletionPolicy(request),
            runtimeHeartbeatIsFreshLocked(
                at: monotonicNowNanoseconds()
            )
        else {
            return false
        }
        return true
    }

    private func isValidPointerEffectCompletionPolicy(
        _ request: PointerEffectRequest
    ) -> Bool {
        if request.extendsSelection {
            guard request.session.launchMode == .quick, request.session.activationScope == .activeWindow,
                  case .moveAndPrimaryClick(let target) = request.plan, target.isFinite,
                  request.completionPolicy == .endSession else { return false }
        }
        switch request.completionPolicy {
        case .endSession:
            return dedicatedDragSession == nil
        case .continueQuickSession, .continueContinuousGridSession:
            let button: PointerButton
            switch request.plan {
            case .moveAndPrimaryClick(let point):
                guard point.isFinite else { return false }
                button = .primary
            case .moveAndClick(let point, let selectedButton),
                 .moveAndClickSequence(let point, let selectedButton, _):
                guard point.isFinite else { return false }
                button = selectedButton
            default:
                return false
            }
            // Mid-sequence validation sees this request's own button down.
            // Arming already requires an empty ledger; terminal delivery
            // still requires cleanup before the session can continue.
            let ownsOnlyItsBalancedButton = postedPointerButtonOwners.allSatisfy {
                $0.key == button && $0.value == .effect(request)
            }
            let validSession: Bool
            if request.completionPolicy == .continueQuickSession {
                guard case .moveAndPrimaryClick = request.plan else { return false }
                validSession = request.session.launchMode == .quick && request.session.activationScope == .activeWindow
            } else {
                validSession = request.session.launchMode == .grid && request.session.activationScope == .pointerSelectedDisplay
            }
            return ownsOnlyItsBalancedButton && validSession &&
                dedicatedDragSession == nil && dragLifecycle == nil &&
                dragRequestInFlight == nil && runtimeDragInput == nil &&
                !freeModeInputActive && !freeModeMotionPrepared &&
                nudgeInputState == nil && consumedRoutingOrigins.isEmpty &&
                passedThroughHeldKeys.isEmpty && earlyActionReleaseOrigins.isEmpty &&
                directActionOrigins.isEmpty && nudgeDirectionOrigins.isEmpty &&
                !shuttingDown &&
                !inputAdmissionSuppressed && operationalAuthority().permitsPointerPosting
        case .continueDragPickup(let press):
            guard case .moveOnly(let point) = request.plan else { return false }
            return point.isFinite && dedicatedDragSession == request.session &&
                dedicatedPickupPress == press && press.session == request.session &&
                (dedicatedPickupRequestID == nil || dedicatedPickupRequestID == request.effectID) &&
                dragLifecycle == nil && dragRequestInFlight == nil &&
                postedPointerButtonOwners.isEmpty && !shuttingDown && !inputAdmissionSuppressed &&
                operationalAuthority().permitsPointerPosting
        case .continueGuidedSelection(let release):
            guard case .moveOnly(let point) = request.plan else { return false }
            return point.isFinite && point.x == point.x.rounded() && point.y == point.y.rounded() &&
                lastGuidedMoveRelease == release && release.session == request.session &&
                (guidedMoveRequestID == nil || guidedMoveRequestID == request.effectID) &&
                request.session.launchMode == .grid && !freeModeInputActive &&
                !freeModeMotionPrepared && nudgeInputState == nil &&
                dragLifecycle == nil && dragRequestInFlight == nil && runtimeDragInput == nil &&
                consumedRoutingOrigins.isEmpty && passedThroughHeldKeys.isEmpty &&
                earlyActionReleaseOrigins.isEmpty && directActionOrigins.isEmpty &&
                nudgeDirectionOrigins.isEmpty &&
                !shuttingDown && !inputAdmissionSuppressed &&
                postedPointerButtonOwners.isEmpty && operationalAuthority().permitsPointerPosting
        case .continueFreeModeSession:
            let isSupportedStatelessPlan: Bool
            switch request.plan {
            case .moveOnly(let target):
                isSupportedStatelessPlan = target.x.isFinite && target.y.isFinite
            case .scrollOnly(let delta):
                isSupportedStatelessPlan = !delta.isZero
            case .lineScrollOnly(let delta):
                isSupportedStatelessPlan = delta.isValid
            default:
                isSupportedStatelessPlan = false
            }
            return isSupportedStatelessPlan && dedicatedDragSession == nil && freeModeInputActive &&
                !shuttingDown && !inputAdmissionSuppressed &&
                postedPointerButtonOwners.isEmpty &&
                operationalAuthority().permitsPointerPosting
        }
    }

    private func isValidPointerEffectPlan(_ plan: PointerEffectPlan) -> Bool {
        switch plan {
        case .moveOnly(let target), .moveAndPrimaryClick(let target),
             .moveAndClick(let target, _),
             .moveAndClickSequence(let target, _, _):
            target.x.isFinite && target.y.isFinite
        case .primaryClick, .click:
            true
        case .scrollOnly(let delta):
            !delta.isZero
        case .lineScrollOnly(let delta):
            delta.isValid
        }
    }

    private func rememberPointerEffectOutcomeID(_ effectID: String) {
        pointerEffectOutcomeOrder.append(effectID)
        while pointerEffectOutcomeOrder.count > Self.maximumRecordedSessionOutcomes {
            let evicted = pointerEffectOutcomeOrder.removeFirst()
            pointerEffectRecords.removeValue(forKey: evicted)
        }
    }
}

#if DEBUG
/// Read-only kernel safety state for the tap-disable diagnostic. Every field
/// is sampled under the kernel lock; the timestamp is the system uptime clock,
/// never the injected kernel clock, so no caller closure runs under the lock.
@_spi(TapDisableDiagnostics)
public struct SafetyKernelTapDisableDiagnosticState: Equatable, Sendable {
    public let kernelIdentity: ObjectIdentifier
    public let started: Bool
    public let shuttingDown: Bool
    public let safetyEpoch: UInt64
    public let provisionalSessionID: String?
    public let acceptedSessionID: String?
    public let acceptedSession: ProvisionalSessionToken?
    public let leaseSessionID: String?
    public let lease: PointerEffectLease?
    public let leaseCapabilityGeneration: UInt64?
    public let armedPointerEffectID: String?
    public let armedPointerEffectSessionID: String?
    public let armedPointerEffectSession: ProvisionalSessionToken?
    public let armedPointerEffectGenerations: PointerEffectGenerations?
    /// Actual ledger entries for the armed effect; this is not receiver delivery.
    public let armedEffectOwnedButtonCount: Int
    public let postedButtonOwnerCount: Int
    public let consumedRoutingOriginCount: Int
    public let passedThroughHeldKeyCount: Int
    public let inputStreamDisconnectSequence: UInt64
    public let sampledUptimeNanoseconds: UInt64

    /// True only when no session, lease or armed effect survives and every
    /// consumed routing origin has been cleared.
    public var showsRevokedInputAuthority: Bool {
        provisionalSessionID == nil && acceptedSessionID == nil &&
            leaseSessionID == nil && armedPointerEffectID == nil &&
            consumedRoutingOriginCount == 0
    }

    /// Ignores sampling time and asynchronous button cleanup, but no authority
    /// generation, session, effect or input-origin state may be substituted.
    public func hasSameAuthority(as other: Self) -> Bool {
        kernelIdentity == other.kernelIdentity && started == other.started &&
            shuttingDown == other.shuttingDown && safetyEpoch == other.safetyEpoch &&
            provisionalSessionID == other.provisionalSessionID &&
            acceptedSession == other.acceptedSession && lease == other.lease &&
            armedPointerEffectID == other.armedPointerEffectID &&
            armedPointerEffectSession == other.armedPointerEffectSession &&
            armedPointerEffectGenerations == other.armedPointerEffectGenerations &&
            consumedRoutingOriginCount == other.consumedRoutingOriginCount &&
            passedThroughHeldKeyCount == other.passedThroughHeldKeyCount &&
            inputStreamDisconnectSequence == other.inputStreamDisconnectSequence
    }

    public func hasSameCaseState(as other: Self) -> Bool {
        hasSameAuthority(as: other) &&
            armedEffectOwnedButtonCount == other.armedEffectOwnedButtonCount &&
            postedButtonOwnerCount == other.postedButtonOwnerCount
    }
}

/// Before/after state of exactly one production `inputStreamDisconnected()`
/// call, captured inside the same kernel lock hold as the cleanup itself.
@_spi(TapDisableDiagnostics)
public struct SafetyKernelTapDisableDisconnectTransition: Equatable, Sendable {
    public let before: SafetyKernelTapDisableDiagnosticState
    public let after: SafetyKernelTapDisableDiagnosticState
    let recordingThread: ObjectIdentifier

    public var isSingleRevokingStep: Bool {
        before.kernelIdentity == after.kernelIdentity &&
            before.inputStreamDisconnectSequence < .max && before.safetyEpoch < .max &&
            after.inputStreamDisconnectSequence ==
                before.inputStreamDisconnectSequence + 1 &&
            after.safetyEpoch == before.safetyEpoch + 1 &&
            after.sampledUptimeNanoseconds >= before.sampledUptimeNanoseconds &&
            after.showsRevokedInputAuthority
    }
}

extension SafetyKernel {
    @_spi(TapDisableDiagnostics)
    public func tryTapDisableDiagnosticState() -> SafetyKernelTapDisableDiagnosticState? {
        guard lock.try() else { return nil }
        defer { lock.unlock() }
        return tapDisableDiagnosticStateLocked()
    }

    @_spi(TapDisableDiagnostics)
    public func tapDisableDiagnosticState() -> SafetyKernelTapDisableDiagnosticState {
        lock.withLock { tapDisableDiagnosticStateLocked() }
    }

    /// The most recent production disconnection transition, or nil before
    /// the first one. Callers must match its sequence to their own step.
    @_spi(TapDisableDiagnostics)
    public func tapDisableLastDisconnectTransition()
        -> SafetyKernelTapDisableDisconnectTransition?
    {
        lock.withLock { tapDisableLastDisconnect }
    }

    fileprivate func tapDisableDiagnosticStateLocked()
        -> SafetyKernelTapDisableDiagnosticState
    {
        SafetyKernelTapDisableDiagnosticState(
            kernelIdentity: ObjectIdentifier(self),
            started: started,
            shuttingDown: shuttingDown,
            safetyEpoch: safetyEpoch,
            provisionalSessionID: provisionalSession?.id,
            acceptedSessionID: acceptedSession?.id,
            acceptedSession: acceptedSession,
            leaseSessionID: pointerEffectLease?.session.id,
            lease: pointerEffectLease,
            leaseCapabilityGeneration: pointerEffectLease?.capabilityGeneration,
            armedPointerEffectID: armedPointerEffect?.effectID,
            armedPointerEffectSessionID: armedPointerEffect?.session.id,
            armedPointerEffectSession: armedPointerEffect?.session,
            armedPointerEffectGenerations: armedPointerEffect?.generations,
            armedEffectOwnedButtonCount: armedPointerEffect.map { request in
                postedPointerButtonOwners.values.filter { $0 == .effect(request) }.count
            } ?? 0,
            postedButtonOwnerCount: postedPointerButtonOwners.count,
            consumedRoutingOriginCount: consumedRoutingOrigins.count,
            passedThroughHeldKeyCount: passedThroughHeldKeys.count,
            inputStreamDisconnectSequence: tapDisableDisconnectSequence,
            sampledUptimeNanoseconds: DispatchTime.now().uptimeNanoseconds
        )
    }
}
#endif

private typealias PointerEffectCompletion = @Sendable (
    PointerEffectAcknowledgement
) -> Void

private struct PendingPointerEffectTerminal {
    let outcome: PointerEffectTerminalOutcome
    let certainty: PointerEffectOutcomeCertainty
    let continuesCancelledScroll: Bool
}

private struct PointerEffectDelivery {
    let acknowledgement: PointerEffectAcknowledgement
    let completions: [PointerEffectCompletion]
}

/// An authorization wrapper cannot invent a successful result, submit twice,
/// or retain authority after returning. Only the kernel's actual post result
/// is used for acknowledgement and continuation.
private final class PointerPrimitiveSubmissionAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var attempts = 0
    private var closed = false
    private var result: PointerPrimitiveOutputResult?

    func perform(_ operation: @Sendable () -> PointerPrimitiveOutputResult?) -> PointerPrimitiveOutputResult? {
        guard lock.withLock({
            guard !closed else { return false }
            attempts += 1
            return attempts == 1
        }) else { return nil }
        let actual = operation()
        lock.withLock { result = actual }
        return actual
    }

    func close() -> PointerPrimitiveOutputResult? {
        lock.withLock {
            closed = true
            if attempts > 1, result == .posted { return .postedButUnconfirmed }
            return result
        }
    }
}

/// One synchronous adapter check per primitive, in two phases: one probe,
/// then one bounded check. A second call of either, or a probe after the
/// check, is refused; in particular nothing can consume a scroll
/// cancellation boundary twice or renew authority. A check whose adapter
/// skipped the probe phase runs the probe itself first.
private final class PointerPrimitiveSubmissionAdmission: @unchecked Sendable {
    private let lock = NSLock()
    private var probeStarted = false
    private var probePassed = false
    private var checked = false
    private var denied = false

    func probe(_ predicate: () -> Bool) -> Bool {
        guard lock.withLock({
            guard !probeStarted, !checked else { denied = true; return false }
            probeStarted = true
            return true
        }) else { return false }
        let passed = predicate()
        lock.withLock { if passed { probePassed = true } else { denied = true } }
        return passed
    }

    func check(probe: () -> Bool, _ predicate: () -> Bool) -> Bool {
        if !lock.withLock({ probeStarted }) {
            guard self.probe(probe) else { return false }
        }
        guard lock.withLock({
            guard probePassed, !checked else { denied = true; return false }
            checked = true
            return true
        }) else { return false }
        let permitted = predicate()
        if !permitted { lock.withLock { denied = true } }
        return permitted
    }

    var wasDenied: Bool { lock.withLock { denied } }
}

private struct PointerEffectRecord {
    let request: PointerEffectRequest
    var submissionAuthorization: PointerEffectSubmissionAuthorization?
    /// The runtime's live reads, run in the probe phase of each final check.
    var submissionProbe: (@Sendable () -> Bool)?
    var submissionIsCurrent: (@Sendable () -> Bool)?
    var scrollCancellation: RuntimeFreeModeScrollCancellation?
    var acknowledgement: PointerEffectAcknowledgement?
    var pendingTerminal: PendingPointerEffectTerminal?
    var completions: [PointerEffectCompletion]
    var isFinalizing = false
    // A successful up removes the owner, but never erases an earlier click.
    var downWasSubmitted = false
    var refusedByShortcut = false
    /// A123. The routing revision its presses are judged from: that of the
    /// input that committed the effect, or the kernel's own when it accepted
    /// an effect nothing committed.
    var routedAt: UInt64 = 0

    init(
        request: PointerEffectRequest,
        submissionAuthorization: PointerEffectSubmissionAuthorization? = nil,
        submissionProbe: (@Sendable () -> Bool)? = nil,
        submissionIsCurrent: (@Sendable () -> Bool)? = nil,
        scrollCancellation: RuntimeFreeModeScrollCancellation? = nil,
        acknowledgement: PointerEffectAcknowledgement? = nil,
        pendingTerminal: PendingPointerEffectTerminal? = nil,
        completions: [PointerEffectCompletion]
    ) {
        self.request = request
        self.submissionAuthorization = submissionAuthorization
        self.submissionProbe = submissionProbe
        self.submissionIsCurrent = submissionIsCurrent
        self.scrollCancellation = scrollCancellation
        self.acknowledgement = acknowledgement
        self.pendingTerminal = pendingTerminal
        self.completions = completions
    }
}

private final class InteractiveSettingsPreparationResultGate:
    @unchecked Sendable
{
    private let lock = NSLock()
    private var completion: (
        @Sendable (SafetyKernelInteractiveSettingsPreparationResult) -> Void
    )?

    init(
        completion: @escaping @Sendable (
            SafetyKernelInteractiveSettingsPreparationResult
        ) -> Void
    ) {
        self.completion = completion
    }

    func resolve(_ result: SafetyKernelInteractiveSettingsPreparationResult) {
        let completion: (
            @Sendable (SafetyKernelInteractiveSettingsPreparationResult) -> Void
        )? = lock.withLock {
            defer { self.completion = nil }
            return self.completion
        }
        completion?(result)
    }
}

private final class ShutdownResultGate: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: (@Sendable (SafetyKernelShutdownResult) -> Void)?

    init(
        completion: @escaping @Sendable (SafetyKernelShutdownResult) -> Void
    ) {
        self.completion = completion
    }

    func resolve(_ result: SafetyKernelShutdownResult) {
        let completion: (@Sendable (SafetyKernelShutdownResult) -> Void)? =
            lock.withLock {
                defer { self.completion = nil }
                return self.completion
            }
        completion?(result)
    }
}

private struct SessionOperationOutcomes {
    var acceptance: Bool?
    var end: Bool?
    /// A89. Refused or retired because input reached the gesture's listener
    /// after its release: the opening yielded to that input.
    var yieldedToLaterInput = false
}
