import Foundation

public struct GridCell: Equatable, Sendable {
    public let label: String
    public let column: Int
    public let row: Int

    public init(label: String, column: Int, row: Int) {
        self.label = label
        self.column = column
        self.row = row
    }
}

public enum OverlayNonColorCue: Equatable, Hashable, Sendable {
    case fullFieldBoundary
    case modeBadge
    case selectedBoundary
    case depthIndicator
    case subgridPattern
    case centerReticle
    case nudgeCrosshair
    case targetBadge
    case directionalGlyphs
    case virtualCursorReticle
    case continuousPerimeter
}

/// Closed, presentation-only interior state for Free Mode's virtual cursor.
/// This deliberately contains no pointer trajectory, velocity, or native
/// output state.
public enum FreeModeVirtualCursorIntent: Equatable, Sendable {
    case neutral
    case movement(FreeModeVector)
    case pendingDrag
    case button(FreeModeButton)

    public init(previewIntent: FreeModePreviewIntent) {
        self = switch previewIntent {
        case .neutral, .scroll:
            .neutral
        case .movement(let direction, _),
             .movementAndScroll(let direction, _, _, _):
            .movement(direction)
        case .pendingDrag, .pendingDragAndScroll:
            .pendingDrag
        case .pendingButton(let button),
             .pendingButtonAndScroll(let button, _, _):
            .button(button)
        }
    }

    public var symbol: String {
        switch self {
        case .neutral:
            "•"
        case .movement(let direction):
            switch direction {
            case .up: "↑"
            case .down: "↓"
            case .left: "←"
            case .right: "→"
            case .upLeft: "↖"
            case .upRight: "↗"
            case .downLeft: "↙"
            case .downRight: "↘"
            }
        case .pendingDrag:
            "◇"
        case .button(let button):
            switch button {
            case .primary: "1"
            case .secondary: "2"
            case .middle: "3"
            case .back: "‹"
            case .forward: "›"
            }
        }
    }
}

/// Immutable Free Mode virtual-cursor presentation. Its origin is normalized
/// at preview-session admission and never updated from later input.
public struct FreeModeVirtualCursor: Equatable, Sendable {
    public let origin: NormalizedGridPoint
    public let intent: FreeModeVirtualCursorIntent

    public init(
        origin: NormalizedGridPoint,
        intent: FreeModeVirtualCursorIntent
    ) {
        self.origin = origin
        self.intent = intent
    }
}

/// Closed, execution-free meaning for a selected grid reticle. The renderer
/// owns only its visual projection; this value carries no pointer request,
/// target, timing, or output authority.
public enum ReticleSemantic: Equatable, Sendable {
    case `default`
    case secondary
    case middle
    case back
    case forward
    case move
    case drag

    public enum ColorRole: Equatable, Sendable {
        case `default`
        case alternate
        case move
        case drag
    }

    public init?(
        pointerPreviewIntent: PointerPreviewIntent,
        scope: OverlayScope,
        isFreeModeActive: Bool,
        isContinuousPreviewActive: Bool,
        activeWindowGridActionsAvailable: Bool = false
    ) {
        guard
            scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable,
            !isFreeModeActive,
            !isContinuousPreviewActive
        else {
            return nil
        }

        self = switch pointerPreviewIntent {
        case .click(let button, _):
            switch button {
            case .primary: .default
            case .secondary: .secondary
            case .middle: .middle
            case .back: .back
            case .forward: .forward
            }
        case .move:
            .move
        case .drag:
            .drag
        }
    }

    public var symbol: String? {
        switch self {
        case .default:
            nil
        case .secondary:
            "2"
        case .middle:
            "3"
        case .back:
            "‹"
        case .forward:
            "›"
        case .move:
            "M"
        case .drag:
            "◇"
        }
    }

    public var colorRole: ColorRole {
        switch self {
        case .default:
            .default
        case .secondary, .middle, .back, .forward:
            .alternate
        case .move:
            .move
        case .drag:
            .drag
        }
    }
}

public enum GridOverlayPresentationState: CaseIterable, Equatable, Sendable {
    case fullGrid
    case oneLevelSelected
    case twoLevelsSelected
    case targetPreview
    case heldNudge
    case freeMode
    case continuous

    public init(stage: GridSelectionStage) {
        switch stage {
        case .fullGrid:
            self = .fullGrid
        case .rowSelected:
            self = .oneLevelSelected
        case .cellSelected:
            self = .twoLevelsSelected
        case .resolved:
            self = .targetPreview
        }
    }

    public init(interaction: InteractionSnapshot) {
        if interaction.continuousPreview.isActive && interaction.stage == .fullGrid {
            self = .continuous
        } else if interaction.nudge != nil {
            self = .heldNudge
        } else {
            self = GridOverlayPresentationState(stage: interaction.stage)
        }
    }

    public var stage: GridSelectionStage {
        switch self {
        case .fullGrid:
            .fullGrid
        case .oneLevelSelected:
            .rowSelected
        case .twoLevelsSelected:
            .cellSelected
        case .targetPreview:
            .resolved
        case .heldNudge:
            .resolved
        case .freeMode:
            .fullGrid
        case .continuous:
            .fullGrid
        }
    }

    public var badge: String {
        switch self {
        case .fullGrid:
            "GRID"
        case .oneLevelSelected:
            "GRID 1/3"
        case .twoLevelsSelected:
            "GRID 2/3"
        case .targetPreview:
            "TARGET"
        case .heldNudge:
            "RELEASE TO ACT"
        case .freeMode:
            "FREE"
        case .continuous:
            "CONTINUOUS"
        }
    }

    public var statusText: String {
        statusText(
            pointerEffectsAvailable: false,
            undoAvailable: false,
            earlyActionAvailable: false
        )
    }

    public func statusText(
        pointerEffectsAvailable: Bool,
        undoAvailable: Bool,
        earlyActionAvailable: Bool = false,
        actionKeyName: String = "Space"
    ) -> String {
        statusFragments(
            pointerEffectsAvailable: pointerEffectsAvailable,
            undoAvailable: undoAvailable,
            earlyActionAvailable: earlyActionAvailable,
            actionKeyName: actionKeyName
        ).statusText()
    }

    public func statusFragments(
        pointerEffectsAvailable: Bool,
        undoAvailable: Bool,
        earlyActionAvailable: Bool = false,
        actionKeyName: String = "Space"
    ) -> [OverlayStatusFragment] {
        func selecting(_ text: String) -> [OverlayStatusFragment] {
            earlyActionAvailable
                ? [.instruction(text), .instruction(pointerEffectsAvailable ? "\(actionKeyName) to act" : "\(actionKeyName) to preview")]
                : [.instruction(text)]
        }
        let rowInstruction = selecting("Select row")
        let columnInstruction = selecting("Select column")
        let subgridInstruction = selecting("Select subgrid")
        let undo: [OverlayStatusFragment] = undoAvailable ? [.instruction("Delete to undo")] : []
        let undoOrUnavailable: OverlayStatusFragment = undoAvailable
            ? .instruction("Delete to undo")
            : .state("Undo unavailable")
        let undoOrNudgeUnavailable: OverlayStatusFragment = undoAvailable
            ? .instruction("Delete to undo")
            : .state("Nudge unavailable")
        if pointerEffectsAvailable {
            return switch self {
            case .fullGrid:
                earlyActionAvailable
                    ? rowInstruction + [.state("Primary"), .state("1×")]
                    : [.state("Click"), .state("Primary"), .state("1×")]
            case .oneLevelSelected:
                columnInstruction + [undoOrUnavailable, .state("Primary click")]
            case .twoLevelsSelected:
                subgridInstruction + [undoOrNudgeUnavailable, .state("Primary click")]
            case .targetPreview:
                // Release performs the click, so that cue is state.
                [OverlayStatusFragment.state("Release to click")] + undo
                    + [.state("Primary"), .instruction("Escape to cancel")]
            case .heldNudge:
                [.state("Nudge preview")]
            case .freeMode:
                [.state("Free Mode preview")]
            case .continuous:
                [.state("Continuous preview")]
            }
        }
        return switch self {
        case .fullGrid:
            rowInstruction + [.state("Clicks off · Esc, then turn on in the menu")]
        case .oneLevelSelected:
            columnInstruction + [undoOrUnavailable, .state("Clicks off · Esc, then turn on in the menu")]
        case .twoLevelsSelected:
            subgridInstruction + [undoOrNudgeUnavailable, .state("Clicks off · Esc, then turn on in the menu")]
        case .targetPreview:
            [OverlayStatusFragment.state("Clicks off · Esc, then turn on in the menu")] + undo
        case .heldNudge:
            [.state("Nudge preview")]
        case .freeMode:
            [.state("Free Mode preview")]
        case .continuous:
            [.state("Continuous preview")]
        }
    }

