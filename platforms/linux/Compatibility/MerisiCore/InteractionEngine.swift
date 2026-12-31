import Foundation

public enum NudgeDirection: Equatable, Sendable {
    case up
    case down
    case left
    case right
}

public enum NudgeHoldOrigin: Equatable, Sendable {
    case finalCoordinate(String)
    case earlyAction(String)
    /// A held direct action key. Its nudge release acts with the press's
    /// explicit selection, never the preview selection.
    case directAction(DirectInteractionAction)

    public var physicalKey: String {
        switch self {
        case .finalCoordinate(let key), .earlyAction(let key):
            key
        case .directAction(let action):
            action.triggerKey
        }
    }

    public var isEarlyAction: Bool {
        if case .earlyAction = self { return true }
        return false
    }

    /// Early action and direct keys share Space's region grammar, so both
    /// may nudge with WASD while held.
    public var isActionKeyHold: Bool {
        switch self {
        case .earlyAction, .directAction: true
        case .finalCoordinate: false
        }
    }
}

public struct NudgeConfiguration: Equatable, Sendable {
    public let finalKeyHoldNanoseconds: UInt64
    public let nudgeStepLogicalUnits: Double
    public let enableWASDWhileHoldingSpace: Bool

    public init(
        finalKeyHoldNanoseconds: UInt64,
        nudgeStepLogicalUnits: Double,
        enableWASDWhileHoldingSpace: Bool
    ) {
        self.finalKeyHoldNanoseconds = max(1, finalKeyHoldNanoseconds)
        self.nudgeStepLogicalUnits = nudgeStepLogicalUnits.isFinite
            && nudgeStepLogicalUnits > 0
            ? nudgeStepLogicalUnits
            : 1
        self.enableWASDWhileHoldingSpace = enableWASDWhileHoldingSpace
    }

    public static let macOSDefault = NudgeConfiguration(
        finalKeyHoldNanoseconds: 180_000_000,
        nudgeStepLogicalUnits: 1,
        enableWASDWhileHoldingSpace: false
    )
}

public struct NudgeHoldToken: Equatable, Sendable {
    public let id: UUID
    public let deadlineNanoseconds: UInt64

    fileprivate init(id: UUID, deadlineNanoseconds: UInt64) {
        self.id = id
        self.deadlineNanoseconds = deadlineNanoseconds
    }
}

public struct NudgeAdjustment: Equatable, Sendable {
    public let direction: NudgeDirection
    public let normalizedDeltaX: Double
    public let normalizedDeltaY: Double
    public let requestedLogicalUnits: Double

    public init(
        direction: NudgeDirection,
        normalizedDeltaX: Double,
        normalizedDeltaY: Double,
        requestedLogicalUnits: Double
    ) {
        self.direction = direction
        self.normalizedDeltaX = normalizedDeltaX
        self.normalizedDeltaY = normalizedDeltaY
        self.requestedLogicalUnits = requestedLogicalUnits
    }
}

public struct NudgePresentation: Equatable, Sendable {
    public let entryID: UUID
    public let direction: NudgeDirection?
    public let cumulativeLogicalUnits: Double
    /// The held key's own action, when it has one. Release performs this rather
    /// than the preview selection, so presentation must read it first.
    public let explicitReleaseSelection: PointerSelection?

    public init(
        entryID: UUID,
        direction: NudgeDirection?,
        cumulativeLogicalUnits: Double,
        explicitReleaseSelection: PointerSelection? = nil
    ) {
        self.entryID = entryID
        self.direction = direction
        self.cumulativeLogicalUnits = cumulativeLogicalUnits
        self.explicitReleaseSelection = explicitReleaseSelection
    }
}

public struct GridInteractionConfiguration: Equatable, Sendable {
    public let physicalKeyMatrix: [[String]]
    public let previousDisplayKey: String
    public let nextDisplayKey: String
    public let undoKey: String
    public let earlyActionKey: String
    public let actionCycleKey: String
    public let buttonCycleKey: String
    public let clickCountCycleKey: String
    public let continuousToggleKey: String
    public let freeModeKey: String
    public let gridModeKey: String
    public let nudgeConfiguration: NudgeConfiguration
    private let additionalActiveKeys: Set<String>

    private init(
        physicalKeyMatrix: [[String]],
        additionalActiveKeys: Set<String>,
        previousDisplayKey: String,
        nextDisplayKey: String,
        undoKey: String,
        earlyActionKey: String,
        actionCycleKey: String,
        buttonCycleKey: String,
        clickCountCycleKey: String,
        continuousToggleKey: String,
        freeModeKey: String,
        gridModeKey: String,
        nudgeConfiguration: NudgeConfiguration
    ) {
        self.physicalKeyMatrix = physicalKeyMatrix
        self.additionalActiveKeys = additionalActiveKeys
        self.previousDisplayKey = previousDisplayKey
        self.nextDisplayKey = nextDisplayKey
        self.undoKey = undoKey
        self.earlyActionKey = earlyActionKey
        self.actionCycleKey = actionCycleKey
        self.buttonCycleKey = buttonCycleKey
        self.clickCountCycleKey = clickCountCycleKey
        self.continuousToggleKey = continuousToggleKey
        self.freeModeKey = freeModeKey
        self.gridModeKey = gridModeKey
        self.nudgeConfiguration = nudgeConfiguration
    }

    public var activeKeys: Set<String> { activeKeys(selecting: .macOSDefault) }

    /// The grid's active keys when `matrix` supplies the selection keys.
    /// Keys only the packaged matrix selected are not active otherwise.
    public func activeKeys(selecting matrix: GridKeyMatrix) -> Set<String> {
        Set(matrix.keys)
            .union(additionalActiveKeys)
            .union([
                previousDisplayKey,
                nextDisplayKey,
                undoKey,
                earlyActionKey,
                actionCycleKey,
                buttonCycleKey,
                clickCountCycleKey,
                continuousToggleKey,
                freeModeKey,
                gridModeKey,
            ])
    }

    /// Explicit nearby-button query key; already an active grid key.
    public var assistKey: String { "C" }

    public var displayCycleKeys: [String: DisplayCycleDirection] {
        [
            previousDisplayKey: .previous,
            nextDisplayKey: .next,
        ]
    }

    public var nudgeArrowKeys: [String: NudgeDirection] {
        [
            "ArrowUp": .up,
            "ArrowDown": .down,
            "ArrowLeft": .left,
            "ArrowRight": .right,
        ]
    }

    public var nudgeWASDKeys: [String: NudgeDirection] {
        [
            "W": .up,
            "S": .down,
            "A": .left,
            "D": .right,
        ]
    }

    /// The packaged W/S/A/D map, owned by the shared validated bindings.
    public var freeModeDirectionKeys: [String: FreeModeDirection] {
        FreeModeDirectionBindings.macOSDefault.directionKeys
    }

    public var freeModeScrollDirectionKeys: [String: FreeModeScrollDirection] {
        [
            "M": .up,
            "Comma": .down,
            "Period": .left,
            "Slash": .right,
        ]
    }

    public var freeModeButtonKeys: [String: FreeModeButton] {
        [
            "Space": .primary,
            "R": .secondary,
            "E": .middle,
            "Q": .back,
            "F": .forward,
        ]
    }

