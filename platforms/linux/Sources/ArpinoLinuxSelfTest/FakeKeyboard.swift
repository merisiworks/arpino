import ArpinoLinuxLogic
import ArpinoLinuxNative
import CArpinoLinux
import Foundation
import Glibc

/// A keyboard only Arpino understands. It sends codes (0x100 to 0x10F) that
/// mark neither a keyboard nor a mouse, so the desktop does not open it, and
/// the seam gives Arpino the real key codes. Its taking and giving back are
/// real: `desktop` is a second reader of the same device, as KWin would be.
final class FakeKeyboard {
    /// Its own per run, so that checks can run side by side.
    static let pathPrefix = "arpino-selftest-"
        + (ProcessInfo.processInfo.environment["ARPINO_SELFTEST_ID"] ?? "\(getpid())")
    /// What each fake code means, by position from 0x100.
    static let keys: [UInt16] = [
        30, 31, 32, 50, 17, 1, 29, 97, 42, 22, 57, 33, LinuxKeyTable.leftMouseButton, 125, 115, 45,
    ]
    static let mousePath = pathPrefix + "/mouse"

    static let seam = LinuxInputSeam(
        // Decided before a device is opened: a real one never is, and like the
        // app itself, not those that Arpino made (`OwnDevices`).
        mayOpen: { $0.hasPrefix(pathPrefix + "/") },
        describe: { device in
            guard device.physicalPath.hasPrefix(pathPrefix) else { return nil }
            var device = device
            // As some real mice do, this one says that it has a few keys too.
            device.keys = device.physicalPath == mousePath ? [LinuxKeyTable.leftMouseButton, 97, 30] : Set(1...88)
            return device
        },
        keyCode: { raw in
            let index = Int(raw) - 0x100
            // Any other code would be a mistake of Arpino's, and means nothing.
            return keys.indices.contains(index) ? keys[index] : 255
        })

    private var device: Int32
    let node: String
    /// Sees what a desktop would see: nothing while Arpino holds the device.
    let desktop: DeviceReader

    init(path: String = FakeKeyboard.pathPrefix + "/keyboard") throws {
        let codes = (0..<UInt16(Self.keys.count)).map { 0x100 + $0 }
        device = arpino_uinput_keyboard("Arpino self-test", path, codes, Int32(codes.count))
        guard device >= 0 else { throw Failed("no fake keyboard: \(LinuxError("uinput", code: -device))") }
        var name = [CChar](repeating: 0, count: 64)
        guard arpino_uinput_node(device, &name, 64) == 0 else { throw Failed("the fake keyboard has no node") }
        let node = String(cString: name)
        self.node = node
        // udev gives the person access a moment after the node appears.
        var reader: DeviceReader?
        try wait(3, "access to \(node)") { reader = DeviceReader(node: node, path: path); return reader != nil }
        desktop = reader!
        try requireInvisible(node)
    }

    deinit { unplug() }

    func unplug() {
        if device >= 0 { close(device) }
        device = -1
    }

    func set(_ code: UInt16, _ isDown: Bool) {
        let raw = 0x100 + UInt16(Self.keys.firstIndex(of: code)!)
        let events = [
            ArpinoInputEvent(type: EventType.key, code: raw, value: isDown ? 1 : 0, ns: 0),
            ArpinoInputEvent(type: 0, code: 0, value: 0, ns: 0),
        ]
        _ = arpino_uinput_write(device, events, 2)
    }

    /// So much that the kernel drops most of it for whoever does not read.
    func flood(_ code: UInt16) { for _ in 0..<400 { set(code, true); set(code, false) } }

    func tap(_ code: UInt16) {
        set(code, true)
        usleep(15_000)
        set(code, false)
        usleep(15_000)
    }

    /// Key edges the desktop would have seen since the last call.
    func desktopKeys() -> [String] {
        desktop.drain().filter { $0.type == EventType.key }.map {
            "\(Self.seam.keyCode($0.code)) " + ($0.value == 1 ? "down" : $0.value == 0 ? "up" : "repeat")
        }
    }

    /// True when Arpino holds this keyboard, asked by trying to hold it.
    var isHeld: Bool {
        let result = arpino_input_grab(desktop.descriptor, 1)
        if result == 0 { _ = arpino_input_grab(desktop.descriptor, 0) }
        return result == -EBUSY
    }
}

/// Reads one device that this test made.
final class DeviceReader {
    let descriptor: Int32
    /// Asks the kernel what is down, without reading anything.
    private var state: Int32 = -1
    /// The device was removed.
    private(set) var isGone = false

    /// Opens the node only while it still is the device with this path.
    init?(node: String, path: String) {
        func isIt() -> Bool { inputPhysicalPath(ofNode: (node as NSString).lastPathComponent) == path }
        descriptor = isIt() ? arpino_input_open(node) : -1
        guard descriptor >= 0 else { return nil }
        guard isIt() else { close(descriptor); return nil }
        state = arpino_input_open_state(descriptor)
        guard state >= 0 else { close(descriptor); return nil }
    }
    deinit {
        if descriptor >= 0 { close(descriptor) }
        if state >= 0 { close(state) }
    }

    /// The codes that are down in the kernel now. None once the device is gone:
    /// the kernel lets every key of a removed one go.
    func held() -> Set<UInt16> {
        var keys = [UInt8](repeating: 0, count: Int(ARPINO_KEY_BYTES))
        guard arpino_input_held(state, &keys) == 0 else { return [] }
        return Set((UInt16(0)..<UInt16(keys.count * 8)).filter { keys[Int($0 / 8)] & (1 << UInt8($0 % 8)) != 0 })
    }

    func hold() -> Bool { arpino_input_grab(descriptor, 1) == 0 }
    func letGo() -> Bool { arpino_input_grab(descriptor, 0) == 0 }

    func drain() -> [ArpinoInputEvent] {
        var all: [ArpinoInputEvent] = []
        var events = [ArpinoInputEvent](repeating: ArpinoInputEvent(), count: 64)
        while true {
            let count = arpino_input_read(descriptor, &events, 64)
            if count < 0 { isGone = true }
            guard count > 0 else { return all }
            all += events.prefix(Int(count))
        }
    }
}

/// KWin must not know the device. Nothing is ever sent before this holds.
func requireInvisible(_ node: String) throws {
    usleep(150_000)  // longer than udev and KWin need to pick up a device
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/busctl")
    process.arguments = ["--user", "get-property", "org.kde.KWin", "/org/kde/KWin/InputDevice",
                         "org.kde.KWin.InputDeviceManager", "devicesSysNames"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    let name = (node as NSString).lastPathComponent
    guard process.terminationStatus == 0, text.contains("\"event") else {
        throw Failed("KWin's device list cannot be read, so nothing may be sent")
    }
    guard !text.contains("\"\(name)\"") else { throw Failed("KWin sees the fake keyboard \(name); nothing was sent") }
}

struct Failed: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

func require(_ condition: Bool, _ text: @autoclosure () -> String) throws {
    if !condition { throw Failed(text()) }
}

func wait(_ seconds: Double, _ what: @autoclosure () -> String, until done: () -> Bool) throws {
    let end = nowNanoseconds() + UInt64(seconds * 1e9)
    while !done() {
        guard nowNanoseconds() < end else { throw Failed("waited \(seconds) s for \(what())") }
        usleep(1000)
    }
}
