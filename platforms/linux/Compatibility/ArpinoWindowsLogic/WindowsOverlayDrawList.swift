import Foundation
import MerisiCore

// Turns one Core `OverlayFrame` into plain drawing commands for the Windows
// overlay window. The native side replays the list with Direct2D and knows
// nothing about grids. Mac counterpart: `OverlayLayerRenderer` and
// `SharedGridLayerRenderer`; the order, geometry, colours, widths and sizes
// follow them.
//
// Not yet on Windows: rainbow edge glow (the theme's `edgeGlow`)
// Not yet on Windows: opening and closing animations, selection transition and pulse
// Not yet on Windows: selected-cell glow shadow, panel shadow, text shadow, cursor shadow
// Not yet on Windows: zoom lens
// Not yet on Windows: Practice stage
// Not yet on Windows: Dialog frames (frames with `modal` draw nothing)
// Not yet on Windows: native material (blur) backdrop; the theme's opaque fallback colour is used
// Not yet on Windows: dashed halo and "Suggested" label for visual suggestions
// Not yet on Windows: pending-drag origin marker and the review-drag badge
// Not yet on Windows: window grids whose window spans several displays (partial window viewport)
// Not yet on Windows: round line caps on dashed lines
// Not yet on Windows: master opacity as one group; it is multiplied into each colour instead

/// A straight (not premultiplied) RGBA colour, components 0...1.
public struct WindowsDrawColor: Sendable, Equatable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Reads "#RRGGBB" or "#RRGGBBAA", the forms the theme compiler accepts.
    public init?(hex: String) {
        let digits = Array(hex.utf8)
        guard digits.count == 7 || digits.count == 9, digits.first == UInt8(ascii: "#") else {
            return nil
        }
        var bytes: [Double] = []
        var index = 1
        while index + 1 < digits.count {
            guard let high = Self.nibble(digits[index]), let low = Self.nibble(digits[index + 1]) else {
                return nil
            }
            bytes.append(Double(high * 16 + low) / 255)
            index += 2
        }
        self.init(red: bytes[0], green: bytes[1], blue: bytes[2], alpha: bytes.count == 4 ? bytes[3] : 1)
    }

    private static func nibble(_ byte: UInt8) -> Int? {
        switch byte {
        case 48...57: return Int(byte) - 48
        case 65...70: return Int(byte) - 55
        case 97...102: return Int(byte) - 87
        default: return nil
        }
    }

    func multiplyingAlpha(by factor: Double) -> WindowsDrawColor {
        WindowsDrawColor(red: red, green: green, blue: blue, alpha: alpha * factor)
    }
}

public struct WindowsDrawPoint: Sendable, Equatable, Codable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A rectangle in physical pixels, origin at the overlay window's top-left.
public struct WindowsDrawRect: Sendable, Equatable, Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

/// The theme's typography roles, mapped to what the native side can pick.
public enum WindowsFontRole: String, Sendable, Equatable, Codable {
    /// `VisualTypographyRole.systemCompact`: Segoe UI Variable Text, else Segoe UI.
    case systemCompact
    /// Cursor and reticle symbols: Cascadia Mono, else Consolas.
    case monospaced
}

public enum WindowsHorizontalAlignment: String, Sendable, Equatable, Codable {
    case leading, center, trailing
}

public enum WindowsVerticalAlignment: String, Sendable, Equatable, Codable {
    case top, center, bottom
}

public struct WindowsDrawText: Sendable, Equatable, Codable {
    public var string: String
    public var fontRole: WindowsFontRole
    /// Font size in physical pixels.
    public var sizePixels: Double
    /// 100...900.
    public var weight: Int
    public var box: WindowsDrawRect
    public var horizontalAlignment: WindowsHorizontalAlignment
    public var verticalAlignment: WindowsVerticalAlignment
    public var color: WindowsDrawColor
    /// True for the status line: the native side may wrap inside `box` and
    /// shrink the font down to `minimumSizePixels` to fit, as the Mac does.
    public var wraps: Bool
    public var minimumSizePixels: Double
    /// Fit the backing to the actual ink after the surface has wrapped
    /// and sized the status text. Only requested by supporting surfaces.
    public var backingColor: WindowsDrawColor?

    public init(
        string: String, fontRole: WindowsFontRole, sizePixels: Double, weight: Int,
        box: WindowsDrawRect, horizontalAlignment: WindowsHorizontalAlignment,
        verticalAlignment: WindowsVerticalAlignment, color: WindowsDrawColor,
        wraps: Bool = false, minimumSizePixels: Double = 0, backingColor: WindowsDrawColor? = nil
    ) {
        self.string = string
        self.fontRole = fontRole
        self.sizePixels = sizePixels
        self.weight = weight
        self.box = box
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
        self.color = color
        self.wraps = wraps
        self.minimumSizePixels = minimumSizePixels
        self.backingColor = backingColor
    }
}

