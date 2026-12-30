import AppKit
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// Holds every request for a picture until the test answers it.
@MainActor
final class HeldCapture: ScreenRegionCapturing {
    struct Request: Equatable {
        let area: CGRect
        let displayID: UInt32
        let size: CGSize
        let scale: CGFloat
    }

    private(set) var requests: [Request] = []
    /// The loupe is about to say for the last time if a picture may be taken.
    let beforeThePicture = Hook()
    /// What the loupe has said then, for each picture that the test has answered with.
    private(set) var permissions: [Bool] = []
    private var waiting: [CheckedContinuation<CGImage?, Never>] = []

    func picture(
        of area: CGRect, onDisplay id: UInt32, size: CGSize, scale: CGFloat, while mayGoOn: () -> Bool
    ) async -> CGImage? {
        requests.append(Request(area: area, displayID: id, size: size, scale: scale))
        let picture = await withCheckedContinuation { waiting.append($0) }
        beforeThePicture.pass()
        permissions.append(mayGoOn())
        return picture
    }

    /// Answers the oldest request that waits. False if none does.
    @discardableResult
    func answer(_ picture: CGImage?) -> Bool {
        guard !waiting.isEmpty else { return false }
        waiting.removeFirst().resume(returning: picture)
        return true
    }

    /// Refuses all requests that still wait, so that no task is left when a test ends.
    func refuseAll() { while answer(nil) {} }
}

/// Stands in for pauses. Each one lasts until the test ends it, or until its task is canceled.
final class HeldPauses: @unchecked Sendable {
    private struct Held {
        let id: Int
        let length: Duration
        let continuation: CheckedContinuation<Void, Never>
    }

    private let lock = NSLock()
    private var held: [Held] = []
    private var begun: [Duration: Int] = [:]
    private var canceled: Set<Int> = []
    private var lastID = 0

    /// How many pauses of this length have begun.
    func count(_ length: Duration) -> Int { lock.withLock { begun[length, default: 0] } }

    func wait(_ length: Duration) async {
        let id = lock.withLock { () -> Int in
            lastID += 1
            return lastID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                // The pause counts only from here on. So a test that has seen it in `count` can end it.
                let isCanceled = lock.withLock { () -> Bool in
                    begun[length, default: 0] += 1
                    if canceled.contains(id) { return true }
                    held.append(Held(id: id, length: length, continuation: continuation))
                    return false
                }
                if isCanceled { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { _ = canceled.insert(id) }
            end { $0.id == id }
        }
    }

    /// Ends all pauses of this length.
    func end(_ length: Duration) { end { $0.length == length } }
    func endAll() { end { _ in true } }

    private func end(where isMeant: (Held) -> Bool) {
        let ending = lock.withLock {
            let ending = held.filter(isMeant)
            held.removeAll(where: isMeant)
            return ending
        }
        for pause in ending { pause.continuation.resume() }
    }
}

/// An overlay with a loupe. The test answers the requests for pictures, ends the pauses and sets the time, so nothing
/// depends on a real clock. Only the motion with which the loupe grows is real.
@MainActor
final class LoupeFixture {
    /// What the loupe asks before each step.
    final class Conditions {
        /// Nil if the loupe is off, or if macOS allows no pictures of the screen.
        var magnification: Double?
        /// True while a password field is active, for example.
        var isProtected = false
        var now = ContinuousClock.now
    }

    typealias Growth = (layer: CALayer, animation: CABasicAnimation)

    let loupe: OverlayLoupe
    let view: OverlayView
    let capture = HeldCapture()
    let pauses = HeldPauses()
    let conditions = Conditions()
    /// The motions of the loupe in the last drawing that it asked for. Without a window, Core Animation soon removes
    /// them from the layers.
    private(set) var growths: [Growth] = []
    /// Runs after each drawing that the loupe has asked for.
    var afterRedraw: () -> Void = {}
    private let theme: VisualTheme

    init(
        magnification: Double? = 2, theme values: [SettingsPlace: JSONValue] = [:], reduceMotion: Bool = false
    ) throws {
        theme = try .with(values, macOS: SystemAppearance(reduceMotion: reduceMotion))
        conditions.magnification = magnification
        loupe = OverlayLoupe(
            magnification: { [conditions] in conditions.magnification }, capture: capture,
            isProtected: { [conditions] in conditions.isProtected }, now: { [conditions] in conditions.now },
            pause: { [pauses] in await pauses.wait($0) })
        view = OverlayView(size: .oneDisplay, loupe: loupe)
        let redraw = loupe.redraw
        loupe.redraw = { [weak self] in
            redraw()
            guard let self else { return }
            growths = growthsOnScreen
            afterRedraw()
        }
    }

