import Foundation
import Testing
@testable import ArpinoMac

/// What macOS announces to all processes: a change of the keyboard layout, of the permission, or a lock of the screen.
@MainActor
struct AnnouncementTests {
    /// AppKit suspends the center in this way as soon as another app comes to the front.
    @Test("An announcement arrives at once, also while Arpino is not in front, and none after the end")
    func arrivesWhileSuspended() async {
        let allProcesses = DistributedNotificationCenter.default()
        let name = Notification.Name("works.merisi.arpino.tests.\(UUID().uuidString)")
        let heard = Locked(0), heardByAnother = Locked(0)
        let observation = allProcesses.observe(name) { _ in heard.increment() }
        let another = allProcesses.observe(name) { _ in heardByAnother.increment() }
        defer { another.cancel() }
        let wasSuspended = allProcesses.suspended
        allProcesses.suspended = true
        defer { allProcesses.suspended = wasSuspended }

        func announce() {
            allProcesses.postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: false)
        }
        announce()
        #expect(await eventually { heard.value == 1 && heardByAnother.value == 1 })
        observation.cancel()
        announce()
        #expect(await eventually { heardByAnother.value == 2 })
        #expect(heard.value == 1)
    }
}
