import Foundation

/// A trusted app-owned request to rehearse one catalog lesson. It is only an
/// armed intent: the existing kernel must still mint and accept a fresh
/// provisional activation before a stage can be requested.
public struct RuntimePracticeRequest: Sendable {
    public let lessonID: PracticeLessonID
    public let mode: PracticeMode
    public let progress: PracticeProgress
    public let modalLessonAvailable: Bool
    public let seed: UInt64
    public let layout: PracticeTargetLayout
    public let scoringVersion: Int

    public init(lessonID: PracticeLessonID, mode: PracticeMode,
                progress: PracticeProgress, modalLessonAvailable: Bool,
                seed: UInt64, layout: PracticeTargetLayout,
                scoringVersion: Int) {
        self.lessonID = lessonID
        self.mode = mode
        self.progress = progress
        self.modalLessonAvailable = modalLessonAvailable
        self.seed = seed
        self.layout = layout
        self.scoringVersion = scoringVersion
    }
}

/// Only a completed and locally hidden run may publish this coarse aggregate
/// for the later progress-store integration. Failed and interrupted attempts
/// never produce one.
public struct RuntimePracticeCompletion: Sendable, Equatable {
    public let lessonID: PracticeLessonID
    public let mode: PracticeMode
    public let progress: PracticeProgress
    public let scoringVersion: Int
    public let challengeResult: PracticeChallengeResult?
}

/// A lesson can be armed only when its completion has a distinct observed
/// semantic route. Emergency Release completes only through the app's actual
/// Emergency Release & Pause command; Modal Preview needs an actual modal
/// interaction stage; Drag and Drop needs a saved drag key. Generic Escape,
/// pause, or grid selection cannot stand in for those lessons.
public enum RuntimePracticeAvailability: Equatable, Sendable {
    case available
    case modalInteractionUnavailable
    /// Drag and Drop teaches the saved drag key; none is configured.
    case dragControlUnavailable
}

/// A typed, Practice-only explanation for the app owner. It grants no input
/// or presentation authority; the app only uses it to explain why a lesson
/// did not open.
public enum RuntimePracticeNotice: Equatable, Sendable {
    /// The front-window or Quick shortcut was pressed while a lesson was
    /// waiting. Nothing opened and the lesson is still waiting.
    case waitingForDisplayShortcut
    /// A waiting lesson was cancelled before its stage opened, by pause,
    /// a safety or permission change, or an incompatible environment.
    case startInterrupted
    /// The shortcut was pressed but the stage could not be shown safely.
    case startFailed
}

struct RuntimePracticePendingResolution {
    let physicalKey: String
    let stamp: PracticeAttemptStamp
    let resolution: PracticeResolution
}

/// The exact final-key release observed while that key's own redraw was not
/// yet visibly acknowledged. It is bound to the attempt and reservation it
/// was observed against and is replayed only after that reservation's real
/// visible acknowledgement. It is never carried to another target or session.
struct RuntimePracticeDeferredRelease {
    let stamp: PracticeAttemptStamp
    let reservation: OverlayPresentationGenerationAuthority.Reservation
    let event: NormalizedInputEvent
    let decision: KernelInputDecision
}

/// A kernel-admitted Free Mode change observed while the exact movement frame
/// is being acknowledged. Drag and Drop also keeps the release of its exact
/// pending final grid key or live drag-key origin. No key down is buffered
/// for Drag and Drop, and no other input grammar is buffered.
struct RuntimePracticeDeferredMovementInput {
    let stamp: PracticeAttemptStamp
    let reservation: OverlayPresentationGenerationAuthority.Reservation
    let event: NormalizedInputEvent
    let decision: KernelInputDecision
}

/// Mutable only under AppRuntime's lock. No native presenter or second kernel
/// is retained here; the token and immutable generations identify the one
/// existing kernel session and its one owned stage.
final class RuntimePracticeSession {
    enum PresentationPurpose { case target, redraw }
    let token: ProvisionalSessionToken
    let safetyGeneration: UInt64
    let environment: RuntimeEnvironment
    let displaySnapshot: DesktopSpaceSnapshot
    let request: RuntimePracticeRequest
    let stageGeneration: UInt64
    var reservation: OverlayPresentationGenerationAuthority.Reservation
    var target: PracticeTarget
    var interaction: InteractionEngine
    var engine: PracticeEngine?
    var pausedEngine: PracticeEngine?
    var pausedStamp: PracticeAttemptStamp?
    var pendingResolution: RuntimePracticePendingResolution?
    var nudgeHold: NudgeHoldToken?
    var heldActionOrigin = false
    var deferredRelease: RuntimePracticeDeferredRelease?
    var freeMovement: PracticeFreeMovement?
    var freeMovementTickID: UUID?
    var freeMovementTickCancellation: (any RuntimeDeadlineCancellation)?
    var freeMovementSettling = false
    var freeMovementSettlement: RuntimePracticeDeferredRelease?
    var scroll: PracticeScroll?
    var scrollSettling = false
    var scrollSettlement: RuntimePracticeDeferredRelease?
    /// Local pretend parcel. No native button, drag owner or effect exists.
    var drag: PracticeDrag?
    var dragSettling = false
    var dragSettlement: RuntimePracticeDeferredRelease?
    var deferredMovementInputs: [RuntimePracticeDeferredMovementInput] = []
    /// The exact redraw awaited by accepted edges carried from its predecessor.
    /// Original observation reservations stay on each queued edge.
    var deferredMovementContinuation: OverlayPresentationGenerationAuthority.Reservation?
    var continuousStep: PracticeContinuousStep?
    var continuousFinalResolution: PracticeResolution?
    /// Practice-only pretend dialog; never a production scanner candidate.
    var modalPreview: PracticeModalPreview?
    /// The kernel's consumed activation origin may release after the stage
    /// opens, including while its original modifiers are still held.
    var modalActivationReleasePending = true
    var visiblyAcknowledged = false
    var hasBeenVisible = false
    /// Outcome of the previous attempt, kept for every redraw of the target
    /// it produced so the spoken outcome is not repeated.
    var feedback: PracticeStageFeedback = .neutral
    /// Cleared by the next accepted selection change.
    var notice: PracticeStageNotice?
    var presentationPurpose: PresentationPurpose = .target

    func cancelFreeMovementTick() {
        freeMovementTickID = nil
        freeMovementTickCancellation?.cancel()
        freeMovementTickCancellation = nil
    }

    init(token: ProvisionalSessionToken, safetyGeneration: UInt64,
         environment: RuntimeEnvironment, displaySnapshot: DesktopSpaceSnapshot,
         request: RuntimePracticeRequest, stageGeneration: UInt64,
         reservation: OverlayPresentationGenerationAuthority.Reservation,
         target: PracticeTarget, interaction: InteractionEngine,
         pausedEngine: PracticeEngine? = nil,
         pausedStamp: PracticeAttemptStamp? = nil) {
        self.token = token
        self.safetyGeneration = safetyGeneration
        self.environment = environment
        self.displaySnapshot = displaySnapshot
        self.request = request
        self.stageGeneration = stageGeneration
        self.reservation = reservation
        self.target = target
        self.interaction = interaction
        self.pausedEngine = pausedEngine
        self.pausedStamp = pausedStamp
    }
}

struct RuntimePausedPractice {
    let request: RuntimePracticeRequest
    let engine: PracticeEngine
    let target: PracticeTarget
    let environment: RuntimeEnvironment
    let stageGeneration: UInt64
}

enum RuntimeArmedPractice {
    case fresh(RuntimePracticeRequest)
    case resuming(RuntimePausedPractice)
}
