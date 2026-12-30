/// Everything that one drawing of the overlay needs. It gives no permission: what a key does is decided by the runtime.
public struct OverlayFrame: Equatable, Sendable {
    /// Each frame has a larger number than the one before.
    public var presentationGeneration: UInt64
    public var geometry: OverlayGeometry
    /// "Display 2 of 3", for VoiceOver. Nil if there is only one.
    var displayPosition: String?
    public var theme: VisualTheme

    // The grid.
    public var stage: GridSelectionStage
    public var layout: GridFrameLayout
    public var selectedRegion: NormalizedGridRect?
    public var subgridRegion: NormalizedGridRect?
    /// The mark: where the pointer goes or acts next. Nil in Free Mode, because the pointer itself is there.
    public var reticle: NormalizedGridPoint?
    /// What happens at the mark. If a click is on its way, this is that click, whatever the confirm key does.
    public var action = PointerAction.primaryClick
    public var nudge: NudgePresentation?
    /// Continuous Grid: a click opens the next grid.
    public var isContinuous = false
    /// Only the sample in the settings shows all of the grid, although one of its points is chosen.
    var showsWholeGrid = false
    /// A suggested control still leaves the third letter available.
    public internal(set) var showsFaintSubgrid = false
    /// False while clicks are off. The keys then only show where they would act.
    public var clicksAreOn = false
    /// True while a key is down whose release acts at the mark.
    var releaseActs = false

    // What lies over the grid, or takes its place.
    public var freeMode: OverlayFreeMode?
    public var quickMode: OverlayQuickModeAnnotation?
    public var guidance: OverlayGuidanceAnnotation?
    public var gridRepeat: OverlayGridRepeatAnnotation?
    /// The words for the drag key's drag, while there is one.
    var dragStatus: [OverlayStatusFragment]?
    /// Why the click on a suggested control was not made. The small grid is back then.
    var refusal: OverlayGuidanceState?

    // The keys that the status names.
    var clickKeyName = "Space"
    var confirmKeyName = "Return"
    /// Nil if there is no click to repeat.
    var gridRepeatKeyName: String?
    var scopeToggleHint: String?
}

extension OverlayFrame {
    /// Only the grid, while clicks are off.
    public init(presentationGeneration: UInt64, theme: VisualTheme, geometry: OverlayGeometry, grid: GridSnapshot) {
        self.init(
            presentationGeneration: presentationGeneration, geometry: geometry, theme: theme,
            stage: grid.stage, layout: GridFrameLayout(grid))
        selectedRegion = grid.selectedRegion
        subgridRegion = grid.subgridRegion
        reticle = grid.reticle.map(geometry.mark)
        action = grid.pointerSelection.action
        nudge = grid.nudge
        isContinuous = grid.isContinuous
    }

    /// The grid, Free Mode or Quick Mode with these settings. The runtime adds what else is going on.
    init(
        presentationGeneration: UInt64, environment: RuntimeEnvironment, geometry: OverlayGeometry,
        grid: GridSnapshot, freeMode: OverlayFreeMode? = nil, quickMode: OverlayQuickModeAnnotation? = nil
    ) {
        let displays = environment.displaySnapshot.displays, settings = environment.settings
        self.init(
            presentationGeneration: presentationGeneration, theme: environment.theme, geometry: geometry, grid: grid)
        if displays.count > 1, let index = displays.firstIndex(of: geometry.display) {
            displayPosition = "Display \(index + 1) of \(displays.count)"
        }
        if freeMode != nil || quickMode != nil { layout = .withoutCells(grid.gridResolution) }
        if freeMode != nil { reticle = nil }
        clicksAreOn = environment.capability.clicksAreOn
        self.freeMode = freeMode
        self.quickMode = quickMode
        clickKeyName = settings.actionKeys.name(of: .click)
        confirmKeyName = settings.actionKeys.name(of: .confirm)
        let otherScope = geometry.scope == .display ? "front window" : "whole display"
        scopeToggleHint = settings.shortcuts.grid.instruction.map { "\($0) again for the \(otherScope)" }
    }

    /// What the frame is about.
    public enum Content: Equatable, Sendable {
        case grid(GridSelectionStage)
        /// The arrow keys move the final spot. Before that, the letters of the grid still count and stay on screen.
        case nudge
        case freeMode
    }

    public var content: Content {
        if freeMode != nil { .freeMode } else if nudge != nil, stage == .resolved { .nudge } else { .grid(stage) }
    }

    /// The part of the grid that is visible: each choice leaves less of it. Nil if no grid is there at all.
    public var visiblePart: NormalizedGridRect? {
        if quickMode != nil { return nil }
        return switch content {
        case _ where showsWholeGrid, .grid(.fullGrid): .full
        case .grid(.rowSelected): selectedRegion
        case .grid(.cellSelected): subgridRegion ?? selectedRegion
        case .grid(.resolved) where showsFaintSubgrid: subgridRegion
        case .grid(.resolved), .nudge, .freeMode: nil
        }
    }
}
