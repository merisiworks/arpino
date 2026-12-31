import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc

/// Which devices exist for Arpino, and what their key codes mean. The app
/// uses `.system`. The self-test puts only its own fake keyboards here, so it
/// can never touch a real one.
public struct LinuxInputSeam: Sendable {
    /// Asked before a node is opened, with what sysfs says about the device.
    /// False leaves it closed.
    public var mayOpen: @Sendable (_ physicalPath: String) -> Bool
    /// What to treat a device as, or nil to close it again.
    public var describe: @Sendable (LinuxDeviceDescription) -> LinuxDeviceDescription?
    public var keyCode: @Sendable (_ raw: UInt16) -> UInt16
    /// Whether the desktop has opened the devices that Arpino made. Asked by
    /// every start, on the UI thread, so it waits for a moment only.
    public var isOpenedByDesktop: @Sendable (_ nodes: [String]) -> Bool = { compositorHasOpened($0, within: 0.2) }
    /// Takes an open device away from this process: 0, or minus the error.
    public var revoke: @Sendable (_ descriptor: Int32) -> Int32 = { arpino_input_revoke($0) }

    public init(
        mayOpen: @escaping @Sendable (String) -> Bool,
        describe: @escaping @Sendable (LinuxDeviceDescription) -> LinuxDeviceDescription?,
        keyCode: @escaping @Sendable (UInt16) -> UInt16
    ) {
        self.mayOpen = mayOpen
        self.describe = describe
        self.keyCode = keyCode
    }

    /// Everything but what Arpino made itself.
    public static let system = LinuxInputSeam(
        mayOpen: { !$0.hasPrefix(LinuxDeviceClassifier.ownPathPrefix) }, describe: { $0 }, keyCode: { $0 })
}

/// Waits, but not for longer than `limit`, until KWin has opened these devices
/// of Arpino's ("/dev/input/eventN").
public func compositorHasOpened(_ nodes: [String], within limit: TimeInterval) -> Bool {
    let names = nodes.map { strdup($0) }
    defer { names.forEach { free($0) } }
    return arpino_kwin_has_opened(names.map { UnsafePointer($0) }, Int32(names.count), UInt64(limit * 1e6)) == 0
}

/// One line about a device, for `--check`.
public struct LinuxInputDeviceFact: Sendable {
    public let path: String
    public let name: String
    public let role: LinuxDeviceRole
    /// A key or button is down on it now. While one is, no tap counts.
    public let isHeld: Bool
}

func describeInputDevice(_ descriptor: Int32) -> LinuxDeviceDescription? {
    guard descriptor >= 0 else { return nil }
    var info = ArpinoDeviceInfo()
    guard arpino_input_describe(descriptor, &info) == 0 else { return nil }
    return LinuxDeviceDescription(
        name: text(info.name), physicalPath: text(info.phys), keys: setBits(info.keys),
        relativeAxes: setBits(info.rel), absoluteAxes: setBits(info.abs))
}

