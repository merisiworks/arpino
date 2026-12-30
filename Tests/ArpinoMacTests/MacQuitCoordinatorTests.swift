import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

/// An app that quits. The test answers for the kernel, the disk and the clock.
@MainActor
private final class QuittingApp {
    /// What AppKit was told.
    private(set) var replies: [Bool] = []
    private(set) var changes: [Bool] = []
    private(set) var terminations = 0
    /// The questions that wait for an answer.
    private(set) var releases: [@MainActor @Sendable (SafetyKernelShutdownResult) -> Void] = []
    private(set) var writes: [@MainActor (SettingsFileProblem?) -> Void] = []
    private(set) var deadlines: [(seconds: TimeInterval, pass: @MainActor () -> Void)] = []
    private(set) var questions: [MacQuitCoordinator.Question] = []
    /// Answers the question on the screen. Nil without one.
    private(set) var answer: (@MainActor (_ quits: Bool) -> Void)?
    private(set) var coordinator: MacQuitCoordinator!

    init() {
        coordinator = MacQuitCoordinator(app: .init(
            terminate: { [unowned self] in terminations += 1 },
            releaseEverything: { [unowned self] in releases.append($0) },
            finishWriting: { [unowned self] in writes.append($0) },
            ask: { [unowned self] in
                questions.append($0)
                answer = $1
            },
            closeQuestion: { [unowned self] in answer = nil },
            after: { [unowned self] in deadlines.append(($0, $1)) },
            didChange: { [unowned self] in changes.append(coordinator.isQuitting) },
            reply: { [unowned self] in replies.append($0) }))
    }

    /// The person presses a button of the question on the screen.
    func choose(quits: Bool) throws {
        let answer = try #require(answer)
        answer(quits)
    }
}

@MainActor
@Suite("Quitting")
struct MacQuitCoordinatorTests {
    private let app = QuittingApp()

    @Test("First every button is up, then the settings are written, and then the app ends")
    func order() {
        app.coordinator.quit()
        #expect(app.terminations == 1 && !app.coordinator.isQuitting, "AppKit has not asked yet")
        #expect(!app.coordinator.requestTermination())
        #expect(app.coordinator.isQuitting && app.releases.count == 1 && app.writes.isEmpty)
        app.releases[0](.safeToTerminate)
        #expect(app.writes.count == 1 && app.replies.isEmpty)
        app.writes[0](nil)
        #expect(app.replies == [true] && app.coordinator.failure == nil && app.changes == [true])
        #expect(app.coordinator.requestTermination(), "Everything is done")
    }

    @Test("While AppKit waits, a second Quit does not reach it, and starts nothing")
    func secondQuit() {
        _ = app.coordinator.requestTermination()
        app.coordinator.quit()
        #expect(app.terminations == 0)
        #expect(!app.coordinator.requestTermination())
        app.releases[0](.safeToTerminate)
        app.coordinator.quit()
        #expect(!app.coordinator.requestTermination())
        #expect(app.releases.count == 1 && app.terminations == 0 && app.replies.isEmpty)
    }

    @Test("Without a confirmation in time, the app stays open and says so. The next Quit begins again")
    func lateRelease() {
        _ = app.coordinator.requestTermination()
        #expect(app.deadlines.map(\.seconds) == [MacQuitCoordinator.releaseLimit])
        app.deadlines[0].pass()
        #expect(app.coordinator.failure == .releaseIsLate && app.replies == [false] && app.changes == [true, false])

        // The answer to the first question comes now. It says nothing about the second attempt.
        _ = app.coordinator.requestTermination()
        #expect(app.coordinator.failure == nil)
        app.releases[0](.safeToTerminate)
        app.deadlines[0].pass()
        #expect(app.writes.isEmpty && app.replies == [false])
        app.releases[1](.safeToTerminate)
        app.writes[0](nil)
        #expect(app.replies == [false, true] && app.coordinator.failure == nil)
    }

    @Test("If a button may still be down, the app stays open")
    func failedRelease() {
        _ = app.coordinator.requestTermination()
        app.releases[0](.unsafeToTerminate)
        #expect(app.coordinator.failure == .releaseFailed && app.replies == [false] && !app.coordinator.isQuitting)
        app.deadlines[0].pass()
        #expect(app.coordinator.failure == .releaseFailed && app.replies.count == 1)
    }

