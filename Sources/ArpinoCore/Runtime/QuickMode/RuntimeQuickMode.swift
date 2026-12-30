import Foundation

/// Quick Mode while it is open: the labels on the controls, and what the person has typed.
final class RuntimeQuickMode {
    /// The number of this search. Choosing an area begins a new one.
    let generation: UInt64
    /// The part of the window that is searched. Nil for all of it.
    let area: DesktopRect?
    /// The overlay shows the areas, and the next key chooses one.
    let isChoosingArea: Bool

    // What is on screen
    var status: [OverlayStatusFragment] = []
    /// Why the last click was not made. The status says it until the person goes on.
    var refusal: String?
    var labels: [OverlayQuickHint] = []
    var statusPlace: OverlayStatusCard.Place

    // The controls
    /// Nil while there are no labels.
    var typing: QuickModeTypingState?
    /// Then there are labels, or the status says why there are none.
    var searchHasEnded = false
    /// Why there is nothing to label. The confirm key then opens the grid instead, if the window has room for it.
    var reasonWithoutLabels: QuickModeWithoutLabels?
    /// The search by name while there are no labels: the controls are not known yet, or there is none.
    var searchWithoutLabels: QuickModeNameSearch?

    // What a click does
    var selection = PointerSelection.default
    /// After a click on a checkbox, the labels stay for the next one. Every other click closes Quick Mode.
    var isContinuous = false

    // Keys
    /// The overlay has shown the labels. From then on, a key means one of them.
    var labelsWereVisible = false
    /// The key that will click the chosen control, until its click is done.
    var clickingKey: ClickingKey?
    /// The search by name that has found this control. If the click is refused, that search goes on.
    var searchOfTheClick: QuickModeNameSearch?
    /// The page may have moved since that click has begun. So its labels lie beside their controls now.
    var pageHasMoved = false

    init(generation: UInt64, area: DesktopRect?, isChoosingArea: Bool, statusPlace: OverlayStatusCard.Place) {
        self.generation = generation
        self.area = area
        self.isChoosingArea = isChoosingArea
        self.statusPlace = statusPlace
    }

    /// The overlay says only that the controls are loading.
    var isLoading: Bool { typing == nil && searchWithoutLabels == nil && !searchHasEnded && !isChoosingArea }

    /// The search by name. Nil while labels are typed.
    var nameSearch: QuickModeNameSearch? { searchWithoutLabels ?? typing?.search }

    /// Letters and digits are the text of a search by name. Only Delete, a click or another mode ends that.
    var isSearching: Bool { nameSearch != nil }

    /// The key that is down, or has just come up, clicks a checkbox, and the labels stay after that.
    var staysOpenAfterTheClick: Bool {
        isContinuous && clickingKey?.action == .primaryClick && typing?.selectedHint?.candidate.role == .checkBox
    }

    /// The person types a label or a name, and it chooses no control so far.
    var choiceIsUnfinished: Bool {
        typing?.selectedHint == nil && (isSearching || typing?.typedTokens.isEmpty == false)
    }
}
