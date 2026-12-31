/// Closed pages for the optional short guided-introduction entry surface.
public enum OnboardingEntryPage: Equatable, Sendable {
    case hidden
    case offer
    case activationCancellationReference
}

/// In-memory entry state. Construction always begins hidden; a future owner
/// may supply its one preference value without restoring a visible surface.
public struct OnboardingEntryState: Equatable, Sendable {
    public let automaticOffersSuppressed: Bool
    public let page: OnboardingEntryPage

    public init(automaticOffersSuppressed: Bool) {
        self.init(automaticOffersSuppressed: automaticOffersSuppressed, page: .hidden)
    }

    fileprivate init(automaticOffersSuppressed: Bool, page: OnboardingEntryPage) {
        self.automaticOffersSuppressed = automaticOffersSuppressed
        self.page = page
    }
}

public enum OnboardingEntryAction: Equatable, Sendable {
    case offerAutomatically
    case openFromSettings
    case startIntroduction
    case skip
    case dismissReference
    case close
}

/// A future runtime may interpret this request only after its own admission
/// and lifecycle checks. The request itself neither starts nor completes
/// Practice.
public enum OnboardingEntryRequest: Equatable, Sendable {
    case shortGuidedIntroductionFromBeginning
}

public struct OnboardingEntryTransition: Equatable, Sendable {
    public let state: OnboardingEntryState
    public let request: OnboardingEntryRequest?

    public init(state: OnboardingEntryState, request: OnboardingEntryRequest?) {
        self.state = state
        self.request = request
    }
}

/// Reduces entry-surface choices without IO, timers, callbacks, or runtime
/// authority. Suppression is monotonic in every transition.
public func reduce(
    _ state: OnboardingEntryState,
    _ action: OnboardingEntryAction
) -> OnboardingEntryTransition {
    switch action {
    case .offerAutomatically:
        guard state.page == .hidden, !state.automaticOffersSuppressed else {
            return OnboardingEntryTransition(state: state, request: nil)
        }
        return OnboardingEntryTransition(
            state: OnboardingEntryState(automaticOffersSuppressed: false, page: .offer),
            request: nil
        )

    case .openFromSettings:
        return OnboardingEntryTransition(
            state: OnboardingEntryState(
                automaticOffersSuppressed: state.automaticOffersSuppressed,
                page: .offer
            ),
            request: nil
        )

    case .startIntroduction:
        guard state.page == .offer else {
            return OnboardingEntryTransition(state: state, request: nil)
        }
        return OnboardingEntryTransition(
            state: OnboardingEntryState(automaticOffersSuppressed: true, page: .hidden),
            request: .shortGuidedIntroductionFromBeginning
        )

    case .skip:
        guard state.page == .offer else {
            return OnboardingEntryTransition(state: state, request: nil)
        }
        return OnboardingEntryTransition(
            state: OnboardingEntryState(
                automaticOffersSuppressed: true,
                page: .activationCancellationReference
            ),
            request: nil
        )

    case .dismissReference:
        guard state.page == .activationCancellationReference else {
            return OnboardingEntryTransition(state: state, request: nil)
        }
        return OnboardingEntryTransition(
            state: OnboardingEntryState(
                automaticOffersSuppressed: state.automaticOffersSuppressed,
                page: .hidden
            ),
            request: nil
        )

    case .close:
        guard state.page != .hidden else {
            return OnboardingEntryTransition(state: state, request: nil)
        }
        return OnboardingEntryTransition(
            state: OnboardingEntryState(automaticOffersSuppressed: true, page: .hidden),
            request: nil
        )
    }
}
