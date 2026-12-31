import ArpinoLinuxLogic
import CArpinoLinux
import Foundation
import Glibc

/// An open device that can be taken away from any thread at any moment, once,
/// without waiting for whoever is reading or writing it. Used for the keyboards
/// Arpino reads and for the devices it makes.
final class LinuxRemovable: @unchecked Sendable {
    let descriptor: Int32
    /// For the removal alone, so it never touches a number that was closed.
    private let copy: Int32
    private let end: @Sendable (Int32) -> Int32
    /// Held for a moment only, never during a call that can take long.
    private let changed = NSCondition()
    private var state = State.there
    private enum State { case there, going, gone }

    /// Owns `descriptor` from here on. Nil, with it closed, when the kernel
    /// gives no second one.
    /// - Parameter end: the call that takes the device away; 0, or minus the error.
    init?(_ descriptor: Int32, end: @escaping @Sendable (Int32) -> Int32) {
        copy = arpino_duplicate(descriptor)
        self.descriptor = descriptor
        self.end = end
        guard copy >= 0 else { return nil }     // `deinit` closes the other
    }

    /// Nobody can be using it any more.
    deinit {
        remove()
        close(descriptor)
        close(copy)
    }

    /// Nothing may be done with it any more, though it may still be there.
    var isRemoved: Bool { changed.withLock { state != .there } }
    var isGone: Bool { changed.withLock { state == .gone } }

    /// When this returns the device is gone, whoever took it away.
    func remove() {
        let isFirst = changed.withLock { () -> Bool in
            while state == .going { changed.wait() }
            defer { if state == .there { state = .going } }
            return state == .there
        }
        guard isFirst else { return }
        let error = end(copy)
        if error != 0, error != -ENODEV {
            // It could not be taken away, so it is closed: both numbers now lead
            // nowhere, and the kernel cleans up behind the last one.
            _ = arpino_disconnect(descriptor)
            _ = arpino_disconnect(copy)
        }
        changed.withLock { state = .gone; changed.broadcast() }
    }
}

/// A device Arpino makes (uinput). The kernel removes it, with every key and
/// button up, when the process ends for any reason. A removed one is never
/// used again; `restore` makes a new one.
public final class LinuxOwnDevice: @unchecked Sendable {
    /// Called for each new device before anything can be sent through it. The
    /// self-test takes the device here. False: do not use it.
    public typealias Prepare = @Sendable (_ node: String) -> Bool

    private let make: () -> Int32
    private let prepare: Prepare?
    /// Held for a moment only, never during a system call.
    private let lock = NSLock()
    private var device: LinuxRemovable?
    /// For the self-test: runs right before each write, as a slow one would.
    private var beforeWrite: (@Sendable () -> Void)?

    init(_ what: String, prepare: Prepare?, deferCreation: Bool, make: @escaping () -> Int32) throws {
        (self.make, self.prepare) = (make, prepare)
        guard !deferCreation else { return }
        let error = create()
        guard error == 0 else { throw LinuxError("Creating \(what)", code: error) }
    }

    private func create() -> Int32 {
        let made = make()
        guard made >= 0 else { return -made }
        guard let new = LinuxRemovable(made, end: { arpino_uinput_destroy($0) }) else { return EMFILE }
        if let prepare {
            guard let node = Self.node(made), prepare(node) else { return EACCES }
        }
        lock.withLock { device = new }
        return 0
    }

    /// The device of this moment. A run adds it to its rescue.
    var current: LinuxRemovable? { lock.withLock { device } }
    func setBeforeWrite(_ action: (@Sendable () -> Void)?) { lock.withLock { beforeWrite = action } }

    /// One frame: the events and the synchronisation event that ends it.
    func write(_ events: [LinuxPointerEvent]) -> Bool {
        let (device, hook) = lock.withLock { (self.device, beforeWrite) }
        hook?()
        guard let device, !device.isRemoved else { return false }
        var raw = events.map { ArpinoInputEvent(type: $0.type, code: $0.code, value: $0.value, ns: 0) }
        raw.append(ArpinoInputEvent(type: EventType.synchronize, code: 0, value: 0, ns: 0))
        return arpino_uinput_write(device.descriptor, raw, Int32(raw.count)) == 0
    }

    /// Any thread. When it returns the device of this moment is gone.
    func remove() { current?.remove() }

    var isRemoved: Bool { current?.isRemoved ?? true }

    /// Makes a new device if the last one was removed.
    func restore() -> Bool { !isRemoved || create() == 0 }

    /// "/dev/input/eventN", for the self-test.
    var node: String? { current.flatMap { Self.node($0.descriptor) } }

    private static func node(_ descriptor: Int32) -> String? {
        var path = [CChar](repeating: 0, count: 64)
        guard arpino_uinput_node(descriptor, &path, path.count) == 0 else { return nil }
        return String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Arpino's own keyboard, for keys that must pass while a session is open.
/// Sending is for the input thread.
public final class LinuxKeyboardOutput: @unchecked Sendable {
    let device: LinuxOwnDevice

    public init(
        physicalPath: String = LinuxDeviceClassifier.ownPathPrefix + "/keyboard",
        prepare: LinuxOwnDevice.Prepare? = nil, deferCreation: Bool = false
    ) throws {
        let codes = LinuxKeyTable.resendable
        device = try LinuxOwnDevice("the Arpino keyboard", prepare: prepare, deferCreation: deferCreation) {
            arpino_uinput_keyboard("Arpino keyboard", physicalPath, codes, Int32(codes.count))
        }
    }

    public var node: String? { device.node }
    /// For the self-test: runs before each send, as a send that hangs would.
    public func setBeforeSend(_ action: (@Sendable () -> Void)?) { device.setBeforeWrite(action) }

    /// Each edge is a frame of its own, as from a real keyboard.
    func send(_ key: LinuxKeyEmission, plannedIn epoch: UInt64, through gate: LinuxOutputGate) -> LinuxSubmission {
        let current = device.current
        return gate.submit(key, plannedIn: epoch, removing: { current?.remove() }) {
            device.write([LinuxPointerEvent(EventType.key, key.code, key.isDown ? 1 : 0)])
        }
    }
}
