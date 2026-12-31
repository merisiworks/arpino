import Foundation

/// Platform-free Quick Mode hints: short typed labels on discovered controls.
///
/// This module assigns deterministic advisory labels to a fully traversed,
/// bounded catalog of verified `TargetCandidate`s and reduces admitted key presses
/// into a typing state. It performs no discovery, reads no labels, titles or
/// values, and never grants pointer authority: a selected hint only proposes
/// an advisory action point that a caller must revalidate before any effect.
///
/// Desktop geometry uses the same top-left origin as `DesktopRect` pointer
/// coordinates, so "top" means the smallest `y`.

// MARK: - Alphabet

/// One physical key that may appear in a hint label. `token` is a canonical
/// normalized physical key name (for example "Semicolon"), matched exactly;
/// `glyph` is the single character shown on screen (for example ";").
public struct QuickModeKey: Equatable, Hashable, Sendable {
    public let token: String
    public let glyph: String

    public init(token: String, glyph: String) {
        self.token = token
        self.glyph = glyph
    }
}

public enum QuickModeAlphabetFailure: Error, Equatable, Sendable {
    case tooFewKeys
    case tooManyKeys
    /// Not a canonical label key name (aliases such as ";", lowercase or
    /// unknown names are refused).
    case unsupportedToken(String)
    /// Not exactly one printable ASCII character.
    case unsupportedGlyph
    case reservedKey(String)
    case duplicateToken(String)
    case duplicateGlyph(String)
}

/// Ordered, validated label keys.
///
/// Tokens must come from `supportedTokens`: the canonical character-key names
/// the normalized input adapter emits (letters, digits and named
/// punctuation). Non-character keys such as arrows, Tab and function keys
/// are not label keys.
///
/// Glyphs are deliberately limited to one printable ASCII character
/// (U+0021 through U+007E). That excludes controls, formatting and
/// direction overrides, zero-width and combining characters, and any glyph
/// whose rendering depends on font or script support, so a fixed-width label
/// always reads as exactly that many visible characters. Non-Latin display
/// glyphs are out of scope for this contract.
public struct QuickModeAlphabet: Equatable, Sendable {
    /// Keys that keep their Quick Mode meaning and can never label a target.
    public static let reservedTokens: Set<String> = ["Space", "Delete", "Escape"]

    /// Canonical physical key names admitted as label keys.
    public static let supportedTokens: Set<String> = Set(
        "A B C D E F G H I J K L M N O P Q R S T U V W X Y Z 0 1 2 3 4 5 6 7 8 9 Semicolon Quote Comma Period Slash Backslash LeftBracket RightBracket Minus Equal Grave"
            .split(separator: " ").map(String.init)
    )
    public static let minimumKeyCount = 2
    public static let maximumKeyCount = 64

    public let keys: [QuickModeKey]

    private init(validated keys: [QuickModeKey]) {
        self.keys = keys
    }

    public static func make(
        _ keys: [QuickModeKey]
    ) -> Result<QuickModeAlphabet, QuickModeAlphabetFailure> {
        guard keys.count >= minimumKeyCount else { return .failure(.tooFewKeys) }
        guard keys.count <= maximumKeyCount else { return .failure(.tooManyKeys) }
        var tokens: Set<String> = []
        var glyphs: Set<String> = []
        for key in keys {
            guard !reservedTokens.contains(key.token) else {
                return .failure(.reservedKey(key.token))
            }
            guard supportedTokens.contains(key.token) else {
                return .failure(.unsupportedToken(key.token))
            }
            guard isSupportedGlyph(key.glyph) else {
                return .failure(.unsupportedGlyph)
            }
            guard tokens.insert(key.token).inserted else {
                return .failure(.duplicateToken(key.token))
            }
            guard glyphs.insert(key.glyph).inserted else {
                return .failure(.duplicateGlyph(key.glyph))
            }
        }
        return .success(QuickModeAlphabet(validated: keys))
    }

    /// The 16 physical grid keys in grid order: A S D F G H J K L ; Q W E R T Y.
    public static let macOSDefault: QuickModeAlphabet = {
        let keys = GridFrameFactory.physicalKeyMatrix.flatMap { $0 }.map {
            QuickModeKey(token: $0, glyph: $0 == "Semicolon" ? ";" : $0)
        }
        guard case let .success(alphabet) = make(keys) else {
            preconditionFailure("grid keys must form a valid Quick Mode alphabet")
        }
        return alphabet
    }()

    private static func isSupportedGlyph(_ glyph: String) -> Bool {
        let scalars = glyph.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first else { return false }
        return (0x21...0x7E).contains(scalar.value)
    }

    func key(forToken token: String) -> QuickModeKey? {
        keys.first { $0.token == token }
    }
}

// MARK: - Catalog

/// Eligibility coverage of one fully traversed, frozen Quick catalog.
public enum QuickModeCatalogCoverage: Equatable, Sendable {
    case complete
    /// Some eligible-role controls had unsupported Enabled; none is selectable.
    case verifiedSubset
}