    public var freeModeSpeedKeys: [String: FreeModeSpeedModifier] {
        ["J": .slow, "K": .fast2, "L": .fast4, "Semicolon": .fast8]
    }

    public static let macOSDefault = GridInteractionConfiguration(
        physicalKeyMatrix: [
            ["A", "S", "D", "F"],
            ["G", "H", "J", "K"],
            ["L", "Semicolon", "Q", "W"],
            ["E", "R", "T", "Y"],
        ],
        additionalActiveKeys: [
            "Tab",
            "P", "Z", "X", "V", "Backslash", "I", "M", "C",
            "Comma", "Period", "Slash", "Escape",
        ],
        previousDisplayKey: "LeftBracket",
        nextDisplayKey: "RightBracket",
        undoKey: "Delete",
        earlyActionKey: "Space",
        actionCycleKey: "Z",
        buttonCycleKey: "X",
        clickCountCycleKey: "V",
        continuousToggleKey: "B",
        freeModeKey: "M",
        gridModeKey: "G",
        nudgeConfiguration: .macOSDefault
    )
}

/// One validated 4×4 physical selection matrix, in row-major order. The
/// runtime installs it once per accepted configuration generation, and the
/// same value carries key acceptance, displayed labels and hint alphabets.
///
/// Selection is the lowest grid routing precedence, so the matrix may not take
/// any key that a live grid session routes first: the packaged display,
/// undo, Continuous, Free Mode entry and Assist keys, the declared pause and
/// contrast keys, Tab and the candidate's own action and repeat keys. Keys
/// whose other meaning is mode-separated stay legal, exactly as in the
/// packaged matrix: the Free Mode return key and held Free Mode keys (only
/// routed while Free Mode is active) and Space-held WASD Nudge.
public struct GridKeyMatrix: Equatable, Sendable {
    public enum ValidationError: Error, Equatable, Sendable {
        case shape
        case unsupportedKey(String)
        case duplicateKey(String)
        case reservedKey(String)
        case conflictingAction(String, InOverlayActionBindings.Command)
        case conflictingRepeatKey(String)
    }

    /// Character keys with one fixed visible glyph: the Quick label tokens.
    public static let supportedKeys: Set<String> = QuickModeAlphabet.supportedTokens
        .intersection(InOverlayActionBindings.supportedPhysicalKeys)

    /// Non-selection grid keys: those routed ahead of selection in every
    /// session, and the fixed pause and contrast roles.
    public static let reservedKeys: Set<String> = {
        let grid = GridInteractionConfiguration.macOSDefault
        return Set(grid.displayCycleKeys.keys)
            .union(grid.nudgeArrowKeys.keys)
            .union([
                grid.undoKey, grid.continuousToggleKey, grid.freeModeKey,
                grid.assistKey, "Escape", "Tab", "Backslash", "P",
            ])
    }()

    public let rows: [[String]]
    /// Row-major; index 0...15 is the selection position.
    public let keys: [String]
    /// The display label of each key, in the same order, as the keyboard in
    /// use prints it. Read when a frame is built, so a layout change shows
    /// in the next grid.
    public var labels: [String] { keys.map(Self.label(forKey:)) }
    /// Quick and Dialog hint labels, in grid order.
    public let hintAlphabet: QuickModeAlphabet
    private let indices: [String: Int]

    private init(rows: [[String]], hintAlphabet: QuickModeAlphabet) {
        self.rows = rows
        keys = rows.flatMap { $0 }
        self.hintAlphabet = hintAlphabet
        indices = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) })
    }

    public static let macOSDefault: GridKeyMatrix = {
        guard case .success(let matrix) = shapeAndKeys(
            GridInteractionConfiguration.macOSDefault.physicalKeyMatrix
        ) else { preconditionFailure("packaged grid matrix must validate") }
        return matrix
    }()

    public func index(of key: String) -> Int? { indices[key] }

    /// Validates the matrix together with the actions and repeat key the same
    /// configuration installs with it.
    public static func validated(
        _ rows: [[String]],
        inOverlayActions: InOverlayActionBindings,
        repeatLastActionKey: String?
    ) -> Result<GridKeyMatrix, ValidationError> {
        shapeAndKeys(rows).flatMap { matrix in
            matrix.compatibilityError(
                with: inOverlayActions, repeatLastActionKey: repeatLastActionKey
            ).map { .failure($0) } ?? .success(matrix)
        }
    }

    /// Re-checks this validated matrix against the actions and repeat key of a
    /// composed runtime environment.
    public func isCompatible(
        with inOverlayActions: InOverlayActionBindings,
        repeatLastActionKey: String?
    ) -> Bool {
        compatibilityError(with: inOverlayActions, repeatLastActionKey: repeatLastActionKey) == nil
    }

    private func compatibilityError(
        with actions: InOverlayActionBindings,
        repeatLastActionKey: String?
    ) -> ValidationError? {
        for key in keys {
            if let command = actions.command(forPhysicalKey: key) {
                return .conflictingAction(key, command)
            }
            if key == repeatLastActionKey { return .conflictingRepeatKey(key) }
        }
        return nil
    }

    // Raw keys are checked before any unique-key dictionary is built, so a
    // duplicate refuses instead of trapping.
    private static func shapeAndKeys(_ rows: [[String]]) -> Result<GridKeyMatrix, ValidationError> {
        guard rows.count == 4, rows.allSatisfy({ $0.count == 4 }) else {
            return .failure(.shape)
        }
        var seen: Set<String> = []
        for key in rows.flatMap({ $0 }) {
            guard supportedKeys.contains(key) else { return .failure(.unsupportedKey(key)) }
            guard !reservedKeys.contains(key) else { return .failure(.reservedKey(key)) }
            guard seen.insert(key).inserted else { return .failure(.duplicateKey(key)) }
        }
        // The alphabet is checked on US characters, which are always plain
        // and distinct. What is drawn comes from the keyboard's legend.
        let hints = rows.flatMap { $0 }.map {
            QuickModeKey(token: $0, glyph: KeyLegend.unitedStatesGlyph(forKey: $0))
        }
        guard case .success(let alphabet) = QuickModeAlphabet.make(hints) else {
            return .failure(.shape)
        }
        return .success(GridKeyMatrix(rows: rows, hintAlphabet: alphabet))
    }

    /// What the keyboard in use prints on a supported key.
    static func label(forKey key: String) -> String {
        KeyLegends.glyph(forKey: key)
    }
}

public enum ConfigurationGridKeyMatrixProjectionError: Error, Equatable, Sendable {
    case malformed
    case invalid(GridKeyMatrix.ValidationError)
}

public extension NormalizedConfiguration {
    /// Projects `grid.matrix` jointly with this configuration's own in-overlay
    /// actions and repeat key. There is no default fallback.
    func gridKeyMatrix() -> Result<GridKeyMatrix, ConfigurationGridKeyMatrixProjectionError> {
        struct Root: Decodable { let grid: Grid }
        struct Grid: Decodable { let matrix: [[String]] }
        let rows: [[String]]
        do {
            rows = try JSONDecoder().decode(Root.self, from: canonicalJSON()).grid.matrix
        } catch {
            return .failure(.malformed)
        }
        guard case .success(let actions) = inOverlayActionBindings() else {
            return .failure(.malformed)
        }
        return GridKeyMatrix.validated(
            rows, inOverlayActions: actions, repeatLastActionKey: gridRepeatKey()
        ).mapError(ConfigurationGridKeyMatrixProjectionError.invalid)
    }
}

