/// Pure, immutable preparation for a future Practice presenter. This file has
/// no runtime, pointer, native-window, persistence, or clock dependency.
public struct PracticeStageFrameContext: Equatable, Sendable {
    public let lessonID: PracticeLessonID
    public let expectedAttemptStamp: PracticeAttemptStamp
    /// The current visible revision. Redraws advance this without changing the
    /// active attempt or re-supplying its target to the scoring engine.
    public let presentationGeneration: UInt64
    public let actionBindings: InOverlayActionBindings
    /// Separately validated modal confirmation; never inferred from the
    /// ordinary overlay action binding. Nil keeps the lesson unavailable.
    public let modalConfirmationKey: String?
    public let nudgeStepLogicalUnits: Double
    /// The accepted held direction and speed keys the guided hint names.
    /// Captured with the generations, so a changed map is a different frame.
    public let freeModeKeys: FreeModeKeyBindings
    public let configurationGeneration: UInt64
    public let capabilityGeneration: UInt64
    public let geometryGeneration: UInt64
    public let themeGeneration: UInt64
    public let displayTarget: DisplayTarget
    public let display: DisplayDescriptor
    public let layout: PracticeTargetLayout

    public init(lessonID: PracticeLessonID, expectedAttemptStamp: PracticeAttemptStamp, presentationGeneration: UInt64? = nil, actionBindings: InOverlayActionBindings, modalConfirmationKey: String? = nil, nudgeStepLogicalUnits: Double = NudgeConfiguration.macOSDefault.nudgeStepLogicalUnits, freeModeKeys: FreeModeKeyBindings = .macOSDefault, configurationGeneration: UInt64, capabilityGeneration: UInt64, geometryGeneration: UInt64, themeGeneration: UInt64, displayTarget: DisplayTarget, display: DisplayDescriptor, layout: PracticeTargetLayout) {
        self.lessonID = lessonID; self.expectedAttemptStamp = expectedAttemptStamp
        self.presentationGeneration = presentationGeneration ?? expectedAttemptStamp.presentationGeneration
        self.actionBindings = actionBindings
        self.modalConfirmationKey = modalConfirmationKey
        self.nudgeStepLogicalUnits = nudgeStepLogicalUnits
        self.freeModeKeys = freeModeKeys
        self.configurationGeneration = configurationGeneration; self.capabilityGeneration = capabilityGeneration
        self.geometryGeneration = geometryGeneration; self.themeGeneration = themeGeneration
        self.displayTarget = displayTarget; self.display = display; self.layout = layout
    }
}

public enum PracticeStageFeedback: Equatable, Sendable {
    case neutral, correct, resolvedWrong, cancelled, recovery

    public var label: String {
        switch self { case .neutral: "READY"; case .correct: "CORRECT"; case .resolvedWrong: "MISSED · TRY AGAIN"; case .cancelled: "CANCELLED"; case .recovery: "RECOVER" }
    }

    public var nonColorCue: OverlayNonColorCue {
        switch self { case .neutral, .cancelled: .modeBadge; case .correct, .resolvedWrong, .recovery: .targetBadge }
    }
}

/// The actual run position shown on the stage. It is read from the scoring
/// engine and the lesson's fixed target count; it never predicts an outcome.
public struct PracticeStageProgress: Equatable, Sendable {
    public let mode: PracticeMode
    /// One-based position of the target currently on the stage.
    public let targetNumber: Int
    public let targetCount: Int
    public let correctCount: Int
    public let resolvedAttemptCount: Int

    public init(mode: PracticeMode, targetNumber: Int, targetCount: Int,
                correctCount: Int, resolvedAttemptCount: Int) {
        self.mode = mode
        self.targetNumber = targetNumber
        self.targetCount = targetCount
        self.correctCount = correctCount
        self.resolvedAttemptCount = resolvedAttemptCount
    }

    var isValid: Bool {
        targetCount > 0 && (1...targetCount).contains(targetNumber)
            && correctCount >= 0 && correctCount < targetCount
            && resolvedAttemptCount >= correctCount
    }
}