/// A discovery result handed to Quick Mode. Traversal must always finish.
/// `isComplete` retains its original meaning of complete eligibility knowledge;
/// a verified subset explicitly carries false and unresolved geometry.
public struct QuickModeCatalogRequest: Equatable, Sendable {
    /// Caller-owned Quick Mode session; typing state never crosses sessions.
    public let sessionGeneration: UInt64
    /// The scan request every candidate token must belong to.
    public let requestGeneration: UInt64
    /// Desktop region the hints may name (for example the active display).
    public let scope: DesktopRect
    public let candidates: [TargetCandidate]
    public let isComplete: Bool
    public let isTraversalComplete: Bool
    public let coverage: QuickModeCatalogCoverage
    /// Only populated during the native worker's preliminary overlap pass.
    /// Published requests carry no unresolved geometry.
    let unresolvedFrames: [DesktopRect]
    public let prevalidatedUnresolvedOverlap: Bool
    public let actionPointPolicy: TargetActionPointPolicy
    /// Default empty. Each annotation must bind exactly to one candidate of this request;
    /// see `QuickModeManualPointAnnotation`.
    public let manualPointAnnotations: [QuickModeManualPointAnnotation]
    /// Visible names of buttons and links, for type-to-search only. Advisory:
    /// a name never identifies or authorizes a target. Never a field's
    /// contents, kept in memory for this catalog only, never stored or logged.
    public private(set) var names: [TargetCandidateToken: String] = [:]

    public func withNames(_ names: [TargetCandidateToken: String]) -> Self {
        var copy = self
        copy.names = names
        return copy
    }

    public init(
        sessionGeneration: UInt64,
        requestGeneration: UInt64,
        scope: DesktopRect,
        candidates: [TargetCandidate],
        isComplete: Bool,
        isTraversalComplete: Bool? = nil,
        coverage: QuickModeCatalogCoverage = .complete,
        unresolvedFrames: [DesktopRect] = [],
        prevalidatedUnresolvedOverlap: Bool = false,
        actionPointPolicy: TargetActionPointPolicy = .controlCenter,
        manualPointAnnotations: [QuickModeManualPointAnnotation] = []
    ) {
        self.manualPointAnnotations = manualPointAnnotations
        self.sessionGeneration = sessionGeneration
        self.requestGeneration = requestGeneration
        self.scope = scope
        self.candidates = candidates
        self.isComplete = isComplete
        self.isTraversalComplete = isTraversalComplete ?? isComplete
        self.coverage = coverage
        self.unresolvedFrames = unresolvedFrames
        self.prevalidatedUnresolvedOverlap = prevalidatedUnresolvedOverlap
        self.actionPointPolicy = actionPointPolicy
    }
}

/// Advisory record that native discovery hit exactly this candidate's own element at its
/// policy point, although another known candidate's visible frame also contains that point.
/// It lets only that point skip known-candidate overlap; unresolved geometry still applies,
/// the annotated frame still competes for every other target, and it grants no pointer
/// authority. A caller must still freshly prove the exact hit before any effect.
///
/// It binds the full candidate (token, role and frame), the exact policy point, scope,
/// policy, session and request generation. An unknown, duplicate or mismatched annotation
/// fails the whole analysis: session as `sessionMismatch`, generation as
/// `mixedRequestGeneration`, scope as `scopeInvalid`, policy as `invalidActionPointPolicy`,
/// duplicate as `duplicateCandidateToken`, and unknown candidate or point as
/// `candidateGeometryInvalid`. A replacement candidate therefore needs a new annotation.
public struct QuickModeManualPointAnnotation: Equatable, Sendable {
    public let sessionGeneration: UInt64
    public let requestGeneration: UInt64
    public let scope: DesktopRect
    public let actionPointPolicy: TargetActionPointPolicy
    public let candidate: TargetCandidate
    public let point: DesktopPoint

    public init(
        sessionGeneration: UInt64,
        requestGeneration: UInt64,
        scope: DesktopRect,
        actionPointPolicy: TargetActionPointPolicy,
        candidate: TargetCandidate,
        point: DesktopPoint
    ) {
        self.sessionGeneration = sessionGeneration
        self.requestGeneration = requestGeneration
        self.scope = scope
        self.actionPointPolicy = actionPointPolicy
        self.candidate = candidate
        self.point = point
    }
}

public enum QuickModeCatalogFailure: Error, Equatable, Sendable {
    case incompleteCatalog
    case scopeInvalid
    case invalidActionPointPolicy
    case tooManyCandidates
    case mixedRequestGeneration
    case duplicateCandidateToken
    case candidateGeometryInvalid
    case unresolvedGeometryInvalid
    /// More labelable targets than two-key labels can name.
    case unrepresentableWithAlphabet
    /// A replacement named a different session.
    case sessionMismatch
    /// A replacement came from an older scan than the current catalog.
    case staleRequestGeneration
    /// The session was already cancelled or confirmed.
    case sessionEnded
}

/// Opaque identity of one issued catalog. A new identity is minted for
/// every `begin` and every `replacingCatalog` call, so two issuances never
/// share one, even when built from identical requests or from the same
/// retained state. It is advisory identity only, never pointer authority, and
/// is neither persisted nor logged.
public struct QuickModeCatalogIdentity: Equatable, Hashable, Sendable {
    private let value: UUID

    fileprivate static func mint() -> Self { Self(value: UUID()) }
}

