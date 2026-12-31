/// A local pretend dialog. These labels and points are generated from the
/// Practice target, never from Accessibility or another application's UI.
public struct PracticeModalChoice: Equatable, Sendable {
    public let key: QuickModeKey
    public let title: String
}

public enum PracticeModalPhase: Equatable, Sendable {
    case choosing
    case proposalPending
    case confirmationArmed
    case cancelled
    case confirmed
}

/// Immutable presentation data. The intended choice is deliberately absent:
/// Challenge renders the task, not a highlighted answer.
public struct PracticeModalPreviewFrame: Equatable, Sendable {
    public let attemptStamp: PracticeAttemptStamp
    public let presentationGeneration: UInt64
    public let revision: UInt64
    public let choices: [PracticeModalChoice]
    public let taskTitle: String
    public let selectedKey: String?
    public let confirmationKey: String
    public let phase: PracticeModalPhase
    let targetRegion: NormalizedGridRect

    fileprivate init(attemptStamp: PracticeAttemptStamp, presentationGeneration: UInt64,
                     revision: UInt64, choices: [PracticeModalChoice], taskTitle: String,
                     selectedKey: String?, confirmationKey: String,
                     phase: PracticeModalPhase, targetRegion: NormalizedGridRect) {
        self.attemptStamp = attemptStamp
        self.presentationGeneration = presentationGeneration
        self.revision = revision
        self.choices = choices
        self.taskTitle = taskTitle
        self.selectedKey = selectedKey
        self.confirmationKey = confirmationKey
        self.phase = phase
        self.targetRegion = targetRegion
    }

    func isValid(for target: PracticeTarget, presentationGeneration: UInt64,
                 confirmationKey: String?) -> Bool {
        guard target.lessonID == .modalPreviewConfirm,
              case .modalConfirm(let region) = target.expectation,
              attemptStamp == target.stamp,
              self.presentationGeneration == presentationGeneration,
              self.confirmationKey == confirmationKey,
              targetRegion == region,
              choices.count == 3,
              Set(choices.map(\.key.token)).count == 3,
              Set(choices.map(\.title)).count == 3,
              choices.contains(where: { $0.title == taskTitle }),
              InOverlayActionBindings.supportedPhysicalKeys.contains(self.confirmationKey),
              !choices.contains(where: { $0.key.token == self.confirmationKey })
        else { return false }
        switch phase {
        case .choosing: return revision == 0 && selectedKey == nil
        case .proposalPending, .confirmationArmed:
            return revision > 0 && selectedKey.map { selected in
                choices.contains(where: { $0.key.token == selected })
            } == true
        case .cancelled, .confirmed: return false
        }
    }
}

/// Captured at the kernel-admitted input observation, before any queue hop.
/// An edge observed before visible acknowledgement cannot become eligible
/// when the presenter later advances the same model.
public struct PracticeModalInputFence: Equatable, Sendable {
    public enum Admission: Equatable, Sendable { case notReady, choosing, armed }
    public let attemptStamp: PracticeAttemptStamp
    public let presentationGeneration: UInt64
    public let revision: UInt64
    public let admission: Admission
}

/// Pure Practice-only preview/confirm grammar. It creates no native token,
/// pointer plan, effect ID, output receipt, timer or external dialog query.
public struct PracticeModalPreview: Equatable, Sendable {
    public static func supportsConfirmationKey(
        _ key: String, alphabet: QuickModeAlphabet = .macOSDefault
    ) -> Bool {
        InOverlayActionBindings.supportedPhysicalKeys.contains(key)
            && InOverlayActionBindings.reservedKeys[key] == nil
            && alphabet.keys.count >= 3
            && !alphabet.keys.contains(where: { $0.token == key })
    }

    public let target: PracticeTarget
    public let confirmationKey: String
    public let choices: [PracticeModalChoice]
    public let taskTitle: String
    public private(set) var phase: PracticeModalPhase = .choosing
    public private(set) var presentationGeneration: UInt64
    public private(set) var revision: UInt64 = 0
    public private(set) var selectedKey: String?
    public private(set) var confirmationHeld: Bool
    public var hasLiveConfirmationOrigin: Bool { confirmationOrigin != nil }
    private var dialogVisible = false
    private var armedPresentationVisible = true
    private var confirmationOrigin: PracticeModalInputFence?
    private let intendedKey: String
    private let correctPoint: NormalizedGridPoint
    private let wrongPoint: NormalizedGridPoint

    public init?(target: PracticeTarget, confirmationKey: String,
                 presentationGeneration: UInt64, confirmationKeyHeld: Bool,
                 alphabet: QuickModeAlphabet = .macOSDefault) {
        guard target.lessonID == .modalPreviewConfirm,
              case .modalConfirm(let region) = target.expectation,
              target.correctOrdinal >= 0,
              presentationGeneration >= target.stamp.presentationGeneration,
              Self.supportsConfirmationKey(confirmationKey, alphabet: alphabet),
              PracticeTarget.isValidRegion(region)
        else { return nil }
        let outside: NormalizedGridPoint
        if region.x > 0 || region.y > 0 {
            outside = NormalizedGridPoint(x: 0, y: 0)
        } else if region.x + region.width < 1 || region.y + region.height < 1 {
            outside = NormalizedGridPoint(x: 1, y: 1)
        } else { return nil }
        let titles = ["Option One", "Option Two", "Option Three"]
        let choices = zip(alphabet.keys.prefix(3), titles).map {
            PracticeModalChoice(key: $0.0, title: $0.1)
        }
        let index = target.correctOrdinal % choices.count
        self.target = target
        self.confirmationKey = confirmationKey
        self.choices = choices
        taskTitle = choices[index].title
        intendedKey = choices[index].key.token
        self.presentationGeneration = presentationGeneration
        confirmationHeld = confirmationKeyHeld
        correctPoint = NormalizedGridPoint(
            x: region.x + region.width / 2, y: region.y + region.height / 2)
        wrongPoint = outside
    }

