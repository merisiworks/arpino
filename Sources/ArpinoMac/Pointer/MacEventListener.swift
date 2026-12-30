import CoreGraphics
import Foundation
import os
import ArpinoCore

/// Waits for one event that Arpino is about to post.
protocol PointerEventListener: AnyObject {
    /// The event must carry this number.
    var number: Int64 { get }
    /// Waits until the event has come. False if that takes longer than this many nanoseconds.
    func hears(within nanoseconds: UInt64) -> Bool
}

/// Listens for one move of the pointer behind the event taps of all other programs.
///
/// Every posted event passes those taps, one after the other. A program can hold an event up there or take it, but
/// macOS keeps the order. So when the move gets here, no program can take it any more, and the app in front gets it
/// next. Each event that Arpino has posted before it has got here already, or another program has taken it.
///
/// This gets copies of such moves and nothing else, and it goes away with its owner. One thread makes it, waits for the
/// move and drops it.
final class MacEventListener: PointerEventListener {
    private static let lastNumber = OSAllocatedUnfairLock<Int64>(initialState: 0)
    private static let mode = CFRunLoopMode("works.merisi.arpino.listener" as CFString)

    let number: Int64
    private var hasCome = false
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let runLoop = CFRunLoopGetCurrent()

    /// Nil if macOS lets nobody listen.
    init?(for type: CGEventType) {
        number = Self.lastNumber.withLock { last in
            last = Self.number(after: last)
            return last
        }
        tap = CGEvent.tapCreate(
            tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(1) << type.rawValue, callback: arpinoMoveListenerCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        source = tap.flatMap { CFMachPortCreateRunLoopSource(nil, $0, 0) }
        guard let source else { return nil }
        CFRunLoopAddSource(runLoop, source, Self.mode)
    }

    deinit {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(runLoop, source, Self.mode) }
        CFMachPortInvalidate(tap)
    }

    /// After the last number comes the first one again. macOS keeps 16 bits with a sign, so an event would give back a
    /// larger number as another one, and nobody would ever hear it.
    static func number(after last: Int64) -> Int64 { last % Int64(Int16.max) + 1 }

    func hears(within nanoseconds: UInt64) -> Bool {
        let end = DispatchTime.now().uptimeNanoseconds + nanoseconds
        while !hasCome {
            let now = DispatchTime.now().uptimeNanoseconds
            // `.finished` says that macOS has closed the tap.
            guard now < end, CFRunLoopRunInMode(Self.mode, Double(end - now) / 1_000_000_000, true) != .finished
            else { return false }
        }
        return true
    }

    /// macOS brings an event, on the thread that waits.
    fileprivate func see(_ event: CGEvent) {
        if event.isFromArpino, event.getIntegerValueField(.mouseEventNumber) == number { hasCome = true }
    }
}

private func arpinoMoveListenerCallback(
    proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let userInfo { Unmanaged<MacEventListener>.fromOpaque(userInfo).takeUnretainedValue().see(event) }
    return Unmanaged.passUnretained(event)
}
