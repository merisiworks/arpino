@testable import ArpinoCore
import Testing

/// Where the labels and the status of Quick Mode stand.
@Suite("The layout of Quick Mode")
struct QuickModeLayoutTests {
    private static let display = DesktopRect(x: 0, y: 0, width: 1_440, height: 900)
    /// The status of a chosen control, with all instructions.
    private static let longStatus = "Quick Mode · Typed AS · Space to click · Z to double-click · N to right-click"
        + " · X to middle-click · Return: Click · Escape to close"

    private func geometry(_ window: DesktopRect, on display: DesktopRect = display) throws -> OverlayGeometry {
        try OverlayGeometry(window: 7, frame: window, on: DisplaySnapshot(
            generation: 1, displays: [DisplayDescriptor(id: 1, frame: display)]))
    }

    /// The layout for these controls. Without a display, the window fills its own. Without a corner, the status stands
    /// at its usual place.
    private func layout(
        _ typing: QuickModeTypingState, in window: DesktopRect = quickScope, on display: DesktopRect? = nil,
        corner: OverlayCorner? = nil, texts: [String] = [longStatus]
    ) throws -> QuickModeLayout? {
        let geometry = try geometry(window, on: display ?? window)
        let place = corner.map(OverlayStatusCard.Place.inside)
            ?? OverlayStatusCard.usualPlace(for: geometry, fontSize: 14)
        return QuickModeLayout(of: typing, in: geometry, statusPlace: place, fontSize: 14) { _ in texts }
    }

    private func corner(of place: OverlayStatusCard.Place) -> OverlayCorner? {
        if case .inside(let corner) = place { corner } else { nil }
    }

    // MARK: Beside the window

    @Test("The status stands above the window, or below it if there is no room above", arguments: [
        (67.0, 700.0, OverlayStatusCard.Place.above), (66, 700, .below), (66, 767, .below),
        (66, 768, .inside(.bottomRight)), (0, 900, .inside(.bottomRight)),
    ])
    func besideTheWindow(top: Double, height: Double, place: OverlayStatusCard.Place) throws {
        // Two lines of 14 points need 51 points on their card, and there is a gap of 8 points on both sides.
        for origin in [0.0, -900] {
            let display = DesktopRect(x: origin, y: origin, width: 1_440, height: 900)
            let window = DesktopRect(x: origin + 100, y: origin + top, width: 500, height: height)
            #expect(try OverlayStatusCard.usualPlace(for: geometry(window, on: display), fontSize: 14) == place)
        }
    }

    @Test("On a MacBook, the status stands above the window only if there is room below the camera housing")
    func belowTheCameraHousing() throws {
        let display = DisplayDescriptor(
            id: 1, frame: Self.display, cameraHousing: DesktopRect(x: 628, y: 0, width: 184, height: 32))
        for (top, place) in [(98.0, OverlayStatusCard.Place.below), (99, .above)] {
            let window = try OverlayGeometry(
                window: 7, frame: DesktopRect(x: 100, y: top, width: 500, height: 600),
                on: DisplaySnapshot(generation: 1, displays: [display]))
            #expect(OverlayStatusCard.usualPlace(for: window, fontSize: 14) == place)
        }
    }

    @Test("A window that is too narrow for a card has the status on the side with more room", arguments: [
        (100.0, 239.0, OverlayStatusCard.Place.right), (100, 240, .inside(.bottomRight)), (1_240, 100, .left),
        (670, 100, .right), (671, 100, .left),
    ])
    func besideANarrowWindow(left: Double, width: Double, place: OverlayStatusCard.Place) throws {
        for origin in [0.0, -1_440] {
            let display = DesktopRect(x: origin, y: 0, width: 1_440, height: 900)
            let window = DesktopRect(x: origin + left, y: 20, width: width, height: 860)
            #expect(try OverlayStatusCard.usualPlace(for: geometry(window, on: display), fontSize: 14) == place)
        }
    }

    @Test("Larger text needs more room, but not more than 28 points do")
    func largeText() throws {
        for (fontSize, top) in [(1.0, 60.0), (11, 60), (20, 82), (28, 102), (72, 102)] {
            for (y, place) in [(top, OverlayStatusCard.Place.above), (top - 1, .below)] {
                let window = try geometry(DesktopRect(x: 100, y: y, width: 500, height: 600))
                #expect(OverlayStatusCard.usualPlace(for: window, fontSize: fontSize) == place, "\(fontSize)")
            }
        }
    }