/// The same from sysfs, for a device that cannot be opened. Nil when the kernel
/// does not say.
func describeInputDevice(ofNode node: String) -> LinuxDeviceDescription? {
    let folder = "/sys/class/input/\(node)/device/"
    func read(_ file: String) -> String? { try? String(contentsOfFile: folder + file, encoding: .utf8) }
    guard let keys = read("capabilities/key"), let relative = read("capabilities/rel"),
          let absolute = read("capabilities/abs") else { return nil }
    return LinuxDeviceDescription(
        name: read("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
        physicalPath: inputPhysicalPath(ofNode: node) ?? "", keys: LinuxDeviceDescription.codes(sysfs: keys),
        relativeAxes: LinuxDeviceDescription.codes(sysfs: relative),
        absoluteAxes: LinuxDeviceDescription.codes(sysfs: absolute))
}

/// Nil when they cannot be listed.
func inputEventNodes() -> [String]? {
    (try? FileManager.default.contentsOfDirectory(atPath: "/dev/input"))?
        .filter { $0.hasPrefix("event") }
        .sorted { (Int($0.dropFirst(5)) ?? 0) < (Int($1.dropFirst(5)) ?? 0) }
}

/// The device's physical path from sysfs, without opening the device. Nil when
/// the kernel does not say.
public func inputPhysicalPath(ofNode node: String) -> String? {
    let path = "/sys/class/input/\(node)/device/phys"
    return (try? String(contentsOfFile: path, encoding: .utf8))?
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Opens each device for a moment to see what it is. Takes nothing.
public func surveyLinuxInput(onDenied: (String) -> Void = { _ in })
    -> (devices: [LinuxInputDeviceFact], access: LinuxInputReadiness) {
    var facts: [LinuxInputDeviceFact] = []
    let nodes = inputEventNodes()
    var access = LinuxInputReadiness(listed: nodes != nil)
    for node in nodes ?? [] {
        guard let physical = inputPhysicalPath(ofNode: node) else {
            access.observe(role: nil, held: nil)
            continue
        }
        guard LinuxInputSeam.system.mayOpen(physical) else { continue }
        let path = "/dev/input/" + node
        let descriptor = arpino_input_open(path)
        defer { if descriptor >= 0 { close(descriptor) } }
        guard let device = describeInputDevice(descriptor) ?? describeInputDevice(ofNode: node) else {
            access.observe(role: nil, held: nil)
            continue
        }
        let role = LinuxDeviceClassifier.role(of: device)
        if descriptor == -EACCES, let message = LinuxInputReadiness.blockedDevice(node: node, role: role) {
            onDenied(message)
        }
        let held = descriptor >= 0 ? heldKeys(askedOn: descriptor)?.contains { !LinuxKeyTable.isProximity($0) } : nil
        access.observe(role: role, held: held)
        if let held, role != .ignored {
            facts.append(LinuxInputDeviceFact(path: path, name: device.name, role: role, isHeld: held))
        }
    }
    return (facts, access)
}

/// One open keyboard. Input thread only, except for `file`, which the run's
/// rescue can take away: that ends the grab whatever this thread is doing.
final class LinuxInputDevice {
    let id: LinuxDeviceID
    let node: String
    let identity: String
    /// Keys are read and grabbed here.
    private let file: LinuxRemovable
    /// The device's state is asked here, so that asking loses no event.
    private let state: Int32
    /// Gets what the desktop gets, and so nothing during a grab.
    private let view: Int32
    private(set) var desktop: LinuxDesktopView
    /// The desktop may still see a key of this keyboard down that is up.
    private(set) var isUnsettled = false
    private let keyCode: @Sendable (UInt16) -> UInt16

    var descriptor: Int32 { file.descriptor }

    init?(
        id: LinuxDeviceID, node: String, identity: String, descriptor: Int32, seam: LinuxInputSeam
    ) {
        guard let file = LinuxRemovable(descriptor, end: seam.revoke) else { return nil }
        let (state, view) = (arpino_input_open_state(descriptor), arpino_input_open_view(descriptor))
        (self.state, self.view) = (state, view)
        desktop = LinuxDesktopView(
            read: { Self.read(view, device: id, keyCode: { $0 }) }, held: { heldKeys(askedOn: state) },
            now: { nowNanoseconds() }, pause: { usleep(2_000) })
        (self.id, self.node, self.identity, self.file, self.keyCode) = (id, node, identity, file, seam.keyCode)
        guard state >= 0, view >= 0 else { return nil }
    }

    /// Once it is certain that the device is used, and before it is grabbed:
    /// the rescue keeps `file` until the run ends.
    func register(with rescue: LinuxRescue) { rescue.add { [file] in file.remove() } }

    /// `file` goes by itself, once a rescue that is under way is done with it.
    deinit {
        if state >= 0 { close(state) }
        if view >= 0 { close(view) }
    }

    // MARK: Taking (see `LinuxKeyboardPort`)

    func grab() -> LinuxGrabResult {
        switch arpino_input_grab(descriptor, 1) {
        case 0: return .grabbed
        case -EBUSY: return .busy
        case -ENODEV: return .gone
        case let code: return .failed(code: -code)
        }
    }

    func ungrab() -> Bool { arpino_input_grab(descriptor, 0) == 0 }

    func isAtRest() -> Bool { desktop.isAtRest() }
    func isUntouched(reading queue: LinuxEventQueue) -> Bool {
        desktop.isUntouched { [keyCode, id] in queue.ownsPresses(Set($0.map(keyCode)), on: id) }
    }
    /// Works also after the grab was taken away, and can be repeated.
    func settle() -> Bool {
        isUnsettled = !desktop.settle { [state] in arpino_input_complete_release(state, $0) == 0 }
        return !isUnsettled
    }

    // MARK: Reading

    func read() -> LinuxKeyRead { Self.read(descriptor, device: id, keyCode: keyCode) }

    /// All that waits, or all up to where the kernel dropped some.
    private static func read(
        _ descriptor: Int32, device: LinuxDeviceID, keyCode: (UInt16) -> UInt16
    ) -> LinuxKeyRead {
        var found: [LinuxKeyEvent] = []
        var events = [ArpinoInputEvent](repeating: ArpinoInputEvent(), count: 64)
        defer { for index in events.indices { events[index] = ArpinoInputEvent() } }
        // Bounded: nobody types this much between two looks.
        for _ in 0..<64 {
            let count = arpino_input_read(descriptor, &events, 64)
            if count <= 0 { return LinuxKeyRead(events: found, end: count == 0 ? .complete : .gone) }
            for event in events.prefix(Int(count)) {
                if event.type == EventType.synchronize, event.code == 3 {  // SYN_DROPPED
                    return LinuxKeyRead(events: found, end: .eventsLost)
                }
                guard event.type == EventType.key else { continue }
                found.append(LinuxKeyEvent(
                    device: device, code: keyCode(event.code), value: event.value, timeNanoseconds: event.ns))
            }
        }
        return LinuxKeyRead(events: found, end: .eventsLost)
    }

    /// What is down now, without touching the events that wait.
    func held() -> Set<UInt16>? { heldKeys(askedOn: state).map { Set($0.map(keyCode)) } }

    /// What is down now, with every waiting key event thrown away in the same
    /// step: whatever is read next is newer than this answer.
    func startAfresh() -> Set<UInt16>? { heldKeys(askedOn: descriptor).map { Set($0.map(keyCode)) } }
}

private func heldKeys(askedOn descriptor: Int32) -> Set<UInt16>? {
    var keys = [UInt8](repeating: 0, count: Int(ARPINO_KEY_BYTES))
    guard arpino_input_held(descriptor, &keys) == 0 else { return nil }
    var held: Set<UInt16> = []
    for (index, byte) in keys.enumerated() where byte != 0 {
        for bit in 0..<8 where byte & (1 << UInt8(bit)) != 0 { held.insert(UInt16(index * 8 + bit)) }
    }
    return held
}

/// One open device that is no keyboard. It is never taken.
final class LinuxOtherDevice {
    let id: LinuxDeviceID
    let descriptor: Int32
    private let state: Int32
    private let keyCode: @Sendable (UInt16) -> UInt16

    init?(id: LinuxDeviceID, descriptor: Int32, seam: LinuxInputSeam) {
        (self.id, self.descriptor, keyCode) = (id, descriptor, seam.keyCode)
        state = arpino_input_open_state(descriptor)
        guard state >= 0 else { return nil }
    }

    deinit {
        close(descriptor)
        if state >= 0 { close(state) }
    }

    func held() -> Set<UInt16>? { heldKeys(askedOn: state).map { Set($0.map(keyCode)) } }

    /// Everything that waits, or nil when it cannot be read.
    func read() -> [LinuxPointerSighting]? {
        var found: [LinuxPointerSighting] = []
        var events = [ArpinoInputEvent](repeating: ArpinoInputEvent(), count: 64)
        while true {
            let count = arpino_input_read(descriptor, &events, 64)
            guard count >= 0 else { return nil }
            if count == 0 { return found }
            for event in events.prefix(Int(count)) {
                if event.type == EventType.synchronize, event.code == 3 {  // SYN_DROPPED
                    found.append(LinuxPointerSighting(time: event.ns, kind: nil))
                } else if event.type == EventType.key, event.value != 2,
                          let button = LinuxKeyTable.mouseButtonIndex(keyCode(event.code)) {
                    found.append(LinuxPointerSighting(
                        time: event.ns, kind: .button(index: button, isDown: event.value == 1)))
                } else if event.type == EventType.key
                            || event.type == EventType.relative && arpino_input_is_wheel(event.code) != 0 {
                    found.append(LinuxPointerSighting(time: event.ns, kind: .scroll))
                }
            }
        }
    }
}
