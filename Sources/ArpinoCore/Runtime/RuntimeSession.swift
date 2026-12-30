import Foundation

// The mode that is open and what belongs to it.

// MARK: The session

/// The mode that is open. It keeps the environment it was opened with. If that must change, the session ends first.
final class OpenSession {
    let token: SessionToken
    let environment: RuntimeEnvironment
    /// The display or the window that the grid covers.
    let geometry: OverlayGeometry
    /// What the keys have chosen in the grid.
    var grid: GridEngine
    /// Set for the grid of a window and for Quick Mode.
    private(set) var window: (any RuntimeWindow)?
    private(set) var windowSearch: WindowSearch?
    /// The overlay has shown the grid, the labels or the areas, or a key has counted already. From then on, the next
    /// key can be meant for this window.
    var isInUse = false

    // The grid
    /// The key that will click the chosen spot, until its click is done.
    var clickingKey: ClickingKey?
    var letterNudgeHold: LetterNudgeHold?
    /// The click key has been down for long enough, so W, A, S and D nudge now.
    var lettersNudge = false
    /// Continuous Grid can repeat this click.
    var lastClick: RepeatableClick?
    var repeatProposal: RepeatProposal?
    var guidance: RuntimeGuidance?
    var guidedCell: RuntimeGuidedCell?

    var quickMode: RuntimeQuickMode?
    var freeMode: RuntimeFreeMode?
    /// What the drag key does. The button that it holds is in `drag`.
    var keyDrag: KeyDrag?
    /// A mouse button that a key holds down.
    var drag: ButtonDrag?

    /// The click, move or scroll that is on its way to macOS.
    var pendingEffect: PendingEffect?
    /// So many checks in a row could not read the held keys.
    var unreadableKeyChecks = 0

    init(
        token: SessionToken, environment: RuntimeEnvironment, geometry: OverlayGeometry,
        window: (any RuntimeWindow)? = nil, windowSearch: WindowSearch? = nil
    ) {
        self.token = token
        self.environment = environment
        self.geometry = geometry
        grid = GridEngine(gridResolution: GridResolution(for: geometry), keyMatrix: environment.settings.gridKeys)
        self.window = window
        self.windowSearch = windowSearch
    }

    /// False once the front window has moved or changed. Its grid then no longer fits.
    var geometryIsCurrent: Bool { window?.isCurrent ?? true }

    /// What was chosen goes on into the next mode, and the window with it. So the end of this mode does not let go of
    /// the window. Nil if nobody can say anything about the target.
    func handOver(_ target: OutputTarget, at point: DesktopPoint) -> ChosenTarget? {
        guard target.window != nil || target.control != nil else { return nil }
        defer { (window, windowSearch) = (nil, nil) }
        return ChosenTarget(point, target, keeping: windowSearch)
    }
}

/// A key whose release clicks what is chosen: a click key, or the last grid key while Guided is off or in Continuous
/// Grid. The key of Free Mode sends the pointer there in the same way, and that mode follows.
struct ClickingKey {
    let key: String
    let action: PointerAction
    /// The modifiers that were down with the key. A grid key ignores them.
    var modifiers: Set<KeyModifier> = []
    /// The grid before this key went down. As long as it is down, Delete goes back to that. Only set in the grid.
    var gridBefore: GridEngine?
    /// The key is up. From then on the click is certain, and it follows as soon as the overlay shows what it does.
    var isReleased = false
    var opensFreeMode = false

    /// It acts at its press.
    static let freeMode = ClickingKey(
        key: GridKeys.freeMode, action: .move, isReleased: true, opensFreeMode: true)
}

/// A click key is down. If it stays down, W, A, S and D nudge the spot from then on.
final class LetterNudgeHold: Sendable {
    let due: UInt64

    init(due: UInt64) { self.due = due }
}

struct RepeatableClick: Equatable {
    let point: NormalizedGridPoint
    let action: PointerAction
    let modifiers: Set<KeyModifier>
}

/// The repeat key is down, and the overlay shows the click that its release will repeat.
struct RepeatProposal {
    let click: RepeatableClick
    /// The key is up.
    var isReleased = false
}