/// Identifies one issued catalog within one session. Key presses carry a
/// fence and are reduced only by the state whose fence is equal, so typing
/// aimed at a replaced, sibling or other-session catalog cannot apply.
///
/// Fences cannot be constructed outside this module; obtain one from
/// `QuickModeTypingState.fence`.
public struct QuickModeFence: Equatable, Hashable, Sendable {
    public let sessionGeneration: UInt64
    public let requestGeneration: UInt64
    public let catalogIdentity: QuickModeCatalogIdentity
}

/// One labeled target. Advisory only: it names a control the user may
/// choose, not a pointer action that has been authorized.
public struct QuickModeHint: Equatable, Sendable {
    public let candidate: TargetCandidate
    /// Candidate frame clipped to the catalog scope.
    public let visibleFrame: DesktopRect
    /// Whole desktop point inside `visibleFrame` and the scope. A caller
    /// must revalidate it before any pointer effect.
    public let advisoryActionPoint: DesktopPoint
    /// Physical key tokens to type, in order.
    public let labelTokens: [String]
    /// On-screen label, one glyph per key.
    public let labelText: String
    /// The control's visible name folded for search, or nil when it has none.
    public var searchName: String? = nil
}

/// Why an eligible-looking candidate received no label.
public enum QuickModeExclusionReason: Equatable, Sendable {
    /// Entirely outside the scope.
    case outsideScope
    /// Visible slice too small to hold a whole-point action point.
    case noWholeActionPoint
    /// Its action point falls inside another target's visible frame, so a
    /// press there could reach either control. Neither preselected nor
    /// guessed; the user can fall back to grid targeting.
    case ambiguousOverlap
}

public struct QuickModeExclusion: Equatable, Sendable {
    public let token: TargetCandidateToken
    public let reason: QuickModeExclusionReason

    public init(token: TargetCandidateToken, reason: QuickModeExclusionReason) {
        self.token = token
        self.reason = reason
    }
}

/// One geometrically placeable candidate after full-set overlap analysis. Advisory only:
/// no native hit proof, label, catalog fence or pointer authority is created here.
public struct QuickModePlacement: Equatable, Sendable {
    public let candidate: TargetCandidate
    public let visibleFrame: DesktopRect
    public let advisoryActionPoint: DesktopPoint
}

/// Shared placement and overlap policy, before native hit checks and final label admission.
/// Every supplied competitor participates; a caller must not remove a later hit-test failure
/// and rerun this analysis to make an originally ambiguous partner appear safe.
public struct QuickModePlacementAnalysis: Equatable, Sendable {
    /// Ordered top-to-bottom, left-to-right, then token ordinal; no labels are assigned.
    public let placements: [QuickModePlacement]
    /// Ordered by token ordinal, using the same reasons as the final catalog.
    public let exclusions: [QuickModeExclusion]

    /// `maxInputCount` must come from the caller's bounded traversal and includes both
    /// candidates and unresolved competitors. A nonpositive or exceeded bound fails at
    /// the count-validation stage with `tooManyCandidates`. Nothing is truncated.
    ///
    /// `poll` is synchronous and nonescaping. It runs at entry, during linear work,
    /// at most 64 pair/sort comparisons apart, and immediately before success. Any
    /// caller error propagates unchanged; no partial analysis is returned. Pass the
    /// existing native cancellation/deadline check, not a new Core cancellation policy.
    public static func analyze(
        _ request: QuickModeCatalogRequest,
        maxInputCount: Int,
        poll: () throws -> Void
    ) rethrows -> Result<QuickModePlacementAnalysis, QuickModeCatalogFailure> {
        try analyze(request, maximumCandidateCount: maxInputCount,
                    maximumInputCount: maxInputCount, poll: poll)
    }