/// One accepted configuration generation's selection matrix. A nil matrix
/// marks a refused projection, which runtime adoption refuses rather than
/// replacing with the packaged matrix.
public struct RuntimeGridKeyMatrixSnapshot: Equatable, Sendable {
    public let configurationGeneration: UInt64
    public let matrix: GridKeyMatrix?

    public init(configurationGeneration: UInt64, matrix: GridKeyMatrix?) {
        self.configurationGeneration = configurationGeneration
        self.matrix = matrix
    }

    public init(configurationGeneration: UInt64, normalizedConfiguration: NormalizedConfiguration) {
        self.init(
            configurationGeneration: configurationGeneration,
            matrix: try? normalizedConfiguration.gridKeyMatrix().get()
        )
    }
}

public enum GridSelectionStage: Int, Equatable, Sendable {
    case fullGrid = 0
    case rowSelected = 1
    case cellSelected = 2
    case resolved = 3
}

/// The closed, preview-only Continuous Mode state. It never schedules,
/// dispatches, or implies pointer output.
public enum ContinuousPreviewState: Equatable, Sendable {
    case inactive
    case active

    public var isActive: Bool { self == .active }
}

public struct InteractionSnapshot: Equatable, Sendable {
    public let stage: GridSelectionStage
    public let selectedRegion: NormalizedGridRect?
    public let subgridRegion: NormalizedGridRect?
    public let reticle: NormalizedGridPoint?
    public let nudge: NudgePresentation?
    public let continuousPreview: ContinuousPreviewState
    public let pointerSelection: PointerSelection
    public let pointerPreviewIntent: PointerPreviewIntent
    public let gridResolution: GridResolution
    /// The validated matrix the engine accepted keys with; labels use it.
    public let keyMatrix: GridKeyMatrix

    init(
        stage: GridSelectionStage,
        selectedRegion: NormalizedGridRect?,
        subgridRegion: NormalizedGridRect?,
        reticle: NormalizedGridPoint?,
        nudge: NudgePresentation? = nil,
        continuousPreview: ContinuousPreviewState = .inactive,
        pointerSelection: PointerSelection = .default,
        gridResolution: GridResolution = .display,
        keyMatrix: GridKeyMatrix = .macOSDefault
    ) {
        self.stage = stage
        self.selectedRegion = selectedRegion
        self.subgridRegion = subgridRegion
        self.reticle = reticle
        self.nudge = nudge
        self.continuousPreview = continuousPreview
        self.pointerSelection = pointerSelection
        self.pointerPreviewIntent = PointerPreviewIntent(selection: pointerSelection)
        self.gridResolution = gridResolution
        self.keyMatrix = keyMatrix
    }

    public var selectionDepth: Int { stage.rawValue }
    public var isContinuousPreview: Bool { continuousPreview.isActive }

    public static let fullGrid = InteractionSnapshot(
        stage: .fullGrid,
        selectedRegion: nil,
        subgridRegion: nil,
        reticle: nil,
        nudge: nil
    )
}

/// Preview-only pointer settings. Selecting a value never grants output
/// authority or proves that a pointer effect has occurred.
public struct PointerSelection: Equatable, Sendable {
    public enum Action: String, Equatable, Sendable {
        case click
        case move
        case drag
    }

    public enum Button: String, Equatable, Sendable {
        case primary
        case secondary
        case middle
        case back
        case forward
    }

    public let action: Action
    public let button: Button
    public let clickCount: Int

    public init(action: Action, button: Button, clickCount: Int) {
        self.action = action
        self.button = button
        self.clickCount = min(3, max(1, clickCount))
    }

    public static let `default` = PointerSelection(
        action: .click,
        button: .primary,
        clickCount: 1
    )

    public var buttonIsApplicable: Bool { action != .move }
    public var clickCountIsApplicable: Bool { action == .click }

    func cyclingAction() -> PointerSelection {
        let nextAction: Action = switch action {
        case .click: .move
        case .move: .drag
        case .drag: .click
        }
        return PointerSelection(
            action: nextAction,
            button: button,
            clickCount: clickCount
        )
    }

    func cyclingButton() -> PointerSelection {
        let nextButton: Button = switch button {
        case .primary: .secondary
        case .secondary: .middle
        case .middle: .back
        case .back: .forward
        case .forward: .primary
        }
        return PointerSelection(
            action: action,
            button: nextButton,
            clickCount: clickCount
        )
    }

    func cyclingClickCount() -> PointerSelection {
        PointerSelection(
            action: action,
            button: button,
            clickCount: clickCount == 3 ? 1 : clickCount + 1
        )
    }
}

/// Closed, execution-free projection of the selected pointer operation.
/// Inapplicable values are deliberately absent rather than inferred later.
public enum PointerPreviewIntent: Equatable, Sendable {
    public enum ClickCount: Int, Equatable, Sendable {
        case one = 1
        case two = 2
        case three = 3
    }

    case click(button: PointerSelection.Button, clickCount: ClickCount)
    case move
    case drag(button: PointerSelection.Button)

    public init(selection: PointerSelection) {
        switch selection.action {
        case .click:
            let clickCount = ClickCount(rawValue: selection.clickCount)!
            self = .click(button: selection.button, clickCount: clickCount)
        case .move:
            self = .move
        case .drag:
            self = .drag(button: selection.button)
        }
    }
}

/// One direct action key's explicit selection and its physical key. It
/// overrides the preview selection for exactly one target and never
/// becomes the stored preview selection.
public struct DirectInteractionAction: Equatable, Sendable {
    public let identity: UUID
    public let selection: PointerSelection
    public let triggerKey: String

    public init(selection: PointerSelection, triggerKey: String, identity: UUID = UUID()) {
        self.identity = identity
        self.selection = selection
        self.triggerKey = triggerKey
    }
}

public enum InteractionEvent: Equatable, Sendable {
    case selectionKey(String)
    case cycleAction
    case cycleButton
    case cycleClickCount
    case toggleContinuousPreview
    case undo
    case earlyActionPressed
    case earlyActionReleased
    case directActionPressed(DirectInteractionAction)
    case directActionReleased(DirectInteractionAction)
}

public enum InteractionDecisionMode: Sendable {
    case pointerIntent
    case semanticOnly
}

public enum InteractionTargetingRoute: Equatable, Sendable {
    case threeKey
    case earlyAction
    case nudge
}

public enum InteractionSemanticResolution: Equatable, Sendable {
    case target(
        point: NormalizedGridPoint,
        route: InteractionTargetingRoute,
        intent: PointerPreviewIntent
    )
    case continuous(ContinuousPreviewState)
}

public enum PointerAction: Equatable, Sendable {
    /// The grid planner only makes a live action for the deliberately small
    /// personal surface: a one-, two-, or three-click primary or secondary
    /// action. Other preview choices stay representable, but cannot be
    /// silently rewritten into a primary click at the runtime boundary.
    case singleClick(PointerButton)
    case multiClick(PointerButton, PointerClickCount)
}