/// A neutral explanation for input the lesson did not score.
public enum PracticeStageNotice: String, Equatable, Sendable {
    /// The confirmation or a direct click key finished a selection in a
    /// lesson that teaches the three grid keys.
    case threeGridKeysRequired
    /// A key with no meaning in this lesson was kept from the hidden app.
    case otherKeyIgnored
    /// Free Mode belongs to a later lesson.
    case freeModeNotInLesson
    /// The held origin was released without an applied adjustment.
    case nudgeNeedsMovement
    /// Releasing without visible local travel leaves this target unscored.
    case freeMovementNeedsTravel
    /// Releasing without applied local content movement is neutral.
    case scrollNeedsTravel
    /// A discrete press moved content, but the item is still outside the band.
    case scrollContinueToBand
    /// The drag key was pressed before a completed selection on the parcel.
    case dragSelectParcelFirst
    /// A completed selection missed the resting parcel.
    case dragSelectionMissedParcel
    /// The carried parcel was put down where it was picked up; not scored.
    case dragNeedsTravel
    /// This lesson carries the parcel with grid selections only.
    case dragUsesGridNavigation
}

/// Inert Continuous lesson step, never a pointer-output state.
public enum PracticeContinuousStep: Equatable, Sendable {
    case activate
    case select
    case stop
}

/// Guided help toward the target centre, derived from the production grid.
public enum PracticeGuidedStep: Equatable, Sendable {
    case press(physicalKey: String)
    /// The current row or cell does not contain the target centre.
    case undo
    case nudge(direction: NudgeDirection)

    /// Routes are planned by position on the packaged matrix; a press of one
    /// of its keys names the key at the same position in `matrix`. Other
    /// keys, such as the confirmation key, are never packaged matrix keys.
    func naming(_ matrix: GridKeyMatrix) -> Self {
        guard case .press(let key) = self,
              let index = GridKeyMatrix.macOSDefault.index(of: key) else { return self }
        return .press(physicalKey: matrix.keys[index])
    }
}

/// A one-arrow route using the production 16×16×4 grid coordinates and the
/// same selected-display dimensions and clamp as the semantic runtime.
public struct PracticeNudgeRoute: Equatable, Sendable {
    public let keys: [String]
    public let direction: NudgeDirection

    public static func find(
        to region: NormalizedGridRect, display: DisplayDescriptor,
        stepLogicalUnits: Double
    ) -> Self? {
        let width = display.frame.width
        let height = display.frame.height
        guard display.isValid, width.isFinite, height.isFinite,
              width > 0, height > 0, stepLogicalUnits.isFinite,
              stepLogicalUnits > 0, region.x.isFinite, region.y.isFinite,
              region.width.isFinite, region.height.isFinite,
              region.width > 0, region.height > 0 else { return nil }
        let keys = GridInteractionConfiguration.macOSDefault.physicalKeyMatrix.flatMap { $0 }
        guard keys.count == 16 else { return nil }
        let centreX = region.x + region.width / 2
        let centreY = region.y + region.height / 2
        var best: (distance: Double, row: Int, column: Int, spot: Int, direction: NudgeDirection)?
        let directions: [(NudgeDirection, Double, Double)] = [
            (.up, 0, -stepLogicalUnits / height),
            (.down, 0, stepLogicalUnits / height),
            (.left, -stepLogicalUnits / width, 0),
            (.right, stepLogicalUnits / width, 0),
        ]
        for y in 0..<64 {
            for x in 0..<64 {
                let originX = (Double(x) + 0.5) / 64
                let originY = (Double(y) + 0.5) / 64
                for (direction, dx, dy) in directions {
                    let finalX = min(max(originX + dx, 0), 1)
                    let finalY = min(max(originY + dy, 0), 1)
                    guard finalX != originX || finalY != originY,
                          finalX >= region.x, finalX <= region.x + region.width,
                          finalY >= region.y, finalY <= region.y + region.height
                    else { continue }
                    let distance = abs(finalX - centreX) + abs(finalY - centreY)
                    if distance < (best?.distance ?? .infinity) {
                        best = (distance, y / 4, x / 4, (y % 4) * 4 + x % 4, direction)
                    }
                }
            }
        }
        guard let best else { return nil }
        return Self(keys: [keys[best.row], keys[best.column], keys[best.spot]],
                    direction: best.direction)
    }