    /// The legacy catalog has a candidate-only bound. Keep that validation contract
    /// while sharing the exact same geometry algorithm with bounded raw analysis.
    fileprivate static func analyze(
        _ request: QuickModeCatalogRequest,
        maximumCandidateCount: Int,
        maximumInputCount: Int?,
        poll: () throws -> Void
    ) rethrows -> Result<QuickModePlacementAnalysis, QuickModeCatalogFailure> {
        try poll()
        guard request.isTraversalComplete else { return .failure(.incompleteCatalog) }
        switch request.coverage {
        case .complete:
            guard request.isComplete, request.unresolvedFrames.isEmpty,
                  !request.prevalidatedUnresolvedOverlap
            else { return .failure(.incompleteCatalog) }
        case .verifiedSubset:
            guard !request.isComplete,
                  (!request.unresolvedFrames.isEmpty || request.prevalidatedUnresolvedOverlap),
                  !(request.prevalidatedUnresolvedOverlap && !request.unresolvedFrames.isEmpty)
            else { return .failure(.incompleteCatalog) }
        }
        guard request.actionPointPolicy.isValid else { return .failure(.invalidActionPointPolicy) }
        guard request.scope.isFiniteAndPositive else { return .failure(.scopeInvalid) }
        let candidates = request.candidates
        guard maximumCandidateCount > 0, candidates.count <= maximumCandidateCount else {
            return .failure(.tooManyCandidates)
        }
        if let maximumInputCount {
            // Subtract only after the candidate bound has passed, avoiding count-sum overflow.
            guard maximumInputCount > 0, candidates.count <= maximumInputCount,
                  request.unresolvedFrames.count <= maximumInputCount - candidates.count
            else { return .failure(.tooManyCandidates) }
        }
        for candidate in candidates {
            try poll()
            guard candidate.token.requestGeneration == request.requestGeneration else {
                return .failure(.mixedRequestGeneration)
            }
        }
        var tokens: Set<TargetCandidateToken> = []
        for candidate in candidates {
            try poll()
            guard tokens.insert(candidate.token).inserted else { return .failure(.duplicateCandidateToken) }
        }
        for candidate in candidates {
            try poll()
            guard candidate.frame.isFiniteAndPositive else { return .failure(.candidateGeometryInvalid) }
        }
        for frame in request.unresolvedFrames {
            try poll()
            guard frame.isFiniteAndPositive else { return .failure(.unresolvedGeometryInvalid) }
        }
        var unresolvedVisible: [DesktopRect] = []
        for frame in request.unresolvedFrames {
            try poll()
            if let visible = frame.intersection(request.scope) { unresolvedVisible.append(visible) }
        }
        var candidatesByToken: [TargetCandidateToken: TargetCandidate] = [:]
        if !request.manualPointAnnotations.isEmpty {
            for candidate in candidates {
                try poll()
                candidatesByToken[candidate.token] = candidate
            }
        }
        var annotatedPoints: [TargetCandidateToken: DesktopPoint] = [:]
        for annotation in request.manualPointAnnotations {
            try poll()
            guard annotation.sessionGeneration == request.sessionGeneration else {
                return .failure(.sessionMismatch)
            }
            guard annotation.requestGeneration == request.requestGeneration,
                  annotation.candidate.token.requestGeneration == request.requestGeneration
            else { return .failure(.mixedRequestGeneration) }
            guard annotation.scope == request.scope else { return .failure(.scopeInvalid) }
            guard annotation.actionPointPolicy == request.actionPointPolicy else {
                return .failure(.invalidActionPointPolicy)
            }
            guard candidatesByToken[annotation.candidate.token] == annotation.candidate else {
                return .failure(.candidateGeometryInvalid)
            }
            guard annotatedPoints[annotation.candidate.token] == nil else {
                return .failure(.duplicateCandidateToken)
            }
            annotatedPoints[annotation.candidate.token] = annotation.point
        }

        var exclusions: [QuickModeExclusion] = []
        var competingFrames: [(token: TargetCandidateToken, visible: DesktopRect)] = []
        var placed: [QuickModePlacement] = []
        for candidate in candidates {
            try poll()
            guard let visible = candidate.frame.intersection(request.scope) else {
                exclusions.append(.init(token: candidate.token, reason: .outsideScope))
                continue
            }
            // A visible control can cover another target even when its own
            // point cannot satisfy the placement policy.
            competingFrames.append((candidate.token, visible))
            guard let point = TargetActionPoint.resolve(
                role: candidate.role, visibleFrame: visible, policy: request.actionPointPolicy),
                  request.scope.contains(point),
                  candidate.frame.contains(point)
            else {
                exclusions.append(.init(token: candidate.token, reason: .noWholeActionPoint))
                continue
            }
            placed.append(.init(candidate: candidate, visibleFrame: visible, advisoryActionPoint: point))
        }
        // An annotation must name a placed candidate's exact policy point; an unplaceable
        // (outside or no-whole-point) candidate can never be annotated into placement.
        if !annotatedPoints.isEmpty {
            var placedPoints: [TargetCandidateToken: DesktopPoint] = [:]
            for entry in placed {
                try poll()
                placedPoints[entry.candidate.token] = entry.advisoryActionPoint
            }
            for (token, point) in annotatedPoints {
                try poll()
                guard placedPoints[token] == point else { return .failure(.candidateGeometryInvalid) }
            }
        }

        var admitted: [QuickModePlacement] = []
        var comparisonsSincePoll = 0
        for entry in placed {
            try poll()
            var overlapped = false
            // Only known-candidate ambiguity may be bypassed, and only for the annotated
            // point itself. Its frame stays in `competingFrames` for every other target.
            if annotatedPoints[entry.candidate.token] == nil {
                for competitor in competingFrames {
                    comparisonsSincePoll += 1
                    if comparisonsSincePoll == 64 { try poll(); comparisonsSincePoll = 0 }
                    if competitor.token != entry.candidate.token && competitor.visible.contains(entry.advisoryActionPoint) {
                        overlapped = true
                        break
                    }
                }
            }
            // Unresolved geometry is checked for every annotated point unconditionally.
            if !overlapped {
                for unresolved in unresolvedVisible {
                    comparisonsSincePoll += 1
                    if comparisonsSincePoll == 64 { try poll(); comparisonsSincePoll = 0 }
                    if unresolved.contains(entry.advisoryActionPoint) {
                        overlapped = true
                        break
                    }
                }
            }
            if overlapped {
                exclusions.append(.init(token: entry.candidate.token, reason: .ambiguousOverlap))
            } else {
                admitted.append(entry)
            }
        }

        try admitted.sort { lhs, rhs in
            comparisonsSincePoll += 1
            if comparisonsSincePoll == 64 { try poll(); comparisonsSincePoll = 0 }
            if lhs.visibleFrame.y != rhs.visibleFrame.y { return lhs.visibleFrame.y < rhs.visibleFrame.y }
            if lhs.visibleFrame.x != rhs.visibleFrame.x { return lhs.visibleFrame.x < rhs.visibleFrame.x }
            return lhs.candidate.token.ordinal < rhs.candidate.token.ordinal
        }
        try exclusions.sort { lhs, rhs in
            comparisonsSincePoll += 1
            if comparisonsSincePoll == 64 { try poll(); comparisonsSincePoll = 0 }
            return lhs.token.ordinal < rhs.token.ordinal
        }
        try poll()
        return .success(.init(placements: admitted, exclusions: exclusions))
    }
}

