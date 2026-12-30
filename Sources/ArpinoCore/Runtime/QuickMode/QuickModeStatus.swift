/// Why Quick Mode has no labels, in the words of the status.
enum QuickModeWithoutLabels: String, CaseIterable {
    case noControls = "No controls found"
    case noControlsInArea = "No controls in this area"
    case allCovered = "All controls are covered"
    case incomplete = "Couldn't check the whole window"
    case notLabeled = "Couldn't label the controls"
    case noRoom = "Not enough room for labels"
}

/// The words of Quick Mode's status.
struct QuickModeStatus {
    let actionKeys: ActionKeys
    let clicksAreOn: Bool
    /// What the confirm key does.
    var action: PointerAction
    var isContinuous: Bool
    let isInArea: Bool
    /// Whether the window has room for a grid.
    var hasRoomForGrid = true
    /// Whether it has room for the letters of 16 areas.
    var hasRoomForAreas = true
    /// Why the last click was not made.
    var refusal: String?

    static let controlChanged = "The control changed · Nothing was clicked"
    static let appDidNotAnswer = "The app didn't answer · Nothing was clicked"

    /// The refusal comes right after the name of the mode, before what the person can do now.
    func withRefusal(_ status: [OverlayStatusFragment]) -> [OverlayStatusFragment] {
        guard let refusal else { return status }
        return status.prefix(1) + [.answer(refusal)] + status.dropFirst()
    }

    // MARK: Without labels

    var loading: [OverlayStatusFragment] {
        [.state("Quick Mode"), .waiting("Loading controls…")] + picking + (clicksAreOn ? [] : [.clicksOff]) + areaKey
    }

    /// The person types a name before the controls are known.
    static func loadingNames(for search: QuickModeNameSearch) -> [OverlayStatusFragment] {
        [.state("Quick Mode"), typed(search), .waiting("Loading names…")]
    }

    static let choosingArea: [OverlayStatusFragment] = [
        .answer("Choose an area"), .instruction("Type its key · Delete to go back"),
    ]

    static let noRoomForAreas = closing("Not enough room for areas")

    static let noNames = nothingToSearch("No names to search")

    private static func closing(_ reason: String, keys: [OverlayStatusFragment] = []) -> [OverlayStatusFragment] {
        [.state("Quick Mode"), .answer(reason)] + keys + [.close()]
    }

    /// Why the window or the area has no labels, and what can help.
    func nothing(_ reason: QuickModeWithoutLabels) -> [OverlayStatusFragment] {
        let grid = OverlayStatusFragment.instruction("\(actionKeys.name(of: .confirm)) for the grid")
        return Self.closing(reason.rawValue, keys: (hasRoomForGrid ? [grid] : []) + changeOfArea)
    }

    /// Why the open search by name finds nothing, whatever the person types.
    static func nothingToSearch(_ reason: String) -> [OverlayStatusFragment] {
        closing(reason, keys: [.instruction("Delete to go back")])
    }

    private var areaKey: [OverlayStatusFragment] { hasRoomForAreas ? [.instruction("Tab to choose an area")] : [] }

    private var changeOfArea: [OverlayStatusFragment] {
        isInArea ? [.instruction("Delete for the whole window")] : areaKey
    }

    // MARK: With labels

    private var picking: [OverlayStatusFragment] { isContinuous ? [.state("Picking checkboxes")] : [] }

    private static let noMatches = OverlayStatusFragment.answer("No matches · Delete to correct")

    func fragments(for typing: QuickModeTypingState) -> [OverlayStatusFragment] {
        if let search = typing.search {
            guard typing.hasNames else { return Self.noNames }
            return fragments(for: search, typing.result(of: search), in: typing.catalog)
        }
        let isOpening = typing.typedText.isEmpty
        var fragments: [OverlayStatusFragment] = [.state("Quick Mode", compact: isOpening ? "" : nil)]
        if isOpening {
            fragments += openingKeys(typing)
        } else {
            fragments += [.state("Typed \(typing.typedText)")] + (typing.invalidLabel ? [Self.noMatches] : [])
        }
        return fragments + picking + missingLabels(typing.catalog)
            + clickKeys(hasControl: typing.selectedHint != nil, isOpening: isOpening) + [.close(onScreen: !isOpening)]
    }

    private func missingLabels(_ catalog: QuickModeCatalog) -> [OverlayStatusFragment] {
        catalog.hasAllLabels ? [] : [.state("Some controls have no label")]
    }

    /// What to type, and the keys that work only before that.
    private func openingKeys(_ typing: QuickModeTypingState) -> [OverlayStatusFragment] {
        var fragments = [OverlayStatusFragment.instruction("Type a label", compact: "")]
        if typing.searchIsAvailable {
            let search = "\(KeyLegends.name(of: QuickModeSearch.startKey)) to search"
            fragments = [.instruction("Type a label, or \(search)", compact: search)]
        }
        fragments += changeOfArea
        if clicksAreOn, typing.hasCheckBoxes {
            let key = KeyLegends.name(of: GridKeys.continuousGrid)
            fragments.append(.instruction(isContinuous ? "\(key) to stop" : "\(key) to keep picking checkboxes"))
        }
        return fragments
    }