public struct PointerActionIntent: Equatable, Sendable {
    public let target: NormalizedGridPoint
    public let action: PointerAction
    public let triggerKey: String
    /// Present only for a direct action key: the immutable selection that
    /// produced `action`, independent of the preview selection.
    public let explicitSelection: PointerSelection?

    public init(
        target: NormalizedGridPoint,
        action: PointerAction,
        triggerKey: String,
        explicitSelection: PointerSelection? = nil
    ) {
        self.target = target
        self.action = action
        self.triggerKey = triggerKey
        self.explicitSelection = explicitSelection
    }
}

private enum InteractionDecisionOutput: Equatable, Sendable {
    case none
    case pointerIntent(PointerActionIntent)
    case semantic(InteractionSemanticResolution)
}

/// A resolved coordinate and its physical release origin, independent of
/// whether the selected preview action has a supported pointer plan.
public struct ResolvedInteractionTarget: Equatable, Sendable {
    public let target: NormalizedGridPoint
    public let triggerKey: String
}

public struct InteractionDecision: Equatable, Sendable {
    public let snapshot: InteractionSnapshot
    public let presentationChanged: Bool
    public let accepted: Bool
    public let resolvedTarget: ResolvedInteractionTarget?
    private let output: InteractionDecisionOutput

    public var pointerActionIntent: PointerActionIntent? {
        guard case .pointerIntent(let intent) = output else { return nil }
        return intent
    }

    public var semanticResolution: InteractionSemanticResolution? {
        guard case .semantic(let resolution) = output else { return nil }
        return resolution
    }

    public init(
        snapshot: InteractionSnapshot,
        presentationChanged: Bool,
        accepted: Bool,
        pointerActionIntent: PointerActionIntent? = nil,
        resolvedTarget: ResolvedInteractionTarget? = nil
    ) {
        self.snapshot = snapshot
        self.presentationChanged = presentationChanged
        self.accepted = accepted
        self.resolvedTarget = resolvedTarget ?? pointerActionIntent.map {
            ResolvedInteractionTarget(target: $0.target, triggerKey: $0.triggerKey)
        }
        self.output = pointerActionIntent.map(InteractionDecisionOutput.pointerIntent) ?? .none
    }

    fileprivate init(
        snapshot: InteractionSnapshot,
        presentationChanged: Bool,
        accepted: Bool,
        semanticResolution: InteractionSemanticResolution
    ) {
        self.snapshot = snapshot
        self.presentationChanged = presentationChanged
        self.accepted = accepted
        self.resolvedTarget = nil
        self.output = .semantic(semanticResolution)
    }
}

private extension InteractionTargetingRoute {
    init(resolvedState: SelectionState) {
        switch resolvedState {
        case .earlyAction: self = .earlyAction
        case .nudging, .nudgedTarget: self = .nudge
        case .fullGrid, .row, .cell, .resolved: self = .threeKey
        }
    }
}

private enum SelectionState: Equatable {
    case fullGrid
    case row(Int)
    case cell(row: Int, column: Int)
    case resolved(row: Int, column: Int, subgridIndex: Int)
    case earlyAction(EarlyActionOrigin)
    case nudging(NudgeState)
    case nudgedTarget(NudgeTarget)
}

private enum EarlyActionOrigin: Equatable {
    case fullGrid
    case row(Int)
    case cell(row: Int, column: Int)
}

private enum NudgeTargetOrigin: Equatable {
    case finalCoordinate(
        key: String,
        row: Int,
        column: Int,
        subgridIndex: Int
    )
    case earlyAction(EarlyActionOrigin)
    case directAction(EarlyActionOrigin, DirectInteractionAction)
}

private struct NudgeTarget: Equatable {
    let origin: NudgeTargetOrigin
    let selectedRegion: NormalizedGridRect?
    let subgridRegion: NormalizedGridRect?
    let target: NormalizedGridPoint
}

private struct NudgeState: Equatable {
    let hold: NudgeHoldToken
    var target: NudgeTarget
    var direction: NudgeDirection?
    var cumulativeLogicalUnits: Double
}

private struct PendingNudgeHold: Equatable {
    let hold: NudgeHoldToken
    let origin: NudgeHoldOrigin
}

private struct PendingDirectAction: Equatable {
    enum Origin: Equatable {
        /// Space's early grammar: the release resolves this region.
        case region(EarlyActionOrigin)
        /// An already resolved target; the release acts on it unchanged.
        case resolvedTarget(SelectionState)
    }

    let action: DirectInteractionAction
    let origin: Origin
}

private struct PendingPointerEffect: Equatable {
    let effectID: String
    let requestGeneration: UInt64
}

public final class InteractionEngine: @unchecked Sendable {
    private let lock = NSLock()
    private let nudgeConfiguration: NudgeConfiguration
    private let decisionMode: InteractionDecisionMode
    private let allowsSimulatedContinuousTargets: Bool
    private let gridResolution: GridResolution
    /// Fixed for the engine's session, like `actionBindings`.
    public let keyMatrix: GridKeyMatrix
    private var selectionState: SelectionState = .fullGrid
    private var pointerSelection = PointerSelection.default
    private var continuousPreview: ContinuousPreviewState = .inactive
    private var pendingEarlyAction: EarlyActionOrigin?
    private var pendingDirectAction: PendingDirectAction?
    /// Fixed for the engine's session; the runtime reads it for hold-nudge
    /// origins and status text instead of the legacy literal keys.
    public let actionBindings: InOverlayActionBindings
    private var pendingNudgeHold: PendingNudgeHold?
    private var pendingPointerEffect: PendingPointerEffect?
    private var lastResolvedTriggerKey: String?

    public init(
        nudgeConfiguration: NudgeConfiguration = .macOSDefault,
        pointerSelection: PointerSelection = .default,
        decisionMode: InteractionDecisionMode = .pointerIntent,
        gridResolution: GridResolution = .display,
        actionBindings: InOverlayActionBindings = .legacy,
        allowsSimulatedContinuousTargets: Bool = false,
        keyMatrix: GridKeyMatrix = .macOSDefault
    ) {
        self.actionBindings = actionBindings
        self.keyMatrix = keyMatrix
        self.nudgeConfiguration = nudgeConfiguration
        self.pointerSelection = pointerSelection
        self.decisionMode = decisionMode
        self.allowsSimulatedContinuousTargets = allowsSimulatedContinuousTargets
        self.gridResolution = gridResolution
    }

    public var snapshot: InteractionSnapshot {
        lock.withLock { snapshot(for: selectionState) }
    }

