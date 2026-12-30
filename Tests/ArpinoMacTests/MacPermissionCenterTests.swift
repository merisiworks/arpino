import Foundation
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// What Arpino knows about its one macOS permission, how it notices a change, and how a person is led to it.

private struct PermissionChange: Equatable, Sendable {
    let permission: MacPermission
    let isOnMainThread: Bool
}

private extension MacPermissionCenter {
    /// Watches the permission. The changes arrive in the collector.
    func watch(engagedNanoseconds: Int = 1_000_000, idleNanoseconds: Int = 60_000_000_000,
               pace: MacSafetyPace = MacSafetyPace(),
               announcements: NotificationCenter = NotificationCenter()) -> Collector<PermissionChange> {
        let changes = Collector<PermissionChange>()
        startMonitoring(intervalNanoseconds: engagedNanoseconds, idleIntervalNanoseconds: idleNanoseconds,
                        pace: pace, permissionChanges: announcements) { permission in
            changes.append(PermissionChange(permission: permission, isOnMainThread: Thread.isMainThread))
        }
        return changes
    }
}

private func idlePace() -> MacSafetyPace {
    let pace = MacSafetyPace()
    pace.set(false)
    return pace
}

@Test("Every check asks macOS once and shows no prompt, and what is known can be read without a check")
func permissionCheckAsksOnce() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    #expect(center.isGranted)
    #expect(mac.calls.value == [.read])

    mac.answer.value = .missing
    #expect(center.isGranted)
    #expect(mac.calls.value == [.read])

    #expect(center.refresh() == .missing)
    #expect(!center.isGranted)
    #expect(mac.calls.value == [.read, .read])
}

@Test("While Arpino runs, each change of the permission is reported once, away from the main thread")
func eachChangeOfThePermissionIsReportedOnce() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    let changes = center.watch()
    defer { center.stopMonitoring() }

    // The person takes Arpino out of the list, adds it for some apps, and then for all.
    let answers: [MacPermission] = [.missing, .onlySomeApps, .granted]
    for (number, answer) in answers.enumerated() {
        mac.answer.value = answer
        #expect(changes.waitForCount(number + 1))
        #expect(center.permission == answer && center.isGranted == (answer == .granted))
    }
    center.stopMonitoring()

    #expect(changes.values == answers.map { PermissionChange(permission: $0, isOnMainThread: false) })
    #expect(mac.calls.value.allSatisfy { $0 == .read })
}

@Test("A check ends before the next one begins, and nobody waits for it to read what is known")
func checksOfThePermissionDoNotOverlap() throws {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    let reading = PausePoint()
    defer { reading.resume() }
    mac.duringRead.once { reading.stop() }
    let older = onAnotherThread { center.refresh() }
    try #require(reading.waitUntilReached())
    #expect(try onAnotherThread { center.isGranted }.first())

    mac.answer.value = .missing
    let younger = onAnotherThread { center.refresh() }
    // If the younger check did not wait, it would read the switch now.
    Thread.sleep(forTimeInterval: 0.05)
    #expect(mac.calls.value == [.read, .read])

    reading.resume()
    #expect(try older.first() == .granted)
    #expect(try younger.first() == .missing)
    #expect(!center.isGranted)
}

/// The app stops listening when it hears of a loss. If a later check could end before that, it would start to listen
/// again, and the older loss would then stop what the later check has started.
@Test("A loss has taken effect before a later check can find the permission again")
func lossTakesEffectBeforeALaterCheckEnds() throws {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    let reporting = PausePoint()
    defer { reporting.resume() }
    let order = Locked<[String]>([])
    center.startMonitoring(intervalNanoseconds: 1_000_000, pace: MacSafetyPace(),
                           permissionChanges: NotificationCenter()) { permission in
        guard permission == .missing else { return }
        reporting.stop()
        order.append("the loss has taken effect")
    }
    defer { center.stopMonitoring() }
    mac.answer.value = .missing
    try #require(reporting.waitUntilReached())

    mac.answer.value = .granted
    let check = onAnotherThread {
        let permission = center.refresh()
        order.append("the later check has ended")
        return permission
    }
    // If the later check did not wait, it would end now.
    Thread.sleep(forTimeInterval: 0.05)
    reporting.resume()
    #expect(try check.first() == .granted)
    #expect(order.value == ["the loss has taken effect", "the later check has ended"])
    #expect(center.isGranted)
}

