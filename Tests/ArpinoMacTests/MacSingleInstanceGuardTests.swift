import Foundation
@testable import ArpinoMac
import Testing

// Only one copy of Arpino runs, and a copy that starts later brings it forward or says why it cannot.

private typealias Guard = MacSingleInstanceGuard
private typealias Build = MacSingleInstanceGuard.Build

private let official = "works.merisi.arpino"

private func build(_ version: String, _ number: String, _ identifier: String = official) -> Build {
    Build(identifier: identifier, version: version, number: number)
}

private let version100 = build("1.0.0", "1")
private let version101 = build("1.0.1", "2")

/// A copy of 1.0.0 that starts while another may be running. It writes down what it does.
@MainActor
private final class StartingCopy {
    /// The answers of the other copy, one after the other. The last one stays.
    var replies: [Guard.Reply]
    var comesForward = true
    /// The other copy has the name until it has answered so often, or for ever.
    var nameIsFreeAfter = Int.max
    /// The person quits the other copy before OK.
    var quitsBeforeOK = false
    private(set) var pauses = 0
    private(set) var broughtForward: [Int32] = []
    private(set) var titles: [String] = []
    private(set) var advice = ""

    init(_ replies: Guard.Reply...) { self.replies = replies }

    func start() -> Bool {
        var questions = 0
        return Guard.mayRun(version100, .init(
            takeName: { [self] in questions >= nameIsFreeAfter },
            ask: { [self] in
                questions += 1
                return replies.count > 1 ? replies.removeFirst() : replies[0]
            },
            bringForward: { [self] in broughtForward.append($0); return comesForward },
            tell: { [self] title, text in
                titles.append(title)
                advice = text
                if quitsBeforeOK { nameIsFreeAfter = 0 }
            },
            pause: { [self] in pauses += 1 }))
    }
}

private func running(_ build: Build?, isQuitting: Bool = false) -> Guard.Reply {
    .answer(.init(processIdentifier: 100, build: build, isQuitting: isQuitting))
}

@MainActor
@Test("A copy that gets the name runs without a question")
func firstCopyRuns() {
    let copy = StartingCopy(.nobody)
    copy.nameIsFreeAfter = 0
    #expect(copy.start())
    #expect(copy.pauses == 0 && copy.titles.isEmpty)
}

@MainActor
@Test("The same version is brought forward without a word. If it does not come, the person learns how to reach it")
func sameVersionIsBroughtForward() {
    let copy = StartingCopy(running(version100))
    #expect(!copy.start())
    #expect(copy.broughtForward == [100] && copy.titles.isEmpty && copy.pauses == 0)

    copy.comesForward = false
    #expect(!copy.start())
    #expect(copy.titles == ["Arpino is already running"] && copy.advice.hasPrefix("To reach its menu, press ⌃F8 "))
}

@MainActor
@Test("Another version or build is named. If the person quits it before OK, the new copy runs", arguments: [
    (version101, "Arpino 1.0.1 is already running"),
    (build("1.0.0", "1", "works.merisi.arpino.dev"), "Arpino 1.0.0 is already running"),
    (nil, "Arpino is already running"),
] as [(Build?, String)], [false, true])
private func otherBuildIsNamed(other: (Build?, String), quitsBeforeOK: Bool) {
    let copy = StartingCopy(running(other.0))
    copy.quitsBeforeOK = quitsBeforeOK
    #expect(copy.start() == quitsBeforeOK)
    #expect(copy.broughtForward == [100] && copy.titles == [other.1])
}

@MainActor
@Test("A copy waits for one that quits, and runs when its name is free")
func quittingCopyIsAwaited() {
    let copy = StartingCopy(running(version101, isQuitting: true), .nobody)
    copy.nameIsFreeAfter = 40
    #expect(copy.start())
    #expect(copy.pauses == 40 && copy.broughtForward.isEmpty && copy.titles.isEmpty)

    let endless = StartingCopy(running(version100, isQuitting: true))
    #expect(!endless.start())
    #expect(endless.pauses == Guard.attempts && endless.titles == ["Arpino is still quitting"])
}

@MainActor
@Test("A copy never runs without the name, whatever goes wrong")
func nothingRunsWithoutTheName() {
    let silent = StartingCopy(.silence)
    #expect(!silent.start())
    #expect(silent.titles == ["Arpino is already running"] && silent.broughtForward.isEmpty)
    #expect(silent.advice.hasPrefix("It didn't answer. To reach its menu, press ⌃F8 "))

    let refused = StartingCopy(.nobody)
    #expect(!refused.start())
    #expect(refused.titles == ["Arpino couldn't start"])
}

@MainActor
@Test("macOS gives the name to one port, and its owner answers until the name is free again")
func realPortHasOneOwner() async throws {
    let name = "works.merisi.arpino.tests.\(UUID().uuidString)"
    let ask: @Sendable () async -> Guard.Reply = { await Task.detached { Guard.ask(name) }.value }
    #expect(await ask() == .nobody)
    let answer = Guard.Answer(processIdentifier: 7, build: version100, isQuitting: true)
    var owner = Guard.Port(name: name) { answer }
    #expect(owner != nil)
    #expect(Guard.Port(name: name) { answer } == nil)
    #expect(await ask() == .answer(answer))
    owner = nil
    #expect(await ask() == .nobody)
}

// MARK: - A running copy that was replaced on the disk

/// Puts an app with this version at the path, after the one that was there has moved to the Trash.
private func install(_ version: Build?, at app: URL) throws {
    let files = FileManager.default
    if files.fileExists(atPath: app.path) {
        try files.moveItem(at: app, to: app.deletingLastPathComponent().appendingPathComponent(UUID().uuidString))
    }
    let contents = app.appendingPathComponent("Contents", isDirectory: true)
    try files.createDirectory(at: contents, withIntermediateDirectories: true)
    var info: [String: Any] = ["CFBundleIdentifier": official]
    info["CFBundleShortVersionString"] = version?.version
    info["CFBundleVersion"] = version?.number
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: contents.appendingPathComponent("Info.plist"))
}

@Test("The running copy notices any other version or build in its place on the disk")
func replacedCopyIsNoticed() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = folder.appendingPathComponent("Arpino.app", isDirectory: true)
    #expect(!MacReplacedCopyNotice.bundleWasReplaced(running: version100, bundleURL: app))

    try install(version100, at: app)
    #expect(!MacReplacedCopyNotice.bundleWasReplaced(running: version100, bundleURL: app))
    #expect(!MacReplacedCopyNotice.bundleWasReplaced(running: nil, bundleURL: app))
    for other in [version101, build("1.0.0", "2"), build("0.9.0", "0"),
                  build("1.0.0", "0")] {
        try install(other, at: app)
        #expect(MacReplacedCopyNotice.bundleWasReplaced(running: version100, bundleURL: app), "\(other)")
    }
    try install(nil, at: app)
    #expect(!MacReplacedCopyNotice.bundleWasReplaced(running: version100, bundleURL: app))

    // The words are also right after a return to an older version.
    #expect(MacReplacedCopyNotice.line
        == "A different version of Arpino was installed. Quit Arpino, then open it again.")
}