    public func handle(_ event: InteractionEvent) -> InteractionDecision {
        lock.withLock {
            switch event {
            case .cycleAction:
                guard cycleSelectionIsAvailable else { return rejectedDecision() }
                pointerSelection = pointerSelection.cyclingAction()
                return selectionDecision()
            case .cycleButton:
                guard cycleSelectionIsAvailable else { return rejectedDecision() }
                pointerSelection = pointerSelection.cyclingButton()
                return selectionDecision()
            case .cycleClickCount:
                guard cycleSelectionIsAvailable else { return rejectedDecision() }
                pointerSelection = pointerSelection.cyclingClickCount()
                return selectionDecision()
            case .toggleContinuousPreview:
                guard continuousToggleIsAvailable else {
                    return rejectedDecision()
                }
                continuousPreview = continuousPreview.isActive ? .inactive : .active
                selectionState = .fullGrid
                pendingEarlyAction = nil
                pendingDirectAction = nil
                pendingNudgeHold = nil
                lastResolvedTriggerKey = nil
                return continuousDecision()
            case .selectionKey(let key):
                guard let keyIndex = keyMatrix.index(of: key) else {
                    return rejectedDecision()
                }
                guard
                    (continuousPreview == .inactive || decisionMode == .pointerIntent ||
                     allowsSimulatedContinuousTargets),
                    let gridState = gridSelectionState(for: selectionState),
                    gridResolution.accepts(keyIndex, for: gridState)
                else {
                    return rejectedDecision()
                }
                switch selectionState {
                case .resolved, .earlyAction, .nudging, .nudgedTarget:
                    return rejectedDecision()
                case .fullGrid, .row, .cell:
                    break
                }
                pendingEarlyAction = nil
                pendingDirectAction = nil
                pendingNudgeHold = nil
                lastResolvedTriggerKey = nil
                selectionState = advancing(from: selectionState, keyIndex: keyIndex)
                let nextSnapshot = snapshot(for: selectionState)
                if nextSnapshot.stage == .resolved {
                    lastResolvedTriggerKey = key
                }
                guard nextSnapshot.stage == .resolved else {
                    return InteractionDecision(
                        snapshot: nextSnapshot,
                        presentationChanged: true,
                        accepted: true
                    )
                }
                return targetDecision(
                    snapshot: nextSnapshot,
                    triggerKey: key,
                    route: .threeKey
                )
            case .undo:
                pendingEarlyAction = nil
                pendingDirectAction = nil
                pendingNudgeHold = nil
                lastResolvedTriggerKey = nil
                guard
                    pendingPointerEffect == nil,
                    selectionState != .fullGrid,
                    (continuousPreview == .inactive || decisionMode == .pointerIntent ||
                     allowsSimulatedContinuousTargets)
                else {
                    return InteractionDecision(
                        snapshot: snapshot(for: selectionState),
                        presentationChanged: false,
                        accepted: false
                    )
                }
                selectionState = undoing(selectionState)
                return InteractionDecision(
                    snapshot: snapshot(for: selectionState),
                    presentationChanged: true,
                    accepted: true
                )
            case .earlyActionPressed:
                guard
                    pendingPointerEffect == nil,
                    pendingEarlyAction == nil,
                    pendingDirectAction == nil,
                    (continuousPreview == .inactive || decisionMode == .pointerIntent),
                    let origin = earlyActionOrigin(for: selectionState)
                else {
                    return InteractionDecision(
                        snapshot: snapshot(for: selectionState),
                        presentationChanged: false,
                        accepted: false
                    )
                }
                pendingEarlyAction = origin
                pendingNudgeHold = nil
                return InteractionDecision(
                    snapshot: snapshot(for: selectionState),
                    presentationChanged: false,
                    accepted: true
                )
            case .earlyActionReleased:
                guard
                    pendingPointerEffect == nil,
                    let origin = pendingEarlyAction,
                    earlyActionOrigin(for: selectionState) == origin
                else {
                    pendingEarlyAction = nil
                    pendingDirectAction = nil
                    return InteractionDecision(
                        snapshot: snapshot(for: selectionState),
                        presentationChanged: false,
                        accepted: false
                    )
                }
                pendingEarlyAction = nil
                pendingDirectAction = nil
                pendingNudgeHold = nil
                lastResolvedTriggerKey = nil
                selectionState = .earlyAction(origin)
                let nextSnapshot = snapshot(for: selectionState)
                return targetDecision(
                    snapshot: nextSnapshot,
                    triggerKey: actionBindings.confirmKey,
                    route: .earlyAction
                )
            case .directActionPressed(let action):
                let origin: PendingDirectAction.Origin?
                if let region = earlyActionOrigin(for: selectionState) {
                    origin = .region(region)
                } else {
                    switch selectionState {
                    case .resolved, .earlyAction, .nudgedTarget:
                        origin = .resolvedTarget(selectionState)
                    case .fullGrid, .row, .cell, .nudging:
                        origin = nil
                    }
                }
                guard
                    pendingPointerEffect == nil,
                    pendingEarlyAction == nil,
                    pendingDirectAction == nil,
                    pendingNudgeHold == nil,
                    (continuousPreview == .inactive || decisionMode == .pointerIntent),
                    actionBindings.command(forPhysicalKey: action.triggerKey)?
                        .explicitSelection == action.selection,
                    let origin
                else {
                    return rejectedDecision()
                }
                pendingDirectAction = PendingDirectAction(
                    action: action,
                    origin: origin
                )
                return InteractionDecision(
                    snapshot: snapshot(for: selectionState),
                    presentationChanged: false,
                    accepted: true
                )
            case .directActionReleased(let action):
                // Only the exact press may complete, and only while its
                // origin is still the current state.
                guard
                    pendingPointerEffect == nil,
                    let pending = pendingDirectAction,
                    pending.action == action
                else {
                    pendingDirectAction = nil
                    return rejectedDecision()
                }
                pendingDirectAction = nil
                switch pending.origin {
                case .region(let region):
                    guard earlyActionOrigin(for: selectionState) == region else {
                        return rejectedDecision()
                    }
                    pendingNudgeHold = nil
                    lastResolvedTriggerKey = nil
                    selectionState = .earlyAction(region)
                    return targetDecision(
                        snapshot: snapshot(for: selectionState),
                        triggerKey: action.triggerKey,
                        route: .earlyAction,
                        explicitSelection: action.selection
                    )
                case .resolvedTarget(let state):
                    guard selectionState == state else {
                        return rejectedDecision()
                    }
                    return targetDecision(
                        snapshot: snapshot(for: selectionState),
                        triggerKey: action.triggerKey,
                        route: InteractionTargetingRoute(resolvedState: state),
                        explicitSelection: action.selection
                    )
                }
            }
        }
    }

    public func armNudgeHold(
        origin: NudgeHoldOrigin,
        startedAtNanoseconds: UInt64
    ) -> NudgeHoldToken? {
        lock.withLock {
            // A direct key may arm only its own pending press; nudgeTarget
            // checks that exact identity.
            let directOriginMatches: Bool
            if case .directAction = origin { directOriginMatches = true }
            else { directOriginMatches = pendingDirectAction == nil }
            guard
                pendingPointerEffect == nil,
                pendingNudgeHold == nil,
                directOriginMatches,
                nudgeTarget(for: origin) != nil
            else {
                return nil
            }
            let deadline = startedAtNanoseconds.addingReportingOverflow(
                nudgeConfiguration.finalKeyHoldNanoseconds
            )
            guard !deadline.overflow else { return nil }
            let hold = NudgeHoldToken(
                id: UUID(),
                deadlineNanoseconds: deadline.partialValue
            )
            pendingNudgeHold = PendingNudgeHold(
                hold: hold,
                origin: origin
            )
            return hold
        }
    }

