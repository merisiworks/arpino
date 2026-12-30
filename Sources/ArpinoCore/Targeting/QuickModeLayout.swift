/// Where the labels and the status of one window stand. Nothing covers a label, and nothing moves while the person
/// types.
struct QuickModeLayout: Equatable, Sendable {
    /// Only the controls that have a label.
    let typing: QuickModeTypingState
    /// In the order of these controls.
    let labels: [OverlayQuickHint]
    let statusPlace: OverlayStatusCard.Place

    /// If a label finds no clear place, its control has none, and the status says so. No control loses its label
    /// silently. Nil if no label at all finds a place.
    ///
    /// - Parameters:
    ///   - statusPlace: Where the status stands already.
    ///   - statusTexts: Every text that can show while these labels are on screen.
    init?(
        of typing: QuickModeTypingState, in geometry: OverlayGeometry, statusPlace: OverlayStatusCard.Place,
        fontSize: Double, statusTexts: (QuickModeTypingState) -> [String]
    ) {
        func arrange(_ typing: QuickModeTypingState) -> Arrangement {
            Self.arrange(typing.catalog.hints, in: geometry.targetFrame, statusPlace, fontSize: fontSize,
                         statusTexts: statusTexts(typing))
        }
        var best = arrange(typing)
        if best.places.loss.missing > 0, typing.catalog.hasAllLabels {
            // The status then says that some controls have no label, and this text can need more room.
            best = arrange(typing.withoutLabels(for: []))
        }
        let labels = best.places.labels
        let missing = zip(typing.catalog.hints, labels).filter { $1 == nil }.map(\.0.candidate.token)
        guard missing.count < labels.count else { return nil }
        self.typing = missing.isEmpty ? typing : typing.withoutLabels(for: Set(missing))
        self.labels = labels.compactMap { $0 }
        self.statusPlace = best.statusPlace
    }

    private typealias Arrangement = (places: QuickModeLabelPlaces, statusPlace: OverlayStatusCard.Place)

    /// Beside the window, the status is in nobody's way. If it must stand inside, it goes into another corner only if
    /// it costs less there.
    private static func arrange(
        _ hints: [QuickModeHint], in window: DesktopRect, _ statusPlace: OverlayStatusCard.Place, fontSize: Double,
        statusTexts: [String]
    ) -> Arrangement {
        func places(avoiding status: DesktopRect?) -> QuickModeLabelPlaces {
            QuickModeLabelPlaces(for: hints, in: window, avoiding: status)
        }
        guard case .inside(let corner) = statusPlace else { return (places(avoiding: nil), statusPlace) }

        func arrangement(_ corner: OverlayCorner) -> Arrangement {
            let status = OverlayStatusCard.area(for: statusTexts, in: corner, of: window, fontSize: fontSize)
            return (places(avoiding: status), .inside(corner))
        }
        var best = arrangement(corner)
        guard best.places.loss > (0, 0) else { return best }
        let least = places(avoiding: nil).loss
        for corner in [OverlayCorner.bottomRight, .bottomLeft, .topRight, .topLeft] where least < best.places.loss {
            let other = arrangement(corner)
            if other.places.loss < best.places.loss { best = other }
        }
        return best
    }
}
