/// The parts of the overlay whose color a person can change, by their names in the settings file.
public enum OverlayColor: String, CaseIterable, Sendable {
    case backdrop, border, lines, smallLines, selection, foundControl
    case labels, status, labelPlate, outline
    case clickMark, moveMark, dragMark, otherButtonMark

    /// Text and lines with the color below them. A person must be able to read these.
    static let readable: [(text: OverlayColor, plate: OverlayColor)] = [
        (.labels, .labelPlate), (.status, .labelPlate), (.labels, .selection), (.outline, .border),
    ]

    /// One short sentence for a person.
    public var description: String {
        switch self {
        case .backdrop: "The background."
        case .border:
            "The border of the grid, of the chosen square and of the loupe, the lines around the mark for a left "
                + "click during a nudge, the ones during a drag, and the background of the badges."
        case .lines: "The lines between the squares."
        case .smallLines: "The lines between the small cells."
        case .selection: "The chosen row or square, and the chosen label in Quick Mode."
        case .foundControl:
            "The ring around a control that Arpino found, the lines between the areas, and the line from a label to "
                + "its control."
        case .labels: "The text of the labels, the border of those in Quick Mode, and the symbols in the marks."
        case .status: "The text of the status line on the whole grid. On a card, it has the color of labels."
        case .labelPlate: "The background of the labels, of the status, and of the symbols in the marks."
        case .outline: "The border of the labels in the grid, the dark edge of the marks, and the text of the badges."
        case .clickMark: "The mark for a click, also while the drag key holds an item, and the mark of Free Mode."
        case .moveMark:
            "The mark for a move without a click, the lines around it during a nudge, and the arrows of Free Mode."
        case .dragMark: "The mark of Free Mode while you hold a button key and move."
        case .otherButtonMark:
            "The mark for every other button than the left one, the lines around it during a nudge, and the mark for "
                + "a held button in Free Mode."
        }
    }
}

/// macOS asks for the second look while Increase Contrast is on.
public enum OverlayLook: CaseIterable, Sendable {
    case standard
    case highContrast

    /// The levels AA and AAA of the Web Content Accessibility Guidelines.
    var lowestContrast: Double { self == .standard ? 4.5 : 7 }
}

/// A set of colors for both looks. Each one passes the contrast rules as it is. THIRD_PARTY_LICENSES.md says where the
/// colors of Gorp, Solarized and Dracula come from.
public enum Colorway: String, CaseIterable, Sendable {
    /// The colors that Arpino comes with.
    case arpino
    case monochrome
    case solarizedLight
    case solarizedDark
    case dracula
    case terminal
    /// Beige labels, sage lines, and a blue for the chosen cell that is dark enough to read the labels on it.
    case gorp

    public var name: String {
        switch self {
        case .arpino: "Arpino"
        case .monochrome: "Monochrome"
        case .solarizedLight: "Solarized Light"
        case .solarizedDark: "Solarized Dark"
        case .dracula: "Dracula"
        case .terminal: "Terminal"
        case .gorp: "Gorp"
        }
    }

    public func color(of part: OverlayColor, in look: OverlayLook) -> String {
        let (backdrop, border, labels, selection) = mainColors(in: look)
        let isStandard = look == .standard
        return switch part {
        case .backdrop: backdrop
        case .border: border
        case .lines where self == .arpino: isStandard ? "#64748B99" : "#CBD5E1"
        case .smallLines where self == .arpino: isStandard ? "#94A3B880" : "#CBD5E1"
        case .lines, .smallLines: border
        case .labels: labels
        case .status where self == .arpino: isStandard ? "#CBD5E1" : "#F1F5F9"
        case .status: labels
        case .selection: selection
        // These are the same everywhere.
        case .labelPlate: isStandard ? "#020617D9" : "#000000F2"
        case .outline: isStandard ? "#020617" : "#000000"
        case .foundControl: "#34D399"
        case .clickMark: "#F8FAFC"
        case .moveMark: "#22D3EE"
        case .dragMark: "#FB7185"
        case .otherButtonMark: "#A78BFA"
        }
    }

    private func mainColors(
        in look: OverlayLook
    ) -> (backdrop: String, border: String, labels: String, selection: String) {
        switch (self, look) {
        #if os(Linux)
        // Keep the target visible without fading the labels, border or grid lines.
        case (.arpino, .standard): ("#08111A40", "#22D3EE", "#F8FAFC", "#0E749040")
        #else
        case (.arpino, .standard): ("#08111AB8", "#22D3EE", "#F8FAFC", "#0E749066")
        #endif
        case (.arpino, .highContrast): ("#020617F0", "#00E5FF", "#FFFFFF", "#155E75CC")
        case (.monochrome, .standard): ("#000000B8", "#BFBFBF", "#F2F2F2", "#3F3F3F66")
        case (.monochrome, .highContrast): ("#000000F0", "#FFFFFF", "#FFFFFF", "#202020CC")
        case (.solarizedLight, .standard): ("#FDF6E3B8", "#2AA198", "#FDF6E3", "#073642CC")
        case (.solarizedLight, .highContrast): ("#FDF6E3F0", "#93A1A1", "#FDF6E3", "#002B36")
        case (.solarizedDark, .standard): ("#002B36B8", "#2AA198", "#93A1A1", "#073642")
        case (.solarizedDark, .highContrast): ("#002B36F0", "#93A1A1", "#FDF6E3", "#002B36")
        case (.dracula, .standard): ("#282A36B8", "#BD93F9", "#F8F8F2", "#44475A66")
        case (.dracula, .highContrast): ("#282A36F0", "#BD93F9", "#F8F8F2", "#44475ACC")
        case (.terminal, .standard): ("#000000B8", "#00FF00", "#00FF00", "#00330066")
        case (.terminal, .highContrast): ("#000000F0", "#00FF00", "#00FF00", "#003300CC")
        case (.gorp, .standard): ("#14120CB8", "#AEC3BA", "#D7D2CC", "#34485CCC")
        case (.gorp, .highContrast): ("#14120CF0", "#AEC3BA", "#F2EFEA", "#2E3F50CC")
        }
    }
}