    public var accessibilityStageText: String {
        switch self {
        case .fullGrid:
            "Full grid"
        case .oneLevelSelected:
            "Row selected"
        case .twoLevelsSelected:
            "Cell selected"
        case .targetPreview:
            "Target resolved"
        case .heldNudge:
            "Nudge preview"
        case .freeMode:
            "Free Mode"
        case .continuous:
            "Continuous Mode"
        }
    }

    public var nonColorCues: Set<OverlayNonColorCue> {
        switch self {
        case .fullGrid:
            [.fullFieldBoundary, .modeBadge]
        case .oneLevelSelected:
            [.selectedBoundary, .depthIndicator]
        case .twoLevelsSelected:
            [.subgridPattern, .depthIndicator]
        case .targetPreview:
            [.centerReticle, .targetBadge]
        case .heldNudge:
            [.nudgeCrosshair, .targetBadge]
        case .freeMode:
            [.modeBadge, .directionalGlyphs]
        case .continuous:
            [.fullFieldBoundary, .modeBadge, .continuousPerimeter]
        }
    }
}

public enum OverlayFrameStalenessReason: Equatable, Sendable {
    case presentationGeneration
    case configurationGeneration
    case displayGeneration
    case desktopContextGeneration
    case geometryGeneration
    case scope
    case capabilityGeneration
    case themeGeneration
}

public struct OverlayPresentationAuthority: Equatable, Sendable {
    public let latestPresentationGeneration: UInt64
    public let configurationGeneration: UInt64
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64
    public let geometryGeneration: UInt64
    public let scope: OverlayScope
    public let activeWindowIdentity: ActiveWindowGeometryIdentity?
    public let capabilityGeneration: UInt64
    public let themeGeneration: UInt64

    public init(
        latestPresentationGeneration: UInt64,
        configurationGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        geometryGeneration: UInt64,
        scope: OverlayScope,
        activeWindowIdentity: ActiveWindowGeometryIdentity? = nil,
        capabilityGeneration: UInt64,
        themeGeneration: UInt64
    ) {
        self.latestPresentationGeneration = latestPresentationGeneration
        self.configurationGeneration = configurationGeneration
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.geometryGeneration = geometryGeneration
        self.scope = scope
        self.activeWindowIdentity = scope == .activeWindow
            ? activeWindowIdentity
            : nil
        self.capabilityGeneration = capabilityGeneration
        self.themeGeneration = themeGeneration
    }

    public init(
        latestPresentationGeneration: UInt64,
        configurationGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        capabilityGeneration: UInt64,
        themeGeneration: UInt64
    ) {
        self.init(
            latestPresentationGeneration: latestPresentationGeneration,
            configurationGeneration: configurationGeneration,
            displayGeneration: displayGeneration,
            desktopContextGeneration: desktopContextGeneration,
            geometryGeneration: 0,
            scope: .pointerSelectedDisplay,
            capabilityGeneration: capabilityGeneration,
            themeGeneration: themeGeneration
        )
    }

    public func accepting(
        _ frame: OverlayFrame
    ) -> OverlayPresentationAuthority? {
        guard frame.stalenessReason(against: self) == nil else { return nil }
        return OverlayPresentationAuthority(
            latestPresentationGeneration: frame.presentationGeneration,
            configurationGeneration: configurationGeneration,
            displayGeneration: displayGeneration,
            desktopContextGeneration: desktopContextGeneration,
            geometryGeneration: geometryGeneration,
            scope: scope,
            activeWindowIdentity: activeWindowIdentity,
            capabilityGeneration: capabilityGeneration,
            themeGeneration: themeGeneration
        )
    }
}

/// Allocates one monotonic presentation sequence across otherwise independent
/// overlay producers. Reservations do not replace the currently claimed
/// presentation until they are explicitly claimed, and cleanup can invalidate
/// only the exact claim still owned by its producer.
public final class OverlayPresentationGenerationAuthority: @unchecked Sendable {
    public struct Producer: Equatable, Hashable, Sendable {
        fileprivate let authorityID: UUID
        fileprivate let id: UUID
    }

    public struct Reservation: Equatable, Hashable, Sendable {
        public let generation: UInt64
        fileprivate let authorityID: UUID
        fileprivate let id: UUID
    }

    final class OwnershipLossObservation: @unchecked Sendable {
        private let lock = NSLock()
        private var cancellation: (@Sendable () -> Void)?

        fileprivate init(cancellation: @escaping @Sendable () -> Void) {
            self.cancellation = cancellation
        }

        func cancel() {
            let cancellation = lock.withLock {
                defer { self.cancellation = nil }
                return self.cancellation
            }
            cancellation?()
        }

        deinit {
            cancel()
        }
    }

    private struct Claim: Equatable {
        let producer: Producer
        let reservation: Reservation
    }

    private struct Protection: Equatable {
        let id: UUID
        let claim: Claim
    }

    private final class OwnershipLossObserverState: @unchecked Sendable {
        let producer: Producer
        private let lock = NSLock()
        private var handler: (@Sendable (Reservation) -> Void)?

        init(
            producer: Producer,
            handler: @escaping @Sendable (Reservation) -> Void
        ) {
            self.producer = producer
            self.handler = handler
        }

        func notify(of reservation: Reservation) {
            let currentHandler: (@Sendable (Reservation) -> Void)? =
                lock.withLock { self.handler }
            currentHandler?(reservation)
        }

        func cancel() {
            lock.withLock { handler = nil }
        }
    }

    private let authorityID = UUID()
    private let lock = NSLock()
    private var latestGeneration: UInt64
    private var latestReservationID: UUID?
    private var currentClaim: Claim?
    private var protectedClaim: Protection?
    private var ownershipLossObservers: [
        UUID: OwnershipLossObserverState
    ] = [:]

    public init(latestGeneration: UInt64 = 0) {
        self.latestGeneration = latestGeneration
    }

    public func makeProducer() -> Producer {
        Producer(authorityID: authorityID, id: UUID())
    }

    /// Reports exact claimed reservations displaced by a newer claim. The
    /// handler runs after the authority lock is released so observers can
    /// safely schedule owner-local cleanup without creating lock inversion.
    func observeOwnershipLoss(
        for producer: Producer,
        handler: @escaping @Sendable (Reservation) -> Void
    ) -> OwnershipLossObservation {
        let observerID = UUID()
        let state = OwnershipLossObserverState(
            producer: producer,
            handler: handler
        )
        let didRegister = lock.withLock {
            guard producer.authorityID == authorityID else { return false }
            ownershipLossObservers[observerID] = state
            return true
        }
        if !didRegister {
            state.cancel()
        }
        return OwnershipLossObservation { [weak self] in
            state.cancel()
            guard let self else { return }
            self.lock.withLock {
                self.ownershipLossObservers[observerID] = nil
            }
        }
    }

    /// Reserves a generation for a potentially visible presentation. The
    /// terminal UInt64 value is retained for one final owned invalidation.
    public func reservePresentation() -> Reservation? {
        lock.withLock {
            guard latestGeneration < UInt64.max - 1 else { return nil }
            latestGeneration += 1
            let reservation = Reservation(
                generation: latestGeneration,
                authorityID: authorityID,
                id: UUID()
            )
            latestReservationID = reservation.id
            return reservation
        }
    }

