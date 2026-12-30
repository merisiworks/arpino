import Foundation
import Testing
@testable import ArpinoCore

/// `docs/keyboards.md` has macros to copy. A keyboard sends their keys one after the other and does not look at the
/// screen. So each macro is typed here as the document has it, without a pause that it does not have itself.
@Suite("The macros in the documents")
struct MacroTests {
    private enum Step { case key(String), pause(Duration) }

    /// The macros in the order of the document. The first two click a spot, the third one drags, and the last one
    /// clicks a control by its name. The keyboard sends every part of a macro, so an unknown part is an error.
    private static func macro(_ index: Int) throws -> [Step] {
        let page = try String(contentsOf: RepositoryFiles.root.appending(path: "docs/keyboards.md"), encoding: .utf8)
        let macros = page.matches(of: /SEND_STRING\((.+)\);/)
        try #require(macros.count == 4 && page.ranges(of: "SEND_STRING").count == 4)
        var rest = macros[index].1, steps: [Step] = []
        while !rest.isEmpty {
            let part = try #require(
                rest.prefixMatch(of: /(?:SS_TAP\(X_(\w+)\)|SS_DELAY\((\d+)\)|"([a-z]+)")(?: +|$)/), "\(rest)")
            rest = rest[part.range.upperBound...]
            if let name = part.1 { steps.append(.key(key(name))) }
            if let time = part.2.flatMap({ Int($0) }) { steps.append(.pause(.milliseconds(time))) }
            steps += (part.3 ?? "").map { .key($0.uppercased()) }
        }
        return steps
    }

    /// QMK writes some keys in another way.
    private static func key(_ name: Substring) -> String {
        switch name {
        case "SPACE": "Space"
        case "SLASH": "Slash"
        default: String(name)
        }
    }

    /// The person with the keyboard. The settings are the ones that the document asks for.
    private static func stage(isGuided: Bool = true) throws -> RuntimeStage {
        RuntimeStage(
            try .testing(["shortcuts.grid": "F13", "shortcuts.quickMode": "F16", "shortcuts.freeMode": "F17"]),
            isGuided: isGuided)
    }

    private static let spot = DesktopPoint(x: 776, y: 640)

    /// Types a key of a macro without a pause. The app in front must never get one.
    private static func type(_ key: String, on stage: RuntimeStage) {
        for event in [KeyEvent.down(key), .up(key)] { #expect(stage.meanwhile(event) == .consume, "\(event)") }
    }

    @Test("The first macro clicks the spot of its three letters, and so does the second one without Target guidance",
          arguments: [(0, true), (1, false)])
    func click(index: Int, isGuided: Bool) throws {
        let stage = try Self.stage(isGuided: isGuided)
        for case .key(let key) in try Self.macro(index) { Self.type(key, on: stage) }
        stage.settle()
        #expect(stage.pointer.primitives == .click(at: Self.spot))
        stage.expectAtRest()
    }

    /// It has a space. After the third key, that one would be for the app in front.
    @Test("Without Target guidance, the third key of the first macro clicks already")
    func spaceTooMuch() throws {
        let stage = try Self.stage(isGuided: false)
        for case .key(let key) in try Self.macro(0).dropLast() { stage.tap(key) }
        #expect(stage.pointer.primitives == .click(at: Self.spot))
        #expect(stage.press("Space") == .passThrough)
    }

    @Test("The macro for a drag takes the item to the square under G and H, with Target guidance and without it",
          arguments: [true, false])
    func drag(isGuided: Bool) throws {
        let stage = try Self.stage(isGuided: isGuided)
        for case .key(let key) in try Self.macro(2) { Self.type(key, on: stage) }
        stage.settle()
        #expect(stage.pointer.pressPlaces == [Self.spot])
        #expect(stage.pointer.location == DesktopPoint(x: 495, y: 253))
        stage.expectAtRest()
    }

    // MARK: A control by its name

    typealias Buttons = ManualControlSearches.Controls

    @Test("The macro for a name clicks the button with exactly this name, whatever Return would do before that",
          arguments: [[], ["PageUp"], ["PageDown"], ["Slash", "E"]])
    func name(keysBefore: [String]) throws {
        let stage = try Self.stage()
        if !keysBefore.isEmpty { try stage.openQuickMode(.named) }
        for key in keysBefore { stage.tap(key) }
        try Self.typeName(on: stage) {
            try Buttons(count: 3, names: ["Don't Save", "Save As…", "Save"]).request(for: $0)
        }
        try stage.confirmControl()
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 365, y: 198)))
        stage.expectAtRest()
    }

    @Test("It clicks nothing if it is not certain that only one button has this name", arguments: [
        Buttons(count: 2, names: ["Don't Save", "Cancel"]), Buttons(count: 2, names: ["Save", "Save"]),
        // The app has not told the second name, or the window can have more buttons.
        Buttons(count: 2, names: ["Save"], hasAllNames: false),
        Buttons(count: 2, names: ["Save", "Cancel"], isComplete: false),
    ])
    func uncertainName(buttons: Buttons) throws {
        let stage = try Self.stage()
        try Self.typeName(on: stage) { try buttons.request(for: $0) }
        #expect(stage.controls.checks.isEmpty && stage.pointer.requests.isEmpty && stage.frame?.quickMode != nil)
    }

    /// When the first search ends without a single name.
    enum FirstAnswer: Int, CaseIterable { case beforeTheSlashes = 1, betweenThem, afterThem }

    /// A page can show its buttons later. By then, only the slashes say that the whole name must fit.
    @Test("If the names come only with a second search, no button with a longer name is clicked either",
          arguments: FirstAnswer.allCases, [true, false])
    func lateNames(answer: FirstAnswer, hasButtons: Bool) throws {
        let stage = try Self.stage()
        for (index, step) in try Self.macro(3).enumerated() {
            if index == answer.rawValue {
                try stage.windows.latest().find()
                let search = try stage.controls.latest()
                if hasButtons { try search.find(.init(count: 2)) } else { search.end(.empty) }
                stage.settle()
            }
            if index == FirstAnswer.afterThem.rawValue { stage.runtime.pageScrolled() }
            switch step {
            case .key(let key):
                Self.type(key, on: stage)
                stage.settle()
            case .pause(let time):
                try stage.controls.latest().find(.init(names: ["Don't Save"]))
                stage.advance(by: time)
            }
        }
        #expect(stage.quickStatus.contains("Exact name save") && stage.chosenLabel == nil)
        #expect(stage.controls.checks.isEmpty && stage.pointer.requests.isEmpty)
    }

    /// Such buttons are too close together for a label each.
    @Test("It also counts a button without a label", arguments: [true, false])
    func nameWithoutLabel(isOnlyOne: Bool) throws {
        func window(_ names: [String], _ search: ManualControlSearches.Search) -> QuickModeCatalogRequest {
            quickRequest(named: names, on: quickColors, session: search.session, scope: ManualWindow.frame)
        }
        var names = Array(repeating: "Other", count: quickColors.count)
        let other = try Self.stage(), search = try other.beginQuickMode()
        search.end(.complete(window(names, search)))
        let hints = try quickCatalog(quickColors).hints, labels = other.labels
        names[try #require(hints.firstIndex { labels.contains($0.labelText) })] = "Save"
        if !isOnlyOne { names[try #require(hints.firstIndex { !labels.contains($0.labelText) })] = "Save" }

        let stage = try Self.stage()
        try Self.typeName(on: stage) { window(names, $0) }
        #expect(stage.controls.checks.count == (isOnlyOne ? 1 : 0))
        #expect(stage.quickStatus.contains("Several controls have this name") == !isOnlyOne)
    }

    /// Types the macro. Arpino finds the buttons of the window during its pause.
    private static func typeName(
        on stage: RuntimeStage, in window: (ManualControlSearches.Search) throws -> QuickModeCatalogRequest
    ) throws {
        for step in try macro(3) {
            switch step {
            case .key(let key): type(key, on: stage)
            case .pause(let time):
                // In an open Quick Mode, the window is known already.
                if let search = stage.windows.all.last, search.isRunning { search.find() }
                let search = try stage.controls.latest()
                search.end(.complete(try window(search)))
                stage.settle()
                stage.advance(by: time)
            }
        }
        stage.settle()
    }
}