@Test("Without a session the permission is checked seldom, but at once when something may have changed it")
func permissionIsCheckedWhenItMatters() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    let pace = idlePace()
    let announcements = NotificationCenter()
    let changes = center.watch(pace: pace, announcements: announcements)
    defer { center.stopMonitoring() }
    // Only what the test does can cause a check, because the next one is a minute away.
    mac.answer.value = .missing
    Thread.sleep(forTimeInterval: 0.05)
    #expect(changes.values.isEmpty)

    pace.set(true)
    #expect(changes.waitForCount(1))
    pace.set(false)

    mac.answer.value = .granted
    center.checkPermissionsSoon()
    #expect(changes.waitForCount(2))

    mac.answer.value = .missing
    announcements.post(name: MacPermissionCenter.accessibilityPermissionChanged, object: nil)
    #expect(changes.waitForCount(3))

    // Nothing is reported after the end.
    center.stopMonitoring()
    mac.answer.value = .granted
    announcements.post(name: MacPermissionCenter.accessibilityPermissionChanged, object: nil)
    center.checkPermissionsSoon()
    pace.set(true)
    Thread.sleep(forTimeInterval: 0.05)
    #expect(changes.values.count == 3)
}

@Test("A change is found although macOS announces it before the new answer can be read")
func earlyAnnouncementIsFollowedByLaterChecks() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    let announcements = NotificationCenter()
    let changes = center.watch(pace: idlePace(), announcements: announcements)
    defer { center.stopMonitoring() }

    // The answer changes only after the check that the announcement causes.
    mac.duringRead.once { mac.answer.value = .missing }
    announcements.post(name: MacPermissionCenter.accessibilityPermissionChanged, object: nil)
    #expect(changes.waitForCount(1))
    #expect(!center.isGranted)
}

/// While Arpino listens, every key passes through it. Without the permission it must therefore stop soon, whether or
/// not macOS announces the change.
@Test("Without a session and without an announcement, a loss is noticed within a second and a half")
func lossIsNoticedSoonWithoutASession() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    let changes = Collector<MacPermission>()
    let start = ContinuousClock.now
    center.startMonitoring(pace: idlePace(), permissionChanges: NotificationCenter()) { changes.append($0) }
    defer { center.stopMonitoring() }
    mac.answer.value = .missing
    #expect(changes.waitForCount(1))
    #expect(start.duration(to: .now) < .seconds(1.5))
}

// MARK: - Asking for the permission

/// macOS is asked even when it will not show its prompt, because that puts Arpino where the person can choose it.
@Test("When a person asks for the permission, macOS shows its prompt, or System Settings has to open")
func requestLeadsToThePromptOrToSystemSettings() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    mac.answer.value = .missing
    for isUsedUp in [false, true] {
        mac.promptIsUsedUp.value = isUsedUp
        mac.calls.value = []
        #expect(center.requestAccessFromExplicitUserAction()
            == (isUsedUp ? .needsSystemSettings : .askedMacOS))
        #expect(mac.calls.value == [.read, .readPrompt, .ask, .recordPrompt])
        // The request sees the loss before anyone else. Only the monitor reports it.
        #expect(center.isGranted)
    }
}

@Test("With the permission given, a request asks macOS for nothing")
func requestAsksNothingWhenThePermissionIsGiven() {
    let mac = FakePermission()
    let center = mac.permissionCenter()
    mac.calls.value = []
    #expect(center.requestAccessFromExplicitUserAction() == .alreadyGranted)
    #expect(mac.calls.value == [.read])
}