    /// Claims only the newest reservation. A reservation that never reaches
    /// this point cannot steal another producer's visible presentation.
    public func claim(
        _ reservation: Reservation,
        for producer: Producer
    ) -> Bool {
        guard let notification = claimInternal(
            reservation,
            for: producer,
            expectedCurrentReservation: nil
        ) else { return false }
        notification.deliver()
        return true
    }

    /// Claims a new reservation only if the producer still owns the exact
    /// reservation it is replacing. This closes the ownership check/claim
    /// window for state transitions that must fail safe on supersession.
    func claim(
        _ reservation: Reservation,
        for producer: Producer,
        replacing currentReservation: Reservation
    ) -> Bool {
        guard let notification = claimInternal(
            reservation,
            for: producer,
            expectedCurrentReservation: currentReservation
        ) else { return false }
        notification.deliver()
        return true
    }

    /// An owner can atomically replace its claim while holding its own state
    /// lock, then deliver these notifications after releasing that lock.
    final class DeferredOwnershipLoss: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable () -> Void)?

        fileprivate init(handler: @escaping @Sendable () -> Void) {
            self.handler = handler
        }

        func deliver() {
            let delivery = lock.withLock {
                defer { handler = nil }
                return handler
            }
            delivery?()
        }
    }

    func claimDeferringOwnershipLoss(
        _ reservation: Reservation,
        for producer: Producer,
        replacing currentReservation: Reservation
    ) -> DeferredOwnershipLoss? {
        claimInternal(reservation, for: producer,
                      expectedCurrentReservation: currentReservation)
    }

    /// Freshness includes unclaimed reservations, which intentionally do not
    /// displace the visible claim but do supersede an unconsumed preparation.
    func isLatest(
        _ reservation: Reservation,
        replacing currentReservation: Reservation,
        for producer: Producer
    ) -> Bool {
        lock.withLock {
            producer.authorityID == authorityID &&
                reservation.authorityID == authorityID &&
                reservation.generation == latestGeneration &&
                reservation.id == latestReservationID &&
                currentClaim == Claim(producer: producer, reservation: currentReservation)
        }
    }

    private func claimInternal(
        _ reservation: Reservation,
        for producer: Producer,
        expectedCurrentReservation: Reservation?
    ) -> DeferredOwnershipLoss? {
        let result: (
            accepted: Bool,
            displacedReservation: Reservation?,
            observers: [OwnershipLossObserverState]
        ) = lock.withLock {
            if let expectedCurrentReservation,
               currentClaim != Claim(
                   producer: producer,
                   reservation: expectedCurrentReservation
               )
            {
                return (false, nil, [])
            }
            guard
                protectedClaim == nil,
                producer.authorityID == authorityID,
                reservation.authorityID == authorityID,
                reservation.generation == latestGeneration,
                reservation.id == latestReservationID
            else {
                return (false, nil, [])
            }
            let nextClaim = Claim(
                producer: producer,
                reservation: reservation
            )
            let displacedClaim = currentClaim
            currentClaim = nextClaim
            guard
                let displacedClaim,
                displacedClaim != nextClaim
            else {
                return (true, nil, [])
            }
            let observers = ownershipLossObservers.values.filter {
                $0.producer == displacedClaim.producer
            }
            return (
                true,
                displacedClaim.reservation,
                observers
            )
        }
        guard result.accepted else { return nil }
        return DeferredOwnershipLoss {
            if let displacedReservation = result.displacedReservation {
                result.observers.forEach {
                    $0.notify(of: displacedReservation)
                }
            }
        }
    }

    public func isCurrent(
        _ reservation: Reservation,
        for producer: Producer
    ) -> Bool {
        lock.withLock {
            currentClaim == Claim(
                producer: producer,
                reservation: reservation
            )
        }
    }

    /// Protects the exact current producer reservation while an operation
    /// runs. The operation executes outside the authority lock, so competing
    /// claims and releases fail promptly instead of waiting for injected work.
    public func performWhileCurrent<Result>(
        _ reservation: Reservation,
        for producer: Producer,
        _ operation: () -> Result
    ) -> Result? {
        let protection = Protection(
            id: UUID(),
            claim: Claim(
                producer: producer,
                reservation: reservation
            )
        )
        let didProtect = lock.withLock {
            guard
                protectedClaim == nil,
                currentClaim == protection.claim
            else {
                return false
            }
            protectedClaim = protection
            return true
        }
        guard didProtect else { return nil }
        defer {
            lock.withLock {
                if protectedClaim == protection {
                    protectedClaim = nil
                }
            }
        }
        return operation()
    }

    /// Returns a strictly newer hide generation only while the exact claim is
    /// still current. Superseded or repeated cleanup is deliberately inert.
    public func releaseIfOwned(
        _ reservation: Reservation,
        by producer: Producer
    ) -> UInt64? {
        lock.withLock {
            guard
                protectedClaim == nil,
                currentClaim == Claim(
                    producer: producer,
                    reservation: reservation
                ),
                latestGeneration < .max
            else {
                return nil
            }
            latestGeneration += 1
            latestReservationID = nil
            currentClaim = nil
            return latestGeneration
        }
    }
}

/// Pure drawing data. Constructing it is not acknowledgment or authority;
/// only the opted-in presenter may apply it after validating its live reader.
public struct OverlayReviewDragAnnotation: Equatable, Sendable {
    public let state: RuntimeReviewDragFeedbackState
    public let button: PointerButton
    public init(state: RuntimeReviewDragFeedbackState, button: PointerButton) {
        self.state = state; self.button = button
    }
    public var badgeText: String? {
        switch state {
        case .inactive, .cleared: nil
        case .pendingBegin: "PENDING"
        case .acknowledgedHeld: "DRAG HELD"
        case .releasePending: "RELEASING"
        case .cleanupUnconfirmed: "CLEANUP UNCONFIRMED"
        }
    }
    public var statusText: String {
        let name: String = switch button {
        case .primary: "Primary"
        case .secondary: "Secondary"
        case .middle: "Middle"
        case .back: "Back"
        case .forward: "Forward"
        }
        return switch state {
        case .inactive: "Review disarmed"
        case .cleared: "Review gesture ended"
        case .pendingBegin: "\(name) · Begin pending"
        case .acknowledgedHeld: "\(name) · DRAG HELD"
        case .releasePending: "\(name) · Release pending"
        case .cleanupUnconfirmed: "Cleanup unconfirmed"
        }
    }
}

public struct OverlayQuickHint: Equatable, Sendable {
    /// Shared by layout and drawing so short native rows keep their badges
    /// attached without reserving a larger, invisible collision footprint.
    public enum Density: Equatable, Sendable {
        case regular
        case compact

        public var width: Double { self == .compact ? 32 : 40 }
        public var height: Double { self == .compact ? 16 : 24 }
    }

    public let text: String
    public let position: NormalizedGridPoint
    public let selected: Bool
    public let density: Density

    public init(text: String, position: NormalizedGridPoint, selected: Bool,
                density: Density = .regular) {
        self.text = text; self.position = position; self.selected = selected
        self.density = density
    }
}

/// One piece of overlay status copy. An `instruction` only teaches a key and
/// is hidden when on-screen hints are off; `state` names the mode, target,
/// action, capability, pending or held state, or an error, and always shows.
public struct OverlayStatusFragment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case state
        case instruction
    }

    public let kind: Kind
    public let text: String
    /// Key teaching written before a state fragment's text, such as
    /// "Return: " before a selected action; shown only with hints.
    public let instructionPrefix: String?

    /// An abbreviated visual cue. An empty value leaves this fragment to VoiceOver.
    public let compactText: String?

    public static func state(_ text: String, instructionPrefix: String? = nil, compact: String? = nil) -> OverlayStatusFragment {
        OverlayStatusFragment(kind: .state, text: text, instructionPrefix: instructionPrefix, compactText: compact)
    }

    public static func instruction(_ text: String, compact: String? = nil) -> OverlayStatusFragment {
        OverlayStatusFragment(kind: .instruction, text: text, instructionPrefix: nil, compactText: compact)
    }
}

