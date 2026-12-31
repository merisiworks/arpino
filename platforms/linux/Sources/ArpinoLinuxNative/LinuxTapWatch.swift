import ArpinoLinuxLogic
import CArpinoLinux
import Foundation
import Glibc

/// Says for each key press which device it came from and whether it was Right
/// Ctrl, never which other key. It only reads, as every program of this person
/// can, takes nothing, and keeps nothing.
public func watchTaps(
    for seconds: Double, seam: LinuxInputSeam = .system, say: (String) -> Void
) -> LinuxTapReport {
    var open: [(name: String, descriptor: Int32)] = []
    defer { open.forEach { close($0.descriptor) } }
    for node in inputEventNodes() ?? [] {
        guard let path = inputPhysicalPath(ofNode: node), seam.mayOpen(path) else { continue }
        let descriptor = arpino_input_open("/dev/input/" + node)
        guard descriptor >= 0 else { continue }
        guard let device = describeInputDevice(descriptor).flatMap(seam.describe),
              LinuxDeviceClassifier.role(of: device) != .ignored
        else { close(descriptor); continue }
        _ = arpino_input_filter(descriptor, 0)
        open.append(("\(device.name) (\(node))", descriptor))
    }
    var report = LinuxTapReport()
    var events = [ArpinoInputEvent](repeating: ArpinoInputEvent(), count: 64)
    let end = nowNanoseconds() + UInt64(seconds * 1e9)
    while !open.isEmpty {
        let now = nowNanoseconds()
        guard now < end else { break }
        var waits = open.map { pollfd(fd: $0.descriptor, events: Int16(POLLIN), revents: 0) }
        guard arpino_poll(&waits, Int32(waits.count), end - now) == 0 else { break }
        var found: [(name: String, event: LinuxKeyEvent)] = [], gone: Set<Int32> = []
        for (name, descriptor) in open {
            let count = arpino_input_read(descriptor, &events, 64)
            if count < 0 { gone.insert(descriptor) }
            for event in events.prefix(Int(max(count, 0))) where event.type == EventType.key {
                let code = seam.keyCode(event.code)
                guard !LinuxKeyTable.isButton(code) else { continue }
                found.append((name, LinuxKeyEvent(device: 0, code: code, value: event.value, timeNanoseconds: event.ns)))
            }
            for index in events.indices { events[index] = ArpinoInputEvent() }
        }
        for (name, event) in found.sorted(by: { $0.event.timeNanoseconds < $1.event.timeNanoseconds }) {
            if let line = report.add(event, from: name) { say(line) }
        }
        for descriptor in gone { close(descriptor) }
        open.removeAll { gone.contains($0.descriptor) }
    }
    return report
}