    public var frame: PracticeModalPreviewFrame? {
        guard phase != .cancelled && phase != .confirmed,
              case .modalConfirm(let region) = target.expectation else { return nil }
        return PracticeModalPreviewFrame(
            attemptStamp: target.stamp, presentationGeneration: presentationGeneration,
            revision: revision, choices: choices, taskTitle: taskTitle,
            selectedKey: selectedKey, confirmationKey: confirmationKey,
            phase: phase, targetRegion: region)
    }

    public var inputFence: PracticeModalInputFence {
        let admission: PracticeModalInputFence.Admission = switch phase {
        case .choosing where dialogVisible: .choosing
        case .confirmationArmed where armedPresentationVisible: .armed
        default: .notReady
        }
        return PracticeModalInputFence(
            attemptStamp: target.stamp, presentationGeneration: presentationGeneration,
            revision: revision, admission: admission)
    }

    /// The presenter supplies its actual outcome for the exact requested
    /// revision. A failed presentation cancels this attempt.
    @discardableResult
    public mutating func acknowledge(_ receipt: PracticeModalPreviewFrame,
                                     visible: Bool) -> Bool {
        guard receipt == frame,
              phase == .choosing || phase == .proposalPending ||
                (phase == .confirmationArmed && !armedPresentationVisible)
        else { return false }
        if phase == .choosing && dialogVisible { return false }
        guard visible else { cancel(); return false }
        if phase == .choosing { dialogVisible = true }
        else if phase == .proposalPending { phase = .confirmationArmed }
        else { armedPresentationVisible = true }
        return true
    }

    /// Runtime presents the newly armed cue in a separately reserved frame.
    /// Its input fence stays closed until that frame is actually visible.
    @discardableResult
    public mutating func prepareArmedPresentation(
        nextPresentationGeneration: UInt64
    ) -> Bool {
        guard phase == .confirmationArmed, armedPresentationVisible,
              nextPresentationGeneration > presentationGeneration else { return false }
        presentationGeneration = nextPresentationGeneration
        armedPresentationVisible = false
        return true
    }

    /// A selection never confirms. The caller must first reserve the fresh
    /// presentation generation that will show this proposal.
    @discardableResult
    public mutating func choose(_ physicalKey: String, phase keyPhase: InputPhase,
                                repeated: Bool, fence: PracticeModalInputFence,
                                nextPresentationGeneration: UInt64) -> Bool {
        guard keyPhase == .down, !repeated,
              (self.phase == .choosing || self.phase == .confirmationArmed),
              fence == inputFence, fence.admission != .notReady,
              choices.contains(where: { $0.key.token == physicalKey }),
              selectedKey != physicalKey,
              nextPresentationGeneration > presentationGeneration,
              revision < .max else { return false }
        selectedKey = physicalKey
        revision += 1
        presentationGeneration = nextPresentationGeneration
        phase = .proposalPending
        confirmationOrigin = nil
        return true
    }

    /// Only the saved confirmation key's exact, fresh down/up against one
    /// visibly armed proposal can produce a PracticeEngine resolution.
    public mutating func confirm(_ physicalKey: String, phase keyPhase: InputPhase,
                                 repeated: Bool, fence: PracticeModalInputFence) -> PracticeResolution? {
        guard physicalKey == confirmationKey else { return nil }
        guard fence.attemptStamp == target.stamp,
              fence.presentationGeneration == presentationGeneration,
              fence.revision == revision else {
            // A late physical edge cannot confirm a newer proposal. Retire
            // any origin but keep the held-state honest for the next tap.
            confirmationHeld = keyPhase == .down
            confirmationOrigin = nil
            return nil
        }
        switch keyPhase {
        case .down:
            let alreadyHeld = confirmationHeld
            confirmationHeld = true
            confirmationOrigin = !alreadyHeld && !repeated &&
                fence == inputFence && fence.admission == .armed ? fence : nil
            return nil
        case .up:
            let accepted = confirmationHeld && !repeated &&
                confirmationOrigin == fence && fence == inputFence &&
                fence.admission == .armed && phase == .confirmationArmed
            confirmationHeld = false
            confirmationOrigin = nil
            guard accepted, let selectedKey else { return nil }
            phase = .confirmed
            return .modalConfirmed(point: selectedKey == intendedKey
                ? correctPoint : wrongPoint)
        }
    }

    public mutating func cancel() {
        phase = .cancelled
        selectedKey = nil
        confirmationOrigin = nil
        confirmationHeld = false
        dialogVisible = false
    }

    /// An owned activation key-up is entry bookkeeping, never a confirmation.
    /// The saved confirmation may share its physical key with activation.
    public mutating func settleActivationRelease(_ physicalKey: String) {
        guard physicalKey == confirmationKey else { return }
        confirmationHeld = false
        confirmationOrigin = nil
    }
}
