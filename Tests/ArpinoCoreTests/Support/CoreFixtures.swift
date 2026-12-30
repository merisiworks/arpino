import Foundation
import Testing
@testable import ArpinoCore

extension GridSnapshot {
    /// An open grid with nothing chosen.
    static let fullGrid = GridEngine().snapshot
}

extension GridEngine {
    /// An open grid with the default keys.
    init(pointerSelection: PointerSelection = .default, gridResolution: GridResolution = .display) {
        self.init(pointerSelection: pointerSelection, gridResolution: gridResolution, keyMatrix: .defaults)
    }

    /// An open grid after these grid keys, one letter for each.
    static func after(_ letters: String) -> GridEngine {
        var grid = GridEngine()
        grid.choose(letters)
        return grid
    }

    /// Presses these grid keys, one letter for each. Returns what the last one did.
    @discardableResult
    mutating func choose(_ letters: String) -> GridDecision? {
        letters.map { handle(.selectionKey(String($0))) }.last
    }
}

extension NudgePresentation {
    var way: [Double] { [right, down] }
}

extension TargetCandidate {
    /// A control that is clicked in its middle.
    init(token: TargetCandidateToken, role: TargetControlRole, frame: DesktopRect) {
        let middle = DesktopPoint(x: frame.x + frame.width / 2, y: frame.y + frame.height / 2)
        self.init(token: token, role: role, frame: frame, point: frame.wholePoint(clamping: middle) ?? middle)
    }
}

extension OverlayFrame {
    /// The words as VoiceOver reads them, without the names of the grid and the display.
    var statusText: String { statusFragments.statusText() }

    /// What the drag key's drag does now, such as "Holding the item".
    var dragPhase: String? { dragStatus?.first?.text }

    /// The place of the mark on the desktop, to a millionth of a point. Nil if there is no mark.
    var markedPoint: DesktopPoint? {
        func place(_ part: Double, from start: Double, length: Double) -> Double {
            ((start + part * length) * 1_000_000).rounded() / 1_000_000
        }
        let frame = geometry.targetFrame
        return (gridRepeat?.target ?? guidance?.proposedPoint ?? reticle).map { mark in
            DesktopPoint(
                x: place(mark.x, from: frame.x, length: frame.width),
                y: place(mark.y, from: frame.y, length: frame.height))
        }
    }

    /// The same frame with another value, such as `frame.with(\.releaseActs, false)`.
    func with<Value>(_ field: WritableKeyPath<OverlayFrame, Value>, _ value: Value) -> OverlayFrame {
        var frame = self
        frame[keyPath: field] = value
        return frame
    }
}

extension OverlayQuickModeAnnotation {
    var statusText: String { statusFragments.statusText() }

    /// The text on screen, with or without the on-screen hints.
    func statusText(showingHints: Bool) -> String {
        statusFragments.statusText(showingHints: showingHints, compact: true)
    }
}

extension ArpinoSettings {
    /// The defaults, but with these values, such as `["nudge.step": 2]`.
    static func with(_ values: [SettingsPlace: JSONValue]) throws -> ArpinoSettings {
        try SettingsDocument.new.changed(by: .values(values)).settings
    }

}

extension SettingsDocument {
    init(_ text: String) throws(SettingsProblems) { try self.init(Data(text.utf8)) }

    var text: String { String(decoding: data, as: UTF8.self) }

    /// Everything that is wrong with a file with this text. Empty if Arpino accepts it.
    static func problems(in text: String) -> [SettingsProblem] {
        do throws(SettingsProblems) {
            _ = try SettingsDocument(text)
            return []
        } catch {
            return error.all
        }
    }
}

extension QuickModeTypingState {
    /// The labels use the default keys.
    static func begin(
        _ request: QuickModeCatalogRequest, nameGuard: QuickModeNameGuard = .unrestricted
    ) -> Result<QuickModeTypingState, QuickModeCatalogFailure> {
        begin(request, alphabet: GridKeyMatrix.defaults.hintAlphabet, nameGuard: nameGuard)
    }
}

extension GridKeyMatrix {
    static var defaults: GridKeyMatrix { ArpinoSettings.defaults.runtime.gridKeys }
}