    public func nextStep(from interaction: InteractionSnapshot) -> PracticeGuidedStep? {
        guard interaction.gridResolution == .display else { return nil }
        var reducer = GridSelectionReducer()
        switch interaction.stage {
        case .fullGrid: return .press(physicalKey: keys[0])
        case .rowSelected:
            reducer.select(keys[0])
            return reducer.snapshot.selectedRegion == interaction.selectedRegion
                ? .press(physicalKey: keys[1]) : .undo
        case .cellSelected:
            reducer.select(keys[0]); reducer.select(keys[1])
            return reducer.snapshot.selectedRegion == interaction.selectedRegion
                ? .press(physicalKey: keys[2]) : .undo
        case .resolved:
            reducer.select(keys[0]); reducer.select(keys[1]); reducer.select(keys[2])
            return reducer.snapshot.selectedRegion == interaction.selectedRegion
                ? .nudge(direction: direction) : .undo
        }
    }
}

public enum PracticeTargetGuide {
    private static let keys = GridInteractionConfiguration.macOSDefault
        .physicalKeyMatrix.flatMap { $0 }

    /// The row, cell and spot keys whose display-grid selection contains the
    /// centre of `region`, in the order they are pressed.
    public static func centrePath(to region: NormalizedGridRect) -> [String]? {
        let resolution = GridResolution.display
        let x = region.x + region.width / 2
        let y = region.y + region.height / 2
        guard keys.count == 16, x.isFinite, y.isFinite,
              (0..<1).contains(x), (0..<1).contains(y) else { return nil }
        let row = Int(y * Double(resolution.rows))
        let column = Int(x * Double(resolution.columns))
        let spotRow = Int(y * Double(resolution.rows * 4)) - row * 4
        let spotColumn = Int(x * Double(resolution.columns * 4)) - column * 4
        guard (0..<resolution.rows).contains(row),
              (0..<resolution.columns).contains(column),
              (0..<4).contains(spotRow), (0..<4).contains(spotColumn)
        else { return nil }
        return [keys[row], keys[column], keys[spotRow * 4 + spotColumn]]
    }

    /// True when pressing `path` leaves the production reticle inside
    /// `region`, inclusive of its edges as scoring is.
    static func selectsInside(_ path: [String], region: NormalizedGridRect) -> Bool {
        var reducer = GridSelectionReducer(resolution: .display)
        for key in path { guard reducer.select(key) else { return false } }
        guard reducer.snapshot.stage == .resolved,
              let point = reducer.snapshot.reticle else { return false }
        return point.x >= region.x && point.x <= region.x + region.width &&
            point.y >= region.y && point.y <= region.y + region.height
    }

    public static func nextStep(
        toward region: NormalizedGridRect, from interaction: InteractionSnapshot
    ) -> PracticeGuidedStep? {
        guard interaction.gridResolution == .display,
              let path = centrePath(to: region) else { return nil }
        var reducer = GridSelectionReducer()
        switch interaction.stage {
        case .fullGrid:
            return .press(physicalKey: path[0])
        case .rowSelected:
            reducer.select(path[0])
            return reducer.snapshot.selectedRegion == interaction.selectedRegion
                ? .press(physicalKey: path[1]) : .undo
        case .cellSelected:
            reducer.select(path[0])
            reducer.select(path[1])
            return reducer.snapshot.selectedRegion == interaction.selectedRegion
                ? .press(physicalKey: path[2]) : .undo
        case .resolved:
            return nil
        }
    }

