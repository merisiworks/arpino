import Foundation

/// One accepted configuration generation. Native scan budgets travel with
/// the reducer policy rather than being sampled again during discovery.
public struct RuntimeModalConfiguration: Equatable, Sendable {
    public let generation: UInt64
    public let policy: ModalInteractionPolicy
    public let perMessageTimeoutMilliseconds, totalScanBudgetMilliseconds: Int
    public let maximumVisitedElements, maximumDepth, maximumChildrenPerElement: Int
    public let maximumCandidates, maximumLabelGraphemes: Int

    public init?(generation: UInt64, confirmationKey: String = "Space",
                 alphabet: QuickModeAlphabet = .macOSDefault,
                 allowsExperimentalConsent: Bool = false,
                 perMessageTimeoutMilliseconds: Int = 250,
                 totalScanBudgetMilliseconds: Int = 1_500,
                 maximumVisitedElements: Int = 500, maximumDepth: Int = 40,
                 maximumChildrenPerElement: Int = 100, maximumCandidates: Int = 16,
                 maximumLabelGraphemes: Int = 160) {
        guard (50...1_000).contains(perMessageTimeoutMilliseconds),
              (max(100, perMessageTimeoutMilliseconds)...3_000).contains(totalScanBudgetMilliseconds),
              (10...5_000).contains(maximumVisitedElements), (1...100).contains(maximumDepth),
              (1...1_000).contains(maximumChildrenPerElement), (1...16).contains(maximumCandidates),
              (1...500).contains(maximumLabelGraphemes),
              let policy = ModalInteractionPolicy(requestLifetime: 15_000_000_000,
                  revalidationLifetime: 1_000_000_000, actionLifetime: 100_000_000,
                  alphabet: alphabet, confirmationKey: confirmationKey,
                  allowsExperimentalConsent: allowsExperimentalConsent)
        else { return nil }
        self.generation = generation; self.policy = policy
        self.perMessageTimeoutMilliseconds = perMessageTimeoutMilliseconds
        self.totalScanBudgetMilliseconds = totalScanBudgetMilliseconds
        self.maximumVisitedElements = maximumVisitedElements; self.maximumDepth = maximumDepth
        self.maximumChildrenPerElement = maximumChildrenPerElement; self.maximumCandidates = maximumCandidates
        self.maximumLabelGraphemes = maximumLabelGraphemes
    }
}

public extension NormalizedConfiguration {
    /// Dialog labels come from this configuration's validated grid matrix.
    /// An invalid matrix refuses the whole configuration at compilation.
    func modalRuntimeConfiguration(generation: UInt64) -> RuntimeModalConfiguration? {
        struct Modal: Decodable {
            let genericConsentExperimental, showAllOnAmbiguity: Bool
            let confirmKey: String
            let perMessageTimeoutMilliseconds, totalScanBudgetMilliseconds: Int
            let maximumVisitedElements, maximumDepth, maximumChildrenPerElement: Int
            let maximumCandidates, maximumLabelGraphemes: Int
        }
        struct Behavior: Decodable { let modalOneShot: Bool }
        struct Root: Decodable { let modalSnap: Modal; let behavior: Behavior }
        guard let root = try? JSONDecoder().decode(Root.self, from: canonicalJSON()),
              root.behavior.modalOneShot, root.modalSnap.showAllOnAmbiguity else { return nil }
        let modal = root.modalSnap
        guard case .success(let matrix) = gridKeyMatrix() else { return nil }
        return RuntimeModalConfiguration(generation: generation, confirmationKey: modal.confirmKey,
            alphabet: matrix.hintAlphabet,
            allowsExperimentalConsent: modal.genericConsentExperimental,
            perMessageTimeoutMilliseconds: modal.perMessageTimeoutMilliseconds,
            totalScanBudgetMilliseconds: modal.totalScanBudgetMilliseconds,
            maximumVisitedElements: modal.maximumVisitedElements, maximumDepth: modal.maximumDepth,
            maximumChildrenPerElement: modal.maximumChildrenPerElement,
            maximumCandidates: modal.maximumCandidates, maximumLabelGraphemes: modal.maximumLabelGraphemes)
    }
}