    public func enterNudge(
        _ hold: NudgeHoldToken,
        nowNanoseconds: UInt64
    ) -> InteractionDecision {
        lock.withLock {
            guard nowNanoseconds >= hold.deadlineNanoseconds else {
                return rejectedDecision()
            }
            guard let decision = enterNudgeLocked(hold) else {
                return rejectedDecision()
            }
            return decision
        }
    }

    public func nudge(
        _ hold: NudgeHoldToken,
        adjustment: NudgeAdjustment
    ) -> InteractionDecision {
        lock.withLock {
            guard
                pendingPointerEffect == nil,
                adjustment.normalizedDeltaX.isFinite,
                adjustment.normalizedDeltaY.isFinite,
                adjustment.requestedLogicalUnits.isFinite,
                adjustment.requestedLogicalUnits > 0,
                case .nudging(var state) = selectionState,
                state.hold == hold
            else {
                return rejectedDecision()
            }

            let previousTarget = state.target.target
            let nextTarget = NormalizedGridPoint(
                x: min(max(previousTarget.x + adjustment.normalizedDeltaX, 0), 1),
                y: min(max(previousTarget.y + adjustment.normalizedDeltaY, 0), 1)
            )
            let requestedNormalizedDistance = max(
                abs(adjustment.normalizedDeltaX),
                abs(adjustment.normalizedDeltaY)
            )
            let actualNormalizedDistance = max(
                abs(nextTarget.x - previousTarget.x),
                abs(nextTarget.y - previousTarget.y)
            )
            let rawAppliedFraction = requestedNormalizedDistance > 0
                ? min(1, actualNormalizedDistance / requestedNormalizedDistance)
                : 0
            let appliedFraction: Double
            if abs(rawAppliedFraction - 1) < 0.000_000_001 {
                appliedFraction = 1
            } else if rawAppliedFraction < 0.000_000_001 {
                appliedFraction = 0
            } else {
                appliedFraction = rawAppliedFraction
            }
            let appliedLogicalUnits = adjustment.requestedLogicalUnits
                * appliedFraction
            let presentationChanged = nextTarget != previousTarget
                || state.direction != adjustment.direction
                || appliedLogicalUnits > 0
            state.target = NudgeTarget(
                origin: state.target.origin,
                selectedRegion: state.target.selectedRegion,
                subgridRegion: state.target.subgridRegion,
                target: nextTarget
            )
            state.direction = adjustment.direction
            state.cumulativeLogicalUnits += appliedLogicalUnits
            selectionState = .nudging(state)
            return InteractionDecision(
                snapshot: snapshot(for: selectionState),
                presentationChanged: presentationChanged,
                accepted: true
            )
        }
    }

    public func releaseNudge(
        _ hold: NudgeHoldToken,
        nowNanoseconds: UInt64
    ) -> InteractionDecision {
        lock.withLock {
            guard
                pendingPointerEffect == nil,
                nowNanoseconds >= hold.deadlineNanoseconds
            else {
                return rejectedDecision()
            }
            if pendingNudgeHold?.hold == hold,
               enterNudgeLocked(hold) == nil
            {
                return rejectedDecision()
            }
            guard case .nudging(let state) = selectionState,
                  state.hold == hold
            else {
                return rejectedDecision()
            }
            selectionState = .nudgedTarget(state.target)
            pendingNudgeHold = nil
            pendingEarlyAction = nil
            pendingDirectAction = nil
            lastResolvedTriggerKey = nil
            let nextSnapshot = snapshot(for: selectionState)
            let explicitSelection: PointerSelection?
            if case .directAction(_, let action) = state.target.origin {
                explicitSelection = action.selection
            } else {
                explicitSelection = nil
            }
            return targetDecision(
                snapshot: nextSnapshot,
                triggerKey: holdOriginKey(for: state.target.origin),
                route: .nudge,
                explicitSelection: explicitSelection
            )
        }
    }

    public func cancelNudgeHold(_ hold: NudgeHoldToken) {
        lock.withLock {
            guard pendingNudgeHold?.hold == hold else { return }
            pendingNudgeHold = nil
        }
    }

    /// Starts another exact coordinate within the same owned drag session.
    func resetDedicatedDragTarget() {
        lock.withLock {
            selectionState = .fullGrid
            pendingEarlyAction = nil
            pendingDirectAction = nil
            pendingNudgeHold = nil
            lastResolvedTriggerKey = nil
            continuousPreview = .inactive
        }
    }

    /// Clears grid-only state before switching to Free Mode while retaining
    /// the selected preview action, button, and click count.
    public func prepareForFreeMode() {
        lock.withLock {
            pendingEarlyAction = nil
            pendingDirectAction = nil
            pendingNudgeHold = nil
            lastResolvedTriggerKey = nil
            continuousPreview = .inactive
        }
    }

    private func rejectedDecision() -> InteractionDecision {
        InteractionDecision(
            snapshot: snapshot(for: selectionState),
            presentationChanged: false,
            accepted: false
        )
    }

    private func enterNudgeLocked(
        _ hold: NudgeHoldToken
    ) -> InteractionDecision? {
        guard
            pendingPointerEffect == nil,
            let pending = pendingNudgeHold,
            pending.hold == hold,
            let target = nudgeTarget(for: pending.origin)
        else {
            return nil
        }
        pendingNudgeHold = nil
        if pending.origin.isActionKeyHold {
            pendingEarlyAction = nil
            pendingDirectAction = nil
        }
        lastResolvedTriggerKey = nil
        selectionState = .nudging(NudgeState(
            hold: hold,
            target: target,
            direction: nil,
            cumulativeLogicalUnits: 0
        ))
        return InteractionDecision(
            snapshot: snapshot(for: selectionState),
            presentationChanged: true,
            accepted: true
        )
    }

    private func nudgeTarget(
        for origin: NudgeHoldOrigin
    ) -> NudgeTarget? {
        switch origin {
        case .finalCoordinate(let key):
            guard
                key == lastResolvedTriggerKey,
                case .resolved(let row, let column, let subgridIndex) = selectionState
            else {
                return nil
            }
            let snapshot = snapshot(for: selectionState)
            guard let target = snapshot.reticle else { return nil }
            return NudgeTarget(
                origin: .finalCoordinate(
                    key: key,
                    row: row,
                    column: column,
                    subgridIndex: subgridIndex
                ),
                selectedRegion: snapshot.selectedRegion,
                subgridRegion: snapshot.subgridRegion,
                target: target
            )
        case .earlyAction(let key):
            guard
                key == actionBindings.confirmKey,
                let earlyActionOrigin = pendingEarlyAction
            else {
                return nil
            }
            let snapshot = snapshot(for: .earlyAction(earlyActionOrigin))
            guard let target = snapshot.reticle else { return nil }
            return NudgeTarget(
                origin: .earlyAction(earlyActionOrigin),
                selectedRegion: snapshot.selectedRegion,
                subgridRegion: snapshot.subgridRegion,
                target: target
            )
        case .directAction(let action):
            // Only the exact pending press over an unresolved region; a
            // direct key on an already resolved target never nudges.
            guard
                let pending = pendingDirectAction,
                pending.action == action,
                case .region(let region) = pending.origin,
                earlyActionOrigin(for: selectionState) == region
            else {
                return nil
            }
            let snapshot = snapshot(for: .earlyAction(region))
            guard let target = snapshot.reticle else { return nil }
            return NudgeTarget(
                origin: .directAction(region, action),
                selectedRegion: snapshot.selectedRegion,
                subgridRegion: snapshot.subgridRegion,
                target: target
            )
        }
    }