    /// Early Action: a row key, a column key for a cell whose centre is in
    /// `region`, then the session's confirmation key before any spot key.
    public static func nextEarlyActionStep(
        toward region: NormalizedGridRect, from interaction: InteractionSnapshot,
        confirmKey: String
    ) -> PracticeGuidedStep? {
        let cells = PracticeEarlyActionGeometry.cells(in: region)
        guard interaction.gridResolution == .display, let nearest = cells.first
        else { return nil }
        func selected(_ keys: String...) -> NormalizedGridRect? {
            var reducer = GridSelectionReducer()
            for key in keys { reducer.select(key) }
            return reducer.snapshot.selectedRegion
        }
        switch interaction.stage {
        case .fullGrid:
            return .press(physicalKey: nearest.rowKey)
        case .rowSelected:
            let cell = cells.first { selected($0.rowKey) == interaction.selectedRegion }
            return cell.map { .press(physicalKey: $0.columnKey) } ?? .undo
        case .cellSelected:
            return cells.contains { selected($0.rowKey, $0.columnKey) == interaction.selectedRegion }
                ? .press(physicalKey: confirmKey) : .undo
        case .resolved:
            // A held spot key finishes the three-key route instead.
            return .undo
        }
    }
}

public enum PracticeStageFrameRejection: Error, Equatable, Sendable {
    case lessonMismatch, attemptMismatch, presentationMismatch, displayMismatch, descriptorMismatch, layoutInvalid, targetInvalid, nudgeUnreachable, themeMismatch, themeRejected
}

public struct PracticeStageFrame: Equatable, Sendable {
    public let context: PracticeStageFrameContext
    public let stageBounds: DesktopRect
    public let fieldFrame: DesktopRect
    public let desktopFieldFrame: DesktopRect
    public let target: PracticeTarget
    /// Complete, validated render semantics. This remains presentation-only and
    /// carries no pointer authority or attempt-resolution behavior.
    public let interaction: InteractionSnapshot
    public let gridLayout: GridFrameLayout
    public let presentationState: GridOverlayPresentationState
    public let feedback: PracticeStageFeedback
    public let theme: PracticeStageTheme
    public let progress: PracticeStageProgress?
    public let notice: PracticeStageNotice?
    /// Present only in Guided mode; Challenge never reveals the answer.
    public let guidance: PracticeGuidedStep?
    /// Local simulated marker only; never a native cursor position.
    public let freeMovement: PracticeFreeMovementFrame?
    public let scroll: PracticeScrollFrame?
    /// Local pretend parcel only; never a native drag or button state.
    public let drag: PracticeDragFrame?
    public let continuousStep: PracticeContinuousStep?
    /// A validated local pretend dialog; no native modal candidate or output.
    public let modalPreview: PracticeModalPreviewFrame?
    public let pauseResuming: Bool

    fileprivate init(
        context: PracticeStageFrameContext,
        stageBounds: DesktopRect,
        fieldFrame: DesktopRect,
        desktopFieldFrame: DesktopRect,
        target: PracticeTarget,
        interaction: InteractionSnapshot,
        gridLayout: GridFrameLayout,
        presentationState: GridOverlayPresentationState,
        feedback: PracticeStageFeedback,
        theme: PracticeStageTheme,
        progress: PracticeStageProgress?,
        notice: PracticeStageNotice?,
        guidance: PracticeGuidedStep?,
        freeMovement: PracticeFreeMovementFrame?,
        scroll: PracticeScrollFrame?,
        drag: PracticeDragFrame?,
        continuousStep: PracticeContinuousStep?,
        modalPreview: PracticeModalPreviewFrame?,
        pauseResuming: Bool
    ) {
        self.context = context
        self.stageBounds = stageBounds
        self.fieldFrame = fieldFrame
        self.desktopFieldFrame = desktopFieldFrame
        self.target = target
        self.interaction = interaction
        self.gridLayout = gridLayout
        self.presentationState = presentationState
        self.feedback = feedback
        self.theme = theme
        self.progress = progress
        self.notice = notice
        self.guidance = guidance
        self.freeMovement = freeMovement
        self.scroll = scroll
        self.drag = drag
        self.continuousStep = continuousStep
        self.modalPreview = modalPreview
        self.pauseResuming = pauseResuming
    }

    public func isCurrent(in current: PracticeStageFrameContext) -> Bool { context == current }
}

