import AppKit
import ArpinoCore

/// What the icon in the menu bar shows and says. The overlay says "Clicks off" too, but only while a mode is open.
struct MenuBarIconState: Equatable {
    enum Picture: Equatable {
        /// Arpino listens, and Pointer Actions is on.
        case solidDots
        case dimmedDots
        /// Dimmed dots and a badge.
        case permissionNeeded
    }

    let picture: Picture
    let toolTip: String
    /// What VoiceOver says after the name of the icon.
    let value: String

    private init(_ picture: Picture, _ words: String, value: String) {
        self.picture = picture
        self.toolTip = "Arpino by Merisi · " + words
        self.value = value
    }

    init(_ content: MenuContent) {
        let listening = content.listening
        if listening.isListening {
            self = content.pointerActionsAreOn
                ? Self(.solidDots, "Pointer Actions on", value: "Clicks on")
                : Self(.dimmedDots, "Clicks off. Turn on Pointer Actions in the menu", value: "Clicks off")
        } else if content.permission != .granted, listening.runtime.phase != .quitting {
            self.init(.permissionNeeded, "Permission needed. Choose Check Permissions… in the menu",
                      value: "Permission needed")
        } else {
            let words = switch listening.pauseItem {
            case .resume: "Not listening. Choose Resume Arpino in the menu"
            case .pause: "Not listening yet"
            case .releaseAndPause: "Not listening. A mouse button may still be held"
            case .unavailable: "Not listening"
            }
            self.init(.dimmedDots, words, value: "Not listening")
        }
    }
}

/// Where the seven dots are in the mark, from its artwork (`tutorial/assets/merisi-mark-white.svg`), in the units of
/// the artwork with the origin at the bottom left. The icon is the same drawing at 14 × 20 points.
public enum ArpinoMarkDots {
    public static let artworkSize = CGSize(width: 1406.31, height: 1998.98)
    public static let radius: CGFloat = 127.484
    public static let centers: [CGPoint] = [
        CGPoint(x: 648.6676, y: 1871.4993),
        CGPoint(x: 127.4838, y: 1755.264),
        CGPoint(x: 449.9429, y: 1530.2926),
        CGPoint(x: 956.1286, y: 1564.0383),
        CGPoint(x: 134.9829, y: 1215.3327),
        CGPoint(x: 479.939, y: 1016.6078),
        CGPoint(x: 168.7286, y: 787.887),
    ]

    /// The area of each dot at `size`, a little wider than the dot so that its soft edge is included. The areas stay
    /// clear of the rest of the mark.
    public static func dotRects(in size: CGSize, margin: CGFloat = 1.2) -> [CGRect] {
        let sx = size.width / artworkSize.width
        let sy = size.height / artworkSize.height
        let r = radius * margin
        return centers.map {
            CGRect(x: ($0.x - r) * sx, y: ($0.y - r) * sy, width: 2 * r * sx, height: 2 * r * sy)
        }
    }
}

/// Draws Arpino's icon in the menu bar: the mark with solid dots, with dimmed dots, or with a badge while a permission
/// is missing. All three are template images, so they follow light, dark and tinted menu bars.
@MainActor
public final class MenuBarIcon {
    static let dimmedDotsOpacity = 0.35

    private let button: NSButton
    private let pictures: [MenuBarIconState.Picture: NSImage]

    /// `mark` is nil only in a build without the app's pictures. A character stands in for the icon then.
    public init(button: NSButton, mark: NSImage?) {
        self.button = button
        if let mark {
            mark.isTemplate = true
            mark.size = NSSize(width: 14, height: 20)
            let dimmed = Self.dimmingDots(of: mark)
            pictures = [.solidDots: mark, .dimmedDots: dimmed, .permissionNeeded: Self.addingBadge(to: dimmed)]
        } else {
            pictures = [:]
        }
        button.setAccessibilityLabel("Arpino")
    }

    public func show(_ content: MenuContent) {
        let state = MenuBarIconState(content)
        button.toolTip = state.toolTip
        button.setAccessibilityValue(state.value)
        if let picture = pictures[state.picture] {
            button.image = picture
        } else {
            button.title = state.picture == .permissionNeeded ? "⌖ !" : "⌖"
        }
    }

    /// The same mark with only its dots drawn at a lower opacity.
    static func dimmingDots(of mark: NSImage) -> NSImage {
        let size = mark.size
        let picture = NSImage(size: size, flipped: false) { rect in
            mark.draw(in: rect)
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            context.saveGState()
            ArpinoMarkDots.dotRects(in: size).forEach { context.addEllipse(in: $0) }
            context.clip()
            context.clear(rect)
            mark.draw(in: rect, from: .zero, operation: .sourceOver, fraction: dimmedDotsOpacity)
            context.restoreGState()
            return true
        }
        picture.isTemplate = true
        return picture
    }

    static func addingBadge(to mark: NSImage) -> NSImage {
        guard let badge = NSImage(systemSymbolName: "exclamationmark.circle.fill",
                                  accessibilityDescription: nil) else { return mark }
        let size = NSSize(width: mark.size.width + 12, height: mark.size.height)
        let picture = NSImage(size: size, flipped: false) { _ in
            mark.draw(in: NSRect(origin: .zero, size: mark.size))
            badge.draw(in: NSRect(x: mark.size.width + 2, y: (size.height - 10) / 2, width: 10, height: 10))
            return true
        }
        picture.isTemplate = true
        return picture
    }
}
