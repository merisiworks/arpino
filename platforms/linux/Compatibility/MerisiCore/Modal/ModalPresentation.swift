import Foundation

public struct OverlayModalCandidate: Equatable, Sendable {
    public let label: String
    public let frame: DesktopRect
    public let actionPoint: DesktopPoint
    public let selected: Bool
    public let confidence: ModalConfidence
    public let sensitivity: ModalSensitivity
}

/// Fixed vocabulary and matrix glyphs only. Native labels never enter UI,
/// diagnostics or accessibility announcements through this projection.
public struct OverlayModalAnnotation: Equatable, Sendable {
    public let bounds: DesktopRect
    public let session: UInt64
    public let preview: ModalPreviewRequest?
    public let phase: ModalPhase
    public let confirmationKey: String
    public let ready: Bool
    public let pointerEnabled: Bool
    public var candidates: [OverlayModalCandidate] {
        preview?.choices.map { .init(label: $0.label.glyph, frame: $0.candidate.target.frame,
            actionPoint: $0.candidate.actionPoint, selected: $0.candidate.target.token == preview?.selected,
            confidence: $0.candidate.confidence, sensitivity: $0.candidate.sensitivity) } ?? []
    }
    public init(session: UInt64, bounds: DesktopRect, preview: ModalPreviewRequest?, phase: ModalPhase,
                confirmationKey: String, ready: Bool, pointerEnabled: Bool) {
        self.bounds = bounds; self.session = session; self.preview = preview; self.phase = phase
        self.confirmationKey = confirmationKey; self.ready = ready; self.pointerEnabled = pointerEnabled
    }
    /// Full status; accessibility always uses this text.
    public var statusText: String { statusFragments.statusText() }

    /// Key teaching is an optional hint; the dialog state, review advice,
    /// failures and Clicks off are always shown.
    public var statusFragments: [OverlayStatusFragment] {
        let confirm = InOverlayActionBindings.displayName(forPhysicalKey: confirmationKey)
        let refresh = OverlayStatusFragment.instruction("Refresh or return to Grid")
        let message: [OverlayStatusFragment]
        switch phase {
        case .idle, .scanning: message = [.state("Looking for dialog actions…")]
        case .ambiguity: message = [.instruction("Choose a label"), .state("Review the action before confirming")]
        case .candidatePresented, .confirmationArmed:
            let progress: [OverlayStatusFragment] = ready
                ? [.state("Review the action"), .instruction("Press and release \(confirm) to confirm")]
                : [.state("Preparing action preview…")]
            message = progress + [.instruction("Delete to choose again")]
        case .revalidating, .validated, .awaitingCommit: message = [.state("Checking the selected action…")]
        case .complete: message = [.state("Action completed")]
        case .cancelled: message = [.state("Cancelled")]
        case .failed(let failure):
            switch failure {
            case .noDialog: message = [.state("No supported dialog"), refresh]
            case .noSafeAction: message = [.state("No supported action"), refresh]
            case .semanticUnavailable: message = [.state("Accessibility unavailable"), .instruction("Open Settings or Recheck")]
            case .secureInput: message = [.state("Secure input"), .state("Dialog closed")]
            case .timedOut: message = [.state("Dialog expired"), refresh]
            case .stale: message = [.state("Dialog changed"), refresh]
            case .confirmationRejected: message = [.state("Action could not be confirmed"), refresh]
            }
        }
        var fragments: [OverlayStatusFragment] = [.state("Dialog")]
        fragments += message
        if !pointerEnabled { fragments.append(.state("Clicks off · Esc twice, then turn on in the menu")) }
        fragments.append(.instruction("Escape for Grid"))
        return fragments
    }

    /// The drawn status row. The review warning is always shown.
    public func visibleStatusText(showingHints: Bool) -> String {
        var fragments = statusFragments
        if let reviewWarning { fragments.append(.state(reviewWarning)) }
        return fragments.statusText(showingHints: showingHints)
    }
    public var reviewWarning: String? {
        candidates.contains { $0.sensitivity == .unclassified }
            ? "Action purpose is unclassified. Review the dialog before confirming." : nil
    }
    public var readinessAnnouncement: String? {
        guard ready, preview?.selected != nil else { return nil }
        let choices = candidates.map { $0.label + ($0.selected ? " selected" : "") }.joined(separator: ", ")
        let clicksOff = pointerEnabled ? "" : "Clicks off. Esc twice, then turn on in the menu. "
        return "Dialog action ready. Choices: \(choices). \(clicksOff)\(reviewWarning ?? "Review the action.") Press and release \(InOverlayActionBindings.displayName(forPhysicalKey: confirmationKey)) to confirm."
    }
}