public extension Array where Element == OverlayStatusFragment {
    /// The full text joins every fragment; hiding hints drops instructions
    /// and keeps every state fragment in its original order.
    func statusText(showingHints: Bool = true, compact: Bool = false) -> String {
        filter { showingHints || $0.kind == .state }
            .compactMap { fragment -> String? in
                if compact, let cue = fragment.compactText {
                    return cue.isEmpty ? nil : cue
                }
                return showingHints ? (fragment.instructionPrefix ?? "") + fragment.text : fragment.text
            }
            .joined(separator: " · ")
    }
}

public struct OverlayQuickModeAnnotation: Equatable, Sendable {
    public let statusFragments: [OverlayStatusFragment]
    public let hints: [OverlayQuickHint]
    /// The catalog's planned shelf beside the window, shared with label
    /// packing. nil draws the status in its reserved spot inside the target.
    public let statusShelf: QuickModeStatusShelf?
    /// Present only on a frame whose hints were filtered by a name search.
    /// The presenter asks it immediately before showing or redisplaying the
    /// frame, and refuses the frame if names may no longer be used.
    public let nameGuard: QuickModeNameGuard?

    /// Full status; accessibility always uses this text.
    public var statusText: String { statusFragments.statusText() }

    /// Whether this frame may be shown now.
    public var mayBeShown: Bool { nameGuard?.permits() ?? true }

    public init(statusFragments: [OverlayStatusFragment], hints: [OverlayQuickHint],
                statusShelf: QuickModeStatusShelf? = nil,
                nameGuard: QuickModeNameGuard? = nil) {
        self.statusFragments = statusFragments; self.hints = hints
        self.statusShelf = statusShelf
        self.nameGuard = nameGuard
    }

    /// Opaque status that is shown whatever the hint setting.
    public init(statusText: String, hints: [OverlayQuickHint],
                statusShelf: QuickModeStatusShelf? = nil) {
        self.init(statusFragments: [.state(statusText)], hints: hints, statusShelf: statusShelf)
    }

    public func statusText(showingHints: Bool) -> String {
        statusFragments.statusText(showingHints: showingHints, compact: true)
    }
}

public struct OverlayGridRepeatAnnotation: Equatable, Sendable {
    public let target: NormalizedGridPoint
    public let action: PointerAction
    public let keyName: String

    public init(target: NormalizedGridPoint, action: PointerAction, keyName: String) {
        self.target = target
        self.action = action
        self.keyName = keyName
    }

    public var statusText: String { statusFragments.statusText() }

    public var statusFragments: [OverlayStatusFragment] {
        let buttonName: String
        switch action {
        case .singleClick(let button), .multiClick(let button, _):
            switch button {
            case .primary: buttonName = "Primary"
            case .secondary: buttonName = "Secondary"
            case .middle: buttonName = "Middle"
            case .back: buttonName = "Back"
            case .forward: buttonName = "Forward"
            }
        }
        let click: String
        switch action {
        case .singleClick(_):
            click = "\(buttonName) click"
        case .multiClick(_, let count):
            click = "\(count.rawValue)× \(buttonName) click"
        }
        // Releasing the held key performs the click, so that cue stays.
        return [
            .state("Repeat \(click)"),
            .state("Release \(keyName) to click"),
            .instruction("Esc cancel"),
        ]
    }
}

/// Presentation-only copy input: which Free Mode families the current admitted
/// runtime configuration could act on. It is never permission, delivery or
/// success evidence and grants no output, key or frame authority.
public struct FreeModePresentationAvailability: Equatable, Sendable {
    public let movement: Bool
    public let click: Bool
    public let drag: Bool
    public let continuousScroll: Bool
    public let lineScroll: Bool

    public init(
        movement: Bool = false,
        click: Bool = false,
        drag: Bool = false,
        continuousScroll: Bool = false,
        lineScroll: Bool = false
    ) {
        self.movement = movement
        self.click = click
        self.drag = drag
        self.continuousScroll = continuousScroll
        self.lineScroll = lineScroll
    }

    public static let none = FreeModePresentationAvailability()
}

public struct OverlayFrame: Equatable, Sendable {
    public private(set) var gridRepeat: OverlayGridRepeatAnnotation? = nil
    /// Advisory Free Mode copy input; `.none` outside active display Free Mode.
    public private(set) var freeModeAvailability: FreeModePresentationAvailability = .none
    public private(set) var usesLegacyClickLayout = false
    public private(set) var scopeToggleHint: String?
    public private(set) var gridRepeatAvailableKey: String? = nil
    public private(set) var dedicatedDragStatusFragments: [OverlayStatusFragment]? = nil
    public private(set) var reviewDragAnnotation: OverlayReviewDragAnnotation? = nil
    public private(set) var guidance: OverlayGuidanceAnnotation? = nil
    public private(set) var modal: OverlayModalAnnotation? = nil
    public private(set) var quickMode: OverlayQuickModeAnnotation? = nil
    /// The key the grid status names for acting with the selected action.
    public private(set) var actionKeyName = "Space"
    private var awaitsClickRelease: Bool?
    public private(set) var reviewDragFeedbackBinding: RuntimeReviewDragFeedbackBinding? = nil
    public let presentationGeneration: UInt64
    public let configurationGeneration: UInt64
    public let displayGeneration: UInt64
    public let desktopContextGeneration: UInt64
    public let geometryGeneration: UInt64
    public let capabilityGeneration: UInt64
    public let scope: OverlayScope
    public let activeWindowIdentity: ActiveWindowGeometryIdentity?
    public let displayID: UInt32
    public let displayViewport: DisplayViewport
    public let windowViewport: DisplayViewport
    public let displayGeometryStamp: DisplayGeometryStamp?
    public let displayPosition: String
    public let hasFullFieldBoundary: Bool
    public let cells: [GridCell]
    public let presentationState: GridOverlayPresentationState
    public let pointerEffectsAvailable: Bool
    private let activeWindowGridActionsAvailable: Bool
    public let selectedRegion: NormalizedGridRect?
    public let subgridRegion: NormalizedGridRect?
    public let reticle: NormalizedGridPoint?
    public let nudge: NudgePresentation?
    public let continuousPreview: ContinuousPreviewState
    public let freeMode: FreeModeSnapshot?
    public let freeModePreviewIntent: FreeModePreviewIntent?
    public let freeModePendingDragOrigin: NormalizedGridPoint?
    public let freeModeVirtualCursor: FreeModeVirtualCursor?
    public let pointerSelection: PointerSelection
    public let pointerPreviewIntent: PointerPreviewIntent
    public let reticleSemantic: ReticleSemantic?
    public let fieldColumns: Int
    public let fieldRows: Int
    public let labelColumns: Int
    public let labelRows: Int
    public let labelRegion: NormalizedGridRect
    public let theme: VisualTheme

