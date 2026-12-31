import ArpinoWindowsLogic
import Foundation

/// One event read from a keyboard. `value` is the kernel's: 1 down, 0 up,
/// 2 auto-repeat.
public struct LinuxKeyEvent: Equatable, Sendable {
    public var device: LinuxDeviceID
    public var code: UInt16
    public var value: Int32
    public var timeNanoseconds: UInt64

    public init(device: LinuxDeviceID, code: UInt16, value: Int32, timeNanoseconds: UInt64) {
        self.device = device
        self.code = code
        self.value = value
        self.timeNanoseconds = timeNanoseconds
    }
}

/// All that waited on one keyboard, oldest first, and how the reading ended.
public struct LinuxKeyRead: Sendable {
    public enum End: Sendable {
        case complete
        /// The kernel dropped events of this keyboard (SYN_DROPPED).
        case eventsLost
        /// The keyboard was unplugged or cannot be read.
        case gone
    }
    public var events: [LinuxKeyEvent]
    public var end: End

    public init(events: [LinuxKeyEvent], end: End = .complete) {
        self.events = events
        self.end = end
    }
}

/// Something on a device that is no keyboard, seen while a tap may be in
/// progress. A key on it, whichever it is, counts as the wheel does.
public struct LinuxPointerSighting: Sendable {
    public var time: UInt64
    /// Nil when the kernel dropped events. All of those happened by `time`.
    public var kind: WindowsPointerObservation.Kind?

    public init(time: UInt64, kind: WindowsPointerObservation.Kind?) {
        self.time = time
        self.kind = kind
    }
}

/// What was read from all devices and is not decided on yet, in the order it
/// happened. Each device has a queue of its own in the kernel, so this is
/// where "a click between the press and the release" is put back in order.
/// Input thread only.
public final class LinuxEventQueue {
    public enum Item: Sendable {
        case key(LinuxKeyEvent)
        case pointer(WindowsPointerObservation.Kind)
    }

    private let readKeys: (LinuxDeviceID) -> LinuxKeyRead
    private let readPointers: () -> [LinuxPointerSighting]?
    private var waiting: [(time: UInt64, item: Item)] = []
    /// The first keyboard whose events cannot be trusted any more.
    public private(set) var loss: (device: LinuxDeviceID, end: LinuxKeyRead.End)?

    /// - Parameter readPointers: nil when a mouse could not be read.
    public init(
        readKeys: @escaping (LinuxDeviceID) -> LinuxKeyRead,
        readPointers: @escaping () -> [LinuxPointerSighting]?
    ) {
        self.readKeys = readKeys
        self.readPointers = readPointers
        waiting.reserveCapacity(256)
    }

    public var isEmpty: Bool { waiting.isEmpty }
    /// When the oldest of what waits happened.
    public var oldest: UInt64? { waiting.first?.time }

    /// Reads one keyboard. True when nothing of it waits, here or in the kernel.
    @discardableResult
    public func drain(_ device: LinuxDeviceID) -> Bool {
        let read = readKeys(device)
        for event in read.events { add(event.timeNanoseconds, .key(event)) }
        if read.end != .complete, loss == nil { loss = (device, read.end) }
        return loss == nil && !waiting.contains {
            if case .key(let event) = $0.item { event.device == device } else { false }
        }
    }

    /// Called only after a quiet preflight, a successful grab and a clean
    /// desktop view. Keep the events in time order for the ordinary read.
    /// A repeat, or a press on a different keyboard, proves nothing here.
    public func ownsPresses(_ codes: Set<UInt16>, on device: LinuxDeviceID) -> Bool {
        drain(device)
        guard loss == nil else { return false }
        var missing = codes
        for item in waiting {
            if case .key(let event) = item.item, event.device == device, event.value == 1 {
                missing.remove(event.code)
            }
        }
        return missing.isEmpty
    }

    /// Reads the mice, and keeps what happened from `start` on. Returns the
    /// last moment of which something may be missing: 0 if nothing is, and the
    /// far future if a mouse could not be read.
    public func readPointers(since start: UInt64 = 0) -> UInt64 {
        guard let sightings = readPointers() else { return .max }
        var missing: UInt64 = 0
        for sighting in sightings {
            guard let kind = sighting.kind else { missing = max(missing, sighting.time); continue }
            if sighting.time >= start { add(sighting.time, .pointer(kind)) }
        }
        return missing
    }

    /// Events of one moment keep the order they were read in.
    private func add(_ time: UInt64, _ item: Item) {
        let index = waiting.lastIndex { $0.time <= time }.map { $0 + 1 } ?? 0
        waiting.insert((time, item), at: index)
    }

    /// The oldest from before `horizon`, which is then gone from memory here.
    /// What is younger waits until every device has been read again, since an
    /// older event may still be waiting on another one.
    public func next(before horizon: UInt64) -> (time: UInt64, item: Item)? {
        guard let first = waiting.first, first.time < horizon else { return nil }
        for index in waiting.indices.dropFirst() { waiting[index - 1] = waiting[index] }
        waiting[waiting.count - 1].item = .pointer(.scroll)
        waiting.removeLast()
        return first
    }

    /// Something that happened on a mouse waits.
    public var hasPointers: Bool { waiting.contains { if case .pointer = $0.item { true } else { false } } }

    /// What the mice did is known in another way now.
    public func forgetPointers() {
        waiting.removeAll { if case .pointer = $0.item { true } else { false } }
    }

    /// What was typed stays in memory no longer than it is needed.
    public func forget() {
        for index in waiting.indices { waiting[index].item = .pointer(.scroll) }
        waiting.removeAll(keepingCapacity: true)
    }
}