/// An immutable, session-scoped set of labeled targets.
public struct QuickModeCatalog: Equatable, Sendable {
    /// Separate from the nearest-target scan cap; bounds Quick Mode only.
    public static let maximumCandidateCount = 128
    /// Labels never exceed two keys.
    public static let maximumLabelLength = 2

    public let fence: QuickModeFence
    public let scope: DesktopRect
    public let alphabet: QuickModeAlphabet
    public let coverage: QuickModeCatalogCoverage
    /// Ordered top-to-bottom, then left-to-right, then token ordinal.
    public let hints: [QuickModeHint]
    /// Ordered by token ordinal.
    public let exclusions: [QuickModeExclusion]
    /// Length of the longest label, or 0 when there are no hints.
    public let labelLength: Int

    public var isEmpty: Bool { hints.isEmpty }

    /// Catalogs are built only through `QuickModeTypingState.begin` and
    /// `replacingCatalog`; each successful build mints a fresh identity.
    static func build(
        _ request: QuickModeCatalogRequest,
        alphabet: QuickModeAlphabet,
        nameGuard: QuickModeNameGuard = .unrestricted
    ) -> Result<QuickModeCatalog, QuickModeCatalogFailure> {
        let analysis: QuickModePlacementAnalysis
        switch QuickModePlacementAnalysis.analyze(
            request, maximumCandidateCount: maximumCandidateCount,
            maximumInputCount: nil, poll: {}
        ) {
        case .failure(let failure): return .failure(failure)
        case .success(let value): analysis = value
        }
        let admitted = analysis.placements

        guard let singles = singleKeyCount(
            forCount: admitted.count,
            keyCount: alphabet.keys.count
        ) else {
            return .failure(.unrepresentableWithAlphabet)
        }
        var hints = admitted.enumerated().map { index, entry in
            let keys = label(index: index, singles: singles, alphabet: alphabet)
            return QuickModeHint(
                candidate: entry.candidate,
                visibleFrame: entry.visibleFrame,
                advisoryActionPoint: entry.advisoryActionPoint,
                labelTokens: keys.map(\.token),
                labelText: keys.map { KeyLegends.glyph(forKey: $0.token) }.joined(),
                // The guard is asked immediately before each name is
                // normalized, whatever analysis ran before this point.
                searchName: request.names[entry.candidate.token].flatMap { name in
                    guard nameGuard.permits() else { return nil }
                    let folded = QuickModeSearch.fold(name)
                    return folded.isEmpty ? nil : folded
                }
            )
        }
        // One refusal drops the whole catalog's names, not only the rest.
        if nameGuard.hasRefused {
            hints = hints.map { hint in var plain = hint; plain.searchName = nil; return plain }
        }
        return .success(QuickModeCatalog(
            fence: QuickModeFence(
                sessionGeneration: request.sessionGeneration,
                requestGeneration: request.requestGeneration,
                catalogIdentity: .mint()
            ),
            scope: request.scope,
            alphabet: alphabet,
            coverage: request.coverage,
            hints: hints,
            exclusions: analysis.exclusions,
            labelLength: hints.last?.labelTokens.count ?? 0
        ))
    }

    /// Each key reserved as a prefix replaces one single with up to
    /// keyCount pairs. Reserve only as many trailing keys as necessary.
    private static func singleKeyCount(forCount count: Int, keyCount: Int) -> Int? {
        if count <= keyCount { return count }
        guard count <= keyCount * keyCount else { return nil }
        let gain = keyCount - 1
        let prefixes = (count - keyCount + gain - 1) / gain
        return keyCount - prefixes
    }

    private static func label(
        index: Int,
        singles: Int,
        alphabet: QuickModeAlphabet
    ) -> [QuickModeKey] {
        let keys = alphabet.keys
        if index < singles { return [keys[index]] }
        let pair = index - singles
        return [keys[singles + pair / keys.count], keys[pair % keys.count]]
    }
}

// MARK: - Typing reducer

public enum QuickModePhase: Equatable, Sendable {
    case typing
    /// Escape ended the session; no selection survives.
    case cancelled
    /// Space was pressed on an exact selection. The caller decides whether
    /// any effect follows (for example Preview Only performs none).
    case confirmationRequested
}

/// Typing progress over one issued catalog. Selection is derived from the
/// typed prefix, so it can never outlive the keys that produced it.
///
/// A session starts with `begin`; later catalogs come from
/// `replacingCatalog`, which issues a catalog with a fresh identity and
/// clears typing. Hint assignment stays deterministic; only the fence
/// identity differs between issuances.
public struct QuickModeTypingState: Equatable, Sendable {
    public let catalog: QuickModeCatalog
    /// The first two label keys, including any that do not match.
    public let typedTokens: [String]
    public let phase: QuickModePhase
    /// Nil while labels are typed. Non-nil, possibly empty, while searching
    /// by name; then `typedTokens` is empty.
    public private(set) var searchQuery: String? = nil
    /// Beyond the label or search limit, retain only the number of keys
    /// Delete must undo before the stored text can select a control again.
    fileprivate var overflowCount = 0
    /// Asked immediately before any name of this catalog is compared.
    public let nameGuard: QuickModeNameGuard

