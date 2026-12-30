import Foundation
import Testing
@testable import ArpinoCore

/// What the status of Quick Mode says: what is so now, and what the keys do. VoiceOver reads all of it. The overlay
/// shows a shorter text, and without the on-screen hints only what is so now.
@Suite("The words of Quick Mode")
struct QuickModeWordsTests {
    /// What the status says after some keys.
    struct Words: Sendable, CustomTestStringConvertible {
        var controls = ManualControlSearches.Controls.named
        var clicksAreOn = true
        let keys: String
        /// What VoiceOver reads.
        let spoken: String
        /// Nil if it is the same.
        var onScreen: String?
        let withoutHints: String

        var testDescription: String { keys.isEmpty ? "nothing typed" : keys }
    }

    private static let checkboxes = ManualControlSearches.Controls(count: 2, roles: [.checkBox, .button])
    private static let sameName = ManualControlSearches.Controls(count: 3, names: ["Edit", "Edit", "Edit page"])
    /// The app has told only two of the three names.
    private static let missingName = ManualControlSearches.Controls(
        count: 3, names: ["Save As…", "Open"], hasAllNames: false)
    /// The window can have more controls than these.
    private static let partOfAWindow = ManualControlSearches.Controls(
        count: 2, names: ["Save As…", "Open"], isComplete: false)

    // MARK: Labels

    @Test("Before anything is typed, the screen shows only the keys that a newcomer would not guess", arguments: [
        Words(keys: "", spoken:
            "Quick Mode · Type a label, or / to search · Tab to choose an area · Return: Click · Escape to close",
            onScreen: "/ to search · Tab to choose an area", withoutHints: ""),
        // Without a name there is nothing to search.
        Words(controls: .oneButton, keys: "", spoken:
            "Quick Mode · Type a label · Tab to choose an area · Return: Click · Escape to close",
            onScreen: "Tab to choose an area", withoutHints: ""),
        // Another action than a click is always on screen.
        Words(keys: "PageUp", spoken:
            "Quick Mode · Type a label, or / to search · Tab to choose an area · Return: Move · Escape to close",
            onScreen: "/ to search · Tab to choose an area · Return: Move", withoutHints: "Move"),
        Words(controls: checkboxes, keys: "", spoken:
            "Quick Mode · Type a label · Tab to choose an area · B to keep picking checkboxes · Return: Click"
                + " · Escape to close",
            onScreen: "Tab to choose an area · B to keep picking checkboxes", withoutHints: ""),
        Words(controls: checkboxes, keys: "B", spoken:
            "Quick Mode · Type a label · Tab to choose an area · B to stop · Picking checkboxes · Return: Click"
                + " · Escape to close",
            onScreen: "Tab to choose an area · B to stop · Picking checkboxes", withoutHints: "Picking checkboxes"),
    ])
    func opening(words: Words) throws { try check(words) }

    @Test("After a letter, the status says what is typed and what the click keys do", arguments: [
        Words(keys: "A", spoken:
            "Quick Mode · Typed A · Space to click · Z to double-click · N to right-click · X to middle-click"
                + " · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Typed A · Click"),
        // No label begins with F.
        Words(keys: "F", spoken:
            "Quick Mode · Typed F · No matches · Delete to correct · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Typed F · No matches · Delete to correct · Click"),
    ])
    func label(words: Words) throws { try check(words) }

    // MARK: Names

