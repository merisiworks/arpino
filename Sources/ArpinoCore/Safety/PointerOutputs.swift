/// Where the kernel posts pointer events. Nothing else posts any.
///
/// The kernel posts one step at a time. Between two steps it checks its session again and records which buttons it owes
/// a release.
public protocol PointerEffectOutput: AnyObject, Sendable {
    var isAvailable: Bool { get }
    func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult
    /// Posts one step of the request that began last.
    ///
    /// The last check has two parts. `submissionProbe` holds live reads that can block, and gets the place of the
    /// event. The output runs it first, right after its own question to macOS for the permission to post.
    /// `submissionIsCurrent` and the output's own checks read only memory and clocks, and follow it. So nothing that
    /// can block lies between the last check and the event. The output asks each of them at most once and does not keep
    /// them.
    ///
    /// The output calls `didSubmit` as soon as macOS has the event, before it waits until the event has arrived. The
    /// kernel then knows at once that a button may be down. For a move, `start` is where the pointer was before it.
    ///
    /// It answers `.posted` when the next step may follow. The press of a click carries its own place, and macOS keeps
    /// the order. So that press may follow a move that nobody has seen yet, unless `placeIsChecked`.
    func post(
        _ primitive: PointerEffectPrimitive,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable (_ start: DesktopPoint?) -> Void) -> PointerPrimitiveOutputResult
    /// Releases a button where the pointer is, if this request still holds it. Late work of an older request can
    /// therefore never release a button that a newer one holds. While another release of the button is on its way, this
    /// posts nothing and answers `.failedBeforePosting` at once.
    func releaseForRecovery(
        _ button: PointerButton, expectedOwner: PointerEffectRequest) -> PointerPrimitiveOutputResult
    /// This effect is over. A later one is not affected.
    func finish(effectID: String)

    /// Posts one step of a drag. The output knows which drag holds the button, and posts for no other. If a down may
    /// have reached macOS, it remembers that a release is owed, whatever happens later.
    ///
    /// The checks run in the order of `post`, and then `holdIsCurrent`. That one says whether the keys that the step
    /// depends on are still held. It is the one check whose answer can turn from no to yes, because a key-up can turn a
    /// press into a click. So the output judges its own checks again after it. If the keys alone refuse a press or a
    /// move, the output posts nothing, keeps its record as it was before the step and answers `.withheld`, and the next
    /// step goes on from there. Every other refusal is `.failedBeforePosting`, and the kernel then releases the button.
    /// Only the output can tell the two apart.
    ///
    /// `start` is where the step begins. A down goes there, or at nil where the pointer is. A move counts its distance
    /// from there, or at nil from the last event of the drag. An up has none.
    func postDrag(
        _ primitive: PointerDragPrimitive, owner: PointerDragOwner, from start: DesktopPoint?,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        holdIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult
    /// Releases the button of this drag where the pointer is, or where a move is still taking it, as
    /// `releaseForRecovery` does for a click. It needs no check, because a release is always owed. It must not wait for
    /// a step whose live reads are still running.
    func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult
}

public enum PointerEffectPreparationResult: Equatable, Sendable {
    case ready
    /// The request was made for other settings, displays or permissions.
    case stale
    case unavailable
}

/// What became of one step.
public enum PointerPrimitiveOutputResult: Equatable, Sendable {
    case posted
    case failedBeforePosting
    /// macOS got the event, but the step may not have done its work: a released button may still be down, the pointer
    /// may not have moved, or recovery has begun to end the drag meanwhile.
    case postedButUnconfirmed
    /// The held keys alone refused this press or this move of a drag. Nothing was posted, and the button is as it was.
    /// See `PointerEffectOutput.postDrag`.
    case withheld
}

/// The output of a kernel that posts nothing.
public final class UnavailablePointerEffectOutput: PointerEffectOutput, Sendable {
    public init() {}

    public var isAvailable: Bool { false }
    public func begin(_ request: PointerEffectRequest) -> PointerEffectPreparationResult { .unavailable }
    public func post(
        _ primitive: PointerEffectPrimitive,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable (_ start: DesktopPoint?) -> Void) -> PointerPrimitiveOutputResult {
        .failedBeforePosting
    }
    public func releaseForRecovery(
        _ button: PointerButton,
        expectedOwner: PointerEffectRequest) -> PointerPrimitiveOutputResult { .failedBeforePosting }
    public func finish(effectID: String) {}
    public func postDrag(
        _ primitive: PointerDragPrimitive, owner: PointerDragOwner, from start: DesktopPoint?,
        submissionProbe: @escaping @Sendable (DesktopPoint) -> Bool,
        submissionIsCurrent: @escaping @Sendable () -> Bool,
        holdIsCurrent: @escaping @Sendable () -> Bool,
        didSubmit: @escaping @Sendable () -> Void) -> PointerPrimitiveOutputResult { .failedBeforePosting }
    public func releaseDragForRecovery(owner: PointerDragOwner) -> PointerPrimitiveOutputResult { .failedBeforePosting }
}
