/// What a provider can say about a control right before the pointer acts on it.
///
/// What an app says about a control is true for a moment only. So nobody asks it in advance: the kernel asks right
/// before the pointer goes there and right before the button goes down, and no longer once the button is down.
public struct TargetChecks: Sendable {
    public enum Moment: Sendable {
        /// The pointer goes there next. It is enough that the control is still the same one at the same place.
        case beforeTheMove
        /// The pointer is there, and the button goes down next. So a click must reach the control. The way there can
        /// have changed that: a menu opens, a row shows its own buttons, or a video shows its bar.
        case beforeThePress
    }

    public enum Answer: Equatable, Sendable {
        case isThere
        /// The control has moved, changed or gone, or something covers it.
        case hasChanged
        /// The app gave no answer in time.
        case unknown
    }

    /// Asks the app about the control, and about the place where the pointer goes or where the button goes down. That
    /// can take a while, so it comes before everything that depends on time.
    public let look: @Sendable (Moment, DesktopPoint) -> Answer
    /// Whether the last look still holds. This reads only memory and the clock, so nothing slow lies between it and the
    /// event.
    public let isCurrent: @Sendable () -> Bool

    public init(
        look: @escaping @Sendable (Moment, DesktopPoint) -> Answer,
        isCurrent: @escaping @Sendable () -> Bool = { true }
    ) {
        self.look = look
        self.isCurrent = isCurrent
    }
}
