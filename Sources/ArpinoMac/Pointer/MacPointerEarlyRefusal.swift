/// Where a planned step was refused, so that its event was not posted. The step log says it, and so does a test whose
/// step fails. It names no place, no key and no app.
struct MacPointerEarlyRefusal: Equatable, Sendable, CustomStringConvertible {
    enum Stage: String, Sendable {
        /// Something else is on its way, or the drag is not ready for this step.
        case reservation
        /// The permission, the displays, the owner, the plan or the place does not fit.
        case authority
        /// There is no event for this step.
        case construction
        /// macOS does not permit the event, or one of the last checks refused it.
        case finalCheck
    }
    /// As the step log calls it: "down", "drag move".
    let step: String
    let stage: Stage
    var description: String { "\(step) refused before posting at \(stage.rawValue)" }
}