    /// Whether names are held that may no longer be used. Asking latches the
    /// guard, so the answer never turns back to false for this catalog until
    /// the names are dropped.
    public var namesAreProtected: Bool { hasNames && !nameGuard.permits() }

    /// Search starts with Slash, so it is offered only when Slash is not a
    /// label key and at least one control has a name.
    public var searchIsAvailable: Bool {
        catalog.alphabet.key(forToken: QuickModeSearch.startKey) == nil
            && catalog.hints.contains { $0.searchName != nil }
    }

    /// A state showing the longest search status, for reserving layout only.
    /// It carries no names, so sizing the layout never compares one.
    func searchLayoutPlaceholder() -> Self {
        var copy = droppingNames()
        copy.searchQuery = String(repeating: "m", count: QuickModeSearch.maximumQueryLength)
        return copy
    }

    /// Starts a session with a freshly identified catalog.
    public static func begin(
        _ request: QuickModeCatalogRequest,
        alphabet: QuickModeAlphabet = .macOSDefault,
        nameGuard: QuickModeNameGuard = .unrestricted
    ) -> Result<QuickModeTypingState, QuickModeCatalogFailure> {
        QuickModeCatalog.build(request, alphabet: alphabet, nameGuard: nameGuard)
            .map { Self(catalog: $0, typedTokens: [], phase: .typing, nameGuard: nameGuard) }
    }

    /// Replaces the catalog within the same session. The new catalog has a
    /// fresh identity, so presses fenced to this state, to any earlier
    /// catalog or to a sibling replacement from the same receiver are
    /// rejected, even when scan and session values are unchanged. A failed
    /// replacement leaves this state as it was.
    public func replacingCatalog(
        with request: QuickModeCatalogRequest,
        alphabet: QuickModeAlphabet = .macOSDefault
    ) -> Result<QuickModeTypingState, QuickModeCatalogFailure> {
        guard phase == .typing else { return .failure(.sessionEnded) }
        guard request.sessionGeneration == fence.sessionGeneration else {
            return .failure(.sessionMismatch)
        }
        guard request.requestGeneration >= fence.requestGeneration else {
            return .failure(.staleRequestGeneration)
        }
        return QuickModeCatalog.build(request, alphabet: alphabet, nameGuard: nameGuard)
            .map { Self(catalog: $0, typedTokens: [], phase: .typing, nameGuard: nameGuard) }
    }

    private init(catalog: QuickModeCatalog, typedTokens: [String], phase: QuickModePhase,
                 nameGuard: QuickModeNameGuard) {
        self.catalog = catalog
        self.typedTokens = typedTokens
        self.phase = phase
        self.nameGuard = nameGuard
    }

    public var fence: QuickModeFence { catalog.fence }

    /// True when no label starts with the typed keys. During a name search,
    /// check visibleHints for an empty result.
    public var invalidLabel: Bool {
        searchQuery == nil && !typedTokens.isEmpty && visibleHints.isEmpty
    }

    /// Hints still reachable from the typed prefix; empty once cancelled.
    public var visibleHints: [QuickModeHint] {
        guard phase != .cancelled, overflowCount == 0 else { return [] }
        if let searchQuery {
            // The guard is asked immediately before each comparison. One
            // refusal empties the result: a partial match is never returned.
            var matches: [QuickModeHint] = []
            for hint in catalog.hints where hint.searchName != nil {
                guard nameGuard.permits() else { return [] }
                if QuickModeSearch.matches(hint, searchQuery) { matches.append(hint) }
            }
            return matches
        }
        return catalog.hints.filter { $0.labelTokens.starts(with: typedTokens) }
    }

    /// An exact label or a unique result of a nonempty name search.
    public var selectedHint: QuickModeHint? {
        guard phase != .cancelled, overflowCount == 0 else { return nil }
        if let searchQuery {
            guard !searchQuery.isEmpty else { return nil }
            let matches = visibleHints
            return matches.count == 1 ? matches[0] : nil
        }
        guard !typedTokens.isEmpty else { return nil }
        return catalog.hints.first { $0.labelTokens == typedTokens }
    }

    /// Typed label glyphs, for echoing the prefix on screen.
    public var typedText: String {
        typedTokens.compactMap { token in
            catalog.alphabet.key(forToken: token).map { _ in KeyLegends.glyph(forKey: token) }
        }.joined()
    }

    fileprivate func with(typedTokens: [String], phase: QuickModePhase) -> Self {
        var next = Self(catalog: catalog, typedTokens: typedTokens, phase: phase, nameGuard: nameGuard)
        // Confirming keeps the search that chose the target; anything else
        // that sets label keys leaves search.
        if phase == .confirmationRequested { next.searchQuery = searchQuery }
        return next
    }

    fileprivate func recordingOverflow() -> Self {
        var next = self
        if next.overflowCount < Int.max { next.overflowCount += 1 }
        return next
    }

