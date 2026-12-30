/// One display, as macOS describes it.
public struct DisplayDescriptor: Equatable, Sendable {
    public let id: UInt32
    /// Where the display is on the desktop.
    public let frame: DesktopRect
    /// The same place in the coordinates of AppKit, where y grows upward.
    public let screenFrame: DesktopRect
    /// The number of pixels for each point.
    public let scaleFactor: Double
    /// Displays that show the same picture have the same number.
    public let mirrorGroupID: UInt64?
    /// What the camera housing of a MacBook hides, in the middle of the upper edge. Nil without one.
    public let cameraHousing: DesktopRect?

    public init(
        id: UInt32, frame: DesktopRect, screenFrame: DesktopRect? = nil, scaleFactor: Double = 1,
        mirrorGroupID: UInt64? = nil, cameraHousing: DesktopRect? = nil
    ) {
        self.id = id
        self.frame = frame
        self.screenFrame = screenFrame ?? frame
        self.scaleFactor = scaleFactor
        self.mirrorGroupID = mirrorGroupID
        self.cameraHousing = cameraHousing
    }

    /// False if the description makes no sense, or if there is no room for a grid.
    public var isValid: Bool {
        frame.hasRoomForGrid && screenFrame.isFiniteAndPositive && scaleFactor.isFinite && scaleFactor > 0
    }
}

public enum DisplayCycleDirection: Equatable, Sendable {
    case next
    case previous
}

/// All displays at one moment.
public struct DisplaySnapshot: Equatable, Sendable {
    /// Grows whenever a display changes.
    public let generation: UInt64
    /// From left to right. Displays that show the same picture count as one.
    public let displays: [DisplayDescriptor]
    /// The display with the menu bar. Nil only if there is no display.
    let mainDisplay: DisplayDescriptor?

    /// Without a main display, the first one from the left takes its place.
    public init(generation: UInt64, displays: [DisplayDescriptor], mainDisplayID: UInt32? = nil) {
        self.generation = generation
        var pictures = Set<UInt64>()
        let separate = displays
            .sorted { ($0.frame.x, $0.frame.y, $0.id) < ($1.frame.x, $1.frame.y, $1.id) }
            .filter { $0.mirrorGroupID.map { pictures.insert($0).inserted } ?? true }
        self.displays = separate
        let main = displays.first { $0.id == mainDisplayID }
        mainDisplay = separate.first { $0.id == main?.id }
            ?? main?.mirrorGroupID.flatMap { picture in separate.first { $0.mirrorGroupID == picture } }
            ?? separate.first
    }

    /// The display at a point. Where there is none, or if nobody knows the point, it is the main display.
    public func display(at point: DesktopPoint?) -> DisplayDescriptor? {
        point.flatMap { point in displays.first { $0.frame.contains(point) } } ?? mainDisplay
    }

    /// The next display to the right or to the left. After the last one comes the first. Nil if there is no other one.
    func display(after display: DisplayDescriptor, _ direction: DisplayCycleDirection) -> DisplayDescriptor? {
        guard displays.count > 1, let index = displays.firstIndex(of: display) else { return nil }
        return displays[(index + (direction == .next ? 1 : displays.count - 1)) % displays.count]
    }
}
