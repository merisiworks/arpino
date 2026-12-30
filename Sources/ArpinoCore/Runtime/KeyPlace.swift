import Foundation

/// Where a key acts: where the pointer was when the key went down or came up.
///
/// But a key before it can still send the pointer somewhere. Then this key means the end of that way, wherever the hand
/// has moved the mouse since.
struct KeyPlace {
    /// Nil if macOS did not say where the pointer was.
    fileprivate(set) var point: DesktopPoint?
    /// macOS had the move already that is on its way. So the key means the place where the pointer was, and not the end
    /// of that move. Nobody needs to know that about a drag, because a hand that moves the mouse ends it.
    fileprivate(set) var isAfterTheMove = false

    mutating func pointerArrived(at end: DesktopPoint) {
        if isAfterTheMove { isAfterTheMove = false } else { point = end }
    }

    /// The same key, but it also acts if macOS did not say where the pointer was.
    func orElse(_ other: DesktopPoint?) -> Self { Self(point: point ?? other, isAfterTheMove: isAfterTheMove) }
}

extension AppRuntime {
    /// Whether what this key does can depend on where the pointer is. Every key of an open mode can have to wait, and a
    /// mode that opens before its turn can need the place. macOS is asked for that without the lock. Escape waits for
    /// nothing.
    func needsPointerLocked(_ event: KeyEvent) -> Bool {
        if event.phase == .down, keyMap?.mode(for: .press(event.chord)) != nil { return true }
        guard openMode != nil, event.physicalKey != GridKeys.cancel else { return false }
        return !event.isRepeat || openSession?.freeMode?.motion != nil
    }

    /// How far the moves of Arpino are, before macOS is asked where the pointer is.
    struct MovesSoFar {
        fileprivate let arrivals: UInt64
        /// The next one, if macOS has it already.
        fileprivate let next: OutputPermit.Move?
    }

    var movesSoFarLocked: MovesSoFar {
        MovesSoFar(arrivals: arrivals.count, next: openSession?.pendingEffect?.permit.move)
    }

    func placeLocked(_ seen: DesktopPoint?, after moves: MovesSoFar) -> KeyPlace {
        let nothingHasArrived = arrivals.count == moves.arrivals
        // For a moment, macOS still names the place where the move began. Nobody means that place any more.
        if let move = moves.next, seen != move.start {
            return KeyPlace(point: seen, isAfterTheMove: nothingHasArrived)
        }
        return KeyPlace(point: nothingHasArrived ? seen : arrivals.place)
    }

    /// Arpino has moved the pointer there for a key.
    func pointerArrivedLocked(at end: DesktopPoint) {
        arrivals = (arrivals.count + 1, end)
        waiting.pointerArrived(at: end)
    }
}
