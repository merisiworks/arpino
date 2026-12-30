/// A control that a search found: what it is and where it is.
public struct TargetCandidate: Equatable, Sendable {
    public let token: TargetCandidateToken
    public let role: TargetControlRole
    public let frame: DesktopRect
    /// Where a click on it goes: a whole point in the frame.
    public let point: DesktopPoint
    /// Where its label ends, see `TargetControlRole.labelEnd`. Nil: the label lies on the point.
    public let labelEnd: Double?

    public init(
        token: TargetCandidateToken, role: TargetControlRole, frame: DesktopRect, point: DesktopPoint,
        labelEnd: Double? = nil
    ) {
        self.token = token
        self.role = role
        self.frame = frame
        self.point = point
        self.labelEnd = labelEnd
    }
}

/// Names one control of one search. Only the search of the platform knows which element of the app it is, and it
/// forgets that when the next search begins.
public struct TargetCandidateToken: Hashable, Sendable {
    public let requestGeneration: UInt64
    public let ordinal: UInt32

    public init(requestGeneration: UInt64, ordinal: UInt32) {
        self.requestGeneration = requestGeneration
        self.ordinal = ordinal
    }
}

/// The kinds of controls that Arpino finds. The platform translates its own kinds into these.
public enum TargetControlRole: String, Equatable, Hashable, Sendable {
    case button
    case checkBox
    case radioButton
    case link
    case popUpButton
    case menuButton
    case menuItem
    case disclosureTriangle
    /// A field or a larger area for text, or a field with a date or a list of choices.
    case textField
    /// A slider. Each place on it is another value.
    case slider
    /// The two arrows that change a number. In a browser, this is mostly the whole field with the number.
    case stepper
    /// A row, a picture, a text or another element that is mostly only content. So this kind is only for one that the
    /// app itself says can be selected or pressed.
    case selectableItem

    /// The right end of the label on a wide control. Nil if the label belongs on the point of the click.
    ///
    /// The person must still be able to read the name of the control. It mostly begins at the left edge or stands in
    /// the middle, so there is room at the right end. But on a slider, the person must see where the click goes.
    public func labelEnd(in frame: DesktopRect, clickAt point: DesktopPoint) -> Double? {
        // A link over two lines gets the click where its last line begins, and only that place is certain to be text.
        let clickIsHalfwayUp = abs(frame.y + frame.height / 2 - point.y) < 2
        guard self != .slider, frame.width >= max(72, 2 * frame.height), frame.height < 80, clickIsHalfwayUp
        else { return nil }
        return switch self {
        // The text fills such a link, so the label can only cover the last letters.
        case .link where frame.width <= 400 && frame.height < 30: frame.maxX
        // The title of a tab, which is a radio button, stands in the middle also if it is this wide.
        case let role where frame.width > 400 && role != .radioButton: frame.x + 300
        // The highlight of a chosen row ends about ten points before the row does, and the label lies in it.
        default: frame.maxX - min(12, frame.width / 12)
        }
    }
}