    @Test("During a search, the status shows its text", arguments: [
        Words(keys: "Slash", spoken:
            "Quick Mode · Type a name without spaces · Delete for the labels · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Click"),
        // All three names have an E, but only Export has an X.
        Words(keys: "Slash E", spoken:
            "Quick Mode · Search e · Keep typing · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Search e · Click"),
        Words(keys: "Slash E X", spoken:
            "Quick Mode · Search ex · Space to click · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Search ex · Click"),
        Words(keys: "Slash E X Q", spoken:
            "Quick Mode · Search exq · No matches · Delete to correct · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Search exq · No matches · Delete to correct · Click"),
        Words(keys: "Slash Slash", spoken:
            "Quick Mode · Type the whole name without spaces · Delete to go back · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Click"),
        Words(keys: "Slash Slash E X", spoken:
            "Quick Mode · Exact name ex · Keep typing · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Exact name ex · Click"),
        // Only a label can tell two of these apart.
        Words(controls: sameName, keys: "Slash E D I T", spoken:
            "Quick Mode · Search edit · Several controls have this name · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Search edit · Several controls have this name · Click"),
        Words(controls: missingName, keys: "Slash S", spoken:
            "Quick Mode · Search s · Keep typing · Some names are missing · Return: Click · Escape to close",
            withoutHints: "Quick Mode · Search s · Some names are missing · Click"),
        Words(controls: missingName, keys: "Slash Slash O P E N", spoken:
            "Quick Mode · Exact name open · There may be another one · Some names are missing · Return: Click"
                + " · Escape to close",
            withoutHints: "Quick Mode · Exact name open · There may be another one · Some names are missing · Click"),
        Words(controls: partOfAWindow, keys: "Slash Slash O P E N", spoken:
            "Quick Mode · Exact name open · There may be another one · Some controls have no label · Return: Click"
                + " · Escape to close",
            withoutHints:
                "Quick Mode · Exact name open · There may be another one · Some controls have no label · Click"),
        // Nobody can see the whole name here, but Delete works on its end.
        Words(keys: "Slash " + Array(repeating: "A", count: 24).joined(separator: " ") + " Q", spoken:
            "Quick Mode · Search …aaaaaaaaaaaaaaaaaaaaaaq · No matches · Delete to correct · Return: Click"
                + " · Escape to close",
            withoutHints: "Quick Mode · Search …aaaaaaaaaaaaaaaaaaaaaaq · No matches · Delete to correct · Click"),
    ])
    func search(words: Words) throws { try check(words) }

