import Foundation

@testable import ArpinoCore
@testable import ArpinoMac

// Everything around the providers of guided selection, as a test arranges it.

extension GuidedTargetProviding {
    func proposal(for query: GuidedTargetQuery) async -> GuidedTargetQueryOutcome {
        await withCheckedContinuation { continuation in
            propose(query) { continuation.resume(returning: $0) }
        }
    }
}

// MARK: The answers of a provider

extension GuidedTargetQueryOutcome {
    /// The one control that the provider proposes.
    var proposal: GuidedTargetProposal? {
        if case let .found(controls, _) = self, controls.count == 1 { controls[0] } else { nil }
    }

    /// The controls of a cell, if there are several.
    var choices: [GuidedTargetProposal]? {
        if case let .found(controls, _) = self, controls.count > 1 { controls } else { nil }
    }
}
