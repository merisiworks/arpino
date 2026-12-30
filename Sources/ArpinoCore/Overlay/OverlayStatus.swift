/// One part of the overlay's status. The status is a list of these, and both the text on screen and the text that
/// VoiceOver says come from that list.
public struct OverlayStatusFragment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// What is so now, or what the held key does. It always shows.
        case state
        /// What Arpino waits for, such as an answer or the release of a key. It always shows.
        case waiting
        /// What has come of a search or of a key. It always shows, and VoiceOver says it by itself.
        case answer
        /// What a key does. It goes away with the on-screen hints.
        case instruction
    }

    public let kind: Kind
    public let text: String
    /// The key in front of a state, such as "Return: " before an action. It goes away with the on-screen hints; the
    /// state stays.
    let instructionPrefix: String?
    /// The shorter text on screen. An empty text leaves this part to VoiceOver.
    public let compactText: String?

    public static func state(
        _ text: String, instructionPrefix: String? = nil, compact: String? = nil
    ) -> OverlayStatusFragment {
        OverlayStatusFragment(kind: .state, text: text, instructionPrefix: instructionPrefix, compactText: compact)
    }

    static func waiting(_ text: String) -> OverlayStatusFragment {
        OverlayStatusFragment(kind: .waiting, text: text, instructionPrefix: nil, compactText: nil)
    }

    static func answer(_ text: String, compact: String? = nil) -> OverlayStatusFragment {
        OverlayStatusFragment(kind: .answer, text: text, instructionPrefix: nil, compactText: compact)
    }

    public static func instruction(_ text: String, compact: String? = nil) -> OverlayStatusFragment {
        OverlayStatusFragment(kind: .instruction, text: text, instructionPrefix: nil, compactText: compact)
    }

    /// Shown wherever a key would act if Pointer Actions was on.
    static let clicksOff = state("Clicks off · Turn on Pointer Actions in the menu", compact: "Clicks off")

    /// Where the text on screen is short, only VoiceOver says this.
    static func close(onScreen: Bool = true) -> OverlayStatusFragment {
        instruction("Escape to close", compact: onScreen ? nil : "")
    }

    static let undo = instruction("Delete to undo", compact: "")
}

public extension Array where Element == OverlayStatusFragment {
    /// Without arguments, the full text for VoiceOver.
    func statusText(showingHints: Bool = true, compact: Bool = false) -> String {
        filter { showingHints || $0.kind != .instruction }
            .compactMap { fragment -> String? in
                if compact, let cue = fragment.compactText { return cue.isEmpty ? nil : cue }
                return (showingHints ? fragment.instructionPrefix ?? "" : "") + fragment.text
            }
            .joined(separator: " · ")
    }
}

extension OverlayFrame {
    public var statusFragments: [OverlayStatusFragment] {
        if let dragStatus {
            return (freeMode == nil ? [] : [.state("Free Mode", compact: "")]) + dragStatus
        }
        if let quickMode { return quickMode.statusFragments }
        if let gridRepeat { return gridRepeat.statusFragments }
        if let guidance {
            return guidance.statusFragments(action: guidance.isAccepted ? nextAction : changedAction)
        }
        if let freeMode { return freeModeStatus(freeMode) }
        if let nudge { return nudgeStatus(nudge) }
        if isContinuous { return continuousStatus }
        return [refusal?.answer.map { .answer($0) }].compactMap(\.self) + gridStatus
    }

    /// The text on screen.
    public var visibleStatusText: String {
        statusFragments.statusText(showingHints: theme.showsOnScreenHints, compact: true)
    }

    /// What VoiceOver reads when the overlay opens.
    public var spokenText: String {
        let status = statusFragments.statusText()
        if let quickMode {
            let labels = quickMode.hints.map(\.text).joined(separator: ", ")
            return labels.isEmpty ? status : "\(status) · Labels: \(labels)"
        }
        return [gridName, status, displayPosition].compactMap { $0 }.joined(separator: " · ")
    }