public enum PracticeStageFrameFactory {
    public static func make(
        context: PracticeStageFrameContext,
        displaySnapshot: DesktopSpaceSnapshot,
        target: PracticeTarget,
        interaction: InteractionSnapshot,
        feedback: PracticeStageFeedback,
        theme: VisualTheme,
        progress: PracticeStageProgress? = nil,
        notice: PracticeStageNotice? = nil,
        freeMovement: PracticeFreeMovementFrame? = nil,
        scroll: PracticeScrollFrame? = nil,
        drag: PracticeDragFrame? = nil,
        continuousStep: PracticeContinuousStep? = nil,
        modalPreview: PracticeModalPreviewFrame? = nil,
        pauseResuming: Bool = false
    ) -> Result<PracticeStageFrame, PracticeStageFrameRejection> {
        guard target.lessonID == context.lessonID else { return .failure(.lessonMismatch) }
        guard target.stamp == context.expectedAttemptStamp else { return .failure(.attemptMismatch) }
        guard context.presentationGeneration >= target.stamp.presentationGeneration else { return .failure(.presentationMismatch) }
        guard context.displayTarget.displayGeneration == target.stamp.displayGeneration,
              context.displayTarget.desktopContextGeneration == target.stamp.desktopContextGeneration,
              displaySnapshot.generation == target.stamp.displayGeneration,
              displaySnapshot.desktopContextGeneration == target.stamp.desktopContextGeneration,
              displaySnapshot.selectedTarget == context.displayTarget,
              case .resolved(let resolved) = displaySnapshot.resolve(context.displayTarget),
              resolved == context.display else { return .failure(.displayMismatch) }
        guard context.display.isValid, context.display.displayGeometryStamp != nil else { return .failure(.descriptorMismatch) }
        guard isValid(context.layout) else { return .failure(.layoutInvalid) }
        guard isValid(target: target, layout: context.layout) else { return .failure(.targetInvalid) }
        if case .freeMovementTarget(let region) = target.expectation {
            guard let freeMovement, freeMovement.target == region,
                  valid(freeMovement.marker),
                  freeMovement.marker.x >= context.layout.safeRegion.x,
                  freeMovement.marker.x <= context.layout.safeRegion.x + context.layout.safeRegion.width,
                  freeMovement.marker.y >= context.layout.safeRegion.y,
                  freeMovement.marker.y <= context.layout.safeRegion.y + context.layout.safeRegion.height
            else { return .failure(.targetInvalid) }
        } else if freeMovement != nil { return .failure(.targetInvalid) }
        if case .scrollTarget(let goal) = target.expectation {
            guard let scroll, goal.viewport == context.layout.safeRegion,
                  goal.isValid(in: context.layout.safeRegion),
                  scroll.band == goal.band,
                  scroll.viewport == goal.viewport,
                  scroll.itemContentY == goal.itemContentY,
                  FreeModeLineScrollPolicy.accepts(step: scroll.lineStep),
                  scroll.lineHeight.isFinite, scroll.lineHeight > 0,
                  scroll.contentOffset.isFinite,
                  (0...goal.viewport.height).contains(scroll.contentOffset),
                  scroll.itemViewportY == goal.itemContentY - scroll.contentOffset
            else { return .failure(.targetInvalid) }
        } else if scroll != nil { return .failure(.targetInvalid) }
        if case .dragDrop(let goal) = target.expectation {
            guard let drag, drag.goal == goal,
                  context.actionBindings.dragControl?.gesture == drag.gesture,
                  valid(drag.parcel),
                  drag.parcel.x >= context.layout.safeRegion.x,
                  drag.parcel.x <= context.layout.safeRegion.x + context.layout.safeRegion.width,
                  drag.parcel.y >= context.layout.safeRegion.y,
                  drag.parcel.y <= context.layout.safeRegion.y + context.layout.safeRegion.height
            else { return .failure(.targetInvalid) }
        } else if drag != nil { return .failure(.targetInvalid) }
        if context.lessonID == .continuous {
            guard let continuousStep,
                  case .target(_, .threeKey?, nil) = target.expectation
            else { return .failure(.targetInvalid) }
            if continuousStep == .select && interaction.continuousPreview != .active {
                return .failure(.targetInvalid)
            }
        } else if continuousStep != nil { return .failure(.targetInvalid) }
        if context.lessonID == .modalPreviewConfirm {
            guard let modalPreview,
                  modalPreview.isValid(for: target,
                      presentationGeneration: context.presentationGeneration,
                      confirmationKey: context.modalConfirmationKey)
            else { return .failure(.targetInvalid) }
        } else if modalPreview != nil { return .failure(.targetInvalid) }
        if pauseResuming && context.lessonID != .pause {
            return .failure(.targetInvalid)
        }
        if case .target(let region, .nudge?, _) = target.expectation,
           PracticeNudgeRoute.find(to: region, display: context.display,
                                   stepLogicalUnits: context.nudgeStepLogicalUnits) == nil {
            return .failure(.nudgeUnreachable)
        }
        guard isValid(interaction) else { return .failure(.targetInvalid) }
        if let progress {
            // Counts come from the target's own ordinal and the engine score.
            guard progress.isValid,
                  progress.targetNumber == target.correctOrdinal + 1,
                  progress.correctCount == target.correctOrdinal
            else { return .failure(.targetInvalid) }
        }
        guard theme.generation == context.themeGeneration else { return .failure(.themeMismatch) }
        guard case .compiled(let stageTheme) = VisualThemeCompiler.compilePracticeStage(from: theme) else { return .failure(.themeRejected) }
        let stage = DesktopRect(x: 0, y: 0, width: context.display.screenFrame.width, height: context.display.screenFrame.height)
        let field = stage.insetBy(dx: OverlayGeometry.fieldInset, dy: OverlayGeometry.fieldInset)
        let desktopField = context.display.frame.insetBy(dx: OverlayGeometry.fieldInset, dy: OverlayGeometry.fieldInset)
        guard field.isFiniteAndPositive, desktopField.isFiniteAndPositive,
              field.width > OverlayGeometry.minimumFieldDimension,
              field.height > OverlayGeometry.minimumFieldDimension
        else { return .failure(.descriptorMismatch) }
        return .success(PracticeStageFrame(
            context: context,
            stageBounds: stage,
            fieldFrame: field,
            desktopFieldFrame: desktopField,
            target: target,
            interaction: interaction,
            gridLayout: GridFrameLayout.make(interaction: interaction),
            presentationState: GridOverlayPresentationState(interaction: interaction),
            feedback: feedback,
            theme: stageTheme,
            progress: progress,
            notice: notice,
            guidance: guidance(for: target, interaction: interaction,
                               progress: progress, context: context,
                               continuousStep: continuousStep, drag: drag)?
                .naming(interaction.keyMatrix),
            freeMovement: freeMovement,
            scroll: scroll,
            drag: drag,
            continuousStep: continuousStep,
            modalPreview: modalPreview,
            pauseResuming: pauseResuming
        ))
    }

