import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// Takes a still picture of a part of a display, for the loupe.
@MainActor
public protocol ScreenRegionCapturing {
    /// The area is in points of the display, from its top left corner. The caller has drawn for a display of this size.
    ///
    /// The caller asks for the permission of macOS first, because macOS would show its own dialog. `mayGoOn` is asked
    /// once more right before the picture, because the lookup of the display takes time. The answer is nil if it says
    /// no, if macOS gives no picture, or if the display is not the one that the caller has drawn for.
    func picture(
        of area: CGRect, onDisplay id: UInt32, size: CGSize, scale: CGFloat, while mayGoOn: () -> Bool
    ) async -> CGImage?
}

/// Takes the pictures with ScreenCaptureKit, without the overlay and without the pointer. It keeps none of them, and it
/// never saves, logs or sends one.
@MainActor
public final class MacScreenRegionCapture: ScreenRegionCapturing {
    /// Takes a picture of an area of one display, with this many pixels for each point.
    typealias Camera = @MainActor (_ area: CGRect, _ scale: CGFloat) async -> CGImage?

    private let currentSize: (UInt32) -> CGSize
    private let ownWindows: @MainActor () -> Set<CGWindowID>
    private let findCamera: @MainActor (UInt32, Set<CGWindowID>) async -> Camera?
    /// What took the last picture. To find it takes longer than the picture itself.
    private var last: (id: UInt32, size: CGSize, windows: Set<CGWindowID>, camera: Camera)?

    public convenience init() {
        self.init(
            currentSize: { CGDisplayBounds($0).size }, ownWindows: OwnWindows.numbers, findCamera: Self.camera)
    }

    /// `currentSize` says how large a display is now, in points. `ownWindows` are the windows of Arpino that belong
    /// into the picture. A camera shows one display with these windows.
    init(
        currentSize: @escaping (UInt32) -> CGSize, ownWindows: @escaping @MainActor () -> Set<CGWindowID>,
        findCamera: @escaping @MainActor (UInt32, Set<CGWindowID>) async -> Camera?
    ) {
        self.currentSize = currentSize
        self.ownWindows = ownWindows
        self.findCamera = findCamera
    }

    public func picture(
        of area: CGRect, onDisplay id: UInt32, size: CGSize, scale: CGFloat, while mayGoOn: () -> Bool
    ) async -> CGImage? {
        // ScreenCaptureKit counts the area from the corner of this display, so only the size matters.
        func isAsDrawn() -> Bool { currentSize(id) == size }

        guard isAsDrawn() else { return nil }
        let windows = ownWindows()
        var camera = last.flatMap { ($0.id, $0.size, $0.windows) == (id, size, windows) ? $0.camera : nil }
        if camera == nil { camera = await findCamera(id, windows) }
        guard let camera, isAsDrawn(), mayGoOn() else { return nil }
        let picture = await camera(area, scale)
        guard isAsDrawn() else { return nil }
        last = picture.map { _ in (id, size, windows, camera) }
        return picture
    }

    /// This reads no content of any window.
    private static func camera(for id: UInt32, showing windows: Set<CGWindowID>) async -> Camera? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == id }),
              // Without this entry, the overlay itself would be in the picture.
              let arpino = content.applications.first(where: { $0.processID == getpid() })
        else { return nil }
        let filter = SCContentFilter(
            display: display, excludingApplications: [arpino],
            exceptingWindows: content.windows.filter { windows.contains($0.windowID) })
        return { area, scale in
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = area
            configuration.width = Int((area.width * scale).rounded())
            configuration.height = Int((area.height * scale).rounded())
            configuration.showsCursor = false
            return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        }
    }
}
