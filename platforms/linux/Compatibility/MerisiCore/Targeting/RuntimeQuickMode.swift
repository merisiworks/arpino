import Foundation

/// The native lease is kept by the provider. This identity only binds a
/// displayed catalog to its later confirmation request.
public struct RuntimeQuickModeCatalog: Sendable {
    public let identity: UUID
    public let request: QuickModeCatalogRequest

    public init(identity: UUID, request: QuickModeCatalogRequest) {
        self.identity = identity
        self.request = request
    }
}

public enum RuntimeQuickModeDiscovery: Sendable {
    case complete(RuntimeQuickModeCatalog)
    case empty
    case noLabelableControls
    case unknownCoverageUnavailable
    case overflow
    case incomplete
    case unavailable
    case timedOut
    case cancelled
    case stale
}

public struct RuntimeQuickModeConfirmedTarget: Sendable {
    public let point: DesktopPoint
    /// The live reads this target needs at each submission, such as whether
    /// a named control may still be clicked under secure input. They can
    /// block, so they run in the potentially blocking phase of the final
    /// check, before every bounded check. A refusal must latch, so that
    /// `submissionCheck` keeps refusing afterwards.
    public let submissionProbe: @Sendable () -> Bool
    /// Cheap, revocable proof of this exact control observation, read after
    /// `submissionProbe`. It reads only synchronized state and clocks, never
    /// the platform, so nothing slow sits between it and the post. The
    /// runtime also requires its independent active-window/topmost proof.
    public let submissionCheck: @Sendable () -> Bool

    public init(point: DesktopPoint,
                submissionProbe: @escaping @Sendable () -> Bool = { true },
                submissionCheck: @escaping @Sendable () -> Bool) {
        self.point = point
        self.submissionProbe = submissionProbe
        self.submissionCheck = submissionCheck
    }
}

public enum RuntimeQuickModeConfirmation: Sendable {
    case confirmed(RuntimeQuickModeConfirmedTarget)
    case changed
    case unavailable
}

public protocol RuntimeQuickModeProviding: AnyObject, Sendable {
    /// Whether the host can post a Shift-click as a single modified action.
    /// Read when the runtime is built, never on the input path.
    var supportsExtendedSelection: Bool { get }
    func discover(sessionGeneration: UInt64, scope: DesktopRect,
                  completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void)
    func discover(sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
                  onLabels: @escaping @Sendable (QuickModeCatalogRequest) -> Void,
                  completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void)
    func confirm(catalogIdentity: UUID, hint: QuickModeHint,
                 completion: @escaping @Sendable (RuntimeQuickModeConfirmation) -> Void)
    func retireConfirmation(sessionGeneration: UInt64)
    func cancel(sessionGeneration: UInt64)
}

extension RuntimeQuickModeProviding {
    public var supportsExtendedSelection: Bool { true }
    public func retireConfirmation(sessionGeneration: UInt64) {}

    public func discover(sessionGeneration: UInt64, scope: DesktopRect, area: DesktopRect?,
                  onLabels: @escaping @Sendable (QuickModeCatalogRequest) -> Void,
                  completion: @escaping @Sendable (RuntimeQuickModeDiscovery) -> Void) {
        guard area == nil else { completion(.unavailable); return }
        discover(sessionGeneration: sessionGeneration, scope: scope, completion: completion)
    }
}

/// A Quick status shelf beside the active window, in desktop coordinates.
/// Only `QuickModeOverlayLayout` builds one; it is advisory drawing geometry
/// and grants no target, action or input authority.
public struct QuickModeStatusShelf: Equatable, Sendable {
    public static let horizontalPadding = 8.0
    public static let verticalPadding = 6.0

    /// The whole shelf: inside `display`, disjoint from `scope`.
    public let frame: DesktopRect
    /// Status text column width inside the horizontal padding.
    public let textWidth: Double
    /// The target frame the shelf was planned against.
    public let scope: DesktopRect
    /// The selected display frame the shelf was planned in.
    public let display: DesktopRect

    init(frame: DesktopRect, textWidth: Double, scope: DesktopRect, display: DesktopRect) {
        self.frame = frame; self.textWidth = textWidth
        self.scope = scope; self.display = display
    }
}

/// Labels and status placement fixed once per catalog. Typing, selection and
/// the hints setting never move either.
public struct QuickModeLayoutPlan: Equatable, Sendable {
    public let labels: [OverlayQuickHint]
    /// nil keeps the status inside the target, in its reserved bottom-right shelf.
    public let adjacentStatus: QuickModeStatusShelf?
}