    // MARK: The settings

    /// The buttons are up, and the settings are on their way to the file.
    private func quitWhileWriting() {
        _ = app.coordinator.requestTermination()
        app.releases[0](.safeToTerminate)
    }

    @Test("If the disk takes long, the person can wait. The question comes again, and goes when the file is written")
    func waiting() throws {
        quitWhileWriting()
        app.deadlines[0].pass()
        #expect(app.questions.isEmpty, "the limit for the release does not count any more")
        #expect(app.deadlines.map(\.seconds) == [MacQuitCoordinator.releaseLimit, MacQuitCoordinator.writingLimit])
        app.deadlines[1].pass()
        #expect(app.questions == [.settingsTakeLong] && app.replies.isEmpty)
        try app.choose(quits: false)
        #expect(app.deadlines.count == 3 && app.replies.isEmpty)
        app.deadlines[2].pass()
        #expect(app.questions == [.settingsTakeLong, .settingsTakeLong])
        app.writes[0](nil)
        #expect(app.answer == nil && app.replies == [true])
    }

    @Test("If the disk takes long, the person can quit without the last change")
    func quittingAnyway() throws {
        quitWhileWriting()
        app.deadlines[1].pass()
        try app.choose(quits: true)
        #expect(app.replies == [true] && app.answer == nil)
        app.writes[0](.readOnly)
        #expect(app.replies == [true] && app.questions.count == 1)
    }

    @Test("If a change is not in the file, the person reads why before Arpino ends", arguments: [false, true])
    func lostChange(afterTheFirstQuestion: Bool) throws {
        quitWhileWriting()
        if afterTheFirstQuestion { app.deadlines[1].pass() }
        app.writes[0](.readOnly)
        #expect(app.questions.last == .changeIsLost(.readOnly) && app.replies.isEmpty)
        let count = app.questions.count
        if !afterTheFirstQuestion { app.deadlines[1].pass() }
        #expect(app.questions.count == count, "nothing takes its place")
        try app.choose(quits: true)
        #expect(app.replies == [true] && app.answer == nil)
    }
}

@MainActor
@Suite("The questions of a Quit")
struct QuitAlertTests {
    /// The alert that would be on the screen, and the answers.
    @MainActor
    private final class Screen {
        private(set) var alert: NSAlert?
        private(set) var answers: [Bool] = []
        private(set) lazy var questions = QuitAlert { [unowned self] in alert = $0 }

        func ask(_ question: MacQuitCoordinator.Question) throws -> NSAlert {
            questions.ask(question) { [unowned self] in answers.append($0) }
            return try #require(alert)
        }
    }

    @Test("A person can wait for the settings or quit without them, and waiting is the safe default")
    func settingsTakeLong() throws {
        let screen = Screen()
        for (index, quits) in [false, true].enumerated() {
            let alert = try screen.ask(.settingsTakeLong)
            #expect(alert.messageText == "Arpino is still saving your settings.")
            #expect(alert.buttons.map(\.title) == ["Keep Waiting", "Quit Anyway"])
            #expect(alert.buttons.map(\.keyEquivalent) == ["\r", ""])
            alert.buttons[index].performClick(nil)
            #expect(screen.answers.last == quits)
        }
    }

    @Test("A person reads why a change is lost, and can only quit")
    func changeIsLost() throws {
        let screen = Screen(), alert = try screen.ask(.changeIsLost(.system(ENOSPC)))
        #expect(alert.messageText == "Not all changes to your settings are saved.")
        #expect(alert.informativeText.contains("No space left on device"))
        #expect(alert.buttons.map(\.title) == ["Quit"])
        alert.buttons[0].performClick(nil)
        #expect(screen.answers == [true])
    }

    /// The person holds the mouse on a button while the question changes.
    @Test("A button of a closed question answers nothing, also not the question after it")
    func closing() throws {
        let screen = Screen(), first = try screen.ask(.settingsTakeLong)
        let second = try screen.ask(.changeIsLost(.readOnly))
        first.buttons.forEach { $0.performClick(nil) }
        #expect(screen.answers.isEmpty)
        second.buttons[0].performClick(nil)
        #expect(screen.answers == [true])

        let last = try screen.ask(.settingsTakeLong)
        screen.questions.close()
        last.buttons.forEach { $0.performClick(nil) }
        #expect(screen.answers == [true])
    }
}
