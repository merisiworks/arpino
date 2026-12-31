import struct ArpinoCore.OverlayFrame
import ArpinoLinuxLogic
import ArpinoWindowsLogic
import CArpinoLinux
import Foundation
import Glibc
import MerisiCore

/// The connection to the compositor: which outputs exist, and the overlay on
/// them. Everything except `layout` belongs to the UI thread.
public final class LinuxCompositor: @unchecked Sendable {
    private let display: OpaquePointer
    private let lock = NSLock()
    private var currentLayout: LinuxDisplayLayout?
    private var legends = LinuxKeyboardLegends()
    public var onLayoutChange: () -> Void = {}
    public var onKeymapChange: () -> Void = {}

    public init() throws {
        var opened: OpaquePointer?
        try withReason {
            opened = arpino_display_open($0, $1)
            return opened == nil ? -1 : 0
        }
        display = opened!
        currentLayout = readLayout()
        arpino_render_warm_up()
    }

    deinit { arpino_display_close(display) }

    /// The outputs as last reported. Any thread.
    public var layout: LinuxDisplayLayout? { lock.withLock { currentLayout } }

    /// Translate the US physical key names the input thread uses to the
    /// current keycaps. No typed input or modifier state is sampled.
    public func legend(group: UInt32) -> KeyLegend {
        legends.legend(group: group, count: arpino_display_keymap_groups(display),
                       install: LinuxKeyboardLegends.installCore) { [display] index, code, shifted in
            arpino_display_key_symbol(display, index, code, shifted ? 1 : 0)
        }
    }

    private func readLayout() -> LinuxDisplayLayout? {
        var outputs = [ArpinoOutput](repeating: ArpinoOutput(), count: 16)
        let count = Int(arpino_display_outputs(display, &outputs, 16))
        guard count >= 0 else { return nil }
        return LinuxDisplayLayout(outputs: outputs.prefix(count).map {
            LinuxOutput(
                name: text($0.name), modeWidth: $0.modeWidth, modeHeight: $0.modeHeight,
                transform: $0.transform, logicalX: $0.logicalX, logicalY: $0.logicalY,
                logicalWidth: $0.logicalWidth, logicalHeight: $0.logicalHeight)
        })
    }

    /// For the UI loop. `onLost` runs when the compositor is gone.
    public func source(onLost: @escaping () -> Void) -> LinuxUIThread.Source {
        LinuxUIThread.Source(
            wait: { [self] in
                ([(arpino_display_fd(display), Int16(POLLIN))], arpino_display_animation_deadline(display))
            },
            process: { [self] in
                guard arpino_display_dispatch(display) >= 0 else { return false }
                if arpino_display_take_keymap_change(display) != 0 { onKeymapChange() }
                if arpino_display_take_change(display) != 0 {
                    let fresh = readLayout()
                    let isNew = lock.withLock { () -> Bool in
                        defer { currentLayout = fresh }
                        return currentLayout != fresh
                    }
                    if isNew { onLayoutChange() }
                }
                return true
            },
            onBroken: onLost)
    }

    // MARK: Overlay

    public struct Facts {
        public var bufferWidth = 0, bufferHeight = 0, surfaceWidth = 0, surfaceHeight = 0
        public var preferredScale = 0.0, drawMilliseconds = 0.0, commitMilliseconds = 0.0
        public var animationFrames = 0, isOpening = false, isSelecting = false
        public var canBlur = false, requestedBlur = false
    }

    public var facts: Facts {
        var f = ArpinoOverlayFacts()
        arpino_overlay_facts(display, &f)
        return Facts(
            bufferWidth: Int(f.bufferWidth), bufferHeight: Int(f.bufferHeight),
            surfaceWidth: Int(f.surfaceWidth), surfaceHeight: Int(f.surfaceHeight),
            preferredScale: Double(f.preferredScale120) / 120,
            drawMilliseconds: f.drawMilliseconds, commitMilliseconds: f.commitMilliseconds,
            animationFrames: Int(f.animationFrames), isOpening: f.isOpening != 0, isSelecting: f.isSelecting != 0,
            canBlur: f.canBlur != 0, requestedBlur: f.requestedBlur != 0)
    }

    public var overlayCount: Int { Int(arpino_overlay_count(display)) }

    public func show(_ frame: ArpinoCore.OverlayFrame, on monitor: WindowsMonitorRecord,
                     commands: [WindowsDrawCommand]) -> Bool {
        var blur = ArpinoBlurRegion()
        if frame.theme.isTranslucent, let visible = frame.visiblePart, !frame.showsFaintSubgrid {
            let target = frame.geometry.targetFrame, screen = frame.geometry.display.frame
            blur.x = Int32(clamping: Int((target.x - screen.x + visible.x * target.width).rounded()))
            blur.y = Int32(clamping: Int((target.y - screen.y + visible.y * target.height).rounded()))
            blur.width = Int32(clamping: Int((visible.width * target.width).rounded()))
            blur.height = Int32(clamping: Int((visible.height * target.height).rounded()))
        }
        return show(on: monitor.deviceName, commands: commands, animate: true, blur: blur)
    }

