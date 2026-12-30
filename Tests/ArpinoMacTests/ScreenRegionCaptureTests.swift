import CoreGraphics
import Testing

@testable import ArpinoMac

/// The pictures of the screen for the loupe: when one is taken, and when it is thrown away.
@Suite("Pictures of the screen")
@MainActor
struct ScreenRegionCaptureTests {
    private static let area = CGRect(x: 100, y: 100, width: 300, height: 200)

    /// Stands in for the display and for ScreenCaptureKit.
    @MainActor
    private final class Screen {
        var size = CGSize.oneDisplay
        var mayGoOn = true
        var givesPictures = true
        /// The windows of Arpino that take clicks.
        var windows: Set<CGWindowID> = []
        var duringTheLookup: () -> Void = {}
        var duringThePicture: () -> Void = {}
        private(set) var lookups = 0
        /// The windows of Arpino that each picture has shown.
        private(set) var shownWindows: [Set<CGWindowID>] = []
        private(set) var pictures: [CGRect] = []

        private lazy var capture = MacScreenRegionCapture(
            currentSize: { [unowned self] _ in size }, ownWindows: { [unowned self] in windows },
            findCamera: { [unowned self] _, windows in
                lookups += 1
                duringTheLookup()
                return { [unowned self] area, _ in
                    pictures.append(area)
                    shownWindows.append(windows)
                    duringThePicture()
                    return givesPictures ? .solid() : nil
                }
            })

        func isShown(on id: UInt32 = 1) async -> Bool {
            await capture.picture(of: area, onDisplay: id, size: .oneDisplay, scale: 2, while: { mayGoOn }) != nil
        }
    }

    @Test("A display is looked up once, for all of its pictures")
    func oneLookup() async {
        let screen = Screen()
        for _ in 1...3 { #expect(await screen.isShown()) }
        #expect(screen.lookups == 1 && screen.pictures == [Self.area, Self.area, Self.area])
        #expect(await screen.isShown(on: 2))
        #expect(screen.lookups == 2)
    }

    @Test("A window of Arpino, such as Settings, is in the next picture after it has opened")
    func windowOfArpino() async {
        let screen = Screen()
        for windows in [[], [7], [7], [7, 8], []] as [Set<CGWindowID>] {
            screen.windows = windows
            #expect(await screen.isShown())
        }
        #expect(screen.shownWindows == [[], [7], [7], [7, 8], []] && screen.lookups == 4)
    }

    @Test("After a password field has become active during the lookup, no picture is taken")
    func passwordFieldDuringTheLookup() async {
        let screen = Screen()
        screen.duringTheLookup = { screen.mayGoOn = false }
        #expect(await !screen.isShown())
        #expect(screen.lookups == 1 && screen.pictures.isEmpty)
    }

    @Test("There is no picture of a display with another size than the overlay was drawn for")
    func otherSize() async {
        let screen = Screen()
        screen.size = CGSize(width: 1_920, height: 1_080)
        #expect(await !screen.isShown())
        #expect(screen.lookups == 0)
    }

    @Test("If the display changes before the picture, none is taken. If it changes during it, it is thrown away")
    func changedDisplay() async {
        let screen = Screen()
        func change() { screen.size.width += 1 }
        screen.duringTheLookup = change
        #expect(await !screen.isShown())
        #expect(screen.pictures.isEmpty)

        screen.size = .oneDisplay
        screen.duringTheLookup = {}
        screen.duringThePicture = change
        #expect(await !screen.isShown())
        #expect(screen.pictures.count == 1)

        // Nothing of the earlier lookup is used again.
        screen.size = .oneDisplay
        screen.duringThePicture = {}
        #expect(await screen.isShown())
        #expect(screen.lookups == 3)
    }

    @Test("After macOS has refused a picture, the display is looked up again")
    func refusedPicture() async {
        let screen = Screen()
        #expect(await screen.isShown())
        screen.givesPictures = false
        #expect(await !screen.isShown())
        screen.givesPictures = true
        #expect(await screen.isShown())
        #expect(screen.lookups == 2)
    }
}