    public init(
        presentationGeneration: UInt64,
        configurationGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        geometryGeneration: UInt64,
        capabilityGeneration: UInt64,
        scope: OverlayScope,
        activeWindowIdentity: ActiveWindowGeometryIdentity? = nil,
        displayID: UInt32,
        displayViewport: DisplayViewport,
        windowViewport: DisplayViewport = .full,
        displayGeometryStamp: DisplayGeometryStamp? = nil,
        displayPosition: String,
        hasFullFieldBoundary: Bool,
        cells: [GridCell],
        presentationState: GridOverlayPresentationState = .fullGrid,
        pointerEffectsAvailable: Bool = false,
        activeWindowGridActionsAvailable: Bool = false,
        selectedRegion: NormalizedGridRect? = nil,
        subgridRegion: NormalizedGridRect? = nil,
        reticle: NormalizedGridPoint? = nil,
        nudge: NudgePresentation? = nil,
        continuousPreview: ContinuousPreviewState = .inactive,
        freeMode: FreeModeSnapshot? = nil,
        freeModePendingDragOrigin: NormalizedGridPoint? = nil,
        freeModeActivationOrigin: NormalizedGridPoint? = nil,
        pointerSelection: PointerSelection = .default,
        fieldColumns: Int = 16,
        fieldRows: Int = 16,
        labelColumns: Int = 16,
        labelRows: Int = 16,
        labelRegion: NormalizedGridRect = .full,
        theme: VisualTheme
    ) {
        self.presentationGeneration = presentationGeneration
        self.configurationGeneration = configurationGeneration
        self.displayGeneration = displayGeneration
        self.desktopContextGeneration = desktopContextGeneration
        self.geometryGeneration = geometryGeneration
        self.capabilityGeneration = capabilityGeneration
        self.scope = scope
        self.activeWindowIdentity = scope == .activeWindow
            ? activeWindowIdentity
            : nil
        self.displayID = displayID
        self.displayViewport = displayViewport
        self.windowViewport = windowViewport
        self.displayGeometryStamp = displayGeometryStamp
        self.displayPosition = displayPosition
        self.hasFullFieldBoundary = hasFullFieldBoundary
        self.cells = cells
        let activeFreeMode = scope == .pointerSelectedDisplay
            && freeMode?.isActive == true
        let activeContinuousPreview = !activeFreeMode
            && scope == .pointerSelectedDisplay
            && continuousPreview.isActive
        self.presentationState = activeFreeMode
            ? .freeMode
            : activeContinuousPreview && presentationState == .fullGrid
            ? .continuous
            : scope == .pointerSelectedDisplay
            ? presentationState
            : presentationState == .heldNudge || presentationState == .freeMode
                ? .targetPreview
                : presentationState == .continuous
                ? .fullGrid
                : presentationState
        self.activeWindowGridActionsAvailable = scope == .activeWindow && activeWindowGridActionsAvailable
        self.pointerEffectsAvailable =
            pointerEffectsAvailable
                && (scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable)
                && !activeFreeMode
        self.selectedRegion = selectedRegion
        self.subgridRegion = subgridRegion
        self.reticle = activeFreeMode ? nil : reticle
        self.nudge = scope == .pointerSelectedDisplay ? nudge : nil
        self.continuousPreview = activeContinuousPreview ? .active : .inactive
        self.freeMode = activeFreeMode ? freeMode : nil
        let freeModePreviewIntent = activeFreeMode
            ? freeMode?.previewIntent
            : nil
        let validFreeModeActivationOrigin =
            Self.validatedFreeModeOrigin(freeModeActivationOrigin)
            ?? Self.validatedFreeModeOrigin(freeModePendingDragOrigin)
        self.freeModePreviewIntent = freeModePreviewIntent
        self.freeModePendingDragOrigin = switch freeModePreviewIntent {
        case .pendingDrag, .pendingDragAndScroll:
            Self.validatedFreeModeOrigin(freeModePendingDragOrigin)
        case .none, .neutral, .movement, .scroll, .movementAndScroll,
             .pendingButton, .pendingButtonAndScroll:
            nil
        }
        self.freeModeVirtualCursor = switch (
            freeModePreviewIntent,
            validFreeModeActivationOrigin
        ) {
        case (let previewIntent?, let origin?):
            FreeModeVirtualCursor(
                origin: origin,
                intent: FreeModeVirtualCursorIntent(
                    previewIntent: previewIntent
                )
            )
        case (.none, _), (_, .none):
            nil
        }
        self.pointerSelection = pointerSelection
        self.pointerPreviewIntent = PointerPreviewIntent(selection: pointerSelection)
        self.reticleSemantic = ReticleSemantic(
            pointerPreviewIntent: pointerPreviewIntent,
            scope: scope,
            isFreeModeActive: activeFreeMode,
            isContinuousPreviewActive: self.continuousPreview.isActive
                && !self.pointerEffectsAvailable,
            activeWindowGridActionsAvailable: activeWindowGridActionsAvailable
        )
        self.fieldColumns = fieldColumns
        self.fieldRows = fieldRows
        self.labelColumns = labelColumns
        self.labelRows = labelRows
        self.labelRegion = labelRegion
        self.theme = theme
    }

    public init(
        presentationGeneration: UInt64,
        configurationGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        capabilityGeneration: UInt64,
        displayID: UInt32,
        displayPosition: String,
        hasFullFieldBoundary: Bool,
        cells: [GridCell],
        presentationState: GridOverlayPresentationState = .fullGrid,
        pointerEffectsAvailable: Bool = false,
        selectedRegion: NormalizedGridRect? = nil,
        subgridRegion: NormalizedGridRect? = nil,
        reticle: NormalizedGridPoint? = nil,
        nudge: NudgePresentation? = nil,
        continuousPreview: ContinuousPreviewState = .inactive,
        freeMode: FreeModeSnapshot? = nil,
        freeModePendingDragOrigin: NormalizedGridPoint? = nil,
        freeModeActivationOrigin: NormalizedGridPoint? = nil,
        fieldColumns: Int = 16,
        fieldRows: Int = 16,
        labelColumns: Int = 16,
        labelRows: Int = 16,
        labelRegion: NormalizedGridRect = .full,
        theme: VisualTheme
    ) {
        self.init(
            presentationGeneration: presentationGeneration,
            configurationGeneration: configurationGeneration,
            displayGeneration: displayGeneration,
            desktopContextGeneration: desktopContextGeneration,
            geometryGeneration: 0,
            capabilityGeneration: capabilityGeneration,
            scope: .pointerSelectedDisplay,
            displayID: displayID,
            displayViewport: .full,
            windowViewport: .full,
            displayPosition: displayPosition,
            hasFullFieldBoundary: hasFullFieldBoundary,
            cells: cells,
            presentationState: presentationState,
            pointerEffectsAvailable: pointerEffectsAvailable,
            selectedRegion: selectedRegion,
            subgridRegion: subgridRegion,
            reticle: reticle,
            nudge: nudge,
            continuousPreview: continuousPreview,
            freeMode: freeMode,
            freeModePendingDragOrigin: freeModePendingDragOrigin,
            freeModeActivationOrigin: freeModeActivationOrigin,
            fieldColumns: fieldColumns,
            fieldRows: fieldRows,
            labelColumns: labelColumns,
            labelRows: labelRows,
            labelRegion: labelRegion,
            theme: theme
        )
    }

    public init(
        presentationGeneration: UInt64,
        configurationGeneration: UInt64,
        displayGeneration: UInt64,
        desktopContextGeneration: UInt64,
        geometryGeneration: UInt64 = 0,
        capabilityGeneration: UInt64 = 0,
        scope: OverlayScope = .pointerSelectedDisplay,
        activeWindowIdentity: ActiveWindowGeometryIdentity? = nil,
        displayID: UInt32,
        displayViewport: DisplayViewport = .full,
        windowViewport: DisplayViewport = .full,
        displayPosition: String,
        badge: String,
        hasFullFieldBoundary: Bool,
        statusText: String,
        cells: [GridCell],
        stage: GridSelectionStage = .fullGrid,
        selectedRegion: NormalizedGridRect? = nil,
        subgridRegion: NormalizedGridRect? = nil,
        reticle: NormalizedGridPoint? = nil,
        fieldColumns: Int = 16,
        fieldRows: Int = 16,
        labelColumns: Int = 16,
        labelRows: Int = 16,
        labelRegion: NormalizedGridRect = .full,
        theme: VisualTheme
    ) {
        self.init(
            presentationGeneration: presentationGeneration,
            configurationGeneration: configurationGeneration,
            displayGeneration: displayGeneration,
            desktopContextGeneration: desktopContextGeneration,
            geometryGeneration: geometryGeneration,
            capabilityGeneration: capabilityGeneration,
            scope: scope,
            activeWindowIdentity: activeWindowIdentity,
            displayID: displayID,
            displayViewport: displayViewport,
            windowViewport: windowViewport,
            displayPosition: displayPosition,
            hasFullFieldBoundary: hasFullFieldBoundary,
            cells: cells,
            presentationState: GridOverlayPresentationState(stage: stage),
            pointerEffectsAvailable: false,
            selectedRegion: selectedRegion,
            subgridRegion: subgridRegion,
            reticle: reticle,
            fieldColumns: fieldColumns,
            fieldRows: fieldRows,
            labelColumns: labelColumns,
            labelRows: labelRows,
            labelRegion: labelRegion,
            theme: theme
        )
    }

