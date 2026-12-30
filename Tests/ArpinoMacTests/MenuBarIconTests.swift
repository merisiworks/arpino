import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@MainActor
@Suite("The icon in the menu bar")
struct MenuBarIconTests {
    /// What the app gives the icon while Arpino stands like this, with Pointer Actions on.
    private func content(_ state: ListeningState) -> MenuContent {
        var content = MenuContent.example(state)
        content.pointerActionsAreOn = true
        return content
    }

    @Test("The dots are solid only while Arpino listens with Pointer Actions on")
    func pointerActions() {
        for state in [ListeningState.ready, .phase(.modeOpen, tapRuns: true)] {
            let on = MenuBarIconState(content(state)), off = MenuBarIconState(.example(state))
            #expect(on.picture == .solidDots && on.value == "Clicks on")
            #expect(on.toolTip == "Arpino by Merisi · Pointer Actions on")
            #expect(off.picture == .dimmedDots && off.value == "Clicks off")
            #expect(off.toolTip == "Arpino by Merisi · Clicks off. Turn on Pointer Actions in the menu")
        }
    }

    @Test("While Arpino does not listen, the tooltip asks for Resume only if the menu offers it")
    func notListening() {
        for (state, words): (ListeningState, String) in [
            (.phase(.ready), "Not listening yet"),
            (.after(.systemSessionUnavailable), "Not listening yet"),
            (.phase(.paused), "Not listening. Choose Resume Arpino in the menu"),
            (.phase(.paused, releaseIsUnconfirmed: true), "Not listening. A mouse button may still be held"),
            (.launching, "Not listening"), (.phase(.quitting), "Not listening"),
        ] {
            var content = content(state)
            let icon = MenuBarIconState(content)
            #expect(icon.picture == .dimmedDots && icon.value == "Not listening")
            #expect(icon.toolTip == "Arpino by Merisi · " + words)

            content.permission = .missing
            let missing = MenuBarIconState(content)
            if state == .phase(.quitting) {
                #expect(missing == icon, "the person is about to leave")
            } else {
                #expect(missing.picture == .permissionNeeded && missing.value == "Permission needed")
                #expect(missing.toolTip
                    == "Arpino by Merisi · Permission needed. Choose Check Permissions… in the menu")
            }
        }
    }

    @Test("The button gets the picture, the tooltip and the value for VoiceOver")
    func button() throws {
        let button = NSButton()
        let mark = try markPicture()
        let icon = MenuBarIcon(button: button, mark: mark)
        #expect(button.accessibilityLabel() == "Arpino")

        icon.show(content(.ready))
        #expect(button.image === mark && button.accessibilityValue() as? String == "Clicks on")
        #expect(button.toolTip == "Arpino by Merisi · Pointer Actions on")

        icon.show(.example(.ready))
        let dimmed = try #require(button.image)
        #expect(dimmed !== mark && dimmed.size == mark.size && dimmed.isTemplate)

        icon.show(content(.after(.noPermission, missing: .noPermission)))
        let badge = try #require(button.image)
        #expect(badge.size.width > mark.size.width && badge.isTemplate, "the badge is beside the mark")
    }

    @Test("A build without pictures shows a character")
    func withoutPicture() {
        let button = NSButton()
        let icon = MenuBarIcon(button: button, mark: nil)
        icon.show(.example(.ready))
        #expect(button.title == "⌖")
        icon.show(.example(.after(.noPermission, missing: .noPermission)))
        #expect(button.title == "⌖ !")
    }

    @Test("Dimming changes the seven dots and nothing else")
    func dimming() throws {
        let mark = try markPicture()
        let size = CGSize(width: 28, height: 40)
        mark.size = size
        let solid = try pixels(of: mark, size: size)
        let dimmed = try pixels(of: MenuBarIcon.dimmingDots(of: mark), size: size)
        let dots = ArpinoMarkDots.dotRects(in: size)
        #expect(dots.count == 7)
        for (index, dot) in dots.enumerated() {
            #expect(dots.dropFirst(index + 1).allSatisfy { !$0.intersects(dot) })
            let (x, y) = (Int(dot.midX), Int(dot.midY))
            #expect(solid.alpha(x, y) > 0.9)
            #expect(abs(dimmed.alpha(x, y) - MenuBarIcon.dimmedDotsOpacity) < 0.05)
        }
        for x in 0..<28 {
            for y in 0..<40 where dots.allSatisfy({ !$0.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) }) {
                #expect(abs(solid.alpha(x, y) - dimmed.alpha(x, y)) < 0.2, "the mark at \(x),\(y)")
            }
        }
    }

    /// The picture that the app shows, at two pixels to a point.
    private func markPicture() throws -> NSImage {
        let url = RepositoryFiles.root.appending(path: "Resources/MenuBarIcon@2x.png")
        let picture = try #require(NSBitmapImageRep(data: try Data(contentsOf: url)))
        #expect(picture.pixelsWide == 28 && picture.pixelsHigh == 40)
        let mark = NSImage(size: NSSize(width: 14, height: 20))
        mark.addRepresentation(picture)
        return mark
    }

    private struct Pixels {
        let picture: NSBitmapImageRep
        /// `y` counts up from the bottom.
        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            picture.colorAt(x: x, y: picture.pixelsHigh - 1 - y)?.alphaComponent ?? 0
        }
    }

    private func pixels(of image: NSImage, size: CGSize) throws -> Pixels {
        let picture = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: picture))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        image.draw(in: CGRect(origin: .zero, size: size))
        context.flushGraphics()
        return Pixels(picture: picture)
    }
}