    /// Whether any control's name is held, in or out of a search.
    public var hasNames: Bool { catalog.hints.contains { $0.searchName != nil } }

    /// The same catalog with every name forgotten and search left, for when
    /// secure input begins while Quick Mode is open. Labels keep working.
    public func droppingNames() -> Self {
        let plain = QuickModeCatalog(
            fence: catalog.fence, scope: catalog.scope, alphabet: catalog.alphabet,
            coverage: catalog.coverage,
            hints: catalog.hints.map { hint in var copy = hint; copy.searchName = nil; return copy },
            exclusions: catalog.exclusions, labelLength: catalog.labelLength)
        var next = Self(catalog: plain, typedTokens: searchQuery == nil ? typedTokens : [],
                        phase: phase, nameGuard: nameGuard)
        if searchQuery == nil { next.overflowCount = overflowCount }
        return next
    }

    /// The same selection held by its label alone, for a confirmation in
    /// flight: a match found by name is resolved once and never re-matched.
    public func pinned(to hint: QuickModeHint) -> Self {
        Self(catalog: catalog, typedTokens: hint.labelTokens, phase: phase, nameGuard: nameGuard)
    }

    /// Names can arrive after a label preview. Typed keys survive only
    /// when the exact displayed label-to-control mapping survives.
    func preservingLabelEdits(from prior: Self) -> Self? {
        guard prior.phase == .typing, prior.searchQuery == nil,
              prior.fence.sessionGeneration == fence.sessionGeneration,
              prior.fence.requestGeneration == fence.requestGeneration,
              prior.catalog.scope == catalog.scope,
              prior.catalog.hints.count == catalog.hints.count,
              zip(prior.catalog.hints, catalog.hints).allSatisfy({
                  $0.candidate == $1.candidate && $0.labelTokens == $1.labelTokens &&
                  $0.advisoryActionPoint == $1.advisoryActionPoint
              }) else { return nil }
        var copy = with(typedTokens: prior.typedTokens, phase: .typing)
        copy.overflowCount = prior.overflowCount
        return copy
    }

    func renewingEditFence() -> Self {
        let next = QuickModeFence(sessionGeneration: fence.sessionGeneration,
                                  requestGeneration: fence.requestGeneration, catalogIdentity: .mint())
        let retained = QuickModeCatalog(fence: next, scope: catalog.scope, alphabet: catalog.alphabet,
            coverage: catalog.coverage, hints: catalog.hints, exclusions: catalog.exclusions,
            labelLength: catalog.labelLength)
        var updated = Self(catalog: retained, typedTokens: typedTokens, phase: phase, nameGuard: nameGuard)
        updated.overflowCount = overflowCount
        updated.searchQuery = searchQuery
        return updated
    }

    func readyForNextLabel() -> Self {
        with(typedTokens: [], phase: .typing).renewingEditFence()
    }

    fileprivate func searching(_ query: String?) -> Self {
        var next = Self(catalog: catalog, typedTokens: [], phase: .typing, nameGuard: nameGuard)
        next.searchQuery = query
        return next
    }
}

/// One explicitly admitted key press. Key releases are never reduced.
public struct QuickModeKeyPress: Equatable, Sendable {
    public let fence: QuickModeFence
    public let physicalKey: String

    public init(fence: QuickModeFence, physicalKey: String) {
        self.fence = fence
        self.physicalKey = physicalKey
    }
}

public enum QuickModeRejection: Equatable, Sendable {
    /// The press targets a different session or replaced catalog.
    case staleFence
    /// The session already ended by cancel or confirmation.
    case sessionEnded
    case notALabelKey
    /// The catalog has no labels.
    case noMatchingLabel
    /// Retained for compatibility. Extra label keys now invalidate the selection.
    case labelAlreadyComplete
    case nothingToUndo
    /// Space needs an exact selection; it never picks a target itself.
    case nothingSelected
    /// No control has a usable name, or Slash is a label key here.
    case searchUnavailable
    /// Retained for compatibility. Unmatched queries now remain editable.
    case noMatchingName
    case notASearchKey
}

public enum QuickModeOutcome: Equatable, Sendable {
    case accepted(QuickModeTypingState)
    /// The state is unchanged.
    case rejected(QuickModeRejection)
}

public enum QuickModeReducer {
    public static let confirmKey = "Space"
    public static let undoKey = "Delete"
    public static let cancelKey = "Escape"

