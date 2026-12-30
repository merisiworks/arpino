import ArpinoCore

/// What the output may post. `MacPointerEffectOutput` asks once, when it accepts a request. The request cannot change
/// after that.
enum MacPointerOutputPolicy {
    static func permits(_ request: PointerEffectRequest) -> Bool {
        guard request.plan.isValid else { return false }
        return switch request.plan {
        case .click: isClickOfFreeMode(request)
        case .moveOnly, .moveAndClick, .scrollOnly, .lineScrollOnly: true
        }
    }

    /// Free Mode ends with a click where the pointer is already. It is the only click without a move.
    private static func isClickOfFreeMode(_ request: PointerEffectRequest) -> Bool {
        request.plan.button == .primary && request.session.mode == .free && request.completionPolicy == .endSession
    }
}
