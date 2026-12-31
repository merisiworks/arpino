import ArpinoLinuxLogic
import Testing

struct LinuxInputReadinessTests {
    @Test func onlyEssentialInputNodesAreIdentifiedInTerminalHints() {
        #expect(LinuxInputReadiness.blockedDevice(node: "event0", role: .keyboard)
                == "Read access needed for keyboard at /dev/input/event0")
        #expect(LinuxInputReadiness.blockedDevice(node: "event12", role: .pointer)
                == "Read access needed for pointing device at /dev/input/event12")
        #expect(LinuxInputReadiness.blockedDevice(node: "event2", role: .other) == nil)
        #expect(LinuxInputReadiness.blockedDevice(node: "event3", role: .ignored) == nil)
        for node in ["", "event", "event+1", "event01", "event-1", "event2\n", "other3", "event1/2"] {
            #expect(LinuxInputReadiness.blockedDevice(node: node, role: .keyboard) == nil)
        }
        var report = LinuxInputReadiness(listed: true)
        report.observe(role: .keyboard, held: nil)
        #expect(!report.detail.contains("event0"))
        #expect(report.detail.contains("arpino --check"))
    }

    @Test func missingDirectoryAndPointerOnlyMachinesAreNotReady() {
        var hidden = LinuxInputReadiness(listed: false)
        hidden.observe(role: .keyboard, held: false)
        #expect(!hidden.ready)
        var report = LinuxInputReadiness(listed: true)
        report.observe(role: .pointer, held: false)
        #expect(!report.ready && report.pointers == 1)
    }

    @Test func oneReadableKeyboardCannotHideAnUnknownOrBlockedInput() {
        for role: LinuxDeviceRole? in [.keyboard, .pointer, nil] {
            var report = LinuxInputReadiness(listed: true)
            report.observe(role: .keyboard, held: false)
            #expect(report.ready)
            report.observe(role: role, held: nil)
            #expect(!report.ready && report.missing == 1)
            #expect(report.detail.contains("/dev/input"))
        }
    }

    @Test func ignoreOwnDevicesAndUnavailableMediaKeysAndMentionAHeldButton() {
        var report = LinuxInputReadiness(listed: true)
        report.observe(role: .keyboard, held: false)
        report.observe(role: .other, held: nil)
        report.observe(role: .ignored, held: true)
        #expect(report.ready && !report.held)
        report.observe(role: .pointer, held: true)
        #expect(report.ready && report.held && report.keyboards == 1 && report.pointers == 1)
        #expect(report.detail.contains("Release"))
    }
}