@Test("A person who allowed only some apps can ask again, and Arpino asks a second time only if no prompt can appear")
func requestAfterOnlySomeApps() {
    let mac = FakePermission(.onlySomeApps)
    let center = mac.permissionCenter()
    mac.promptIsUsedUp.value = true
    #expect(center.requestAccessFromExplicitUserAction() == .needsSystemSettings)
    for isUsedUp in [true, false] {
        mac.promptIsUsedUp.value = isUsedUp
        mac.calls.value = []
        center.askAgainWithoutPrompt()
        #expect(mac.calls.value == [.readPrompt] + (isUsedUp ? [.ask] : []))
    }
}

@Test("macOS 27.2 will probably not show its prompt again once Arpino has asked, or when macOS reports a refusal")
func promptIsUsedUpAfterARequestOrARefusal() {
    let defaults = MemoryDefaults()
    func isUsedUp(afterARefusal: Bool) -> Bool {
        MacPermissionPromptRecord.promptIsUsedUp(defaults: defaults) { afterARefusal }
    }
    #expect(isUsedUp(afterARefusal: true) && !isUsedUp(afterARefusal: false))

    // From now on it stays used up, whatever macOS reports.
    MacPermissionPromptRecord.recordRequest(defaults: defaults)
    #expect(isUsedUp(afterARefusal: false))
}

// MARK: - macOS 27.3

private let macOSHasPermissionForSomeApps = if #available(macOS 27.3, *) { true } else { false }

@Test("Since macOS 27.3, Arpino asks about all apps")
func newQuestionOfMacOS() {
    #expect((MacPermission.allApps != nil) == macOSHasPermissionForSomeApps)
}

@Suite("The page in System Settings")
struct PermissionPageTests {
    private let german = PermissionPage(
        name: "Umgehen von Schutzfunktionen", buttons: .init(override: "Umgehen", allow: "Umgehen erlauben"))
    private let swiss = PermissionPage(name: "Contourner", buttons: .init(override: "Contourner", allow: "Permettre"))

    private func write(_ table: [String: Any]) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).loctable")
        try PropertyListSerialization.data(fromPropertyList: table, format: .binary, options: 0).write(to: file)
        return file
    }

    private func words(_ page: PermissionPage) throws -> [String: String] {
        let buttons = try #require(page.buttons)
        return ["ACCESSIBILITY": page.name, "ACCESSIBILITY_ADD_BYPASS": buttons.override,
                "ACCESSIBILITY_BYPASS_ALLOW": buttons.allow, "ACCESSIBILITY_ADD_CHOOSE_APPS": "Another button"]
    }

    @Test("Arpino calls the page and its buttons as System Settings does in the language of the person")
    func language() throws {
        let file = try write([
            "de": words(german), "en": words(.withButtons), "fr_CH": words(swiss), "LocProvenance": 1,
        ])
        defer { try? FileManager.default.removeItem(at: file) }
        for (languages, page): ([String], PermissionPage) in [
            (["de-CH", "en-US"], german), (["fr-CH"], swiss), (["en-GB", "de"], .withButtons),
            (["lv", "de"], german), (["lv"], .withButtons), ([], .withButtons),
        ] {
            #expect(PermissionPage.read(file, languages: languages) == page, "\(languages)")
        }
    }

    @Test("A table that macOS keeps in another way gives no names")
    func unknownTable() throws {
        var incomplete = try words(.withButtons)
        incomplete["ACCESSIBILITY_ADD_BYPASS"] = nil
        for table: [String: Any] in [["en": incomplete], ["en": "words"], [:]] {
            let file = try write(table)
            defer { try? FileManager.default.removeItem(at: file) }
            #expect(PermissionPage.read(file, languages: ["en"]) == nil)
        }
        #expect(PermissionPage.read(URL(filePath: "/nowhere/Localizable.loctable"), languages: ["en"]) == nil)
    }

    @Test("The English names are the ones of macOS 27.3", .enabled(if: macOSHasPermissionForSomeApps))
    func namesOfMacOS() {
        #expect(PermissionPage.read(PermissionPage.systemWords, languages: ["en"]) == .withButtons)
        #expect(PermissionPage.current.buttons != nil)
    }
}