    private static func guidance(
        for target: PracticeTarget, interaction: InteractionSnapshot,
        progress: PracticeStageProgress?, context: PracticeStageFrameContext,
        continuousStep: PracticeContinuousStep?, drag: PracticeDragFrame?
    ) -> PracticeGuidedStep? {
        guard progress?.mode == .guided else { return nil }
        if case .dragDrop(let goal) = target.expectation, let drag {
            // Grid keys toward the parcel, then toward the destination. The
            // drag-key step itself is worded from the parcel phase.
            switch drag.phase {
            case .resting:
                return PracticeTargetGuide.nextStep(toward: goal.source, from: interaction)
            case .carrying where !drag.isOverDestination:
                return PracticeTargetGuide.nextStep(toward: goal.destination, from: interaction)
            case .sourceSelected, .carrying, .dropped:
                return nil
            }
        }
        if target.lessonID == .continuous, continuousStep == .select {
            guard case .target(let region, .threeKey?, nil) = target.expectation,
                  interaction.continuousPreview == .active else { return nil }
            return PracticeTargetGuide.nextStep(toward: region, from: interaction)
        }
        switch target.expectation {
        case .target(let region, .threeKey?, let intent):
            guard intent == nil || target.lessonID == .actionChoice else { return nil }
            return PracticeTargetGuide.nextStep(toward: region, from: interaction)
        case .target(let region, .earlyAction?, nil):
            return PracticeTargetGuide.nextEarlyActionStep(
                toward: region, from: interaction, confirmKey: context.actionBindings.confirmKey)
        case .target(let region, .nudge?, nil):
            return PracticeNudgeRoute.find(to: region, display: context.display,
                                           stepLogicalUnits: context.nudgeStepLogicalUnits)?
                .nextStep(from: interaction)
        default: return nil
        }
    }

