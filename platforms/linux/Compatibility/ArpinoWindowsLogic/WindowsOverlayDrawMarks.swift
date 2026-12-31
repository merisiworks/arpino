import Foundation
import MerisiCore

// Cursor, reticle, badges and status text: the parts of the Mac renderer that
// sit on top of the grid.
extension WindowsOverlayDrawBuilder {
    // MARK: Reticle and cursor

    mutating func appendReticle(at normalized: NormalizedGridPoint) {
        let center = point(normalized)
        let size = (theme.reticleSize * scale).rounded()
        let width = strokeWidth(theme.reticleStrokeWidth)
        let semantic = frame.reticleSemantic
        let override = semantic.flatMap { semanticColor($0) }
        let color = override ?? themeColor(theme.reticleColor)
        let left = (center.x - size / 2).rounded(), top = (center.y - size / 2).rounded()
        let bounds = WindowsDrawRect(x: left, y: top, width: size, height: size)
        // The Mac strokes a circle inset by one stroke width on its centre
        // line, so the outer edge sits half a stroke inside the bounds.
        let ring = WindowsDrawRect(x: left + width / 2, y: top + width / 2,
                                   width: size - width, height: size - width)
        stroke(ring, radius: ring.width / 2, width: width, color: color)
        let cx = crisp(left + size / 2, width: width), cy = crisp(top + size / 2, width: width)
        line(WindowsDrawPoint(x: bounds.x, y: cy), WindowsDrawPoint(x: bounds.maxX, y: cy), width: width, color: color)
        line(WindowsDrawPoint(x: cx, y: bounds.y), WindowsDrawPoint(x: cx, y: bounds.maxY), width: width, color: color)
        if frame.nudge != nil { appendNudgeCrosshair(center: center, override: override) }
        if let symbol = semantic?.symbol, let override {
            let box = WindowsDrawRect(x: bounds.x, y: bounds.y - size * 0.035, width: size, height: size)
            appendText(symbol, size: size * 0.6, weight: 700, box: box, horizontal: .center,
                       vertical: .center, color: override, role: .monospaced)
        }
    }

    private mutating func appendNudgeCrosshair(center: WindowsDrawPoint, override: WindowsDrawColor?) {
        let radius = (max(theme.reticleSize, 16) * scale).rounded()
        let gap = max(theme.reticleStrokeWidth * 2, 3) * scale
        let width = strokeWidth(max(theme.lineWidth, 1))
        let color = override ?? themeColor(theme.primaryStroke)
        let cx = crisp(center.x, width: width), cy = crisp(center.y, width: width)
        line(WindowsDrawPoint(x: cx - radius, y: cy), WindowsDrawPoint(x: cx - gap, y: cy), width: width, color: color)
        line(WindowsDrawPoint(x: cx + gap, y: cy), WindowsDrawPoint(x: cx + radius, y: cy), width: width, color: color)
        line(WindowsDrawPoint(x: cx, y: cy - radius), WindowsDrawPoint(x: cx, y: cy - gap), width: width, color: color)
        line(WindowsDrawPoint(x: cx, y: cy + gap), WindowsDrawPoint(x: cx, y: cy + radius), width: width, color: color)
    }

    private func semanticColor(_ semantic: ReticleSemantic) -> WindowsDrawColor? {
        switch semantic.colorRole {
        case .default: return nil
        case .alternate: return themeColor(theme.cursorAlternateColor)
        case .move: return themeColor(theme.cursorMoveColor)
        case .drag: return themeColor(theme.cursorDragColor)
        }
    }

    mutating func appendVirtualCursor(_ cursor: FreeModeVirtualCursor) {
        let center = point(cursor.origin)
        let size = (theme.reticleSize * scale).rounded()
        let width = strokeWidth(theme.reticleStrokeWidth)
        let bounds = WindowsDrawRect(x: (center.x - size / 2).rounded(), y: (center.y - size / 2).rounded(),
                                     width: size, height: size)
        let strokeHex: String = switch cursor.intent {
        case .neutral: theme.reticleColor
        case .movement: theme.cursorMoveColor
        case .pendingDrag: theme.cursorDragColor
        case .button: theme.cursorAlternateColor
        }
        fill(bounds, radius: size / 2, color: themeColor(theme.labelBacking))
        stroke(bounds, radius: size / 2, width: width, color: themeColor(strokeHex))
        let box = WindowsDrawRect(x: bounds.x, y: bounds.y - size * 0.035, width: size, height: size)
        appendText(cursor.intent.symbol, size: size * 0.55, weight: 700, box: box, horizontal: .center,
                   vertical: .center, color: themeColor(theme.primaryText), role: .monospaced)
    }

