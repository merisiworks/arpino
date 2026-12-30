import Testing
@testable import ArpinoCore

/// While a password is typed, nobody uses the name of a control. macOS does not tell when that begins, so Arpino asks
/// right before each use of a name, and with each key. Quick Mode then closes, and the names go with it.
@Suite("The names of controls while a password is typed")
struct QuickModeSecureTypingTests {
    // MARK: Asking

    @Test("Arpino asks right before each use of a name")
    func question() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode(), password = PasswordField(on: stage)
        let names = try password.countNames { try searchForExport(search, on: stage) }
        #expect(names.all > 10 && names.withoutAsking == 0)
        // The count itself works. Nobody asks before this one.
        #expect(password.countNames { _ = QuickModeSearch.fold("Export") }.withoutAsking == 1)
    }

    @Test("Whichever of these questions meets the password, no name is used from then on, and nothing is clicked")
    func everyQuestion() throws {
        let stage = RuntimeStage(), counted = PasswordField(on: stage)
        try searchForExport(stage.beginQuickMode(), on: stage)
        #expect(counted.questions > 20)
        for question in 0..<counted.questions {
            let stage = RuntimeStage(), password = PasswordField(on: stage)
            let search = try stage.beginQuickMode()
            password.begins(with: question)
            let names = try password.countNames {
                try searchForExport(search, on: stage)
                if password.isTyped { stage.tap("PageDown") }
            }
            #expect(names.withoutAsking == 0, "question \(question)")
            if password.isTyped { #expect(stage.frame == nil, "question \(question)") }
            stage.tap("Escape")
            stage.expectAtRest()
            #expect(stage.pointer.events.isEmpty)
        }
    }

    @Test("Making the labels uses each name only once, to prepare the search")
    func labels() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode(), password = PasswordField(on: stage)
        #expect(try password.countNames { try search.find(.named) }.all == 3)
    }

    // MARK: The mode closes

    /// What the person has done in Quick Mode when the password begins.
    enum Moment: CaseIterable {
        case controlsAreSearched, nameIsTypedBeforeThem, labelsAreShown, areasAreShown, nameIsTyped
        case controlIsFound, clickKeyIsDown, checkboxesArePicked

        func begin(on stage: RuntimeStage) throws {
            let search = try stage.beginQuickMode()
            switch self {
            case .controlsAreSearched: break
            case .nameIsTypedBeforeThem: stage.tap("Slash", "E")
            case .labelsAreShown: try search.find(.named)
            case .areasAreShown: stage.tap("Tab")
            case .nameIsTyped, .controlIsFound, .clickKeyIsDown:
                try search.find(.named)
                stage.tap("Slash", "E")
                if self != .nameIsTyped { stage.tap("X") }
                if self == .clickKeyIsDown { stage.press("Space") }
            case .checkboxesArePicked:
                try search.find(.init(count: 2, roles: [.checkBox, .checkBox]))
                stage.tap("B", "A")
            }
            stage.settle()
        }
    }

    @Test("The next key closes Quick Mode without a use of any name, and the search forgets the names too",
          arguments: Moment.allCases, [
              .down("E"), .down("A"), .down("Slash"), .down("Delete"), .down("PageUp"), .down("Space"), .down("Return"),
              .up("Space"), .repeated("Space"),
          ] as [KeyEvent])
    func nextKey(moment: Moment, key: KeyEvent) throws {
        let stage = RuntimeStage()
        try moment.begin(on: stage)
        let password = PasswordField(on: stage)
        #expect(stage.frame?.quickMode != nil)
        password.isTyped = true
        #expect(password.countNames { stage.send(key) }.all == 0)
        #expect(stage.frame == nil && stage.status == .ready && stage.controls.checks.isEmpty)
        #expect(stage.controls.searches.allSatisfy { stage.controls.endedSessions.contains($0.session) })
        password.isTyped = false
        stage.expectAtRest()
        #expect(stage.pointer.requests.isEmpty)
    }

    /// The search can have met the password before the runtime does, and the password can be over by then.
    @Test("If a password is typed when the controls are found, Quick Mode closes too", arguments: [true, false])
    func laterControls(searchHasMetIt: Bool) throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode(), password = PasswordField(on: stage)
        stage.tap("Slash", "E", "X")
        password.isTyped = !searchHasMetIt
        #expect(try password.countNames {
            if searchHasMetIt { search.end(.typingIsProtected) } else { try search.find(.named) }
        }.all == 0)
        stage.expectAtRest()
        #expect(stage.status == .ready)
    }

    // MARK: The overlay

    @Test("The overlay asks once more before it shows what a search has found. The labels need no question")
    func lastLookOfTheOverlay() throws {
        let stage = RuntimeStage(), password = PasswordField(on: stage)
        try stage.openQuickMode(.named)
        let labels = stage.frame?.quickMode
        stage.tap("Slash", "E")
        let search = stage.frame?.quickMode
        #expect(search?.mayBeShown == true)
        password.isTyped = true
        #expect(labels?.mayBeShown == true && search?.mayBeShown == false)
    }

    @Test("If the overlay refuses a frame of the search for that reason, the mode only closes")
    func refusedFrame() throws {
        let stage = RuntimeStage(), password = PasswordField(on: stage)
        try stage.openQuickMode(.named)
        stage.screen.holdAnswers()
        stage.tap("Slash", "E")
        password.isTyped = true
        #expect(stage.screen.frames.last?.quickMode?.mayBeShown == false)
        stage.screen.answerAll(visible: false)
        stage.expectAtRest()
    }

    // MARK: A click that is on its way

    @Test("If the password begins while the app is asked about a named control, nothing is clicked", arguments: [
        TargetChecks.Answer.isThere, .hasChanged, .unknown,
    ])
    func controlIsChecked(answer: TargetChecks.Answer) throws {
        let stage = RuntimeStage(), password = PasswordField(on: stage)
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E", "X", "Space")
        password.isTyped = true
        #expect(password.countNames {
            stage.controls.checks.last?.end(answer)
            stage.settle()
        }.all == 0)
        // Without a no of the app, it is the kernel that refuses, and then the mode closes.
        #expect((stage.phase == .ready) == (answer == .isThere))
        stage.tap("T")
        stage.expectAtRest()
        #expect(stage.pointer.events.isEmpty)
    }

    @Test("Nothing is clicked if the password begins right before the button goes down",
          arguments: [nil, "PageUp", "T", "Space"])
    func lastLook(key: String?) throws {
        let stage = RuntimeStage(), password = PasswordField(on: stage)
        stage.controls.looks.holdLastLooks()
        try stage.openQuickMode(.named)
        stage.tap("D", "Space")
        try stage.confirmControl()
        password.isTyped = true
        if let key { stage.tap(key) }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == [.move(to: DesktopPoint(x: 365, y: 198))] && stage.status == .ready)
        stage.expectAtRest()
    }

    @Test("If the password begins while the click key comes up, Quick Mode closes at once")
    func releaseOfTheClickKey() throws {
        /// Lets go of the key. The password begins with one of the questions that Arpino asks because of that.
        func release(with question: Int?) throws -> (stage: RuntimeStage, password: PasswordField, questions: Int) {
            let stage = RuntimeStage(), password = PasswordField(on: stage)
            try stage.openQuickMode(.named)
            stage.tap("Slash", "E", "X")
            stage.press("Space")
            let before = password.questions
            if let question { password.begins(with: question) }
            stage.release("Space")
            stage.settle()
            return (stage, password, password.questions - before)
        }
        let questions = try release(with: nil).questions
        #expect(questions > 1)
        for question in 0..<questions {
            let (stage, password, _) = try release(with: question)
            #expect(password.isTyped && stage.frame == nil && stage.status == .ready, "question \(question)")
            stage.expectAtRest()
        }
    }

    // MARK: Several checkboxes

    @Test("A click on one of several checkboxes does not come once a password is typed", arguments: [false, true])
    func clickOfAPicking(pointerIsThere: Bool) throws {
        let (stage, password) = try picking()
        stage.tap("Space")
        if pointerIsThere {
            stage.controls.looks.beforeThePress.once { password.isTyped = true }
        } else {
            password.isTyped = true
        }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == (pointerIsThere ? [.move(to: DesktopPoint(x: 185, y: 198))] : []))
        stage.expectAtRest()
    }

    /// System Settings asks for a password after some of them.
    @Test("If the click on a checkbox opens a password field, the labels do not come back")
    func labelsAfterTheClick() throws {
        let (stage, password) = try picking()
        stage.tap("Space")
        stage.pointer.beforeFinish.once { password.isTyped = true }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 185, y: 198)) && stage.frame == nil)
        stage.expectAtRest()
    }

    // MARK: Helpers

    /// The controls are found. The person searches, changes the action, corrects the text and asks for the control. In
    /// the end, it has changed.
    private func searchForExport(_ search: ManualControlSearches.Search, on stage: RuntimeStage) throws {
        try search.find(.named)
        stage.settle()
        stage.tap("Slash", "E", "X", "PageUp", "Delete", "X", "Space")
        stage.controls.checks.last?.end(.hasChanged)
        stage.settle()
    }

    /// One checkbox without a name is chosen, and more shall follow it.
    private func picking() throws -> (RuntimeStage, PasswordField) {
        let stage = RuntimeStage(), password = PasswordField(on: stage)
        try stage.openQuickMode(.init(roles: [.checkBox]))
        stage.tap("B", "A")
        return (stage, password)
    }
}

