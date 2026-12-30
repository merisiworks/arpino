import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

// The tests of the presenter use the displays 100, 200 and 300. They stand in a row, display 100 at the origin, and
// each has 1,024 by 640 points.

extension DisplayDescriptor {
    static func inRow(_ id: UInt32) -> DisplayDescriptor {
        DisplayDescriptor(id: id, frame: DesktopRect(x: Double(id / 100 - 1) * 1_024, y: 0, width: 1_024, height: 640))
    }
}

extension OverlayDisplay {
    /// The display as AppKit reports it, or after it was moved or got another scale.
    static func inRow(_ id: UInt32, movedBy distance: CGFloat = 0, scale: Double = 1) throws -> OverlayDisplay {
        try #require(OverlayDisplay(
            displayID: id,
            panelFrame: NSRect(x: CGFloat(id / 100 - 1) * 1_024 + distance, y: 0, width: 1_024, height: 640),
            scaleFactor: scale))
    }
}

extension RuntimeEnvironment {
    /// These displays, with the permission to open the overlay. The overlay can click only with `clicks`.
    static func inRow(
        _ ids: [UInt32], displayGeneration: UInt64 = 11, clicks: Bool = false
    ) -> RuntimeEnvironment {
        RuntimeEnvironment(
            configurationGeneration: 7,
            displaySnapshot: DisplaySnapshot(generation: displayGeneration, displays: ids.map(DisplayDescriptor.inRow)),
            capability: Capability(generation: 17, hasPermission: true, clicksAreOn: clicks),
            theme: VisualTheme(.defaults, macOS: SystemAppearance(reduceMotion: true)))
    }
}

extension OverlayFrame {
    /// The whole grid on display 100.
    static func inRow(generation: UInt64) -> OverlayFrame {
        OverlayFrame(
            presentationGeneration: generation, environment: .inRow([100]),
            geometry: OverlayGeometry(display: .inRow(100)), grid: .fullGrid)
    }
}

/// The app's presenter, with a host that records what would be on the screen.
@MainActor
final class RecordedPresenter {
    let host = RecordingOverlayHost()
    private(set) var hostsMade = 0
    /// What macOS reports as the connected displays.
    var displays: [OverlayDisplay]
    private(set) var displayReads = 0
    let duringDisplayRead = Hook()
    let presented = Collector<OverlayPresentationOutcome>()

    private(set) lazy var presenter = LiveOverlayPresenter(
        displays: { [weak self] in self?.readDisplays() ?? [] },
        makeHost: { [weak self] _ in self?.makeHost() ?? RecordingOverlayHost() })

    init(displays: [OverlayDisplay]) { self.displays = displays }

    /// With display 100 alone.
    convenience init() throws { self.init(displays: [try .inRow(100)]) }

    private func readDisplays() -> [OverlayDisplay] {
        displayReads += 1
        duringDisplayRead.pass()
        return displays
    }

    private func makeHost() -> RecordingOverlayHost {
        hostsMade += 1
        return host
    }

    /// Hands over a frame. It waits on the main queue until `mainQueueTurn()`.
    func queue(_ frame: OverlayFrame) {
        presenter.present(frame) { [presented] in presented.append($0) }
    }

    func present(_ frame: OverlayFrame) async {
        queue(frame)
        await mainQueueTurn()
    }

    func hide(_ generation: UInt64) async {
        presenter.hide(generation: generation)
        await mainQueueTurn()
    }
}

/// The runtime with that presenter. Keys go in, and `screen.host` has what would be on the screen. The pointer is on
/// display 100.
@MainActor
final class RecordedRuntime {
    let screen: RecordedPresenter
    let pointer = FakePointer()
    let statuses = Collector<RuntimeStatus>()
    let runtime: AppRuntime

    /// `watch` can put another presenter between the runtime and the app's one.
    init(
        displays ids: [UInt32] = [100], clicks: Bool = false,
        watch: (LiveOverlayPresenter) -> any OverlayPresenting = { $0 }
    ) throws {
        screen = RecordedPresenter(displays: try ids.map { try .inRow($0) })
        runtime = AppRuntime(
            safetyKernel: SafetyKernel(
                monotonicNowNanoseconds: { 100 }, pointerEffectOutput: pointer, hasPermission: { true }),
            overlayPresenter: watch(screen.presenter),
            statusHandler: { [statuses] in statuses.append($0) }, pointerLocation: { DesktopPoint(x: 100, y: 100) })
        runtime.start(environment: .inRow(ids, clicks: clicks))
    }

    @discardableResult
    func send(_ key: String, _ phase: KeyPhase, modifiers: Set<KeyModifier> = []) -> KeyRouting {
        runtime.handleKey(KeyEvent(physicalKey: key, phase: phase, modifiers: modifiers))
    }

    /// Presses and releases the shortcut that opens the grid. False if an app got one of the two events.
    func pressShortcut() -> Bool {
        let down = send("Space", .down, modifiers: [.command, .shift])
        return [down, send("Space", .up)] == [.consume, .consume]
    }

    /// Presses and releases each of these keys. False if an app got one of the events.
    func type(_ keys: String...) -> Bool {
        keys.flatMap { [send($0, .down), send($0, .up)] }.allSatisfy { $0 == .consume }
    }

    /// Every frame so far covers a whole display and offers no click.
    var showedOnlyDisplayGridsWithoutClicks: Bool {
        screen.host.presentedFrames.allSatisfy { !$0.clicksAreOn && $0.geometry.scope == .display }
    }
}