    /// Whether letting go of a held nudge really acts: clicks must be on and the
    /// selected action must plan a pointer action. The badge, status and speech
    /// all read this, so they cannot disagree.
    var nudgeReleaseActs: Bool {
        Self.releaseActs(
            pointerEffects: pointerEffectsAvailable, explicit: nudge?.explicitReleaseSelection,
            selection: pointerSelection, legacyLayout: usesLegacyClickLayout
        )
    }

    /// The same plan the runtime makes on release. A held key's own action wins.
    static func releaseActs(
        pointerEffects: Bool, explicit: PointerSelection?,
        selection: PointerSelection, legacyLayout: Bool
    ) -> Bool {
        guard pointerEffects else { return false }
        if let explicit {
            return InteractionEngine.plannedPointerAction(for: explicit, explicit: true) != nil
        }
        return InteractionEngine.plannedPointerAction(
            for: selection, explicit: false, allowSelectedAuxiliaryClicks: !legacyLayout
        ) != nil
    }

    private var selectionReleaseActs: Bool {
        Self.releaseActs(pointerEffects: true, explicit: nil, selection: pointerSelection, legacyLayout: usesLegacyClickLayout)
    }

    public var badge: String {
        if modal != nil { return "DIALOG" }
        if continuousPreview.isActive { return "CONTINUOUS" }
        // Releasing a held nudge acts only when clicks are really on.
        if presentationState == .heldNudge, !nudgeReleaseActs { return "RELEASE TO FINISH" }
        return presentationState.badge
    }
    public var earlyActionAvailable: Bool {
        guard scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable else { return false }
        return stage == .fullGrid || stage == .rowSelected || stage == .cellSelected
    }
    public var dedicatedDragStatus: String? { dedicatedDragStatusFragments?.statusText() }
    /// Full status; accessibility always uses this text.
    public var statusText: String { statusFragments.statusText() }
    /// The status row's typed parts. Every branch composes its own
    /// instructions explicitly; nothing is derived by inspecting text.
    public var statusFragments: [OverlayStatusFragment] {
        if let dedicatedDragStatusFragments { return dedicatedDragStatusFragments }
        if let modal { return modal.statusFragments }
        if let quickMode { return quickMode.statusFragments }
        if let gridRepeat { return gridRepeat.statusFragments }
        if let reviewDragAnnotation { return [.state(reviewDragAnnotation.statusText)] }
        if let guidance { return guidance.statusFragments }
        let selection = pointerSelectionStatusText.map { [OverlayStatusFragment.state($0)] } ?? []
        if let nudge {
            let continuousCue: [OverlayStatusFragment] = continuousPreview.isActive
                ? [.instruction("Esc cancel")] : []
            return nudgeStatusFragments(nudge) + selection + continuousCue
        }
        if continuousPreview.isActive {
            return continuousStatusFragments
        }
        if let freeModePreviewIntent, let freeMode {
            // Free Mode text is live motion, pending-button and auto-off state.
            return [.state(freeModeStatusText(
                freeModePreviewIntent,
                autoOffState: freeMode.autoOffState
            ))]
        }
        return presentationState.statusFragments(
            pointerEffectsAvailable: pointerEffectsAvailable,
            undoAvailable: scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable,
            earlyActionAvailable: earlyActionAvailable,
            actionKeyName: actionKeyName
        ) + selection + (scopeToggleHint.map { [.instruction($0)] } ?? [])
    }
    /// Full displayed status, including display position; accessibility
    /// always uses this text.
    public var displayedStatusText: String { displayedStatusText(showingHints: true) }
    /// Visual cues are independent of the complete spoken description.
    public var visibleStatusText: String {
        let hints = theme.showsOnScreenHints
        if let quickMode { return quickMode.statusText(showingHints: hints) }
        if dedicatedDragStatusFragments != nil || modal != nil || gridRepeat != nil
            || reviewDragAnnotation != nil || nudge != nil || continuousPreview.isActive {
            return displayedStatusText(showingHints: hints)
        }
        if let guidance { return guidance.statusFragments.statusText(showingHints: hints, compact: true) }
        let instruction: String
        switch presentationState {
        case .fullGrid: instruction = "Type a row letter"
        case .oneLevelSelected: instruction = "Type a column letter"
        case .twoLevelsSelected: instruction = "Choose a point"
        case .targetPreview: instruction = (awaitsClickRelease ?? selectionReleaseActs) ? "Release to click" : "Target selected"
        default: return displayedStatusText(showingHints: hints)
        }
        var cues: [String] = []
        if !pointerEffectsAvailable { cues.append("Clicks off") }
        else if presentationState == .targetPreview { cues.append(instruction) }
        if hints && presentationState != .targetPreview && pointerEffectsAvailable {
            cues.append(instruction)
        }
        if pointerSelection != .default && (scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable) {
            cues.append("Selected " + continuousPointerSelectionText)
        }
        return cues.joined(separator: " · ")
    }
    private func displayedStatusText(showingHints: Bool) -> String {
        if quickMode != nil || modal != nil {
            return statusFragments.statusText(showingHints: showingHints)
        }
        return (statusFragments + [.state(displayPosition)])
            .statusText(showingHints: showingHints)
    }
    public var accessibilityValueText: String {
        if let modal {
            let choices = modal.candidates.map { $0.label + ($0.selected ? " selected" : "") }.joined(separator: ", ")
            return modal.statusText + (modal.reviewWarning.map { " · " + $0 } ?? "")
                + (choices.isEmpty ? "" : " · Choices: " + choices)
        }
        if let quickMode {
            // The labels are drawn, so VoiceOver has to be told them in words.
            let labels = quickMode.hints.map(\.text).joined(separator: ", ")
            return "Quick Mode · \(statusText)" + (labels.isEmpty ? "" : " · Labels: " + labels)
        }
        return "\(accessibilityScopeText) · \(presentationState.accessibilityStageText) · \(displayedStatusText)"
    }

    /// Advisory target and wording only. The runtime's separate exact-frame
    /// reservation is the sole authority to request a repeated click.
    public func annotatingGridRepeat(_ annotation: OverlayGridRepeatAnnotation?) -> OverlayFrame {
        var copy = self
        copy.gridRepeat = scope == .pointerSelectedDisplay && continuousPreview.isActive
            ? annotation : nil
        return copy
    }

    public func annotatingGridRepeatAvailable(_ key: String?) -> OverlayFrame {
        var copy = self
        copy.gridRepeatAvailableKey = scope == .pointerSelectedDisplay
            && continuousPreview.isActive && stage == .fullGrid
            && pointerEffectsAvailable ? key : nil
        return copy
    }
    public var nudgeEntryAnnouncement: String? {
        nudge == nil ? nil : nudgeReleaseActs ? "Nudge. Release to act." : "Nudge preview. Release to finish."
    }
    public var nonColorCues: Set<OverlayNonColorCue> {
        var cues = presentationState.nonColorCues
        if continuousPreview.isActive { cues.insert(.continuousPerimeter) }
        if freeModeVirtualCursor != nil {
            cues.insert(.virtualCursorReticle)
        }
        return cues
    }
    public var stage: GridSelectionStage { presentationState.stage }
    public var selectionDepth: Int { stage.rawValue }

    /// Copies only advisory data. Every action, geometry and theme field,
    /// including frameAuthority, stays byte-for-value identical to the base.
    public func annotatingReviewDrag(_ annotation: OverlayReviewDragAnnotation?) -> OverlayFrame {
        var copy = self
        copy.reviewDragAnnotation = scope == .pointerSelectedDisplay && freeMode?.isActive == true ? annotation : nil
        return copy
    }