    @Test("A status beside the window leaves every label on the middle of its control, in every corner of the window")
    func labelsKeepTheirPlaces() throws {
        let window = DesktopRect(x: 300, y: 200, width: 256, height: 260)
        let typing = try quickState((0..<24).map { index in
            quickButton(UInt32(index), .init(
                x: window.x + 8 + 64 * Double(index % 4), y: window.y + 12 + 40 * Double(index / 4),
                width: 48, height: 36))
        }, scope: window)
        let layout = try #require(try layout(typing, in: window, on: Self.display))
        #expect(layout.statusPlace == .above && layout.typing == typing && layout.labels.count == 24)
        for (label, hint) in zip(layout.labels, typing.catalog.hints) {
            let place = label.frame(in: window), point = hint.advisoryActionPoint
            #expect(label.text == hint.labelText)
            #expect(abs(place.x + place.width / 2 - point.x) < 0.0001)
            #expect(abs(place.y + place.height / 2 - point.y) < 0.0001)
        }
    }

    // MARK: In a window that fills its display

    @Test("The status stays in its corner if every label finds its place there", arguments: OverlayCorner.allCases)
    func sameCorner(corner: OverlayCorner) throws {
        let typing = try quickState([quickButton(0, .init(x: 480, y: 380, width: 48, height: 36))])
        let layout = try #require(try layout(typing, corner: corner))
        #expect(layout.statusPlace == .inside(corner) && layout.labels.count == 1)
    }

    @Test("The status leaves the buttons of a dialog free, although they are at its usual corner")
    func buttonsOfADialog() throws {
        let window = DesktopRect(x: 200, y: 200, width: 1_000, height: 500)
        let buttons = [DesktopRect(x: 1_000, y: 660, width: 80, height: 24),
                       DesktopRect(x: 1_100, y: 660, width: 80, height: 24)]
        let typing = try quickState(buttons.enumerated().map { quickButton(UInt32($0), $1) }, scope: window)
        let layout = try #require(try layout(typing, in: window))
        #expect(layout.statusPlace == .inside(.bottomLeft) && layout.typing == typing && layout.labels.count == 2)
        for (label, button) in zip(layout.labels, buttons) {
            let place = label.frame(in: window)
            #expect(label.size == .regular)
            #expect(abs(place.x - (button.x + 28)) < 0.0001 && abs(place.y - button.y) < 0.0001)
        }
    }

    @Test("If the status must cover controls, it goes to the corner where it covers the fewest",
          arguments: OverlayCorner.allCases, OverlayCorner.allCases)
    func bestCorner(best: OverlayCorner, before: OverlayCorner) throws {
        // Two controls in each corner, but only one in this one.
        let buttons = OverlayCorner.allCases.flatMap { corner in
            (0..<(corner == best ? 1 : 2)).map { index in
                DesktopRect(x: corner.isLeft ? 100 + 100 * Double(index) : 860 - 100 * Double(index),
                            y: corner.isTop ? 20 : 756, width: 40, height: 24)
            }
        }.enumerated().map { quickButton(UInt32($0), $1) }
        let typing = try quickState(buttons), layout = try #require(try layout(typing, corner: before))
        #expect(corner(of: layout.statusPlace) == best)
        #expect(layout.labels.count == 6 && layout.typing.catalog.hints.count == 6)
        #expect(!layout.typing.catalog.hasAllLabels && layout.typing.catalog.hintsWithoutPlace.count == 1)
    }

    @Test("No label lies where the status can stand, and a status with more lines takes more room", arguments: [
        ("Quick Mode · Type a label", 51.0), (longStatus, 113.0),
    ])
    func roomForTheText(text: String, height: Double) throws {
        let window = DesktopRect(x: 0, y: 0, width: 300, height: 600)
        let rows = (0..<30).map { quickButton(UInt32($0), .init(x: 100, y: 20 * Double($0), width: 60, height: 18)) }
        let typing = try quickState(rows, scope: window)
        let layout = try #require(try layout(typing, in: window, texts: [text]))
        let corner = try #require(corner(of: layout.statusPlace))
        let status = OverlayStatusCard.area(for: [text], in: corner, of: window, fontSize: 14)
        // Two points around the card stay free as well.
        #expect(status.height == height + 4 && status.width == 216 + 4)
        #expect(!layout.labels.isEmpty)
        #expect(layout.labels.allSatisfy { $0.frame(in: window).intersection(status) == nil })
    }

    @Test("If the status leaves no room for a single label, there is no layout")
    func noRoom() throws {
        let window = DesktopRect(x: 0, y: 0, width: 256, height: 150)
        let button = quickButton(0, .init(x: 100, y: 60, width: 48, height: 36))
        let typing = try quickState([button], scope: window)
        #expect(try layout(typing, in: window) == nil)
        #expect(try layout(typing, in: window, on: Self.display) != nil)
    }
}