private extension DesktopRect {
    func containsRect(_ other: DesktopRect) -> Bool {
        isFiniteAndPositive && other.isFiniteAndPositive
            && other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
    }
}

/// Places every label once for a complete catalog. If the labels cannot all
/// fit without touching, Quick Mode shows an honest unavailable state instead
/// of quietly dropping a control or moving labels as a prefix narrows.
public enum QuickModeOverlayLayout {
    /// Conservative bottom-right HUD shelf shared by label packing and rendering.
    /// The estimate covers the renderer's two-line font-fit path and a longer
    /// fallback wrap at its 11-point minimum; callers pass hint-on status text
    /// so hiding teaching instructions never changes badge positions.
    public static func statusReservation(
        for statusTexts: [String], in frame: DesktopRect, fontSize: Double
    ) -> DesktopRect? {
        guard frame.isFiniteAndPositive, fontSize.isFinite, fontSize > 0 else { return nil }
        let fieldInset = OverlayGeometry.fieldInset
        let fieldX = frame.x + fieldInset
        let fieldY = frame.y + fieldInset
        let fieldWidth = frame.width - fieldInset * 2
        let fieldHeight = frame.height - fieldInset * 2
        guard fieldWidth.isFinite, fieldHeight.isFinite, fieldWidth > 0, fieldHeight > 0 else { return nil }
        let width = min(650.0, max(200.0, fieldWidth - 110.0))
        let statusHeight = estimatedStatusHeight(for: statusTexts, width: width, fontSize: fontSize)
        let statusX = fieldX + fieldWidth - width - 20.0
        let statusBottom = fieldY + fieldHeight - 14.0
        let statusY = max(fieldY + 8.0, statusBottom - statusHeight)
        let padding = 8.0
        return DesktopRect(x: statusX - padding, y: statusY - padding,
                           width: width + padding * 2, height: statusHeight + padding * 2)
    }

    /// Conservative wrapped status height for a text column of `width`.
    /// The estimate covers the renderer's two-line font-fit path and a longer
    /// fallback wrap at its 11-point minimum.
    private static func estimatedStatusHeight(
        for statusTexts: [String], width: Double, fontSize: Double
    ) -> Double {
        let availableWidth = max(1.0, width - 4.0)
        let minimumReadableFontSize = 11.0
        // Use one full em per character: status text contains control names
        // and symbols, so an average glyph estimate could under-reserve for a
        // run of unusually wide characters.
        let charactersPerLine = max(1, Int(floor(availableWidth / minimumReadableFontSize)))
        let fallbackHeight = statusTexts.map { text -> Double in
            let lineEstimate = max(1, Int(ceil(Double(max(1, text.count)) / Double(charactersPerLine))) + 1)
            return ceil(Double(lineEstimate) * 16.0) + 4.0
        }.max() ?? 22.0
        let twoLineHeight = ceil(fontSize * 2.5) + 4.0
        return max(22.0, max(fallbackHeight, twoLineHeight))
    }

    /// Finite display-space shelf beside an active window: above, then below,
    /// fully inside the usable display area and never touching the target.
    /// The same size and finite search as the Window status HUD; nil when no
    /// such shelf exists, so callers keep the inside reservation or refuse.
    public static func adjacentStatusShelf(
        for statusTexts: [String], scope: DesktopRect, display: DesktopRect,
        usableArea: DesktopRect? = nil, fontSize: Double
    ) -> QuickModeStatusShelf? {
        let usable = usableArea ?? display
        guard scope.isFiniteAndPositive, display.isFiniteAndPositive, usable.isFiniteAndPositive,
              fontSize.isFinite, fontSize > 0,
              display.containsRect(scope), display.containsRect(usable) else { return nil }
        let available = usable.insetBy(dx: 8, dy: 8)
        guard available.isFiniteAndPositive else { return nil }
        let textWidth = min(650.0, max(200.0, available.width - 110.0))
        let textHeight = estimatedStatusHeight(for: statusTexts, width: textWidth, fontSize: fontSize)
        let width = textWidth + QuickModeStatusShelf.horizontalPadding * 2
        let height = textHeight + QuickModeStatusShelf.verticalPadding * 2
        guard width.isFinite, height.isFinite,
              available.width >= width, available.height >= height else { return nil }
        let x = min(max(scope.maxX - width, available.x), available.maxX - width)
        // Desktop coordinates are top-left. Prefer above, then below.
        for y in [scope.y - 8 - height, scope.maxY + 8] {
            let candidate = DesktopRect(x: x, y: y, width: width, height: height)
            if available.containsRect(candidate), candidate.intersection(scope) == nil {
                return QuickModeStatusShelf(frame: candidate, textWidth: textWidth,
                                            scope: scope, display: display)
            }
        }
        return nil
    }