/// Stands in for macOS, which knows whether a password is typed. It also counts how often Arpino uses the name of a
/// control.
private final class PasswordField: Sendable {
    private struct State {
        var isTyped = false
        var questions = 0
        /// The password begins with this question.
        var first = Int.max
        /// Arpino has asked, the answer was no, and no name was used since.
        var hasJustAsked = false
        var names = (all: 0, withoutAsking: 0)
    }

    private let state = Locked(State())

    init(on stage: RuntimeStage) {
        stage.kernel.setProtectedInputProbe { [state] in
            state.update {
                if $0.questions == $0.first { $0.isTyped = true }
                $0.questions += 1
                $0.hasJustAsked = !$0.isTyped
                return $0.isTyped
            }
        }
    }

    var isTyped: Bool {
        get { state.value.isTyped }
        set { state.update { $0.isTyped = newValue; $0.hasJustAsked = false } }
    }

    /// How often Arpino has asked so far.
    var questions: Int { state.value.questions }

    /// The password begins with one of the next questions.
    func begins(with question: Int) { state.update { $0.first = $0.questions + question } }

    /// Counts the names that this action uses, and those of them that it uses without asking right before.
    func countNames(_ action: () throws -> Void) rethrows -> (all: Int, withoutAsking: Int) {
        state.update { $0.names = (0, 0); $0.hasJustAsked = false }
        try QuickModeSearch.$nameUseObserver.withValue({ [state] in
            state.update {
                $0.names.all += 1
                if !$0.hasJustAsked { $0.names.withoutAsking += 1 }
                $0.hasJustAsked = false
            }
        }, operation: action)
        return state.value.names
    }
}