    public func show(on output: String, commands: [WindowsDrawCommand], animate: Bool = false,
                     blur: ArpinoBlurRegion = ArpinoBlurRegion()) -> Bool {
        guard let entry = layout?.entries.first(where: { $0.output.name == output }) else { return false }
        return present(commands, entry: entry, animate: animate, blur: blur)
    }

    package func showLoupe(_ frame: OverlayFrame, output: String, plan: LinuxLoupePlan,
                           pixels: UnsafePointer<UInt8>?) -> Bool {
        guard let entry = layout?.entries.first(where: { $0.output.name == output }) else { return false }
        return present(LinuxCoreDrawList.commands(for: frame, loupe: plan), entry: entry,
                       animate: false, blur: ArpinoBlurRegion(), loupe: plan, sample: pixels)
    }

    private func present(_ commands: [WindowsDrawCommand], entry: LinuxDisplayLayout.Entry, animate: Bool,
                         blur: ArpinoBlurRegion, loupe: LinuxLoupePlan? = nil,
                         sample: UnsafePointer<UInt8>? = nil) -> Bool {
        let output = entry.output.name
        return withCCommands(commands, animate: animate, loupe: loupe, sample: sample) { list in
            if animate, case .gridOpening(let field, let columns, let rows, let style, let duration,
                                                  let startScale, let projection) = commands.last {
                var expansion = ArpinoGridExpansion()
                if let projection, projection.lines.upperBound == projection.labels.lowerBound {
                    expansion = ArpinoGridExpansion(
                        depthFraction: projection.depthFraction, perspectiveFraction: projection.perspectiveFraction,
                        peakGlowOpacity: projection.peakGlowOpacity,
                        firstLine: Int32(clamping: projection.lines.lowerBound),
                        firstLabel: Int32(clamping: projection.labels.lowerBound),
                        end: Int32(clamping: projection.labels.upperBound))
                }
                var opening = ArpinoGridOpening(
                    x: field.x, y: field.y, width: field.width, height: field.height, startScale: startScale,
                    columns: Int32(clamping: columns), rows: Int32(clamping: rows),
                    milliseconds: Int32(clamping: duration), buckets: style == .renderBuckets2D ? 1 : 0,
                    expansion: expansion)
                return arpino_overlay_show(display, output, entry.scale, list.baseAddress, Int32(list.count), &opening, blur) == 0
            }
            return arpino_overlay_show(display, output, entry.scale, list.baseAddress, Int32(list.count), nil, blur) == 0
        }
    }

    public func hide(keeping output: String? = nil) -> Bool { arpino_overlay_hide(display, output) == 0 }

    public func surfaces(on uiThread: LinuxUIThread) -> WindowsOverlaySurfaces {
        WindowsOverlaySurfaces(
            onUIThread: { uiThread.post($0) },
            monitors: { [self] in layout?.monitors ?? [] },
            show: { [self] _, monitor, commands in
                show(on: monitor.deviceName, commands: commands, animate: true)
            },
            hideOthers: { [self] keep in
                hide(keeping: layout?.monitors.map(\.deviceName).first {
                    WindowsDisplayMapper.displayID(deviceName: $0) == keep
                })
            },
            hideAll: { [self] in hide() }, supportsGridEffects: true)
    }
}

/// Draws into memory instead of on a screen, for checks and pictures.
public func renderLinuxOverlay(_ commands: [WindowsDrawCommand], width: Int, height: Int, png path: String) -> Bool {
    var pixels = [UInt32](repeating: 0, count: width * height)
    return withCCommands(commands) { list in
        pixels.withUnsafeMutableBytes {
            arpino_render(list.baseAddress, Int32(list.count), Int32(width), Int32(height), $0.baseAddress, Int32(width * 4)) == 0
                && arpino_write_png(path, $0.baseAddress, Int32(width), Int32(height), Int32(width * 4)) == 0
        }
    }
}