    private func holdOriginKey(for origin: NudgeTargetOrigin) -> String {
        switch origin {
        case .finalCoordinate(let key, _, _, _):
            key
        case .earlyAction:
            actionBindings.confirmKey
        case .directAction(_, let action):
            action.triggerKey
        }
    }

    public func beginPointerEffect(
        effectID: String,
        requestGeneration: UInt64
    ) -> Bool {
        lock.withLock {
            guard decisionMode == .pointerIntent else { return false }
            let hasResolvedTarget: Bool
            switch selectionState {
            case .resolved, .earlyAction, .nudgedTarget:
                hasResolvedTarget = true
            case .fullGrid, .row, .cell, .nudging:
                hasResolvedTarget = false
            }
            guard
                hasResolvedTarget,
                pendingPointerEffect == nil,
                !effectID.isEmpty,
                requestGeneration > 0
            else {
                return false
            }
            pendingPointerEffect = PendingPointerEffect(
                effectID: effectID,
                requestGeneration: requestGeneration
            )
            return true
        }
    }

    public func acknowledgePointerEffect(
        _ acknowledgement: PointerEffectAcknowledgement
    ) -> Bool {
        lock.withLock {
            guard decisionMode == .pointerIntent else { return false }
            guard pendingPointerEffect == PendingPointerEffect(
                effectID: acknowledgement.effectID,
                requestGeneration: acknowledgement.requestGeneration
            ) else {
                return false
            }
            pendingPointerEffect = nil
            return true
        }
    }

    /// Atomically consumes the exact committed effect and resets the next
    /// continuous target. No other acknowledgement can advance the grid.
    public func acknowledgeCommittedContinuousGrid(
        _ acknowledgement: PointerEffectAcknowledgement
    ) -> InteractionSnapshot? {
        lock.withLock {
            guard decisionMode == .pointerIntent,
                  continuousPreview == .active,
                  acknowledgement.outcome == .committed,
                  acknowledgement.certainty == .effectCompleted,
                  pendingPointerEffect == PendingPointerEffect(
                    effectID: acknowledgement.effectID,
                    requestGeneration: acknowledgement.requestGeneration)
            else { return nil }
            switch selectionState {
            case .resolved, .earlyAction, .nudgedTarget: break
            case .fullGrid, .row, .cell, .nudging: return nil
            }
            pendingPointerEffect = nil
            selectionState = .fullGrid
            pendingEarlyAction = nil
            pendingDirectAction = nil
            pendingNudgeHold = nil
            lastResolvedTriggerKey = nil
            return snapshot(for: selectionState)
        }
    }

    /// Practice's inert analogue of a completed continuous target. No effect
    /// receipt exists in semantic-only mode; the runtime calls this only after
    /// the resolved Practice frame was visibly acknowledged and its exact key
    /// release matched the target.
    public func resetSimulatedContinuousTarget() -> InteractionSnapshot? {
        lock.withLock {
            guard decisionMode == .semanticOnly,
                  allowsSimulatedContinuousTargets,
                  continuousPreview == .active,
                  case .resolved = selectionState,
                  pendingPointerEffect == nil
            else { return nil }
            selectionState = .fullGrid
            pendingEarlyAction = nil
            pendingDirectAction = nil
            pendingNudgeHold = nil
            lastResolvedTriggerKey = nil
            return snapshot(for: selectionState)
        }
    }

    private func advancing(
        from state: SelectionState,
        keyIndex: Int
    ) -> SelectionState {
        guard let gridState = gridSelectionState(for: state) else {
            return state
        }
        return selectionState(for: gridState.advanced(with: keyIndex))
    }

    private func undoing(_ state: SelectionState) -> SelectionState {
        if let gridState = gridSelectionState(for: state) {
            return selectionState(for: gridState.undoing())
        }
        return switch state {
        case .earlyAction(let origin):
            switch origin {
            case .fullGrid:
                SelectionState.fullGrid
            case .row(let row):
                SelectionState.row(row)
            case .cell(let row, let column):
                SelectionState.cell(row: row, column: column)
            }
        case .nudging(let state):
            selectionState(for: state.target.origin)
        case .nudgedTarget(let target):
            selectionState(for: target.origin)
        case .fullGrid, .row, .cell, .resolved:
            state
        }
    }

    private func earlyActionOrigin(
        for state: SelectionState
    ) -> EarlyActionOrigin? {
        switch state {
        case .fullGrid:
            .fullGrid
        case .row(let row):
            .row(row)
        case .cell(let row, let column):
            .cell(row: row, column: column)
        case .resolved, .earlyAction, .nudging, .nudgedTarget:
            nil
        }
    }

    private func snapshot(for state: SelectionState) -> InteractionSnapshot {
        switch state {
        case .fullGrid:
            return snapshot(for: GridSelectionState.fullGrid)
        case .row(let row):
            return snapshot(for: GridSelectionState.row(row))
        case .cell(let row, let column):
            return snapshot(for: GridSelectionState.cell(
                row: row,
                column: column
            ))
        case .resolved(let row, let column, let subgridIndex):
            return snapshot(for: GridSelectionState.resolved(
                row: row,
                column: column,
                subgridIndex: subgridIndex
            ))
        case .earlyAction(let origin):
            switch origin {
            case .fullGrid:
                return InteractionSnapshot(
                    stage: .resolved,
                    selectedRegion: .full,
                    subgridRegion: .full,
                    reticle: NormalizedGridPoint(x: 0.5, y: 0.5),
                    continuousPreview: continuousPreview,
                    pointerSelection: pointerSelection,
                    gridResolution: gridResolution,
                    keyMatrix: keyMatrix
                )
            case .row(let row):
                let selected = snapshot(for: SelectionState.row(row))
                return InteractionSnapshot(
                    stage: .resolved,
                    selectedRegion: selected.selectedRegion,
                    subgridRegion: selected.selectedRegion,
                    reticle: selected.reticle,
                    continuousPreview: continuousPreview,
                    pointerSelection: pointerSelection,
                    gridResolution: gridResolution,
                    keyMatrix: keyMatrix
                )
            case .cell(let row, let column):
                let selected = snapshot(for: SelectionState.cell(
                    row: row,
                    column: column
                ))
                return InteractionSnapshot(
                    stage: .resolved,
                    selectedRegion: selected.selectedRegion,
                    subgridRegion: selected.subgridRegion,
                    reticle: selected.reticle,
                    continuousPreview: continuousPreview,
                    pointerSelection: pointerSelection,
                    gridResolution: gridResolution,
                    keyMatrix: keyMatrix
                )
            }
        case .nudging(let state):
            return snapshot(
                for: state.target,
                nudge: NudgePresentation(
                    entryID: state.hold.id,
                    direction: state.direction,
                    cumulativeLogicalUnits: state.cumulativeLogicalUnits,
                    explicitReleaseSelection: {
                        if case .directAction(_, let action) = state.target.origin { return action.selection }
                        return nil
                    }()
                )
            )
        case .nudgedTarget(let target):
            return snapshot(for: target, nudge: nil)
        }
    }