    /// An overlay whose loupe shows its first picture.
    static func open(
        _ picture: CGImage = .solid(), at keys: String = "AS", magnification: Double = 2,
        theme: [SettingsPlace: JSONValue] = [:], reduceMotion: Bool = false
    ) async throws -> LoupeFixture {
        let loupe = try LoupeFixture(magnification: magnification, theme: theme, reduceMotion: reduceMotion)
        loupe.draw(keys)
        await loupe.expectRequests(1)
        await loupe.showPicture(picture)
        return loupe
    }

    /// The grid after these letters. After two of them a cell is chosen, and the loupe may open.
    func frame(_ letters: String = "AS", generation: UInt64 = 1) -> OverlayFrame {
        .grid(after: letters.map(String.init), generation: generation, theme: theme)
    }

    /// Draws the grid after these letters, as the overlay does after every change.
    func draw(_ letters: String = "AS", scale: CGFloat = 2) { view.show(frame(letters), scale: scale) }

    /// Waits until the loupe has asked for this many pictures in all.
    func expectRequests(_ count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        #expect(await eventually { self.capture.requests.count == count }, "\(capture.requests.count) requests",
                sourceLocation: sourceLocation)
    }

    /// Answers the oldest request, and waits until the picture is on screen and the pause after it has begun.
    func showPicture(_ picture: CGImage = .solid(), sourceLocation: SourceLocation = #_sourceLocation) async {
        let pausesBefore = pauses.count(OverlayLoupe.pauseBetweenPictures)
        #expect(capture.answer(picture), sourceLocation: sourceLocation)
        #expect(await eventually {
            self.shownPicture === picture
                && self.pauses.count(OverlayLoupe.pauseBetweenPictures) == pausesBefore + 1
        }, sourceLocation: sourceLocation)
    }

    /// Waits until the loupe has closed.
    func expectClosed(sourceLocation: SourceLocation = #_sourceLocation) async {
        #expect(await eventually { self.isClosed }, sourceLocation: sourceLocation)
    }

    /// The overlay is drawn as it is without a loupe, and no picture is left on the screen.
    var isClosed: Bool { view.drawing?.loupe == nil && shownPicture == nil }

    /// Gives the loupe enough time for whatever it would do.
    func giveItTime() async { for _ in 0..<100 { await Task.yield() } }

    /// Where a picture of the loupe would be taken after these letters.
    func area(_ letters: String) -> CGRect {
        let cell = frame(letters).visiblePart!.frame(in: CGRect(origin: .zero, size: .oneDisplay))
        return OverlayLoupePlan(
            cell: cell, area: CGRect(origin: .zero, size: .oneDisplay), magnification: conditions.magnification!
        ).source
    }

    /// Hides the overlay and ends everything that waits.
    func finish() {
        view.clear()
        capture.refuseAll()
        pauses.endAll()
    }

    // MARK: What is on screen

    var drawing: OverlayDrawing { view.drawing! }
    var shownPicture: CGImage? {
        view.layer?.layer(named: OverlayLayerName.loupePicture)?.contents.map { $0 as! CGImage }
    }

    var growthsOnScreen: [Growth] {
        (view.layer?.allLayers ?? []).flatMap { layer in
            (layer.animationKeys() ?? []).filter { $0.hasPrefix("arpino.overlay.loupe") }.compactMap { key in
                (layer.animation(forKey: key) as? CABasicAnimation).map { (layer, $0) }
            }
        }
    }
}

/// The app's presenter with the view of a `LoupeFixture`, but without a panel.
@MainActor
final class LoupeOnScreen: OverlayHosting {
    let loupe: LoupeFixture
    /// A frame is drawn, and it is not on the screen yet.
    let afterDrawing = Hook()
    private(set) lazy var presenter = LiveOverlayPresenter(
        displays: { [display] in [display] }, makeHost: { [unowned self] _ in self })
    private let display: OverlayDisplay

    init(_ loupe: LoupeFixture) throws {
        self.loupe = loupe
        let planned = loupe.frame().geometry.display
        display = try #require(OverlayDisplay(
            displayID: planned.id, panelFrame: NSRect(origin: .zero, size: .oneDisplay),
            scaleFactor: planned.scaleFactor))
        presenter.loupe = loupe.loupe
    }

    func present(_ letters: String, generation: UInt64) {
        presenter.present(loupe.frame(letters, generation: generation)) { _ in }
    }

    func prepare(_ frame: OverlayFrame, on display: OverlayDisplay) {
        loupe.view.draw(frame, scale: display.scaleFactor)
        afterDrawing.pass()
    }

    func show() { loupe.view.didAppear() }
    func hide() { loupe.view.clear() }
}

extension CGImage {
    /// A small picture of one color.
    static func solid(_ color: NSColor = .systemRed) -> CGImage {
        let context = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return context.makeImage()!
    }
}