/// The fill and outline immediately following this hint remain authoritative
/// when a surface skips motion. The glow is clipped to the overlay viewport.
public struct WindowsSelectionFeedback: Sendable, Equatable, Codable {
    public let rect, clip: WindowsDrawRect
    public let radius, blur: Double
    public let color: WindowsDrawColor
    public let restingOpacity, peakOpacity: Double
    public let transitionMilliseconds, pulseMilliseconds: UInt64

    package init(rect: WindowsDrawRect, clip: WindowsDrawRect, radius: Double, blur: Double,
                 color: WindowsDrawColor, restingOpacity: Double, peakOpacity: Double,
                 transitionMilliseconds: UInt64, pulseMilliseconds: UInt64) {
        self.rect = rect
        self.clip = clip
        self.radius = radius
        self.blur = blur
        self.color = color
        self.restingOpacity = restingOpacity
        self.peakOpacity = peakOpacity
        self.transitionMilliseconds = transitionMilliseconds
        self.pulseMilliseconds = pulseMilliseconds
    }
}

/// The Current entrance moves only the grid paths and label groups. Indices
/// refer to the finished draw list. Targeting never reads a projected point.
public struct WindowsGridExpansion: Sendable, Equatable, Codable {
    public let lines: Range<Int>
    public let labels: Range<Int>
    public let depthFraction, perspectiveFraction, peakGlowOpacity: Double

    package init(lines: Range<Int>, labels: Range<Int>, depthFraction: Double,
                 perspectiveFraction: Double, peakGlowOpacity: Double) {
        self.lines = lines
        self.labels = labels
        self.depthFraction = depthFraction
        self.perspectiveFraction = perspectiveFraction
        self.peakGlowOpacity = peakGlowOpacity
    }
}

public enum WindowsDrawCommand: Sendable, Equatable, Codable {
    /// A trailing presentation hint. Geometry and the drawing above it are
    /// already final. A surface can discard this hint at any time.
    case gridOpening(field: WindowsDrawRect, columns: Int, rows: Int,
                     style: GridOpeningStyle, milliseconds: UInt64, startScale: Double,
                     expansion: WindowsGridExpansion?)
    case selectionFeedback(WindowsSelectionFeedback)
    /// Open link at the starting point of a pending Free Mode drag.
    case pendingDragOrigin(rect: WindowsDrawRect, width: Double, color: WindowsDrawColor)
    case fillRect(rect: WindowsDrawRect, color: WindowsDrawColor)
    /// The static perimeter band. Only surfaces that opt in receive this command.
    case edgeGlow(rect: WindowsDrawRect, radius: Double, depth: Double,
                  opacity: Double, colors: [WindowsDrawColor])
    /// `dashPattern` is on/off lengths in pixels; empty means solid.
    case strokeLine(from: WindowsDrawPoint, to: WindowsDrawPoint, width: Double,
                    color: WindowsDrawColor, dashPattern: [Double])
    case fillRoundedRect(rect: WindowsDrawRect, radius: Double, color: WindowsDrawColor)
    /// The stroke lies fully inside `rect`; a circle is a radius of half the side.
    case strokeRoundedRect(rect: WindowsDrawRect, radius: Double, width: Double, color: WindowsDrawColor)
    case text(WindowsDrawText)
}

public enum WindowsOverlayDrawList {
    /// - Parameters:
    ///   - monitorPixelSize: the overlay window, which covers one monitor.
    ///   - scale: dpi / 96; converts Core's logical units to pixels.
    /// - Returns: commands in back-to-front order. Empty for frames this
    ///   build does not draw (see the list at the top of this file).
    public static func commands(
        for frame: OverlayFrame,
        monitorPixelSize: (width: Int32, height: Int32),
        scale: Double,
        supportsGridEffects: Bool = false
    ) -> [WindowsDrawCommand] {
        guard monitorPixelSize.width > 0, monitorPixelSize.height > 0,
              scale.isFinite, scale > 0,
              frame.modal == nil,
              frame.windowViewport == .full
        else { return [] }
        var builder = WindowsOverlayDrawBuilder(frame: frame, monitor: monitorPixelSize, scale: scale)
        builder.build(supportsGridEffects: supportsGridEffects)
        return builder.commands
    }
}
