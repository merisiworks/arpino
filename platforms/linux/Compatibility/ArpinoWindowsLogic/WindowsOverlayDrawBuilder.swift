import Foundation
import MerisiCore

/// Which part of the grid decoration stays visible. Mirrors the Mac's
/// `OverlayDecorationFocus` for runtime frames.
enum WindowsOverlayFocus: Equatable {
    case full
    case region(WindowsDrawRect)
    case none
}

/// Builds one frame's commands. Internal: callers use `WindowsOverlayDrawList`.
struct WindowsOverlayDrawBuilder {
    let frame: OverlayFrame
    let theme: VisualTheme
    let scale: Double
    let monitor: WindowsDrawRect
    /// The window content (the Mac's `windowContent`), whole pixels.
    let content: WindowsDrawRect
    /// Content inset by the field inset; the grid's actionable area.
    let field: WindowsDrawRect
    var commands: [WindowsDrawCommand] = []
    private var expansion: WindowsGridExpansion?
    var statusGap: Double?

    init(frame: OverlayFrame, monitor size: (width: Int32, height: Int32), scale: Double) {
        self.frame = frame
        self.theme = frame.theme
        self.scale = scale
        let width = Double(size.width), height = Double(size.height)
        monitor = WindowsDrawRect(x: 0, y: 0, width: width, height: height)
        let viewport = frame.displayViewport
        // Whole-pixel edges, so neighbouring displays' panels never overlap.
        let left = (viewport.x * width).rounded(), right = ((viewport.x + viewport.width) * width).rounded()
        let top = (viewport.y * height).rounded(), bottom = ((viewport.y + viewport.height) * height).rounded()
        content = WindowsDrawRect(x: left, y: top, width: right - left, height: bottom - top)
        let inset = (OverlayGeometry.fieldInset * scale).rounded()
        field = WindowsDrawRect(x: left + inset, y: top + inset,
                                width: max(0, right - left - 2 * inset), height: max(0, bottom - top - 2 * inset))
    }

    // MARK: Order

    mutating func build(supportsGridEffects: Bool) {
        guard content.width > 0, content.height > 0 else { return }
        if let quick = frame.quickMode {
            // Keep the underlying controls visible. The labels were packed
            // against one particular status shelf and cannot be moved.
            guard appendQuickStatus(quick) else { return }
            for hint in quick.hints { appendQuickHint(hint) }
            return
        }
        let focus = resolveFocus()
        fillBackdrop(focus)
        if frame.presentationState != .freeMode, focus != .none {
            if supportsGridEffects, focus == .full, let glow = theme.edgeGlow {
                let depth = max(1, min(glow.width * scale, min(content.width, content.height) / 4))
                commands.append(.edgeGlow(
                    rect: content, radius: cornerRadius(for: content), depth: depth,
                    opacity: glow.restingOpacity * theme.masterOpacity,
                    colors: glow.colors.compactMap(WindowsDrawColor.init(hex:))))
            }
            appendGrid(focus: focus, supportsGridEffects: supportsGridEffects)
        }
        if let guidance = frame.guidance, guidance.state == .proposed, let control = guidance.proposedControl {
            let box = project(control)
            let width = strokeWidth(max(theme.lineWidth, 2)), outset = width + 2 * scale
            let rect = WindowsDrawRect(x: box.x - outset, y: box.y - outset,
                                       width: box.width + 2 * outset, height: box.height + 2 * outset)
            stroke(intersection(rect, content), radius: 4 * scale, width: width,
                   color: themeColor(theme.successStateColor))
        }
        // A fixed guided proposal moves the preview reticle onto the button.
        if let point = frame.gridRepeat?.target ?? frame.guidance?.proposedPoint ?? frame.reticle {
            appendReticle(at: point)
        }
        var pendingRight: Double?
        if let intent = frame.freeModePreviewIntent {
            if let text = pendingBadgeText(intent) {
                let origin = WindowsDrawPoint(x: field.x + 84 * scale, y: field.y + 12 * scale)
                let width = supportsGridEffects ? max(64, 12 + 10 * Double(text.count)) : 64
                appendBadge(text: text, origin: origin, foreground: theme.labelOutline,
                            background: theme.primaryStroke, width: width)
                if supportsGridEffects { pendingRight = origin.x + width * scale }
            }
            if let cursor = frame.freeModeVirtualCursor { appendVirtualCursor(cursor) }
            if supportsGridEffects, let origin = frame.freeModePendingDragOrigin {
                let center = point(origin), side = 28 * scale
                let rect = WindowsDrawRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
                commands.append(.pendingDragOrigin(rect: rect, width: max(theme.lineWidth, 1.5) * scale,
                                                   color: themeColor(theme.primaryStroke)))
            }
        }
        let freeHasEssentialFeedback =
            frame.dedicatedDragStatusFragments?.contains(where: { $0.kind == .state }) == true
        let badge = frame.badge
        if frame.presentationState != .freeMode || freeHasEssentialFeedback,
           badge != "GRID", !badge.hasPrefix("GRID "), badge != "CONTINUOUS" {
            appendBadge(text: badge, origin: WindowsDrawPoint(x: field.x + 12 * scale, y: field.y + 12 * scale),
                        foreground: theme.labelOutline, background: theme.primaryStroke)
        }
        appendStatus(text: compactRuntimeStatus(), anchoredToBottom: frame.presentationState != .freeMode,
                     pendingRight: pendingRight, avoidSelection: supportsGridEffects)
        if supportsGridEffects, focus == .full, frame.gridRepeat == nil, frame.guidance == nil,
           frame.dedicatedDragStatusFragments == nil, theme.entranceMilliseconds > 0, !commands.isEmpty {
            commands.append(.gridOpening(
                field: field, columns: frame.fieldColumns, rows: frame.fieldRows,
                style: theme.gridOpeningStyle, milliseconds: theme.entranceMilliseconds,
                startScale: theme.entranceGridStartScale, expansion: expansion))
        }
    }

