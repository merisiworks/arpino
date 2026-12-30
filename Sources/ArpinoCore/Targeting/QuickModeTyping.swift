/// What the person typed for the labels of one window, and which control that selects.
///
/// The selected control is not stored. It follows from the typed text each time, so it cannot outlive that text.
struct QuickModeTypingState: Equatable, Sendable {
    private(set) var catalog: QuickModeCatalog
    /// The first two typed keys, also if no label begins with them. Empty during a search.
    private(set) var typedTokens: [String] = []
    /// How many keys were typed after these. While there are any, nothing is selected, and Delete takes these keys back
    /// first.
    private var extraKeyCount = 0
    /// The search by name. Nil while labels are typed.
    private(set) var search: QuickModeNameSearch?
    /// Decides whether the names of these controls may be used. It is asked directly before each use.
    let nameGuard: QuickModeNameGuard

    /// Labels the controls. Nothing is typed yet.
    static func begin(
        _ request: QuickModeCatalogRequest, alphabet: QuickModeAlphabet,
        nameGuard: QuickModeNameGuard = .unrestricted
    ) -> Result<QuickModeTypingState, QuickModeCatalogFailure> {
        QuickModeCatalog.build(request, alphabet: alphabet, nameGuard: nameGuard)
            .map { Self(catalog: $0, nameGuard: nameGuard) }
    }

    /// The same state, but these controls have no label. The status then says that some have none.
    func withoutLabels(for controls: Set<TargetCandidateToken>) -> Self {
        var next = self
        next.catalog = catalog.withoutLabels(for: controls)
        return next
    }
}

// MARK: - What the typed text selects

extension QuickModeTypingState {
    /// The controls whose label begins with the typed keys, or whose name fits the search.
    var visibleHints: [QuickModeHint] {
        if let search { return matches(of: search, in: catalog.hints).compactMap(\.hint) }
        return extraKeyCount == 0 ? catalog.hints.filter { $0.labelTokens.starts(with: typedTokens) } : []
    }

    /// The control with exactly the typed label, or the one that the search has chosen.
    var selectedHint: QuickModeHint? {
        if let search { return result(of: search).control }
        return extraKeyCount == 0 ? catalog.hints.first { $0.labelTokens == typedTokens } : nil
    }

    /// Whether no label begins with the typed keys. Always false during a search.
    var invalidLabel: Bool { search == nil && !typedTokens.isEmpty && visibleHints.isEmpty }

    /// The typed keys of a label, as the keyboard in use prints them.
    var typedText: String { typedTokens.map(KeyLegends.name(of:)).joined() }
}

// MARK: - What a search finds

/// What a search by name has found so far.
enum QuickModeSearchResult: Equatable {
    case control(QuickModeHint)
    /// More letters are necessary.
    case undecided
    /// More than one control has exactly this name.
    case sameName
    /// One control has exactly this name, but others can have it too: not every control or not every name is known.
    case uncertain
    /// The control that fits has no label, so the overlay cannot show which one it is.
    case withoutLabel
    case nothing

    var control: QuickModeHint? { if case .control(let hint) = self { hint } else { nil } }
}

extension QuickModeTypingState {
    /// The control with exactly this name comes first: "save" selects "Save", also if there is "Save As…". Otherwise
    /// the only one that fits is enough. But as long as a name is unknown, its control can fit better.
    ///
    /// The person sees which control is selected, so an exact name is enough. After a second slash nobody may look, so
    /// it must also be certain that no other control has that name.
    func result(of search: QuickModeNameSearch) -> QuickModeSearchResult {
        let matches = matches(of: search, in: catalog.hints + catalog.hintsWithoutPlace)
        if matches.isEmpty { return .nothing }
        if search.text.isEmpty { return .undecided }
        let exact = matches.filter(\.isExact)
        if exact.count > 1 { return .sameName }
        let onlyOne = matches.count == 1 && !search.isExact && catalog.knowsEveryName ? matches[0] : nil
        guard let match = exact.first ?? onlyOne else { return .undecided }
        guard let control = match.hint, !catalog.hintsWithoutPlace.contains(where: {
            $0.candidate == control.candidate
        }) else { return .withoutLabel }
        return search.isExact && !catalog.knowsEveryName ? .uncertain : .control(control)
    }