    private func snapshot(
        for target: NudgeTarget,
        nudge: NudgePresentation?
    ) -> InteractionSnapshot {
        InteractionSnapshot(
            stage: .resolved,
            selectedRegion: target.selectedRegion,
            subgridRegion: target.subgridRegion,
            reticle: target.target,
            nudge: nudge,
            continuousPreview: continuousPreview,
            pointerSelection: pointerSelection,
            gridResolution: gridResolution,
            keyMatrix: keyMatrix
        )
    }

    private func snapshot(for state: GridSelectionState) -> InteractionSnapshot {
        let selection = GridSelectionSnapshot(
            state: state,
            resolution: gridResolution
        )
        return InteractionSnapshot(
            stage: selection.stage,
            selectedRegion: selection.selectedRegion,
            subgridRegion: selection.subgridRegion,
            reticle: selection.reticle,
            continuousPreview: continuousPreview,
            pointerSelection: pointerSelection,
            gridResolution: gridResolution,
            keyMatrix: keyMatrix
        )
    }

    private func gridSelectionState(
        for state: SelectionState
    ) -> GridSelectionState? {
        switch state {
        case .fullGrid:
            .fullGrid
        case .row(let row):
            .row(row)
        case .cell(let row, let column):
            .cell(row: row, column: column)
        case .resolved(let row, let column, let subgridIndex):
            .resolved(row: row, column: column, subgridIndex: subgridIndex)
        case .earlyAction, .nudging, .nudgedTarget:
            nil
        }
    }

    private func selectionState(
        for state: GridSelectionState
    ) -> SelectionState {
        switch state {
        case .fullGrid:
            .fullGrid
        case .row(let row):
            .row(row)
        case .cell(let row, let column):
            .cell(row: row, column: column)
        case .resolved(let row, let column, let subgridIndex):
            .resolved(row: row, column: column, subgridIndex: subgridIndex)
        }
    }

    private func selectionDecision() -> InteractionDecision {
        InteractionDecision(
            snapshot: snapshot(for: selectionState),
            presentationChanged: true,
            accepted: true
        )
    }

    private func continuousDecision() -> InteractionDecision {
        let nextSnapshot = snapshot(for: selectionState)
        guard decisionMode == .semanticOnly else {
            return InteractionDecision(
                snapshot: nextSnapshot,
                presentationChanged: true,
                accepted: true
            )
        }
        return InteractionDecision(
            snapshot: nextSnapshot,
            presentationChanged: true,
            accepted: true,
            semanticResolution: .continuous(nextSnapshot.continuousPreview)
        )
    }

    private func targetDecision(
        snapshot: InteractionSnapshot,
        triggerKey: String,
        route: InteractionTargetingRoute,
        explicitSelection: PointerSelection? = nil
    ) -> InteractionDecision {
        // The override is used for this one plan only; the snapshot keeps
        // the unchanged preview selection.
        let previewIntent = explicitSelection.map(PointerPreviewIntent.init(selection:))
            ?? snapshot.pointerPreviewIntent
        guard let target = snapshot.reticle else {
            return InteractionDecision(
                snapshot: snapshot,
                presentationChanged: true,
                accepted: true
            )
        }
        guard decisionMode == .semanticOnly else {
            let action = Self.plannedPointerAction(
                for: previewIntent,
                explicit: explicitSelection != nil,
                allowSelectedAuxiliaryClicks: !actionBindings.isLegacyClickLayout
            )
            return InteractionDecision(
                snapshot: snapshot,
                presentationChanged: true,
                accepted: true,
                pointerActionIntent: action.map {
                    PointerActionIntent(
                        target: target,
                        action: $0,
                        triggerKey: triggerKey,
                        explicitSelection: explicitSelection
                    )
                },
                resolvedTarget: ResolvedInteractionTarget(target: target, triggerKey: triggerKey)
            )
        }
        return InteractionDecision(
            snapshot: snapshot,
            presentationChanged: true,
            accepted: true,
            semanticResolution: .target(
                point: target,
                route: route,
                intent: previewIntent
            )
        )
    }

    /// The grid planner's whitelist, shared with Guided confirmation and
    /// Quick Mode so no caller widens it. `explicit` is true only for a
    /// direct action key's own selection.
    public static func plannedPointerAction(
        for selection: PointerSelection,
        explicit: Bool,
        allowSelectedAuxiliaryClicks: Bool = false
    ) -> PointerAction? {
        plannedPointerAction(
            for: PointerPreviewIntent(selection: selection),
            explicit: explicit,
            allowSelectedAuxiliaryClicks: allowSelectedAuxiliaryClicks
        )
    }

    private static func plannedPointerAction(
        for intent: PointerPreviewIntent,
        explicit: Bool,
        allowSelectedAuxiliaryClicks: Bool
    ) -> PointerAction? {
        switch intent {
        case .click(let button, let clickCount):
            // Preserve older saved layouts' preview-only auxiliary buttons.
            // Configured confirmation and explicit direct actions use the
            // same finite, balanced plan for every selected button.
            if button != .primary && button != .secondary &&
                !explicit && !allowSelectedAuxiliaryClicks {
                return nil
            }
            return clickCount == .one
                ? .singleClick(pointerButton(for: button))
                : .multiClick(pointerButton(for: button),
                              PointerClickCount(rawValue: clickCount.rawValue)!)
        case .move, .drag: return nil
        }
    }

    private static func pointerButton(for button: PointerSelection.Button) -> PointerButton {
        switch button {
        case .primary: .primary
        case .secondary: .secondary
        case .middle: .middle
        case .back: .back
        case .forward: .forward
        }
    }

    private var cycleSelectionIsAvailable: Bool {
        if allowsSimulatedContinuousTargets { return false }
        guard
            pendingPointerEffect == nil,
            pendingEarlyAction == nil,
            pendingDirectAction == nil,
            pendingNudgeHold == nil
        else {
            return false
        }
        if case .nudging = selectionState { return false }
        return true
    }

    private var continuousToggleIsAvailable: Bool {
        guard
            pendingPointerEffect == nil,
            pendingEarlyAction == nil,
            pendingDirectAction == nil,
            pendingNudgeHold == nil
        else {
            return false
        }
        switch selectionState {
        case .fullGrid, .row, .cell, .resolved:
            return true
        case .earlyAction, .nudging, .nudgedTarget:
            return false
        }
    }

    private func selectionState(
        for origin: NudgeTargetOrigin
    ) -> SelectionState {
        switch origin {
        case .finalCoordinate(_, let row, let column, _):
            .cell(row: row, column: column)
        case .earlyAction(let earlyActionOrigin),
             .directAction(let earlyActionOrigin, _):
            switch earlyActionOrigin {
            case .fullGrid:
                .fullGrid
            case .row(let row):
                .row(row)
            case .cell(let row, let column):
                .cell(row: row, column: column)
            }
        }
    }
}