    @Test("If the keys that click type a letter, Return clicks during a search, whatever it does otherwise")
    func lettersAsClickKeys() throws {
        let stage = RuntimeStage(try .testing(
            ["actions.click": "P", "actions.confirm": "I", "actions.rightClick": "Return"]))
        try stage.openQuickMode(.named)
        stage.tap("D")
        #expect(stage.quickStatus.contains("P to click") && stage.quickStatus.contains("I: Click"))
        stage.tap("Delete", "Slash", "E", "X", "P")
        #expect(stage.quickStatus == "Quick Mode · Search exp · Return: Click · Escape to close")
        #expect(stage.chosenLabel == "D" && stage.controls.checks.isEmpty)
        stage.tap("Return")
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 365, y: 198)))
        stage.expectAtRest()
    }

    @Test("If only one of the two keys types a letter, the status names the other one", arguments: [
        (ActionCommand.click, "Quick Mode · Search ex · Return: Click · Escape to close"),
        (.confirm, "Quick Mode · Search ex · Space to click · Click · Escape to close"),
    ])
    func oneLetterAsAClickKey(command: ActionCommand, status: String) throws {
        let stage = RuntimeStage(try .testing([command.settingsPlace: "P"]))
        try stage.openQuickMode(.named)
        stage.tap("Slash", "E", "X")
        #expect(stage.quickStatus == status)
    }

    @Test("If the control that fits has no label, the status says that and nothing more general")
    func controlWithoutLabel() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        let names = quickColors.indices.map { "color \($0)" }
        search.end(.complete(quickRequest(
            named: names, on: quickColors, session: search.session, scope: ManualWindow.frame)))
        #expect(stage.quickStatus.contains("Some controls have no label"))
        let labels = stage.labels, hints = try quickCatalog(quickColors).hints
        let missing = try #require(hints.firstIndex { !labels.contains($0.labelText) })
        stage.tap("Slash", "Slash")
        for key in "COLOR\(missing)" { stage.tap(String(key)) }
        #expect(stage.quickStatus == "Quick Mode · Exact name color\(missing) · This control has no label"
            + " · Return: Click · Escape to close")
        #expect(stage.chosenLabel == nil)
    }

    /// The labels leave room for the longest one, and they are placed only once.
    @Test("The room for the status is enough for every text of a search")
    func roomForASearch() throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(Self.missingName)
        let labels = try #require(stage.runtime.lock.withLock { stage.runtime.openSession?.quickMode?.typing })
        let words = QuickModeStatus(
            actionKeys: .defaults, clicksAreOn: true, action: .primaryClick, isContinuous: false, isInArea: false)
        let room = try #require(words.texts(for: labels).map(\.count).max())
        stage.tap("Slash", "Slash")
        for key in ["S", "Q"] + Array(repeating: "A", count: 30) {
            stage.tap(key)
            #expect(try #require(stage.frame?.quickMode).statusText(showingHints: true).count <= room)
        }
    }

    /// The new labels come with the reason why the last click was not made.
    @Test("The room for the status is enough for the reason of a refused click",
          arguments: [QuickModeStatus.controlChanged, QuickModeStatus.appDidNotAnswer])
    func roomForARefusal(reason: String) throws {
        let stage = RuntimeStage()
        try stage.openQuickMode(.named)
        let labels = try #require(stage.runtime.lock.withLock { stage.runtime.openSession?.quickMode?.typing })
        var words = QuickModeStatus(
            actionKeys: .defaults, clicksAreOn: true, action: .primaryClick, isContinuous: false, isInArea: false)
        let others = words.texts(for: labels)
        words.refusal = reason
        let texts = words.texts(for: labels)
        #expect(texts.count == others.count && texts.allSatisfy { $0.contains(reason) })
    }

    // MARK: What is missing

    @Test("While clicks are off, the status says so and names no key that would click", arguments: [
        Words(clicksAreOn: false, keys: "", spoken:
            "Quick Mode · Type a label, or / to search · Tab to choose an area"
                + " · Clicks off · Turn on Pointer Actions in the menu · Escape to close",
            onScreen: "/ to search · Tab to choose an area · Clicks off", withoutHints: "Clicks off"),
        Words(clicksAreOn: false, keys: "A", spoken:
            "Quick Mode · Typed A · Clicks off · Turn on Pointer Actions in the menu · Escape to close",
            onScreen: "Quick Mode · Typed A · Clicks off · Escape to close",
            withoutHints: "Quick Mode · Typed A · Clicks off"),
        // No checkbox can be picked either.
        Words(controls: checkboxes, clicksAreOn: false, keys: "B", spoken:
            "Quick Mode · Type a label · Tab to choose an area"
                + " · Clicks off · Turn on Pointer Actions in the menu · Escape to close",
            onScreen: "Tab to choose an area · Clicks off", withoutHints: "Clicks off"),
    ])
    func clicksOff(words: Words) throws { try check(words) }

    @Test("While Arpino looks for the controls, the status says so")
    func loading() throws {
        let stage = RuntimeStage()
        try stage.beginQuickMode()
        #expect(stage.quickStatus == "Quick Mode · Loading controls… · Tab to choose an area")

        let clicksOff = RuntimeStage(clicksAreOn: false)
        try clicksOff.beginQuickMode()
        #expect(clicksOff.quickStatus == "Quick Mode · Loading controls…"
            + " · Clicks off · Turn on Pointer Actions in the menu · Tab to choose an area")
    }

    @Test("If the app hides some controls, the status says that they have no label")
    func missingLabels() throws {
        let stage = RuntimeStage(), search = try stage.beginQuickMode()
        let found = try ManualControlSearches.Controls.named.request(for: search)
        search.end(.complete(QuickModeCatalogRequest(
            sessionGeneration: search.session, requestGeneration: 1, scope: found.scope, candidates: found.candidates,
            isComplete: false)))
        for key in ["PageUp", "A"] {
            #expect(stage.frame?.quickMode?.statusText(showingHints: false).contains("Some controls have no label")
                == true)
            stage.tap(key)
        }
        #expect(stage.quickStatus.hasPrefix("Quick Mode · Typed A · Some controls have no label · "))
    }

    // MARK: Helpers

    private func check(_ words: Words) throws {
        let stage = RuntimeStage(clicksAreOn: words.clicksAreOn)
        try stage.openQuickMode(words.controls)
        for key in words.keys.split(separator: " ") { stage.tap(String(key)) }
        let quick = try #require(stage.frame?.quickMode)
        #expect(quick.statusText == words.spoken)
        #expect(quick.statusText(showingHints: true) == words.onScreen ?? words.spoken)
        #expect(quick.statusText(showingHints: false) == words.withoutHints)
    }
}
