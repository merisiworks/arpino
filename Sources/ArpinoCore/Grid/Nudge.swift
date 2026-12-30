import Foundation

// A nudge: the arrow keys move the chosen spot in small steps.

public struct NudgeSettings: Equatable, Sendable {
    /// The length of one step, in points. macOS moves the pointer only by whole points.
    public internal(set) var step: Int
    /// W, A, S and D nudge as well while the confirm key or a click key is held.
    var lettersAreOn: Bool
    /// The confirm key or a click key must stay down for so long before these letters nudge.
    var holdMilliseconds: Int

    var holdNanoseconds: UInt64 { UInt64(holdMilliseconds) * 1_000_000 }

    func points(in steps: Int) -> Double { Double(step * steps) }
}

/// One step of an arrow key that moves the pointer.
struct ArrowStep: Equatable {
    let direction: Direction
    let points: Double
}

extension DesktopRect {
    /// Where these steps lead, one after the other. Each of them stops at the edge.
    func point(after steps: [ArrowStep], from start: DesktopPoint) -> DesktopPoint {
        steps.reduce(start) { point($1.direction, of: $0, by: $1.points) }
    }
}

/// A nudge as the overlay shows it.
public struct NudgePresentation: Equatable, Sendable {
    /// Another one for each nudge. VoiceOver explains each nudge once.
    public let entryID: UUID
    /// How far the spot lies from the place where the nudge has begun, in points. To the left and up, the numbers are
    /// negative.
    let right: Double, down: Double
}