    func pendingBadgeText(_ intent: FreeModePreviewIntent) -> String? {
        switch intent {
        case .pendingButton, .pendingButtonAndScroll: "PENDING"
        case .pendingDrag, .pendingDragAndScroll: "PENDING DRAG"
        case .neutral, .movement, .scroll, .movementAndScroll: nil
        }
    }

    // MARK: Badges

    /// A longer pending gesture needs extra room at the same text size.
    mutating func appendBadge(text: String, origin: WindowsDrawPoint, foreground: String, background: String,
                              width: Double = 64) {
        drawBadge(text: text, origin: origin, size: (width, 26), radius: 7, fontSize: 13,
                  textInset: (4, 4), foreground: foreground, background: background)
    }

    mutating func appendQuickHint(_ hint: OverlayQuickHint) {
        let small = hint.density == .compact
        let center = WindowsDrawPoint(x: content.x + hint.position.x * content.width,
                                      y: content.y + hint.position.y * content.height)
        let width = hint.density.width * scale, height = hint.density.height * scale
        let box = snapped(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        let radius = (small ? 4.0 : 7.0) * scale
        fill(box, radius: radius, color: quickBacking(hint.selected ? theme.selectedFill : theme.labelBacking))
        var outline = quickInk
        outline.alpha = (hint.selected || theme.isHighContrast ? 0.9 : 0.5) * quickOpacity
        stroke(box, radius: radius, width: strokeWidth(hint.selected ? 2 : 1), color: outline)
        appendText(hint.text, size: (small ? 11.0 : 13.0) * scale, weight: 700, box: box,
                   horizontal: .center, vertical: .center, color: quickInk)
    }

    /// Quick labels sit directly over app text without a dimmed window.
    /// Keep them legible at the default 50% grid opacity. The window
    /// outside the small badges and status remains completely transparent.
    private var quickOpacity: Double { max(0.9, theme.masterOpacity) }

    private var quickInk: WindowsDrawColor {
        WindowsDrawColor(hex: theme.primaryText)?.multiplyingAlpha(by: quickOpacity)
            ?? themeColor(theme.primaryText)
    }

    /// As on the Mac, composite the badge over the solid theme colour.
    private func quickBacking(_ fill: String) -> WindowsDrawColor {
        guard let base = WindowsDrawColor(hex: theme.solidBackdrop), let ink = WindowsDrawColor(hex: fill)
        else { return themeColor(theme.solidBackdrop) }
        func blend(_ x: Double, _ y: Double) -> Double { x + (y - x) * ink.alpha }
        return WindowsDrawColor(red: blend(base.red, ink.red), green: blend(base.green, ink.green),
                                blue: blend(base.blue, ink.blue), alpha: quickOpacity)
    }

    private func quickShelf(_ shelf: QuickModeStatusShelf) -> WindowsDrawRect? {
        let display = shelf.display
        guard display.isFiniteAndPositive, shelf.scope.isFiniteAndPositive, shelf.frame.isFiniteAndPositive
        else { return nil }
        let sx = monitor.width / display.width, sy = monitor.height / display.height
        func local(_ rect: DesktopRect) -> WindowsDrawRect {
            snapped(x: (rect.x - display.x) * sx, y: (rect.y - display.y) * sy,
                    width: rect.width * sx, height: rect.height * sy)
        }
        let rect = local(shelf.frame)
        let overlap = intersection(rect, content)
        guard local(shelf.scope) == content, contains(monitor, rect), overlap.width == 0 || overlap.height == 0
        else { return nil }
        return rect
    }

    mutating func appendQuickStatus(_ quick: OverlayQuickModeAnnotation) -> Bool {
        let text = quick.statusText(showingHints: theme.showsOnScreenHints)
        guard !text.isEmpty else { return true }
        let size = theme.fontSize * scale
        let paddingX = (QuickModeStatusShelf.horizontalPadding * scale).rounded()
        let paddingY = (QuickModeStatusShelf.verticalPadding * scale).rounded()
        let rect: WindowsDrawRect
        if let shelf = quick.statusShelf {
            guard let adjacent = quickShelf(shelf) else { return false }
            rect = adjacent
        } else {
            // Same bottom-right anchor and column limit as Core's label
            // packing. Shrink the background for short, single-line cues.
            let limit = min(650, max(200, field.width / scale - 110)) * scale
            let available = min(limit, monitor.width - 2 * paddingX)
            let natural = Double(text.count) * size * 0.65 + 6 * scale
            let width = min(available, natural) + 2 * paddingX
            let lines = natural > available || text.contains("\n") ? 2.0 : 1.0
            let height = (lines * (theme.fontSize * 1.2).rounded(.up) + 4) * scale + 2 * paddingY
            let x = max(0, field.maxX - 20 * scale + paddingX - width)
            let y = max(0, min(monitor.height - height, field.maxY - 14 * scale + paddingY - height))
            rect = snapped(x: x, y: y, width: width, height: height)
        }
        let box = WindowsDrawRect(x: rect.x + paddingX, y: rect.y + paddingY,
                                  width: rect.width - 2 * paddingX, height: rect.height - 2 * paddingY)
        guard box.width > 0, box.height > 0, contains(monitor, rect) else { return false }
        fill(rect, radius: 6 * scale, color: quickBacking(theme.labelBacking))
        appendText(text, size: size, weight: 600, box: box, horizontal: .center, vertical: .center,
                   color: quickInk, wraps: true, minimumSize: 11 * scale)
        return true
    }

    /// Sizes are logical points. The badge is kept inside the monitor: the Mac
    /// view clips it, but a text command cannot be clipped.
    private mutating func drawBadge(
        text: String, origin: WindowsDrawPoint, size: (Double, Double), radius: Double, fontSize: Double,
        textInset: (Double, Double), foreground: String, background: String
    ) {
        let width = (size.0 * scale).rounded(), height = (size.1 * scale).rounded()
        let x = min(max(origin.x.rounded(), 0), max(0, monitor.width - width))
        let y = min(max(origin.y.rounded(), 0), max(0, monitor.height - height))
        let rect = WindowsDrawRect(x: x, y: y, width: width, height: height)
        fill(rect, radius: radius * scale, color: themeColor(background))
        let inset = WindowsDrawRect(
            x: x + textInset.0 * scale, y: y + textInset.1 * scale,
            width: width - 2 * textInset.0 * scale, height: height - 2 * textInset.1 * scale)
        appendText(text, size: fontSize * scale, weight: 700, box: inset, horizontal: .center,
                   vertical: .center, color: themeColor(foreground))
    }

    // MARK: Status

    /// The status row. `compactRuntimeStatus` of the Mac renderer.
    func compactRuntimeStatus() -> String {
        guard frame.presentationState == .freeMode else {
            return frame.scope == .activeWindow ? "Window · " + frame.visibleStatusText : frame.visibleStatusText
        }
        if let fragments = frame.dedicatedDragStatusFragments {
            let essential = fragments.statusText(showingHints: false)
            if !essential.isEmpty { return essential }
        }
        let clicksOff = frame.statusText.contains("Clicks off")
        guard theme.showsOnScreenHints, let keys = frame.freeMode?.movementKeysLabel else {
            return clicksOff ? "FREE · Clicks off" : "FREE"
        }
        return "FREE · \(keys) · Esc exits" + (clicksOff ? " · Clicks off · Esc, then turn on in the menu" : "")
    }

    /// Right-aligned, in the theme's secondary text colour. The Mac fits long
    /// text by wrapping to two lines and shrinking to 11 points; the box here
    /// is two lines tall so the native side can do the same. With
    /// `anchoredToBottom` the box ends 14 points above the field's bottom, so
    /// one line sits exactly where the Mac puts it and a second line grows up.
    mutating func appendStatus(text: String, anchoredToBottom: Bool, pendingRight: Double?, avoidSelection: Bool) {
        let window = frame.scope == .activeWindow && anchoredToBottom
        if window, appendWindowStatus(text) { return }
        let preferred = min(650, max(200, field.width / scale - 110)) * scale
        let margin = (window ? min(20 * scale, field.width / 12) : 20 * scale)
        let size = theme.fontSize * scale
        let twoLines = (2 * (theme.fontSize * 1.2).rounded(.up) + 4) * scale
        let height = min(twoLines, statusGap ?? twoLines)
        let available = field.width - 2 * margin
        let width: Double
        if statusGap != nil {
            // Prefer a single line when the display has room. On a small
            // screen use the full width before the renderer shrinks it.
            let estimate = Double(text.count + 2) * size * 0.65
            width = height < twoLines ? available : min(available, max(preferred, estimate))
        } else {
            width = window ? min(preferred, available) : preferred
        }
        let x = (field.maxX - width - margin).rounded()
        let y: Double
        let betweenRows = statusGap != nil ||
            (window && frame.presentationState == .fullGrid && frame.labelRows > 1 && frame.labelRegion == .full)
        if betweenRows {
            y = max(field.y, field.maxY - field.height / Double(frame.labelRows) - height / 2)
        } else if anchoredToBottom {
            var bottom = field.maxY - 14 * scale
            if avoidSelection, frame.labelRegion != .full, !frame.cells.isEmpty {
                let labels = project(frame.labelRegion)
                if labels.maxX > x && labels.maxY > bottom - height { bottom = labels.y - 8 * scale }
            }
            y = max(field.y + 8 * scale, bottom - height)
        } else if let pendingRight, x < pendingRight + 8 * scale {
            y = field.y + 46 * scale
        } else {
            y = field.y + 14 * scale
        }
        let box = WindowsDrawRect(x: x, y: y.rounded(), width: width.rounded(), height: height.rounded(.down))
        appendText(text, size: size, weight: 600, box: box, horizontal: .trailing,
                   vertical: betweenRows ? .center : anchoredToBottom ? .bottom : .top,
                   color: themeColor(theme.secondaryText),
                   wraps: true, minimumSize: 11 * scale, backing: statusGap == nil ? nil : themeColor(theme.labelBacking))
    }

    /// Match the Mac's WindowStatusHUDPlacement. The status may use the
    /// rest of the monitor, while every grid cell stays in the same place.
    private mutating func appendWindowStatus(_ text: String) -> Bool {
        guard !text.isEmpty, contains(monitor, content) else { return false }
        let gap = (8 * scale).rounded(), paddingY = (6 * scale).rounded()
        let usable = monitor.width - 2 * gap
        let size = theme.fontSize * scale
        // The portable draw list has no native font metrics. Reserve a
        // generous line and let the native renderer fit longer messages.
        let natural = (Double(text.count) * size * 0.65 + 6 * scale).rounded(.up)
        let limit = min(650 * scale, max(200 * scale, usable - 110 * scale)).rounded()
        let width = min(natural, limit) + 2 * gap
        let lines = natural > limit || text.contains("\n") ? 2.0 : 1.0
        let height = (lines * (theme.fontSize * 1.2).rounded(.up) * scale + 4 * scale).rounded() + 2 * paddingY
        guard usable >= width else { return false }
        let x = min(max(content.maxX - width, gap), monitor.maxX - gap - width)
        for y in [content.y - gap - height, content.maxY + gap] {
            guard y >= gap, y + height <= monitor.maxY - gap else { continue }
            let rect = WindowsDrawRect(x: x, y: y, width: width, height: height)
            let box = WindowsDrawRect(x: x + gap, y: y + paddingY,
                                      width: width - 2 * gap, height: height - 2 * paddingY)
            fill(rect, radius: gap, color: themeColor(theme.solidBackdrop))
            fill(rect, radius: gap, color: themeColor(theme.labelBacking))
            appendText(text, size: size, weight: 600, box: box, horizontal: .center, vertical: .center,
                       color: themeColor(theme.primaryText), wraps: true, minimumSize: 11 * scale)
            return true
        }
        return false
    }
}
