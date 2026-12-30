/// A part of the grid. The whole grid goes from 0 to 1 in both directions, and y grows downward.
public struct NormalizedGridRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public static let full = NormalizedGridRect(x: 0, y: 0, width: 1, height: 1)

    public var center: NormalizedGridPoint { NormalizedGridPoint(x: x + width / 2, y: y + height / 2) }
}

public struct NormalizedGridPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}