    /// Nil for everything that names itself in its status.
    private var gridName: String? {
        guard freeMode == nil, nudge == nil, !isContinuous else { return nil }
        let name = geometry.scope == .window ? "Window grid" : "Display grid"
        return switch stage {
        case .rowSelected: "\(name) · Row selected"
        case .cellSelected: "\(name) · Square selected"
        case .fullGrid, .resolved: name
        }
    }

    /// The short label in the corner.
    public var badge: String? {
        switch content {
        case .grid(.resolved) where !isContinuous: "TARGET"
        case .grid: nil
        case .nudge: releaseActs ? "RELEASE TO ACT" : "TARGET"
        case .freeMode:
            if dragStatus != nil {
                "FREE"
            } else if freeMode?.clicksOnRelease == true {
                "RELEASE TO ACT"
            } else if let held = freeMode?.keys, held.heldButton != nil {
                held.direction == nil ? "HOLDING" : "DRAGGING"
            } else {
                nil
            }
        }
    }

    // MARK: What VoiceOver says by itself

    /// What VoiceOver says when this frame takes the place of another one. `before` is nil when the overlay opens, also
    /// if it was gone only for a moment: then VoiceOver reads `spokenText` by itself.
    ///
    /// The person's own keys and movements are silent. VoiceOver says the status when another mode has opened, when a
    /// search has ended, when an answer or the chosen control has changed, and when a click did not come.
    public func announcement(after before: OverlayFrame?) -> String? {
        guard let before else { return nil }
        // The overlay has stayed on the screen, so VoiceOver does not look into it again.
        if opened != before.opened { return spokenText }
        if let nudge, nudge.entryID != before.nudge?.entryID { return nudgeAnnouncement }
        let isNews = before.isWaiting || answers != before.answers || chosenLabel != before.chosenLabel
        return isNews && !isWaiting ? statusFragments.statusText() : nil
    }

    /// What the person has opened, and where.
    private var opened: (SessionMode, OverlayScope, String?) {
        (quickMode != nil ? .quick : freeMode != nil ? .free : .grid, geometry.scope, displayPosition)
    }

    private var isWaiting: Bool { statusFragments.contains { $0.kind == .waiting } }

    private var answers: [String] { statusFragments.filter { $0.kind == .answer }.map(\.text) }

    /// The label of the control that a click key would click in Quick Mode. It stays the same while a search by name
    /// only gets longer.
    private var chosenLabel: String? { quickMode?.hints.first(where: \.selected)?.text }

    /// Said once for each nudge, and not at every step.
    var nudgeAnnouncement: String? {
        guard nudge != nil else { return nil }
        return clicksAreOn ? "Nudge. \(releaseActs ? releaseText : "\(clickKeyName) to click")." : "Nudge."
    }

    // MARK: Grid

    private var gridStatus: [OverlayStatusFragment] {
        let offScreenIfClicksAreOff = clicksAreOn ? nil : ""
        switch stage {
        case .fullGrid:
            return [.instruction(stepText, compact: offScreenIfClicksAreOff)] + actionKeys
                + (scopeToggleHint.map { [.instruction($0, compact: "")] } ?? [])
        case .rowSelected, .cellSelected:
            return [.instruction(stepText, compact: offScreenIfClicksAreOff)] + actionKeys + [.undo]
        case .resolved where releaseActs:
            return release + [.undo, .close(onScreen: false)]
        case .resolved:
            return [.state(stepText, compact: offScreenIfClicksAreOff)] + actionKeys
                + [.undo, .close(onScreen: false)]
        }
    }

    private var stepText: String {
        switch stage {
        case .fullGrid: "Type a row key"
        case .rowSelected: "Type a column key"
        case .cellSelected: "Choose a small cell"
        case .resolved: "Target selected"
        }
    }

    /// What the click key and the confirm key do. As long as the letters still choose, only a changed choice shows on
    /// screen.
    private var actionKeys: [OverlayStatusFragment] {
        guard clicksAreOn else { return [.clicksOff] + changedAction }
        let comesNext = stage == .resolved || nudge != nil
        return [.instruction("\(clickKeyName) to click", compact: comesNext ? nil : "")] + (changedAction.isEmpty
            ? [.state(action.name, instructionPrefix: "\(confirmKeyName): ", compact: "")] : changedAction)
    }