    private func resolveFocus() -> WindowsOverlayFocus {
        switch frame.presentationState {
        case .fullGrid, .continuous:
            return .full
        case .oneLevelSelected:
            return frame.selectedRegion.map { .region(project($0)) } ?? .full
        case .twoLevelsSelected:
            return (frame.subgridRegion ?? frame.selectedRegion).map { .region(project($0)) } ?? .full
        case .targetPreview, .heldNudge, .freeMode:
            return .none
        }
    }

    // MARK: Backdrop and grid

    private mutating func fillBackdrop(_ focus: WindowsOverlayFocus) {
        // The theme's opaque fallback stands in for the native material.
        let color = themeColor(theme.solidBackdrop)
        switch focus {
        case .none:
            return
        case .region(let region):
            fillRect(intersection(region, content), color: color)
        case .full:
            let radius = frame.hasFullFieldBoundary ? cornerRadius(for: content) : 0
            fill(content, radius: radius, color: color)
        }
    }

    private mutating func appendGrid(focus: WindowsOverlayFocus, supportsGridEffects: Bool) {
        let firstLine = commands.count
        if focus == .full {
            if frame.hasFullFieldBoundary {
                let width = strokeWidth(theme.lineWidth)
                stroke(field, radius: cornerRadius(for: field), width: width, color: themeColor(theme.primaryStroke))
            }
            if frame.continuousPreview.isActive { appendContinuousPerimeter() }
        }
        appendGridLines(focus: focus)
        if let selected = frame.selectedRegion {
            appendSelection(project(selected), focus: focus, supportsGridEffects: supportsGridEffects)
        }
        if let sub = frame.subgridRegion { appendSubgrid(project(sub)) }
        let firstLabel = commands.count
        appendLabels(reservingStatus: supportsGridEffects)
        if supportsGridEffects, focus == .full, frame.selectedRegion == nil, frame.subgridRegion == nil,
           let depth = theme.entranceGridDepth {
            expansion = WindowsGridExpansion(
                lines: firstLine..<firstLabel, labels: firstLabel..<commands.count,
                depthFraction: depth.depthFraction, perspectiveFraction: depth.perspectiveFraction,
                peakGlowOpacity: (theme.edgeGlow?.peakOpacity ?? 0) * theme.masterOpacity)
        }
    }