    /// Copy only. Retained solely for active display-scope Free Mode; every
    /// action, geometry, key and output field, including frameAuthority, is
    /// identical to the base.
    func annotatingFreeModeAvailability(_ availability: FreeModePresentationAvailability) -> OverlayFrame {
        var copy = self
        copy.freeModeAvailability = scope == .pointerSelectedDisplay && freeMode?.isActive == true
            ? availability : .none
        return copy
    }

    func annotatingDedicatedDrag(_ status: [OverlayStatusFragment]?) -> OverlayFrame {
        var copy = self
        copy.dedicatedDragStatusFragments = status
        return copy
    }

    /// Text only; it never changes which key the kernel admits.
    func annotatingClickLayout(legacy: Bool) -> OverlayFrame {
        var copy = self
        copy.usesLegacyClickLayout = legacy
        return copy
    }

    /// "Tap Right Command again for the window", shown only on a grid with
    /// nothing typed yet. Text only; the runtime decides whether a tap swaps.
    func annotatingScopeToggle(_ hint: String?) -> OverlayFrame {
        var copy = self
        copy.scopeToggleHint = stage == .fullGrid ? hint : nil
        return copy
    }

    func annotatingTargetRelease(intent: PointerActionIntent?, released: Bool) -> OverlayFrame {
        guard presentationState == .targetPreview else { return self }
        var copy = self
        copy.awaitsClickRelease = intent != nil && !released
        return copy
    }

    func annotatingActionKey(_ name: String) -> OverlayFrame {
        var copy = self
        copy.actionKeyName = name
        return copy
    }

    /// Copies only advisory guidance feedback, never pointer authority.
    public func annotatingGuidance(_ annotation: OverlayGuidanceAnnotation?) -> OverlayFrame {
        var copy = self
        copy.guidance = (scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable) && freeMode?.isActive != true ? annotation : nil
        return copy
    }

    /// Advisory labels only. A Quick frame is deliberately not a grid frame
    /// for rendering or implicit pointer submission.
    public func annotatingModal(_ annotation: OverlayModalAnnotation) -> OverlayFrame {
        var copy = self
        copy.modal = scope == .activeWindow ? annotation : nil
        return copy
    }

    public func annotatingQuickMode(_ annotation: OverlayQuickModeAnnotation) -> OverlayFrame {
        var copy = self
        copy.quickMode = scope == .activeWindow ? annotation : nil
        return copy
    }

    // Only the runtime's existing frame construction associates this opaque
    // identity. Numeric frame generations alone can alias across runtimes.
    func associatingReviewDragFeedback(_ binding: RuntimeReviewDragFeedbackBinding?) -> OverlayFrame {
        var copy = self
        copy.reviewDragFeedbackBinding = scope == .pointerSelectedDisplay && freeMode?.isActive == true ? binding : nil
        return copy
    }

    private static func validatedFreeModeOrigin(
        _ origin: NormalizedGridPoint?
    ) -> NormalizedGridPoint? {
        guard
            let origin,
            origin.x.isFinite,
            origin.y.isFinite,
            (0...1).contains(origin.x),
            (0...1).contains(origin.y)
        else {
            return nil
        }
        return origin
    }

    private var accessibilityScopeText: String {
        switch scope {
        case .pointerSelectedDisplay:
            "Full display preview"
        case .activeWindow:
            "Active window preview"
        }
    }

    private var continuousPointerSelectionText: String {
        switch pointerPreviewIntent {
        case .click(let button, let clickCount):
            let count = clickCount.rawValue
            return "Click · \(button.rawValue.capitalized) · \(count) \(count == 1 ? "click" : "clicks")"
        case .move:
            return "Move"
        case .drag(let button):
            return "Drag · \(button.rawValue.capitalized)"
        }
    }

    private var continuousStatusFragments: [OverlayStatusFragment] {
        let clickAvailable = pointerEffectsAvailable && selectionReleaseActs
        let progress: OverlayStatusFragment
        switch stage {
        case .fullGrid:
            progress = .instruction("Choose next target")
        case .rowSelected:
            progress = .instruction("Choose a column")
        case .cellSelected:
            progress = .instruction("Choose a point")
        case .resolved:
            // Release performs the click, so that cue is state.
            // With clicks on, a direct key can still click here, so this never
            // calls the target a preview.
            progress = .state(clickAvailable ? "Release to click"
                : pointerEffectsAvailable ? "Target selected" : "Target preview")
        }
        var fragments: [OverlayStatusFragment] = [
            .state("Continuous"),
            .state(continuousPointerSelectionText),
            progress,
        ]
        // A selection that cannot click is not the same as clicks being off.
        if !pointerEffectsAvailable { fragments.append(.state("Clicks off · Esc, then turn on in the menu")) }
        if let gridRepeatAvailableKey {
            fragments.append(.instruction("\(gridRepeatAvailableKey) repeat last click"))
        }
        return fragments + [.instruction("\(KeyLegends.glyph(forKey: "B")) off"), .instruction("Esc cancel")]
    }

    private func nudgeStatusFragments(_ nudge: NudgePresentation) -> [OverlayStatusFragment] {
        let direction = switch nudge.direction {
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        case nil: "ready"
        }
        let amount = nudge.cumulativeLogicalUnits.rounded() == nudge.cumulativeLogicalUnits
            ? String(Int(nudge.cumulativeLogicalUnits))
            : String(format: "%.2f", nudge.cumulativeLogicalUnits)
        // The held key acts on release, so every nudge fragment is state.
        return [
            .state("Nudge \(direction)"),
            .state("\(amount) logical units"),
        ] + (nudgeReleaseActs
            ? [.state("RELEASE TO ACT"), .state("Esc cancels")]
            : [.state("Release to finish preview")]
                + (pointerEffectsAvailable ? [] : [.state("Clicks off · Esc, then turn on in the menu")]))
    }

    private func freeModeStatusText(
        _ intent: FreeModePreviewIntent,
        autoOffState: FreeModeAutoOffState
    ) -> String {
        // Configured families name intent only, never delivery or a held
        // button; unconfigured ones keep preview wording. The global
        // "Preview only" label requires that no family is configured.
        var parts: [String] = switch intent {
        case .neutral:
            ["Free Mode ready"]
        case .movement(let direction, let speed):
            [freeModeMovementText(direction, speed)]
        case .scroll(let direction, let scrollClass):
            [freeModeScrollText(direction, scrollClass)]
        case .movementAndScroll(
            let direction,
            let speed,
            let scrollDirection,
            let scrollClass
        ):
            [
                freeModeMovementText(direction, speed),
                freeModeScrollText(scrollDirection, scrollClass),
            ]
        case .pendingButton(let button):
            [freeModeButtonText(button)]
        case .pendingButtonAndScroll(
            let button,
            let scrollDirection,
            let scrollClass
        ):
            [
                freeModeButtonText(button),
                freeModeScrollText(scrollDirection, scrollClass),
            ]
        case .pendingDrag(let button, let direction, let speed):
            [freeModeDragText(button, direction, speed)]
        case .pendingDragAndScroll(
            let button,
            let direction,
            let speed,
            let scrollDirection,
            let scrollClass
        ):
            [
                freeModeDragText(button, direction, speed),
                freeModeScrollText(scrollDirection, scrollClass),
            ]
        }
        if freeModeAvailability == .none { parts.append("Clicks off · Esc, then turn on in the menu") }
        return (parts + [autoOffState.statusText]).joined(separator: " · ")
    }

    private func freeModeMovementText(_ direction: FreeModeVector, _ speed: FreeModeSpeedClass) -> String {
        freeModeAvailability.movement
            ? "Movement intent: \(movementText(direction)) · Speed: \(speedText(speed))"
            : "Movement preview: \(movementText(direction)) · Speed preview: \(speedText(speed))"
    }

