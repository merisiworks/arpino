import Foundation

/// The keys that stand in the labels of Quick Mode, in the order in which the labels use them.
struct QuickModeAlphabet: Equatable, Sendable {
    /// The names of physical keys, for example "Semicolon". What a label shows depends on the keyboard in use.
    let keys: [String]
}

// MARK: - The controls

/// The controls that a search of a window found, for Quick Mode to label.
public struct QuickModeCatalogRequest: Equatable, Sendable {
    /// The number of the search in the runtime.
    public let sessionGeneration: UInt64
    /// The number that the tokens of all controls carry.
    public let requestGeneration: UInt64
    /// The part of the desktop that the open mode covers.
    public let scope: DesktopRect
    /// In the order in which they get their labels. As far as the search can tell, a click at its point reaches each of
    /// them. The last look before a click asks the app again.
    public let candidates: [TargetCandidate]
    /// False if the window can have more controls.
    public let isComplete: Bool
    /// The names of controls, for the search by name. Only the kinds in `QuickModeSearch.namedRoles` have one. A
    /// control can have a label without a name. But if its name has changed when the pointer is about to go there, it
    /// gets no click. Names stay in memory with these labels, and are never stored or logged.
    public let names: [TargetCandidateToken: String]
    /// The names of controls around these. They have no label, because a click on them seems to go to the one here. But
    /// nobody has asked the app, so the search by name counts them.
    public let outerNames: [TargetCandidateToken: [String]]
    /// False if the name of a control is not known.
    public let hasAllNames: Bool

    public init(
        sessionGeneration: UInt64, requestGeneration: UInt64, scope: DesktopRect, candidates: [TargetCandidate],
        isComplete: Bool = true, names: [TargetCandidateToken: String] = [:],
        outerNames: [TargetCandidateToken: [String]] = [:], hasAllNames: Bool = true
    ) {
        self.sessionGeneration = sessionGeneration
        self.requestGeneration = requestGeneration
        self.scope = scope
        self.candidates = candidates
        self.isComplete = isComplete
        self.names = names
        self.outerNames = outerNames
        self.hasAllNames = hasAllNames
    }
}

/// Why controls cannot get labels. The search never returns such controls. So a failure means a mistake in the code,
/// and then Quick Mode shows no label at all.
public enum QuickModeCatalogFailure: Error, Equatable, Sendable {
    /// There are more controls than labels with two of the keys.
    case tooManyControls
    /// Two controls have the same token, or the point of a control does not lie in its visible part.
    case wrongControl
}

// MARK: - The labels

/// A control and its label. The label only names the control. Before a click, the control is examined again.
public struct QuickModeHint: Equatable, Sendable {
    public let candidate: TargetCandidate
    /// The part of the control in the scope.
    public let visibleFrame: DesktopRect
    /// The one or two keys to type.
    let labelTokens: [String]
    /// What the keyboard in use prints on these keys.
    let labelText: String
    /// The name of the control as the search compares it. Nil if it has none that somebody can type.
    public let searchName: String?
    /// The same for the controls around it that have no label, see `QuickModeCatalogRequest`.
    let outerSearchNames: [String]

    /// Where a click would go: a whole point in `visibleFrame`.
    public var advisoryActionPoint: DesktopPoint { candidate.point }
}

/// The labels of the controls in one window. A control keeps its label as long as they are shown.
public struct QuickModeCatalog: Equatable, Sendable {
    /// No label has more than two keys.
    static let maximumLabelLength = 2
    /// So many labels are possible with two of the 16 keys.
    public static let maximumCandidateCount = 256

    let scope: DesktopRect
    let alphabet: QuickModeAlphabet
    /// In the order of the request.
    private(set) var hints: [QuickModeHint]
    /// The controls whose label has no clear place. The search by name still counts them. Otherwise it could take the
    /// only "Save" with a label for the only "Save" in the window.
    private(set) var hintsWithoutPlace: [QuickModeHint] = []
    /// Whether every control of the window has a label.
    private(set) var hasAllLabels: Bool
    /// False if the name of a control is not known.
    let hasAllNames: Bool
    /// Whether no control of the window can have a name that is unknown here.
    let knowsEveryName: Bool

    static func build(
        _ request: QuickModeCatalogRequest, alphabet: QuickModeAlphabet, nameGuard: QuickModeNameGuard = .unrestricted
    ) -> Result<QuickModeCatalog, QuickModeCatalogFailure> {
        let controls = request.candidates
        guard let labels = labels(controls.count, from: alphabet.keys) else { return .failure(.tooManyControls) }
        guard Set(controls.map(\.token)).count == controls.count else { return .failure(.wrongControl) }
        var hints: [QuickModeHint] = []
        for (control, keys) in zip(controls, labels) {
            guard let visible = control.frame.intersection(request.scope), visible.contains(control.point)
            else { return .failure(.wrongControl) }
            hints.append(QuickModeHint(
                candidate: control, visibleFrame: visible, labelTokens: keys,
                labelText: keys.map(KeyLegends.name(of:)).joined(),
                searchName: request.names[control.token].flatMap { searchName($0, nameGuard) },
                outerSearchNames: request.outerNames[control.token, default: []].compactMap {
                    searchName($0, nameGuard)
                }))
        }
        return .success(QuickModeCatalog(
            scope: request.scope, alphabet: alphabet, hints: hints, hasAllLabels: request.isComplete,
            hasAllNames: request.hasAllNames, knowsEveryName: request.isComplete && request.hasAllNames))
    }

    /// The guard is asked directly before each use of a name.
    private static func searchName(_ name: String, _ nameGuard: QuickModeNameGuard) -> String? {
        guard nameGuard.permits() else { return nil }
        let folded = QuickModeSearch.fold(name)
        // Almost no key types a letter of another script. So a name that has nothing else is no name to search for.
        return KeyLegends.current.typesPart(of: folded) ? folded : nil
    }

    /// This many labels, as short as possible. Nil if two keys are not enough to tell them apart.
    ///
    /// A key that begins a label with two keys cannot be a label itself. So only as many keys as necessary begin longer
    /// labels, and these are the last ones.
    private static func labels(_ count: Int, from keys: [String]) -> [[String]]? {
        guard count > keys.count else { return keys.prefix(count).map { [$0] } }
        guard count <= keys.count * keys.count else { return nil }
        // A key that begins longer labels gives up one label and makes one with each key.
        let gain = keys.count - 1
        let firstKeys = keys.suffix((count - keys.count + gain - 1) / gain)
        let short = keys.dropLast(firstKeys.count).map { [$0] }
        let long = firstKeys.flatMap { first in keys.map { [first, $0] } }
        return short + long.prefix(count - short.count)
    }

    /// The other controls keep their labels.
    func withoutLabels(for controls: Set<TargetCandidateToken>) -> Self {
        var copy = self
        copy.hints.removeAll { controls.contains($0.candidate.token) }
        copy.hintsWithoutPlace += hints.filter { controls.contains($0.candidate.token) }
        copy.hasAllLabels = false
        return copy
    }
}
