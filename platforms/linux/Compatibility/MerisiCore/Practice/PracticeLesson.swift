/// Stable identifiers for the bounded, simulated practice curriculum.
public enum PracticeLessonID: String, CaseIterable, Sendable, Equatable, Hashable {
    case activationEscape
    case firstSimulatedTarget
    case basicTargeting
    case earlyAction
    case actionChoice
    case nudge
    case freeMovement
    case scroll
    case dragDrop
    case continuous
    case pause
    case emergencyRelease
    case modalPreviewConfirm
}

public struct PracticeLesson: Sendable, Equatable, Hashable {
    public let id: PracticeLessonID
    public let title: String
    public let simulatedBenefit: String
    public let prerequisites: Set<PracticeLessonID>
    public let guidedTargetCount: Int
    public let challengeTargetCount: Int?
    public let isRecoveryLesson: Bool

    public init(
        id: PracticeLessonID,
        title: String,
        simulatedBenefit: String,
        prerequisites: Set<PracticeLessonID> = [],
        guidedTargetCount: Int = 1,
        challengeTargetCount: Int? = nil,
        isRecoveryLesson: Bool = false
    ) {
        self.id = id
        self.title = title
        self.simulatedBenefit = simulatedBenefit
        self.prerequisites = prerequisites
        self.guidedTargetCount = guidedTargetCount
        self.challengeTargetCount = isRecoveryLesson ? nil : challengeTargetCount
        self.isRecoveryLesson = isRecoveryLesson
    }

    public var isChallengeEligible: Bool { challengeTargetCount != nil && !isRecoveryLesson }

    public static let catalog: [PracticeLesson] = [
        PracticeLesson(id: .activationEscape, title: "Activation and Escape", simulatedBenefit: "Start and safely cancel a simulated selection."),
        PracticeLesson(id: .firstSimulatedTarget, title: "First Target", simulatedBenefit: "Select one easy simulated target.", prerequisites: [.activationEscape], challengeTargetCount: 5),
        PracticeLesson(id: .basicTargeting, title: "Basic Targeting", simulatedBenefit: "Repeat simple simulated target selections.", prerequisites: [.firstSimulatedTarget], guidedTargetCount: 5, challengeTargetCount: 5),
        PracticeLesson(id: .earlyAction, title: "Early Action", simulatedBenefit: "Choose an action before a simulated selection settles.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
        PracticeLesson(id: .actionChoice, title: "Action Choice", simulatedBenefit: "Choose the intended simulated action.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
        PracticeLesson(id: .nudge, title: "Nudge", simulatedBenefit: "Make a small simulated adjustment.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
        PracticeLesson(id: .freeMovement, title: "Free Movement", simulatedBenefit: "Guide a simulated selection freely.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
        PracticeLesson(id: .scroll, title: "Scroll", simulatedBenefit: "Practice simulated scrolling.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
        PracticeLesson(id: .dragDrop, title: "Drag and Drop", simulatedBenefit: "Move a simulated item to its target.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
        PracticeLesson(id: .continuous, title: "Continuous Mode", simulatedBenefit: "Continue simulated selections deliberately.", prerequisites: [.firstSimulatedTarget], guidedTargetCount: 2, challengeTargetCount: 5),
        PracticeLesson(id: .pause, title: "Pause", simulatedBenefit: "Pause a simulated lesson and return when ready.", prerequisites: [.firstSimulatedTarget], isRecoveryLesson: true),
        PracticeLesson(id: .emergencyRelease, title: "Emergency Release", simulatedBenefit: "Let go of a pretend held item with Emergency Release & Pause. The real command releases anything held, pauses, and turns off Pointer Actions. It never undoes a drop.", prerequisites: [.firstSimulatedTarget], isRecoveryLesson: true),
        PracticeLesson(id: .modalPreviewConfirm, title: "Modal Preview and Confirm", simulatedBenefit: "Preview and confirm a simulated modal choice.", prerequisites: [.firstSimulatedTarget], challengeTargetCount: 5),
    ]

    public static func descriptor(for id: PracticeLessonID) -> PracticeLesson? {
        catalog.first { $0.id == id }
    }
}