    private mutating func appendGridLines(focus: WindowsOverlayFocus) {
        let columns = frame.fieldColumns, rows = frame.fieldRows
        let longest = max(columns, rows)
        guard longest > 1 else { return }
        let width = strokeWidth(theme.subgridLineWidth)
        let color = themeColor(theme.mutedStroke)
        var clip = field
        if case .region(let region) = focus { clip = intersection(region, field) }
        for index in 1..<longest {
            if index < columns {
                let x = crisp(field.x + (field.width * Double(index) / Double(columns)).rounded(), width: width)
                if x >= clip.x, x <= clip.maxX {
                    line(WindowsDrawPoint(x: x, y: clip.y), WindowsDrawPoint(x: x, y: clip.maxY),
                         width: width, color: color)
                }
            }
            if index < rows {
                let y = crisp(field.y + (field.height * Double(index) / Double(rows)).rounded(), width: width)
                if y >= clip.y, y <= clip.maxY {
                    line(WindowsDrawPoint(x: clip.x, y: y), WindowsDrawPoint(x: clip.maxX, y: y),
                         width: width, color: color)
                }
            }
        }
    }

    private mutating func appendContinuousPerimeter() {
        let logical = max(theme.lineWidth, 1)
        let width = strokeWidth(logical)
        let color = themeColor(theme.primaryStroke)
        let dash = [max(4, logical * 5) * scale, max(2, logical * 2) * scale]
        let half = width / 2
        let l = field.x + half, r = field.maxX - half, t = field.y + half, b = field.maxY - half
        for (from, to) in [((l, t), (r, t)), ((r, t), (r, b)), ((r, b), (l, b)), ((l, b), (l, t))] {
            line(WindowsDrawPoint(x: from.0, y: from.1), WindowsDrawPoint(x: to.0, y: to.1),
                 width: width, color: color, dash: dash)
        }
    }

    private mutating func appendSelection(
        _ rect: WindowsDrawRect, focus: WindowsOverlayFocus, supportsGridEffects: Bool
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let fillColor = themeColor(theme.selectedFill)
        if case .region(let region) = focus, !contains(region, rect) {
            // Only the part inside the narrowed focus is visible on the Mac.
            fillRect(intersection(region, rect), color: fillColor)
            return
        }
        let radius = min(6, min(rect.width, rect.height) / scale / 4) * scale
        let width = strokeWidth(max(theme.lineWidth * 2, theme.lineWidth + 1))
        let feedback = theme.selectionFeedback
        if supportsGridEffects, frame.stage != .fullGrid, feedback.milliseconds > 0,
           rect.width > width, rect.height > width {
            commands.append(.selectionFeedback(WindowsSelectionFeedback(
                rect: rect, clip: content, radius: radius, blur: feedback.shadow.radius * scale,
                color: themeColor(feedback.shadow.color), restingOpacity: feedback.restingOpacity,
                peakOpacity: feedback.peakOpacity, transitionMilliseconds: theme.transitionMilliseconds,
                pulseMilliseconds: feedback.milliseconds)))
        }
        fill(rect, radius: radius, color: fillColor)
        stroke(rect, radius: radius, width: width, color: themeColor(theme.primaryStroke))
    }

    private mutating func appendSubgrid(_ rect: WindowsDrawRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let width = strokeWidth(theme.subgridLineWidth)
        let color = themeColor(theme.subgridStroke)
        let dash = [4 * scale, 3 * scale]
        let half = width / 2
        let l = rect.x + half, r = rect.maxX - half, t = rect.y + half, b = rect.maxY - half
        for (from, to) in [((l, t), (r, t)), ((r, t), (r, b)), ((r, b), (l, b)), ((l, b), (l, t))] {
            line(WindowsDrawPoint(x: from.0, y: from.1), WindowsDrawPoint(x: to.0, y: to.1),
                 width: width, color: color, dash: dash)
        }
        for index in 1..<4 {
            let x = crisp(rect.x + (rect.width * Double(index) / 4).rounded(), width: width)
            line(WindowsDrawPoint(x: x, y: rect.y), WindowsDrawPoint(x: x, y: rect.maxY),
                 width: width, color: color, dash: dash)
            let y = crisp(rect.y + (rect.height * Double(index) / 4).rounded(), width: width)
            line(WindowsDrawPoint(x: rect.x, y: y), WindowsDrawPoint(x: rect.maxX, y: y),
                 width: width, color: color, dash: dash)
        }
    }