    /// What the confirm key does, if the person has changed that.
    private var changedAction: [OverlayStatusFragment] {
        guard action != .primaryClick else { return [] }
        return [.state(action.name, instructionPrefix: clicksAreOn ? "\(confirmKeyName): " : nil)]
    }

    /// What the release of the held key does.
    private var release: [OverlayStatusFragment] {
        [.state(releaseText)] + (action == .move ? [] : nextAction)
    }

    private var releaseText: String { action == .move ? "Release to move" : "Release to click" }

    /// What comes next, without a key, because no other key can change it now. A plain click needs no words on screen.
    private var nextAction: [OverlayStatusFragment] {
        [.state(action.name, compact: action == .primaryClick ? "" : nil)]
    }

    // MARK: Continuous Grid and Nudge

    private var continuousStatus: [OverlayStatusFragment] {
        var status: [OverlayStatusFragment] = [.state("Continuous Grid"), .state(action.name)]
        switch stage {
        case .fullGrid: status.append(.instruction("Choose the next target"))
        case .rowSelected, .cellSelected: status.append(.instruction(stepText))
        case .resolved: status.append(.state(releaseActs ? releaseText : stepText))
        }
        if !clicksAreOn { status.append(.clicksOff) }
        if stage == .fullGrid, let gridRepeatKeyName {
            status.append(.instruction("\(gridRepeatKeyName) to repeat the last click"))
        }
        return status + [.instruction("\(KeyLegends.name(of: GridKeys.continuousGrid)) to stop"), .close()]
    }

    /// For example "Nudge · 2 points right, 1 point down". Where the nudge has begun, only "Nudge".
    private func nudgeStatus(_ nudge: NudgePresentation) -> [OverlayStatusFragment] {
        let ways = [(nudge.right, "right", "left"), (nudge.down, "down", "up")].filter { $0.0 != 0 }.map {
            "\(amount(abs($0.0), "point")) \($0.0 > 0 ? $0.1 : $0.2)"
        }
        return [.state("Nudge")] + (ways.isEmpty ? [] : [.state(ways.joined(separator: ", "))])
            + (releaseActs ? release : actionKeys) + [.undo, .close(onScreen: false)]
    }

    // MARK: Free Mode

    private func freeModeStatus(_ freeMode: OverlayFreeMode) -> [OverlayStatusFragment] {
        var activity: [String] = []
        let keys = freeMode.keys
        if let button = keys.heldButton { activity.append("\(button.name) button") }
        if let direction = keys.direction { activity.append("Move \(direction.name)") }
        if keys.direction != nil, let speed = keys.speedClass.name { activity.append(speed) }
        if let scroll = keys.scrollDirection { activity.append("Scroll \(scroll.name)") }
        if freeMode.clicksOnRelease { activity.append("Release to click") }
        if activity.isEmpty { activity = ["Ready"] }

        var status: [OverlayStatusFragment] = [.state("Free Mode", compact: "FREE")]
        status += activity.map { .state($0, compact: "") }
        if let hint = freeMode.keyHint { status.append(.instruction(hint)) }
        status.append(.close())
        if !clicksAreOn { status.append(.clicksOff) }
        if let seconds = freeMode.closesAfterSeconds {
            status.append(.state("Closes after \(amount(seconds, "second")) without a key", compact: ""))
        }
        return status
    }

    /// "1 point", "12 points", "0.25 points".
    private func amount(_ value: Double, _ unit: String) -> String {
        let rounded = (value * 100).rounded() / 100
        let number = rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
        return "\(number) \(unit)\(rounded == 1 ? "" : "s")"
    }
}

private extension FreeModeSpeedClass {
    var name: String? {
        switch self {
        case .base: nil
        case .slow: "Slow"
        case .fast2: "2× speed"
        case .fast4: "4× speed"
        case .fast8: "8× speed"
        }
    }
}
