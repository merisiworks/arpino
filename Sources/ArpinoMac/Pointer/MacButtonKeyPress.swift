import ArpinoCore

/// A press of a mouse-button key of Free Mode, and the number of its click.
///
/// macOS counts the clicks of a mouse, but not those that an app posts. Apps tell a double-click from two clicks only
/// by this number, so Arpino counts as macOS does.
struct MacButtonKeyPress: Equatable {
    /// 1 for a click, 2 for the second press of a double-click, and so on.
    let number: Int64
    private let button: PointerButton
    /// Where the first of these clicks was.
    private let place: DesktopPoint
    private let session: SessionToken
    private let time: UInt64
    private let interval: UInt64

    /// `interval` is the double-click time that the person has set in System Settings. Both times are in nanoseconds.
    /// `last` is the click before this press, if no other event of Arpino came in between. A click with the mouse
    /// closes Free Mode, so only a click of the same session counts.
    init(
        _ button: PointerButton, at location: DesktopPoint, in session: SessionToken, time: UInt64, interval: UInt64,
        after last: Self?
    ) {
        self.button = button
        self.session = session
        self.time = time
        self.interval = interval
        if let last, last.session == session, last.button == button, last.isNearEnough(location),
           last.isSoonEnough(time) {
            number = last.number + 1
            place = last.place
        } else {
            number = 1
            place = location
        }
    }

    /// The number for the release. If the pointer has moved, or if the key was held for longer than a click, the
    /// release ends no click, and it has 0.
    func numberOfRelease(at time: UInt64, hasMoved: Bool) -> Int64 {
        !hasMoved && isSoonEnough(time) ? number : 0
    }

    private func isSoonEnough(_ later: UInt64) -> Bool { later >= time && later - time <= interval }

    /// A trackball can still roll between two taps. macOS lets the clicks of a mouse be this far from the first one
    /// (measured on macOS 27.3): 2 points to the side, and 1 point up or down.
    private func isNearEnough(_ location: DesktopPoint) -> Bool {
        abs(location.x - place.x) <= 2 && abs(location.y - place.y) <= 1
    }
}