private func withCCommands<T>(
    _ commands: [WindowsDrawCommand], animate: Bool = false, loupe: LinuxLoupePlan? = nil,
    sample: UnsafePointer<UInt8>? = nil, _ body: (UnsafeBufferPointer<ArpinoDrawCommand>) -> T
) -> T {
    var strings: [UnsafeMutablePointer<CChar>?] = []
    defer { strings.forEach { free($0) } }
    var list = commands.compactMap { command -> ArpinoDrawCommand? in
        var c = ArpinoDrawCommand()
        func set(_ color: WindowsDrawColor) { (c.r, c.g, c.b, c.a) = (color.red, color.green, color.blue, color.alpha) }
        func set(_ rect: WindowsDrawRect) { (c.x, c.y, c.width, c.height) = (rect.x, rect.y, rect.width, rect.height) }
        switch command {
        case .gridOpening: return nil
        case .selectionFeedback(let feedback):
            c.kind = Int32(ARPINO_DRAW_SELECTION.rawValue)
            set(feedback.rect)
            set(feedback.color)
            c.cornerRadius = feedback.radius
            let clip = feedback.clip
            c.selection = ArpinoSelectionStyle(
                x: clip.x, y: clip.y, width: clip.width, height: clip.height, blur: feedback.blur,
                restingOpacity: feedback.restingOpacity, peakOpacity: feedback.peakOpacity,
                transitionMilliseconds: animate ? Int32(clamping: feedback.transitionMilliseconds) : 0,
                pulseMilliseconds: animate ? Int32(clamping: feedback.pulseMilliseconds) : 0)
        case .fillRect(let rect, let color):
            c.kind = Int32(ARPINO_DRAW_FILL_RECT.rawValue)
            set(rect); set(color)
        case .edgeGlow(let rect, let radius, let depth, let opacity, let colors):
            guard colors.count == 4 else { break }
            c.kind = Int32(ARPINO_DRAW_EDGE_GLOW.rawValue)
            set(rect)
            (c.cornerRadius, c.strokeWidth, c.a) = (radius, depth, opacity)
            func rgb(_ color: WindowsDrawColor) -> UInt32 {
                func byte(_ value: Double) -> UInt32 { UInt32((max(0, min(value, 1)) * 255).rounded()) }
                return byte(color.red) << 16 | byte(color.green) << 8 | byte(color.blue)
            }
            c.glowRGB = (rgb(colors[0]), rgb(colors[1]), rgb(colors[2]), rgb(colors[3]))
        case .pendingDragOrigin(let rect, let width, let color):
            c.kind = Int32(ARPINO_DRAW_DRAG_ORIGIN.rawValue)
            set(rect); set(color)
            c.strokeWidth = width
        case .strokeLine(let from, let to, let width, let color, let dash):
            c.kind = Int32(ARPINO_DRAW_STROKE_LINE.rawValue)
            (c.x, c.y, c.x2, c.y2, c.strokeWidth) = (from.x, from.y, to.x, to.y, width)
            set(color)
            c.dashCount = Int32(min(dash.count, 4))
            withUnsafeMutableBytes(of: &c.dash) { raw in
                for (index, value) in dash.prefix(4).enumerated() { raw.bindMemory(to: Double.self)[index] = value }
            }
        case .fillRoundedRect(let rect, let radius, let color):
            c.kind = Int32(ARPINO_DRAW_FILL_ROUNDED_RECT.rawValue)
            set(rect); set(color)
            c.cornerRadius = radius
        case .strokeRoundedRect(let rect, let radius, let width, let color):
            c.kind = Int32(ARPINO_DRAW_STROKE_ROUNDED_RECT.rawValue)
            set(rect); set(color)
            (c.cornerRadius, c.strokeWidth) = (radius, width)
        case .text(let t):
            c.kind = Int32(ARPINO_DRAW_TEXT.rawValue)
            set(t.box); set(t.color)
            let copy = strdup(t.string)
            strings.append(copy)
            c.text = UnsafePointer(copy)
            c.monospaced = t.fontRole == .monospaced ? 1 : 0
            (c.fontSize, c.fontWeight) = (t.sizePixels, Int32(t.weight))
            c.hAlign = switch t.horizontalAlignment { case .leading: 0; case .center: 1; case .trailing: 2 }
            c.vAlign = switch t.verticalAlignment { case .top: 0; case .center: 1; case .bottom: 2 }
            c.wraps = t.wraps ? 1 : 0
            c.minFontSize = t.minimumSizePixels
            if let color = t.backingColor { c.textBacking = (color.red, color.green, color.blue, color.alpha) }
        }
        return c
    }
    if let loupe {
        // Never feed a previous overlay or background blur back into the
        // next image. The original square stays completely transparent.
        let box = loupe.destination, region = loupe.source
        var picture = ArpinoDrawCommand()
        (picture.x, picture.y, picture.width, picture.height) = (box.x, box.y, box.width, box.height)
        if let sample {
            picture.kind = Int32(ARPINO_DRAW_LOUPE.rawValue)
            picture.sample = sample
            picture.sampleWidth = Int32(region.width)
            picture.sampleHeight = Int32(region.height)
        } else {
            // A visible key map during the first compositor round trip.
            picture.kind = Int32(ARPINO_DRAW_FILL_RECT.rawValue)
            picture.a = 0.78
        }
        list.insert(picture, at: 0)
        var cutout = ArpinoDrawCommand()
        cutout.kind = Int32(ARPINO_DRAW_CUTOUT.rawValue)
        (cutout.x, cutout.y, cutout.width, cutout.height) = (region.x, region.y, region.width, region.height)
        list.append(cutout)
    }
    return list.withUnsafeBufferPointer(body)
}
