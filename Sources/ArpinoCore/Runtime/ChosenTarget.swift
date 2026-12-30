/// What the person has chosen in the grid or in Quick Mode, on its way into Free Mode or into a drag.
///
/// Somebody who types fast presses the next key before they can have seen the next mode. That key still means what they
/// have chosen. So before its button goes down, macOS and the app are asked about just that, as for a click.
final class ChosenTarget {
    let point: DesktopPoint
    let target: OutputTarget
    /// Since when the overlay has shown the next mode.
    var shownAt: UInt64?
    /// So long after that, a key can come from somebody who has not seen it.
    static let reactionTime: UInt64 = 300_000_000
    /// The mode of this window is over, so nobody else keeps an eye on it.
    private let windowSearch: WindowSearch?

    init(_ point: DesktopPoint, _ target: OutputTarget, keeping windowSearch: WindowSearch? = nil) {
        self.point = point
        self.target = target
        self.windowSearch = windowSearch
    }

    deinit {
        guard let windowSearch else { return }
        target.window?.cancel()
        windowSearch.work.cancel()
    }

    func wasSeen(at now: UInt64) -> Bool { shownAt.map { now >= $0.later(by: Self.reactionTime) } ?? false }

    /// Whether the pointer is still there. A hand that rests on the mouse can move it a little.
    func isUnder(_ pointer: DesktopPoint) -> Bool { point.distance(to: pointer) <= 4 }
}