    /// One fixed layout for a complete catalog, consumed unchanged by runtime
    /// and renderer. The existing inside bottom-right reservation is kept when
    /// every label fits beside it. Only when it would exhaust the target does a
    /// shelf beside the window on the same display hold the status, and then
    /// every label still has to fit inside the target. Otherwise nil: callers
    /// refuse rather than drop labels or let the status cover them.
    ///
    /// `statusTexts` are the hint-on shapes reserved inside the target;
    /// `adjacentStatusTexts` (default: the same) size the outside shelf for
    /// every status the labeled session can show.
    public static func plan(
        for catalog: QuickModeCatalog, in frame: DesktopRect,
        display: DesktopRect?, usableArea: DesktopRect? = nil,
        statusTexts: [String], adjacentStatusTexts: @autoclosure () -> [String]? = nil,
        fontSize: Double
    ) -> QuickModeLayoutPlan? {
        guard frame.isFiniteAndPositive else { return nil }
        if let inside = statusReservation(for: statusTexts, in: frame, fontSize: fontSize),
           let packed = Self.labels(for: catalog, in: frame, avoidingStatus: inside) {
            return QuickModeLayoutPlan(labels: packed, adjacentStatus: nil)
        }
        guard let display,
              let shelf = adjacentStatusShelf(
                for: adjacentStatusTexts() ?? statusTexts, scope: frame, display: display,
                usableArea: usableArea, fontSize: fontSize),
              let packed = Self.labels(for: catalog, in: frame, avoidingStatus: shelf.frame)
        else { return nil }
        return QuickModeLayoutPlan(labels: packed, adjacentStatus: shelf)
    }

    public static func labels(for catalog: QuickModeCatalog,
                              in frame: DesktopRect,
                              avoidingStatus statusReservation: DesktopRect? = nil) -> [OverlayQuickHint]? {
        guard frame.isFiniteAndPositive else { return nil }
        let margin = 8.0
        var placed: [DesktopRect] = []
        var labels: [OverlayQuickHint] = []
        for hint in catalog.hints {
            let density: OverlayQuickHint.Density =
                hint.candidate.role == .selectableItem &&
                hint.visibleFrame.height >= 16 && hint.visibleFrame.height < 24 &&
                hint.labelText.count <= 2 ? .compact : .regular
            let width = density.width, height = density.height
            let point = hint.advisoryActionPoint
            var options: [(Double, Double)] = [
                (point.x, point.y),
                (point.x, hint.visibleFrame.y - height / 2 - 4),
                (point.x, hint.visibleFrame.y + hint.visibleFrame.height + height / 2 + 4),
                (hint.visibleFrame.x - width / 2 - 4, point.y),
                (hint.visibleFrame.x + hint.visibleFrame.width + width / 2 + 4, point.y)
            ]
            // Keep the first choice near its control, then search a small,
            // deterministic neighborhood. The same positions survive typing.
            for distance in stride(from: 32.0, through: 160.0, by: 16.0) {
                options += [
                    (point.x, point.y + distance),
                    (point.x, point.y - distance),
                    (point.x + distance, point.y),
                    (point.x - distance, point.y),
                    (point.x + distance, point.y + distance),
                    (point.x - distance, point.y + distance),
                    (point.x + distance, point.y - distance),
                    (point.x - distance, point.y - distance)
                ]
            }
            var chosen: DesktopRect?
            for (cx, cy) in options {
                let rect = DesktopRect(x: cx - width / 2, y: cy - height / 2,
                                       width: width, height: height)
                guard rect.x >= frame.x + margin,
                      rect.y >= frame.y + margin,
                      rect.x + rect.width <= frame.x + frame.width - margin,
                      rect.y + rect.height <= frame.y + frame.height - margin,
                      statusReservation?.intersection(rect) == nil,
                      !placed.contains(where: {
                          let padded = DesktopRect(x: $0.x - 2, y: $0.y - 2,
                                                   width: $0.width + 4, height: $0.height + 4)
                          return padded.intersection(rect) != nil
                      })
                else { continue }
                chosen = rect; break
            }
            guard let chosen else { return nil }
            placed.append(chosen)
            labels.append(.init(text: hint.labelText,
                                position: .init(x: (chosen.x + width / 2 - frame.x) / frame.width,
                                                y: (chosen.y + height / 2 - frame.y) / frame.height),
                                selected: false, density: density))
        }
        return labels
    }
}
