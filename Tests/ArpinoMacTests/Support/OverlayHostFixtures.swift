import AppKit
@testable import ArpinoCore
@testable import ArpinoMac

/// Returns when everything that waits on the main queue now has run.
@MainActor
func mainQueueTurn() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async { continuation.resume() }
    }
}

extension CGSize {
    /// The size of the display in `RuntimeEnvironment.oneDisplay`.
    static let oneDisplay = CGSize(width: 1_440, height: 900)
}

extension OverlayFrame {
    /// The grid of one display, which opens now.
    static func opening(uiAnimations: Bool = true, reduceMotion: Bool = false) throws -> OverlayFrame {
        try .grid(theme: .with(
            ["appearance.animations": .boolean(uiAnimations)], macOS: SystemAppearance(reduceMotion: reduceMotion)))
    }
}

extension OverlayView {
    /// A view of this size. It is in no panel, and VoiceOver says nothing.
    convenience init(
        size: CGSize, loupe: OverlayLoupe? = nil, announce: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.init(loupe: loupe, announce: announce)
        frame.size = size
        // In a panel, AppKit does this.
        for view in [self, subviews[0]] {
            for part in view.subviews { if let content = part.layer { view.layer?.addSublayer(content) } }
        }
    }

    /// Draws a frame and makes it visible, as the presenter does.
    func show(_ frame: OverlayFrame, scale: CGFloat = 2) {
        draw(frame, scale: scale)
        didAppear()
    }

    /// Holds the material and the grid.
    var gridPane: CALayer { subviews[0].layer! }
    var material: NSVisualEffectView { subviews[0].subviews[0] as! NSVisualEffectView }
    /// The grids on the material: the one of the drawing, and below it one that fades out.
    var grids: [CALayer] { subviews[0].subviews[1].layer!.sublayers![0].sublayers ?? [] }
    /// Has the drawing.
    var canvas: CALayer { subviews[1].layer! }
}

/// Records what the presenter asks of its host, and shows nothing.
@MainActor
final class RecordingOverlayHost: OverlayHosting {
    let duringPrepare = Hook(), duringHide = Hook()

    private var prepared: (frame: OverlayFrame, display: OverlayDisplay)?
    private(set) var visibleFrame: OverlayFrame?
    private(set) var presentedFrames: [OverlayFrame] = []
    private(set) var presentedDisplays: [OverlayDisplay] = []
    private(set) var hideCount = 0

    var visibleDisplayIDs: [UInt32] { visibleFrame.map { [$0.geometry.display.id] } ?? [] }
    var presentedDisplayIDs: [UInt32] { presentedFrames.map(\.geometry.display.id) }

    func prepare(_ frame: OverlayFrame, on display: OverlayDisplay) {
        prepared = (frame, display)
        duringPrepare.pass()
    }

    func show() {
        guard let prepared else { return }
        visibleFrame = prepared.frame
        presentedFrames.append(prepared.frame)
        presentedDisplays.append(prepared.display)
        self.prepared = nil
    }

    func hide() {
        prepared = nil
        visibleFrame = nil
        hideCount += 1
        duringHide.pass()
    }
}