    private func freeModeScrollText(
        _ direction: FreeModeScrollVector,
        _ scrollClass: FreeModeScrollPreviewClass
    ) -> String {
        if freeModeAvailability.continuousScroll {
            let configuredClass = switch scrollClass {
            case .continuous: "Continuous scroll"
            }
            return "Scroll intent: \(scrollText(direction)) · \(configuredClass)"
        }
        if freeModeAvailability.lineScroll {
            return "Scroll intent: \(scrollText(direction)) · Line scroll"
        }
        return "Scroll preview: \(scrollText(direction)) · \(scrollClassText(scrollClass))"
    }

    private func freeModeButtonText(_ button: FreeModeButton) -> String {
        freeModeAvailability.click
            ? "Pending \(buttonText(button)) button"
            : "Pending \(buttonText(button)) button preview"
    }

    private func freeModeDragText(
        _ button: FreeModeButton,
        _ direction: FreeModeVector,
        _ speed: FreeModeSpeedClass
    ) -> String {
        freeModeAvailability.drag
            ? "Pending \(buttonText(button)) drag intent: \(movementText(direction)) · Speed: \(speedText(speed))"
            : "Pending \(buttonText(button)) drag preview: \(movementText(direction)) · Speed preview: \(speedText(speed))"
    }

    private func movementText(_ direction: FreeModeVector) -> String {
        switch direction {
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        case .upLeft: "up-left"
        case .upRight: "up-right"
        case .downLeft: "down-left"
        case .downRight: "down-right"
        }
    }

    private func scrollText(_ direction: FreeModeScrollVector) -> String {
        switch direction {
        case .up: "up"
        case .down: "down"
        case .left: "left"
        case .right: "right"
        case .upLeft: "up-left"
        case .upRight: "up-right"
        case .downLeft: "down-left"
        case .downRight: "down-right"
        }
    }

    private func speedText(_ speed: FreeModeSpeedClass) -> String {
        switch speed {
        case .base: "base"
        case .slow: "slow"
        case .fast2: "2x"
        case .fast4: "4x"
        case .fast8: "8x"
        }
    }

    private func buttonText(_ button: FreeModeButton) -> String {
        switch button {
        case .primary: "primary"
        case .secondary: "secondary"
        case .middle: "middle"
        case .back: "back"
        case .forward: "forward"
        }
    }

    private func scrollClassText(_ scrollClass: FreeModeScrollPreviewClass) -> String {
        switch scrollClass {
        case .continuous:
            "Continuous scroll preview"
        }
    }

    private var pointerSelectionStatusText: String? {
        guard scope == .pointerSelectedDisplay || activeWindowGridActionsAvailable else { return nil }
        let previewSelection: String
        switch pointerPreviewIntent {
        case .click(let button, let clickCount):
            previewSelection = "Click · \(button.rawValue.capitalized) · \(clickCount.rawValue) click"
        case .move:
            previewSelection = "Move"
        case .drag(let button):
            previewSelection = "Drag · \(button.rawValue.capitalized)"
        }
        if pointerEffectsAvailable {
            return "Preview selection: \(previewSelection); current action remains Primary click"
        }
        return "Selected \(previewSelection)"
    }

    public func activeWindowIdentityIsCurrent(
        against authority: OverlayPresentationAuthority
    ) -> Bool {
        guard scope == authority.scope else { return false }
        switch scope {
        case .pointerSelectedDisplay:
            return activeWindowIdentity == nil
                && authority.activeWindowIdentity == nil
        case .activeWindow:
            guard
                let activeWindowIdentity,
                let authorityIdentity = authority.activeWindowIdentity
            else {
                return false
            }
            return activeWindowIdentity == authorityIdentity
        }
    }

    public func stalenessReason(
        against authority: OverlayPresentationAuthority
    ) -> OverlayFrameStalenessReason? {
        guard configurationGeneration == authority.configurationGeneration else {
            return .configurationGeneration
        }
        guard displayGeneration == authority.displayGeneration else {
            return .displayGeneration
        }
        guard desktopContextGeneration == authority.desktopContextGeneration else {
            return .desktopContextGeneration
        }
        guard geometryGeneration == authority.geometryGeneration else {
            return .geometryGeneration
        }
        guard scope == authority.scope else {
            return .scope
        }
        guard activeWindowIdentityIsCurrent(against: authority) else {
            // Active-window identity is part of geometry authority. Preserve
            // the pre-active-window public enum while the additive predicate
            // exposes this exact drift source to new callers.
            return .geometryGeneration
        }
        guard capabilityGeneration == authority.capabilityGeneration else {
            return .capabilityGeneration
        }
        guard theme.generation == authority.themeGeneration else {
            return .themeGeneration
        }
        guard presentationGeneration > authority.latestPresentationGeneration else {
            return .presentationGeneration
        }
        return nil
    }
}

public enum OverlayPresentationOutcome: Equatable, Sendable {
    case presented(generation: UInt64)
    case unavailable(generation: UInt64)

    public var generation: UInt64 {
        switch self {
        case .presented(let generation), .unavailable(let generation):
            generation
        }
    }
}

public enum OverlayHideOutcome: Equatable, Sendable {
    case hidden(generation: UInt64)
    case superseded(generation: UInt64)
    case unavailable(generation: UInt64)

    public var generation: UInt64 {
        switch self {
        case .hidden(let generation), .superseded(let generation),
                .unavailable(let generation):
            generation
        }
    }
}

/// Result of redrawing the frame already shown for one generation. A redraw
/// is presentation evidence only: it is never a visibility acknowledgement,
/// cleanup, focus, input or pointer-effect authority.
public enum OverlayRedrawOutcome: Equatable, Sendable {
    case redrawn(generation: UInt64)
    case superseded(generation: UInt64)
    case unavailable(generation: UInt64)

    public var generation: UInt64 {
        switch self {
        case .redrawn(let generation), .superseded(let generation),
                .unavailable(let generation):
            generation
        }
    }
}

/// The owner's synchronous commit gate for one admitted redraw. The presenter
/// passes every native mutation of that redraw as `commit`; the owner runs it
/// only while the complete admission and its presentation claim are still
/// current, and returns nil without running it otherwise. Running `commit`
/// grants nothing beyond that one cosmetic redisplay.
public typealias OverlayRedrawCommitAuthorization =
    @Sendable (_ commit: () -> Bool) -> Bool?

public protocol OverlayPresenting: AnyObject, Sendable {
    func present(
        _ frame: OverlayFrame,
        completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void
    )
    /// Redisplays the exact immutable single frame already presented for
    /// `generation`, keeping its existing rendering. It never builds,
    /// reinterprets or replaces a frame, never redraws a Practice stage or
    /// Dialog frame, and mutates native state only inside `authorizeCommit`.
    func redrawPresentedFrame(
        generation: UInt64,
        authorizeCommit: @escaping OverlayRedrawCommitAuthorization,
        completion: @escaping @Sendable (OverlayRedrawOutcome) -> Void
    )
    func hide(generation: UInt64)
    func hide(
        generation: UInt64,
        completion: @escaping @Sendable (OverlayHideOutcome) -> Void
    )
    /// U2's inert stage seam. U3 must implement this on the sole native
    /// presenter before any Practice action is exposed in the app shell.
    func presentPractice(
        _ frame: PracticeStageFrame,
        completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void
    )
}

public extension OverlayPresenting {
    func presentPractice(
        _ frame: PracticeStageFrame,
        completion: @escaping @Sendable (OverlayPresentationOutcome) -> Void
    ) {
        completion(.unavailable(generation: frame.context.presentationGeneration))
    }
    /// Presenters without an opted-in redraw seam fail closed.
    func redrawPresentedFrame(
        generation: UInt64,
        authorizeCommit: @escaping OverlayRedrawCommitAuthorization,
        completion: @escaping @Sendable (OverlayRedrawOutcome) -> Void
    ) {
        completion(.unavailable(generation: generation))
    }
    func hide(
        generation: UInt64,
        completion: @escaping @Sendable (OverlayHideOutcome) -> Void
    ) {
        hide(generation: generation)
        completion(.unavailable(generation: generation))
    }
}