    /// What the keys do with the chosen control.
    private func clickKeys(hasControl: Bool, isOpening: Bool) -> [OverlayStatusFragment] {
        guard clicksAreOn else { return [.clicksOff] }
        let confirm = OverlayStatusFragment.state(
            action.name, instructionPrefix: "\(actionKeys.name(of: .confirm)): ",
            compact: isOpening && action == .primaryClick ? "" : nil)
        guard hasControl else { return [confirm] }
        return [
            .instruction("\(actionKeys.name(of: .click)) to click"),
            .instruction("\(actionKeys.name(of: .doubleClick)) to double-click"),
            .instruction("\(actionKeys.name(of: .rightClick)) to right-click"),
            .instruction("\(actionKeys.name(of: .middleClick)) to middle-click"),
            confirm,
        ]
    }

    // MARK: A search by name

    private func fragments(
        for search: QuickModeNameSearch, _ result: QuickModeSearchResult, in catalog: QuickModeCatalog
    ) -> [OverlayStatusFragment] {
        var fragments: [OverlayStatusFragment] = [.state("Quick Mode"), Self.typed(search)]
        switch result {
        case _ where search.text.isEmpty:
            fragments.append(.instruction(search.isExact ? "Delete to go back" : "Delete for the labels"))
        case .control: break
        case .undecided: fragments.append(.instruction("Keep typing"))
        case .sameName: fragments.append(.answer("Several controls have this name"))
        case .uncertain: fragments.append(.answer("There may be another one"))
        case .withoutLabel: fragments.append(.answer("This control has no label"))
        case .nothing: fragments.append(Self.noMatches)
        }
        if result != .withoutLabel { fragments += missingLabels(catalog) }
        if !catalog.hasAllNames { fragments.append(.state("Some names are missing")) }
        return fragments + clickKeysInSearch(hasControl: result.control != nil) + [.close()]
    }

    /// The text of the search, or what to type.
    private static func typed(_ search: QuickModeNameSearch) -> OverlayStatusFragment {
        guard search.text.isEmpty else {
            return .state("\(search.isExact ? "Exact name" : "Search") \(search.shownText)")
        }
        // Space clicks also during a search, so a name with spaces would click too early.
        return .instruction(search.isExact ? "Type the whole name without spaces" : "Type a name without spaces")
    }

    /// Letters and digits are text now, so a key that types one is not named.
    private func clickKeysInSearch(hasControl: Bool) -> [OverlayStatusFragment] {
        guard clicksAreOn else { return [.clicksOff] }
        func clicks(_ key: String) -> Bool { !QuickModeSearch.belongsToSearch(key) }
        let confirm = actionKeys.confirmInSearch
        var fragments = [OverlayStatusFragment.state(
            action.name, instructionPrefix: clicks(confirm) ? "\(KeyLegends.name(of: confirm)): " : nil)]
        if hasControl, clicks(actionKeys[.click]) {
            fragments.insert(.instruction("\(actionKeys.name(of: .click)) to click"), at: 0)
        }
        return fragments
    }

    // MARK: Room for the status

    /// Every text that can show while these labels are on screen. The labels leave room for the longest one, so they
    /// stay where they are while the person types.
    func texts(for typing: QuickModeTypingState) -> [String] {
        let states = states(from: typing)
        let actions = [PointerAction.move] + PointerButton.allCases.flatMap { button in
            PointerClickCount.allCases.map { .click(button, $0) }
        }
        var status = self, all = [Self.noNames]
        for isContinuous in typing.hasCheckBoxes ? [true, false] : [isContinuous] {
            status.isContinuous = isContinuous
            for action in actions {
                status.action = action
                all += states.map { status.fragments(for: $0) }
                if typing.hasNames { all += status.longestSearch(in: typing.catalog) }
            }
        }
        return all.map { withRefusal($0).statusText(compact: true) }
    }

    /// Nothing typed, and the longest label key by key.
    private func states(from typing: QuickModeTypingState) -> [QuickModeTypingState] {
        var states = [typing]
        let longest = typing.catalog.hints.max { $0.labelTokens.count < $1.labelTokens.count }
        var typed = typing
        for key in longest?.labelTokens ?? [] {
            guard let next = typed.pressing(key) else { break }
            typed = next
            states.append(typed)
        }
        return states
    }

    /// The longest search with everything that it can find. This compares no name.
    private func longestSearch(in catalog: QuickModeCatalog) -> [[OverlayStatusFragment]] {
        let results = catalog.hints.prefix(1).map(QuickModeSearchResult.control)
            + [.undecided, .sameName, .uncertain, .withoutLabel, .nothing]
        return results.map { fragments(for: .longest, $0, in: catalog) }
    }
}

extension QuickModeTypingState {
    var hasCheckBoxes: Bool { catalog.hints.contains { $0.candidate.role == .checkBox } }
}
