import ArpinoLinuxNative
import CArpinoLinux
import Foundation
import Glibc

struct Skipped: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

/// Tells whether anybody is at the machine: every input device that was there
/// at the start, open for reading only, and the state of the session. Once
/// somebody was, it says so for ever.
final class OwnerWatch {
    private var devices: [(reader: Int32, state: Int32, name: String)] = []
    private var known: Set<String>
    private let nodes: () throws -> [String]
    private let isSessionUsable: () -> Bool
    private var seen: Skipped?

    /// `nodes` names every input device that is there now, as "eventN".
    init(nodes: @escaping () throws -> [String], isSessionUsable: @escaping () -> Bool) throws {
        self.nodes = nodes
        self.isSessionUsable = isSessionUsable
        let present = try nodes()
        known = Set(present)
        for node in present {
            // First the one that hears of changes, then the one that is asked
            // what is down already: nothing fits in between.
            let reader = arpino_input_open("/dev/input/" + node)
            guard reader >= 0 else { throw Skipped("cannot watch \(node), so cannot tell whether you are here") }
            let state = arpino_input_open_state(reader)
            var info = ArpinoDeviceInfo()
            guard state >= 0, arpino_input_describe(state, &info) == 0 else {
                close(reader)
                if state >= 0 { close(state) }
                throw Skipped("cannot watch \(node), so cannot tell whether you are here")
            }
            devices.append((reader, state, withUnsafeBytes(of: info.name) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }))
        }
        guard !devices.isEmpty else { throw Skipped("there is no input device to watch") }
        try requireNothingHeld()
    }

    deinit { devices.forEach { close($0.reader); close($0.state) } }

    static func everyNode() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: "/dev/input").filter { $0.hasPrefix("event") }
    }

    /// The test's own mouse, which is not the owner's.
    func expect(_ node: String) { known.insert((node as NSString).lastPathComponent) }

    /// Throws at the first sign that the machine is in use, after waiting up to
    /// `milliseconds` for one.
    func requireAlone(waiting milliseconds: Int32 = 0) throws {
        try remember {
            // The session may have to be asked, which takes a while. So first that.
            guard isSessionUsable() else { throw Skipped("the session is locked, or its state is not known") }
            if let new = try nodes().first(where: { !known.contains($0) }) { throw Skipped("\(new) was plugged in") }
            try look(milliseconds)
        }
    }

    /// Only what every device there is has to say, without waiting for anything.
    func glance() throws { try remember { try look(0) } }

    private func remember(_ body: () throws -> Void) throws {
        if let seen { throw seen }
        do { try body() } catch {
            seen = error as? Skipped ?? Skipped("\(error)")
            throw error
        }
    }

    private func look(_ milliseconds: Int32) throws {
        // Never read, so what came once stays to be seen.
        var polled = devices.map { pollfd(fd: $0.reader, events: Int16(POLLIN), revents: 0) }
        if poll(&polled, nfds_t(polled.count), milliseconds) != 0 {
            throw Skipped((polled.firstIndex { $0.revents != 0 }.map { devices[$0].name } ?? "an input device") + " was used")
        }
        beforeAsking()
        try requireNothingHeld()
        // Asking took a moment. Nothing else is asked after this last look.
        if poll(&polled, nfds_t(polled.count), 0) != 0 { throw Skipped("an input device was used") }
    }
    /// For the check of this check: between the look and the questions.
    var beforeAsking: () -> Void = {}

    /// A key held since before the start makes no event.
    private func requireNothingHeld() throws {
        for device in devices {
            var keys = [UInt8](repeating: 0, count: Int(ARPINO_KEY_BYTES))
            guard arpino_input_held(device.state, &keys) == 0 else { throw Skipped("cannot tell what is held on \(device.name)") }
            guard keys.allSatisfy({ $0 == 0 }) else { throw Skipped("something is held down on \(device.name)") }
        }
    }
}

/// Opens a device by its node, and only if what was opened is the one with this
/// path. A node's number can pass to another device at any time.
func openVerified(_ node: String, path: String) -> Int32? {
    let descriptor = arpino_input_open(node)
    guard descriptor >= 0 else { return nil }
    var info = ArpinoDeviceInfo()
    guard arpino_input_describe(descriptor, &info) == 0,
          withUnsafeBytes(of: info.phys, { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }) == path
    else { close(descriptor); return nil }
    return descriptor
}
