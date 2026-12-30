@testable import ArpinoCore

/// The window of most Quick Mode tests.
let quickScope = DesktopRect(x: 0, y: 0, width: 1_000, height: 800)
/// The number of the search in most Quick Mode tests.
let quickGeneration: UInt64 = 7

func quickButton(
    _ ordinal: UInt32, _ frame: DesktopRect, generation: UInt64 = quickGeneration
) -> TargetCandidate {
    TargetCandidate(token: .init(requestGeneration: generation, ordinal: ordinal), role: .button, frame: frame)
}

/// Buttons that do not touch each other, 16 in a row, from left to right and then down.
func quickButtons(_ count: Int) -> [TargetCandidate] {
    (0..<count).map { index in
        quickButton(UInt32(index), .init(
            x: Double(index % 16) * 60 + 10, y: Double(index / 16) * 40 + 10, width: 40, height: 20))
    }
}

func quickRequest(
    _ candidates: [TargetCandidate], session: UInt64 = 1, generation: UInt64 = quickGeneration,
    scope: DesktopRect = quickScope, isComplete: Bool = true
) -> QuickModeCatalogRequest {
    QuickModeCatalogRequest(
        sessionGeneration: session, requestGeneration: generation, scope: scope, candidates: candidates,
        isComplete: isComplete)
}

func quickState(
    _ candidates: [TargetCandidate], scope: DesktopRect = quickScope, keys: [String]? = nil
) throws -> QuickModeTypingState {
    try QuickModeTypingState.begin(
        quickRequest(candidates, scope: scope),
        alphabet: QuickModeAlphabet(keys: keys ?? GridKeyMatrix.defaults.keys)).get()
}

func quickCatalog(
    _ candidates: [TargetCandidate], scope: DesktopRect = quickScope, keys: [String]? = nil
) throws -> QuickModeCatalog {
    try quickState(candidates, scope: scope, keys: keys).catalog
}

/// Buttons with these names. Nil stands for a name that the app has not told in time. With `isComplete` false, the
/// window can have more controls than these.
func quickRequest(
    named names: [String?], on controls: [TargetCandidate]? = nil, session: UInt64 = 1,
    scope: DesktopRect = quickScope, isComplete: Bool = true
) -> QuickModeCatalogRequest {
    let controls = controls ?? quickButtons(names.count)
    let known = zip(controls, names).compactMap { control, name in name.map { (control.token, $0) } }
    return QuickModeCatalogRequest(
        sessionGeneration: session, requestGeneration: quickGeneration, scope: scope, candidates: controls,
        isComplete: isComplete, names: Dictionary(uniqueKeysWithValues: known),
        hasAllNames: known.count == names.count)
}

/// Small colors close together. Their labels are larger, so not every color has a clear place for one.
let quickColors = (0..<64).map { index in
    quickButton(UInt32(index), .init(
        x: 300 + 14 * Double(index % 8), y: 200 + 14 * Double(index / 8), width: 12, height: 12))
}

struct KeyDoesNothing: Error { let key: String }

extension QuickModeTypingState {
    /// Presses these keys. Each of them must have an effect.
    func pressing(_ keys: [String]) throws -> Self {
        try keys.reduce(self) { state, key in
            guard let next = state.pressing(key) else { throw KeyDoesNothing(key: key) }
            return next
        }
    }

    var visibleLabels: [String] { visibleHints.map(\.labelText) }
}