extension KeyAssignments where Job == ActionCommand {
    static var defaults: ActionKeys { ArpinoSettings.defaults.runtime.actionKeys }
}

extension KeyAssignments where Job == FreeModeJob {
    static var defaults: FreeModeKeys { ArpinoSettings.defaults.runtime.freeMode.keys }
}

extension ActivationShortcuts {
    /// ⇧⌘Space opens the grid and ⌃⇧⌘Space opens Quick Mode.
    static let testing = ActivationShortcuts(
        grid: .press(KeyChord(physicalKey: "Space", modifiers: [.shift, .command])),
        quickMode: .press(KeyChord(physicalKey: "Space", modifiers: [.control, .shift, .command])))
}

extension DragControl {
    static let defaults = ArpinoSettings.defaults.runtime.dragControl!
}

extension ActivationShortcuts {
    /// How the person opens this mode. The settings of the test must have a shortcut for it.
    func of(_ mode: SessionMode) -> ActivationShortcut {
        switch mode {
        case .grid: grid
        case .quick: quickMode!
        case .free: freeMode!
        }
    }
}

extension ModifierActivationGesture {
    static let oneCommandTap = ModifierActivationGesture(modifier: .rightCommand, tap: .singleTap)
    static let twoCommandTaps = ModifierActivationGesture(modifier: .rightCommand, tap: .doubleTap)
    static let oneOptionTap = ModifierActivationGesture(modifier: .rightOption, tap: .singleTap)
    static let twoOptionTaps = ModifierActivationGesture(modifier: .rightOption, tap: .doubleTap)
}

extension RuntimeSettings {
    static let defaults = ArpinoSettings.defaults.runtime

    /// The defaults, but with key shortcuts, which need no clock, and without Guided.
    static let testing = try! testing([:])

    /// The settings for tests, but with these values, such as `["freeMode.closeAfterSeconds": 0]`.
    static func testing(_ values: [SettingsPlace: JSONValue]) throws -> RuntimeSettings {
        let forTests: [SettingsPlace: JSONValue] = [
            "shortcuts.grid": "shift+command+Space", "shortcuts.quickMode": "control+shift+command+Space",
            "controls.guided": false,
        ]
        return try ArpinoSettings.with(forTests.merging(values) { $1 }).runtime
    }

    /// The same settings, but these taps open their modes. A mode without a tap keeps the shortcut for tests.
    func withTaps(
        grid: ModifierActivationGesture? = nil, quick: ModifierActivationGesture? = nil,
        free: ModifierActivationGesture? = nil
    ) -> RuntimeSettings {
        var shortcuts = shortcuts
        if let grid { shortcuts.grid = .tap(grid) }
        if let quick { shortcuts.quickMode = .tap(quick) }
        if let free { shortcuts.freeMode = .tap(free) }
        return with(\.shortcuts, shortcuts)
    }

    /// The same settings with another value, such as `.testing.with(\.dragControl, nil)`.
    func with<Value>(_ field: WritableKeyPath<RuntimeSettings, Value>, _ value: Value) -> RuntimeSettings {
        var settings = self
        settings[keyPath: field] = value
        return settings
    }
}

extension RuntimeEnvironment {
    /// An environment with the settings for tests.
    init(
        configurationGeneration: UInt64, displaySnapshot: DisplaySnapshot, capability: Capability,
        theme: VisualTheme = .defaults
    ) {
        self.init(
            configurationGeneration: configurationGeneration, displaySnapshot: displaySnapshot, capability: capability,
            theme: theme, settings: .testing)
    }

    /// The same environment with another value, such as `.with(\.capability.clicksAreOn, true)`.
    func with<Value>(_ field: WritableKeyPath<RuntimeEnvironment, Value>, _ value: Value) -> RuntimeEnvironment {
        var environment = self
        environment[keyPath: field] = value
        return environment
    }
}

typealias WindowSearchResult = Result<any RuntimeWindow, RuntimeWindowFailure>

extension KeyMap {
    /// The keys of the settings for tests. Quick Mode is available.
    static func testing(
        generation: UInt64 = 7, settings: RuntimeSettings = .testing, opensQuickMode: Bool = true
    ) -> KeyMap {
        KeyMap(generation: generation, settings: settings, opensQuickMode: opensQuickMode)
    }
}
