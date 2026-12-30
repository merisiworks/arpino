import Testing
@testable import ArpinoCore

// What the tests of Quick Mode share.

extension RuntimeStage {
    /// Opens Quick Mode with its shortcut. The front window is there, and the search for its controls has begun.
    @discardableResult
    func beginQuickMode(
        in window: ManualWindow? = nil, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> ManualControlSearches.Search {
        open(.quick)
        try windows.latest(sourceLocation: sourceLocation).find(window)
        return try controls.latest(sourceLocation: sourceLocation)
    }

    /// The labels on screen, in the order of their controls.
    var labels: [String] { frame?.quickMode?.hints.map(\.text) ?? [] }
    /// The label of the chosen control.
    var chosenLabel: String? { frame?.quickMode?.hints.first(where: \.selected)?.text }
    /// The status of Quick Mode, as VoiceOver reads it.
    var quickStatus: String { frame?.quickMode?.statusText ?? "" }

    /// The app says that the chosen control is still where its label says. `isStillThere` is asked again before the
    /// press and right before each event.
    func confirmControl(
        isStillThere: @escaping @Sendable () -> Bool = { true }, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try #require(controls.checks.last, "no control is checked", sourceLocation: sourceLocation)
            .confirm(isStillThere: isStillThere)
        settle()
    }
}

extension ManualControlSearches.Controls {
    /// Three buttons with a name. Their labels are A, S and D, and only the last name has an X.
    static let named = Self(count: 3, names: ["Cancel", "Save As…", "Export"])
}