    /// The controls whose name contains the text. The hint is nil if that is one around a labeled control.
    private func matches(
        of search: QuickModeNameSearch, in hints: [QuickModeHint]
    ) -> [(hint: QuickModeHint?, isExact: Bool)] {
        var matches: [(hint: QuickModeHint?, isExact: Bool)] = []
        for hint in hints {
            let names = [(hint.searchName, hint as QuickModeHint?)] + hint.outerSearchNames.map { ($0, nil) }
            var best = QuickModeSearch.Fit.no
            for case let (name?, control) in names {
                // If one name may not be used, the result is empty. A part of the matches could make one of them look
                // unique.
                guard nameGuard.permits() else { return [] }
                // The name of a card often holds the names of the buttons in it. Then the person means the button.
                let fit = QuickModeSearch.fit(of: name, to: search.text)
                guard fit > best else { continue }
                best = fit
                matches.append((control, fit == .asAWhole))
            }
        }
        return matches
    }
}

// MARK: - Keys

extension QuickModeTypingState {
    /// The state after one more key. Nil if the key does nothing. The modifiers count only during a search.
    func pressing(_ key: String, with modifiers: Set<KeyModifier> = []) -> Self? {
        if let search { return pressing(key, with: modifiers, in: search) }
        if key == GridKeys.undo { return takingBackOneKey() }
        return startsSearch(key) ? searching(for: QuickModeNameSearch()) : addingToLabel(key)
    }

    /// The same control, but selected by its label. So its name is not compared again.
    func selectingByLabel(_ hint: QuickModeHint) -> Self {
        var next = self
        next.typedTokens = hint.labelTokens
        next.search = nil
        return next
    }

    /// The same labels, ready for the next click. Keys that were typed for the click before do not count anymore.
    func readyForNextLabel() -> Self { Self(catalog: catalog, nameGuard: nameGuard) }

    /// A search by name. Without names it finds nothing, but it is open all the same: what somebody types for a name
    /// must not become a label or a click.
    func searching(for search: QuickModeNameSearch) -> Self {
        var next = readyForNextLabel()
        next.search = search
        return next
    }

    private func addingToLabel(_ key: String) -> Self? {
        guard catalog.alphabet.keys.contains(key), !catalog.hints.isEmpty else { return nil }
        var next = self
        if typedTokens.count < QuickModeCatalog.maximumLabelLength {
            next.typedTokens.append(key)
        } else {
            next.extraKeyCount += 1
        }
        return next
    }

    private func takingBackOneKey() -> Self? {
        guard !typedTokens.isEmpty else { return nil }
        var next = self
        if extraKeyCount > 0 { next.extraKeyCount -= 1 } else { next.typedTokens.removeLast() }
        return next
    }

    /// Delete goes back to the labels once there is nothing left to take back.
    ///
    /// Without names, the overlay shows no text, so Delete goes back at once. But the text counts, and above all the
    /// second slash: the page can change, and the next controls can have names.
    private func pressing(_ key: String, with modifiers: Set<KeyModifier>, in search: QuickModeNameSearch) -> Self? {
        var next = self
        if key == GridKeys.undo, search.isEmpty || !hasNames {
            next.search = nil
        } else {
            guard nameGuard.permits(), let changed = search.pressing(key, with: modifiers) else { return nil }
            next.search = changed
        }
        return next
    }

    /// If the labels use this key too, it means a label, and there is no search.
    private func startsSearch(_ key: String) -> Bool {
        key == QuickModeSearch.startKey && !catalog.alphabet.keys.contains(key)
    }
}

// MARK: - Names

extension QuickModeTypingState {
    var hasNames: Bool { catalog.hints.contains { $0.searchName != nil } }

    var searchIsAvailable: Bool { startsSearch(QuickModeSearch.startKey) && hasNames }
}