    // MARK: Cell labels (SharedGridLayerRenderer.labels)

    private mutating func appendLabels(reservingStatus: Bool) {
        let columns = frame.labelColumns, rows = frame.labelRows
        guard columns > 0, rows > 0 else { return }
        let region = frame.labelRegion
        let container = WindowsDrawRect(
            x: field.x + region.x * field.width, y: field.y + region.y * field.height,
            width: region.width * field.width, height: region.height * field.height)
        let cellWidth = container.width / Double(columns), cellHeight = container.height / Double(rows)
        let fontSize = theme.fontSize
        // Windows cannot ask a font for its bounding height here, so use the
        // usual line height of the system UI fonts: 1.2 times the size.
        let fontBoundsHeight = fontSize * 1.2
        let verticalPadding = 3.0
        let backingWidth = labelBackingLength(cellLength: cellWidth / scale, preferred: max(42, fontSize * 2))
        var backingHeight = labelBackingLength(
            cellLength: cellHeight / scale, preferred: max(24, (fontBoundsHeight + verticalPadding).rounded(.up)))
        var offset = 0.0
        if reservingStatus, region == .full, rows > 1, !frame.cells.isEmpty {
            // The Mac puts instructions on the boundary above the last
            // row. On a short display move those two labels a few pixels
            // apart inside their cells. Selection geometry stays fixed.
            backingHeight = min(backingHeight, max(4, cellHeight / scale - 11))
            let room = cellHeight - backingHeight * scale
            offset = max(0, min(room - 2 * scale, 20 * scale - room) / 2)
            statusGap = max(scale, room + 2 * offset - 2 * scale)
        }
        let backing = themeColor(theme.labelBacking)
        let outline = themeColor(theme.labelOutline)
        let textColor = themeColor(theme.primaryText)
        let borderWidth = strokeWidth(theme.isHighContrast ? 1 : 0.5)
        let fitted = fontSize * (fontBoundsHeight > 0 ? min(1, max(0, backingHeight - verticalPadding) / fontBoundsHeight) : 0)
        for cell in frame.cells {
            let x = container.x + Double(cell.column) * cellWidth + (cellWidth - backingWidth * scale) / 2
            var y = container.y + Double(cell.row) * cellHeight + (cellHeight - backingHeight * scale) / 2
            if cell.row == rows - 2 { y -= offset }
            if cell.row == rows - 1 { y += offset }
            let rect = snapped(x: x, y: y, width: backingWidth * scale, height: backingHeight * scale)
            let radius = min(4, min(backingWidth, backingHeight) / 2) * scale
            fill(rect, radius: radius, color: backing)
            stroke(rect, radius: radius, width: borderWidth, color: outline)
            appendText(cell.label, size: fitted * scale, weight: 600, box: rect,
                       horizontal: .center, vertical: .center, color: textColor)
        }
    }

    private func labelBackingLength(cellLength: Double, preferred: Double) -> Double {
        let bounded = max(0, cellLength)
        let inset = max(0, bounded - 2)
        return min(bounded, max(4, min(preferred, inset)))
    }

    // MARK: Geometry helpers

    /// Region of the field, whole-pixel edges (the Mac's `projected`).
    func project(_ region: NormalizedGridRect) -> WindowsDrawRect {
        snapped(x: field.x + region.x * field.width, y: field.y + region.y * field.height,
                width: region.width * field.width, height: region.height * field.height)
    }

    func point(_ point: NormalizedGridPoint) -> WindowsDrawPoint {
        WindowsDrawPoint(x: field.x + point.x * field.width, y: field.y + point.y * field.height)
    }

    /// Rounds both edges, so a rectangle never gains or loses a pixel row.
    func snapped(x: Double, y: Double, width: Double, height: Double) -> WindowsDrawRect {
        let left = x.rounded(), top = y.rounded()
        return WindowsDrawRect(x: left, y: top,
                               width: max(0, (x + width).rounded() - left),
                               height: max(0, (y + height).rounded() - top))
    }