    public static func reduce(
        _ state: QuickModeTypingState,
        _ press: QuickModeKeyPress
    ) -> QuickModeOutcome {
        guard press.fence == state.fence else { return .rejected(.staleFence) }
        guard state.phase == .typing else { return .rejected(.sessionEnded) }
        switch press.physicalKey {
        case cancelKey:
            return .accepted(state.with(typedTokens: [], phase: .cancelled))
        case undoKey where state.overflowCount > 0:
            var next = state
            next.overflowCount -= 1
            return .accepted(next)
        case undoKey where state.searchQuery != nil:
            // Delete on an empty search goes back to the labels.
            let query = state.searchQuery ?? ""
            return .accepted(state.searching(query.isEmpty ? nil : String(query.dropLast())))
        case QuickModeSearch.startKey where state.searchQuery == nil
            && state.catalog.alphabet.key(forToken: QuickModeSearch.startKey) == nil:
            guard state.searchIsAvailable else { return .rejected(.searchUnavailable) }
            return .accepted(state.searching(""))
        case undoKey:
            guard !state.typedTokens.isEmpty else { return .rejected(.nothingToUndo) }
            return .accepted(state.with(
                typedTokens: Array(state.typedTokens.dropLast()),
                phase: .typing
            ))
        case confirmKey:
            guard state.selectedHint != nil else { return .rejected(.nothingSelected) }
            return .accepted(state.with(
                typedTokens: state.typedTokens,
                phase: .confirmationRequested
            ))
        default:
            if let query = state.searchQuery {
                guard let character = QuickModeSearch.character(forKey: press.physicalKey) else {
                    return .rejected(.notASearchKey)
                }
                guard state.nameGuard.permits() else { return .rejected(.searchUnavailable) }
                guard query.count < QuickModeSearch.maximumQueryLength else {
                    return .accepted(state.recordingOverflow())
                }
                return .accepted(state.searching(query + character))
            }
            guard state.catalog.alphabet.key(forToken: press.physicalKey) != nil else {
                return .rejected(.notALabelKey)
            }
            guard !state.catalog.isEmpty else { return .rejected(.noMatchingLabel) }
            guard state.typedTokens.count < QuickModeCatalog.maximumLabelLength else {
                return .accepted(state.recordingOverflow())
            }
            let extended = state.typedTokens + [press.physicalKey]
            return .accepted(state.with(typedTokens: extended, phase: .typing))
        }
    }
}

/// Type-to-search over control names. Matching ignores case, spaces, accents
/// and punctuation, so "saveas" finds "Save As…".
public enum QuickModeSearch {
    public static let startKey = "Slash"
    public static let maximumQueryLength = 24
    public static let maximumNameLength = 80
    /// The only kinds of control whose name is ever read. Text fields, list
    /// rows, cells, links, menus and pop-ups are excluded, because their text
    /// can be typed text, a document or file name, or a selected value. A
    /// button's name is whatever its app chose to show on it.
    public static let namedRoles: Set<TargetControlRole> = [
        .button, .checkBox, .radioButton,
    ]

    /// The letter or digit a key types on the keyboard in use, or nil when
    /// it types neither. On a US keyboard that is the letter and digit keys.
    public static func character(forKey key: String) -> String? {
        KeyLegends.current.searchCharacter(forKey: key)
    }

    public static func isSearchKey(_ key: String) -> Bool { character(forKey: key) != nil }

    /// Whether a key belongs to the search while one is open, and so is
    /// taken from the app and from every other key meaning. That is every key
    /// that types a letter or digit on the keyboard in use, and every letter
    /// and digit position, which were always taken, whatever it prints. On a
    /// French keyboard the key printed "," sits at a letter position: it adds
    /// no text, and it also does nothing else and does not reach the app.
    public static func belongsToSearch(_ key: String) -> Bool {
        isLetterOrDigitPosition(key) || isSearchKey(key)
    }

    static func isLetterOrDigitPosition(_ key: String) -> Bool {
        guard key.unicodeScalars.count == 1, let scalar = key.unicodeScalars.first else { return false }
        return ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }

    public static func fold(_ name: String) -> String {
#if DEBUG
        nameUseObserver?()
#endif
        let plain = name.prefix(maximumNameLength)
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        return String(String.UnicodeScalarView(plain.unicodeScalars.filter {
            ("a"..."z").contains($0) || ("0"..."9").contains($0)
        }))
    }

    static func matches(_ hint: QuickModeHint, _ query: String) -> Bool {
        guard let name = hint.searchName else { return false }
#if DEBUG
        nameUseObserver?()
#endif
        return query.isEmpty || name.contains(query)
    }

#if DEBUG
    /// Called each time a control's name is normalized or compared, so tests
    /// can prove none is used while secure input is active.
    @TaskLocal public static var nameUseObserver: (@Sendable () -> Void)?
#endif
}

/// Decides, at the moment of use, whether a catalog's control names may still
/// be used. The runtime builds one per catalog from the platform's secure
/// input state. It is asked immediately before each normalization and each
/// comparison, and by the presenter immediately before a search-derived frame
/// is shown. One refusal is final: names never become usable again for that
/// catalog, whatever the platform reports later.
public final class QuickModeNameGuard: @unchecked Sendable, Equatable {
    private let lock = NSLock()
    private var refused = false
    private let permission: @Sendable () -> Bool

    public init(_ permission: @escaping @Sendable () -> Bool) { self.permission = permission }

    /// Always permits. For catalogs built outside a runtime.
    public static let unrestricted = QuickModeNameGuard { true }

    public func permits() -> Bool {
        if lock.withLock({ refused }) { return false }
        // The platform is asked outside the lock. Its answer is then
        // reconciled with the latch under the lock, so a caller that was
        // told yes cannot return yes after another caller has refused.
        let granted = permission()
        return lock.withLock {
            if !granted { refused = true }
            return !refused
        }
    }

    public var hasRefused: Bool { lock.withLock { refused } }

    public static func == (lhs: QuickModeNameGuard, rhs: QuickModeNameGuard) -> Bool { lhs === rhs }
}

/// The two attributes that can name a button, each read as its own message.
public enum QuickModeNameSource: CaseIterable, Sendable {
    case title
    case description
}
