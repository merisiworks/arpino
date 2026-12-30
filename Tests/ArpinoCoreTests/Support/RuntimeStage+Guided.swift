import Testing
@testable import ArpinoCore

// What the tests of Guided share.

extension ManualGuidedSearches {
    /// A button in the small cell of A, Y and H.
    static let button = (frame: DesktopRect(x: 1380, y: 14, width: 20, height: 20), point: DesktopPoint(x: 1390, y: 24))

    /// The newest search, around a spot or in a cell. The test fails if there is none.
    func latest(sourceLocation: SourceLocation = #_sourceLocation) throws -> Search {
        let newest = [searches.last, cellSearches.last].compactMap { $0 }.max { $0.query.attempt < $1.query.attempt }
        return try #require(newest, "Guided searches nothing", sourceLocation: sourceLocation)
    }

    /// The searches that the runtime has not ended, around a spot and in cells.
    var running: [Search] { (searches + cellSearches).filter { !endedAttempts.contains($0.query.attempt) } }
}

extension ManualGuidedSearches.Search {
    /// Ends the search with the button.
    @discardableResult
    func findButton(isComplete: Bool = true) -> GuidedTargetProposal {
        find(ManualGuidedSearches.button.frame, at: ManualGuidedSearches.button.point, isComplete: isComplete)
    }
}

extension RuntimeStage {
    /// Guided's newest search ends with the button.
    @discardableResult
    func findButton(sourceLocation: SourceLocation = #_sourceLocation) throws -> GuidedTargetProposal {
        defer { settle() }
        return try guided.latest(sourceLocation: sourceLocation).findButton()
    }

    /// The app says that the suggested control is still where it was. `isStillThere` is asked again before the press
    /// and right before each event.
    func confirmSuggestion(
        isStillThere: @escaping @Sendable () -> Bool = { true }, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        try #require(guided.checks.last, "Guided checks nothing", sourceLocation: sourceLocation)
            .confirm(isStillThere: isStillThere)
        settle()
    }
}