    func intersection(_ a: WindowsDrawRect, _ b: WindowsDrawRect) -> WindowsDrawRect {
        let left = max(a.x, b.x), top = max(a.y, b.y)
        return WindowsDrawRect(x: left, y: top,
                               width: max(0, min(a.maxX, b.maxX) - left),
                               height: max(0, min(a.maxY, b.maxY) - top))
    }

    func contains(_ outer: WindowsDrawRect, _ inner: WindowsDrawRect) -> Bool {
        inner.x >= outer.x && inner.y >= outer.y && inner.maxX <= outer.maxX && inner.maxY <= outer.maxY
    }

    /// The Mac's `OverlayGridPerimeter.cornerRadius`, in pixels.
    func cornerRadius(for rect: WindowsDrawRect) -> Double {
        max(0, min(12, min(rect.width, rect.height) / scale / 2)) * scale
    }

    /// A line width in whole pixels, at least one, so it never blurs.
    func strokeWidth(_ logical: Double) -> Double {
        max(1, (logical * scale).rounded())
    }

    /// Puts a line's centre where an odd width covers exactly one pixel row
    /// or column; even widths sit on a pixel edge.
    func crisp(_ value: Double, width: Double) -> Double {
        let edge = value.rounded()
        return Int(width) % 2 == 1 ? edge + 0.5 : edge
    }

    func themeColor(_ hex: String) -> WindowsDrawColor {
        // Opacity is multiplied into each colour; see the list at the top of
        // WindowsOverlayDrawList.swift. An unreadable token draws nothing.
        (WindowsDrawColor(hex: hex) ?? WindowsDrawColor(red: 0, green: 0, blue: 0, alpha: 0))
            .multiplyingAlpha(by: theme.masterOpacity)
    }

    // MARK: Emitters

    mutating func fillRect(_ rect: WindowsDrawRect, color: WindowsDrawColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        commands.append(.fillRect(rect: rect, color: color))
    }

    mutating func fill(_ rect: WindowsDrawRect, radius: Double, color: WindowsDrawColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        let bounded = min(max(0, radius), min(rect.width, rect.height) / 2)
        if bounded == 0 {
            commands.append(.fillRect(rect: rect, color: color))
        } else {
            commands.append(.fillRoundedRect(rect: rect, radius: bounded, color: color))
        }
    }

    /// `rect` is the outer edge; the stroke is drawn inside it, like the
    /// Mac's layer borders.
    mutating func stroke(_ rect: WindowsDrawRect, radius: Double, width: Double, color: WindowsDrawColor) {
        let inner = WindowsDrawRect(x: rect.x + width / 2, y: rect.y + width / 2,
                                    width: rect.width - width, height: rect.height - width)
        guard inner.width > 0, inner.height > 0 else { return }
        let bounded = min(max(0, radius - width / 2), min(inner.width, inner.height) / 2)
        commands.append(.strokeRoundedRect(rect: inner, radius: bounded, width: width, color: color))
    }

    mutating func line(_ from: WindowsDrawPoint, _ to: WindowsDrawPoint, width: Double,
                       color: WindowsDrawColor, dash: [Double] = []) {
        commands.append(.strokeLine(from: from, to: to, width: width, color: color, dashPattern: dash))
    }

    mutating func appendText(
        _ string: String, size: Double, weight: Int, box: WindowsDrawRect,
        horizontal: WindowsHorizontalAlignment, vertical: WindowsVerticalAlignment,
        color: WindowsDrawColor, role: WindowsFontRole = .systemCompact,
        wraps: Bool = false, minimumSize: Double = 0, backing: WindowsDrawColor? = nil
    ) {
        guard size > 0, box.width > 0, box.height > 0, !string.isEmpty else { return }
        commands.append(.text(WindowsDrawText(
            string: string, fontRole: role, sizePixels: size, weight: weight, box: box,
            horizontalAlignment: horizontal, verticalAlignment: vertical, color: color,
            wraps: wraps, minimumSizePixels: minimumSize, backingColor: backing)))
    }
}