    private static func isValid(_ layout: PracticeTargetLayout) -> Bool {
        layout.reservedRegions.count <= 16 && valid(layout.safeRegion) && layout.targetWidth.isFinite && layout.targetHeight.isFinite && layout.targetWidth > 0 && layout.targetHeight > 0 && layout.targetWidth <= layout.safeRegion.width && layout.targetHeight <= layout.safeRegion.height && layout.reservedRegions.allSatisfy(valid)
    }
    private static func isValid(target: PracticeTarget, layout: PracticeTargetLayout) -> Bool {
        switch target.expectation {
        case .target(let region, _, _), .modalConfirm(let region),
             .freeMovementTarget(let region), .emergencyRelease(let region):
            guard valid(region), region.width == layout.targetWidth, region.height == layout.targetHeight, contains(region, in: layout.safeRegion) else { return false }
            return !layout.reservedRegions.contains { overlaps(region, $0) }
        case .dragDrop(let goal):
            guard goal.isValid else { return false }
            return [goal.source, goal.destination].allSatisfy { region in
                region.width == layout.targetWidth && region.height == layout.targetHeight &&
                    contains(region, in: layout.safeRegion) &&
                    !layout.reservedRegions.contains { overlaps(region, $0) }
            }
        case .scrollTarget(let goal):
            return goal.viewport == layout.safeRegion &&
                goal.isValid(in: layout.safeRegion) &&
                !layout.reservedRegions.contains { overlaps(goal.band, $0) }
        default: return true
        }
    }
    private static func isValid(_ interaction: InteractionSnapshot) -> Bool {
        guard interaction.selectedRegion.map(valid) ?? true,
              interaction.subgridRegion.map(valid) ?? true,
              interaction.reticle.map(valid) ?? true,
              interaction.nudge.map({ $0.cumulativeLogicalUnits.isFinite }) ?? true,
              interaction.nudge == nil || interaction.stage == .resolved else { return false }
        switch interaction.stage {
        case .fullGrid: return interaction.selectedRegion == nil && interaction.subgridRegion == nil && interaction.reticle == nil
        case .rowSelected: return interaction.selectedRegion != nil && interaction.subgridRegion == nil && interaction.reticle != nil
        case .cellSelected, .resolved: return interaction.selectedRegion != nil && interaction.subgridRegion != nil && interaction.reticle != nil
        }
    }
    private static func valid(_ rect: NormalizedGridRect) -> Bool { rect.x.isFinite && rect.y.isFinite && rect.width.isFinite && rect.height.isFinite && rect.x >= 0 && rect.y >= 0 && rect.width > 0 && rect.height > 0 && rect.x + rect.width <= 1 && rect.y + rect.height <= 1 }
    private static func valid(_ point: NormalizedGridPoint) -> Bool { point.x.isFinite && point.y.isFinite && (0...1).contains(point.x) && (0...1).contains(point.y) }
    private static func contains(_ rect: NormalizedGridRect, in outer: NormalizedGridRect) -> Bool { rect.x >= outer.x && rect.y >= outer.y && rect.x + rect.width <= outer.x + outer.width && rect.y + rect.height <= outer.y + outer.height }
    private static func overlaps(_ lhs: NormalizedGridRect, _ rhs: NormalizedGridRect) -> Bool { lhs.x < rhs.x + rhs.width && lhs.x + lhs.width > rhs.x && lhs.y < rhs.y + rhs.height && lhs.y + lhs.height > rhs.y }
}
