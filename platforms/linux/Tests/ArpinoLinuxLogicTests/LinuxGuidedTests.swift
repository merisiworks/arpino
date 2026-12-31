import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing
@testable import ArpinoLinuxLogic

/// Small controls in the first main-grid cell. Return the children in
/// reverse order to exercise spatial ordering independently of traversal.
final class Cell: LinuxAccessibleApplication, @unchecked Sendable {
    static let frame = DesktopRect(x: 4, y: 4, width: 960, height: 540)
    static let left = DesktopRect(x: 12, y: 10, width: 36, height: 28)
    static let right = DesktopRect(x: 64, y: 10, width: 36, height: 28)
    private let lock = NSLock()
    private var controls: [DesktopRect]
    private var afterHit: [DesktopRect]?
    private var count = 0
    private var disabled = false
    private let role: TargetControlRole

    init(_ controls: [DesktopRect] = [Cell.left], role: TargetControlRole = .button) {
        self.controls = controls
        self.role = role
    }
    func replaceAfterHit(_ next: [DesktopRect]) { lock.withLock { afterHit = next } }
    func disable() { lock.withLock { disabled = true } }
    var hits: Int { lock.withLock { count } }

    func setDeadline(_ deadline: UInt64) {}
    func children(of path: String?, limit: Int) throws -> [String] {
        if path == nil { return ["root"] }
        if path != "root" { return [] }
        return lock.withLock { controls.indices.reversed().map { String($0) } }
    }
    func facts(_ path: String) throws -> LinuxAccessibleFacts {
        let root = path == "root"
        return LinuxAccessibleFacts(kind: root ? .window : .control(role), nativeRole: root ? 1 : 2,
                                    active: root, visible: true, sensitive: root || lock.withLock { !disabled })
    }
    func bounds(_ path: String) throws -> DesktopRect {
        if path == "root" { return DesktopRect(x: 0, y: 0, width: Self.frame.width, height: Self.frame.height) }
        return try lock.withLock {
            guard let index = Int(path), controls.indices.contains(index) else { throw LinuxControlReadError.incomplete }
            return controls[index]
        }
    }
    func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) -> Bool {
        lock.withLock {
            count += 1
            defer { if let afterHit { controls = afterHit; self.afterHit = nil } }
            guard let index = Int(control), controls.indices.contains(index) else { return false }
            return window == "root" && controls[index].contains(point)
        }
    }
}

@Suite("Linux Guided selection")
struct LinuxGuidedTests {
    private func texts(_ app: AppRig) -> [String] {
        app.drawing.compactMap { if case .text(let label) = $0 { label.string } else { nil } }
    }

    private func choose(_ controls: Cell, window: FrontWindow = FrontWindow(frame: Cell.frame),
                        preview: Bool = false) throws -> AppRig {
        let app = try AppRig(windowSource: window, pointerActions: preview ?
            .init(savedOn: false, save: { _ in true }, show: { _ in }) : nil,
            guidedConnect: { pid, _ in pid == 42 ? controls : nil })
        try #require(app.openGrid())
        app.tap(Key.a)
        app.tap(Key.a)
        return app
    }

    @Test func aSelectableRowUsesThePointNearTheChosenCellAndRequiresConfirmation() throws {
        let row = DesktopRect(x: 4, y: 4, width: 940, height: 60)
        let app = try choose(Cell([row], role: .selectableItem))
        try #require(app.eventually { app.mouse.sent == ["move"] })
        #expect(app.mouse.position.x < 110 && app.mouse.position.y < 70)
        app.tap(Key.space)
        #expect(app.eventually { app.mouse.clicks == 1 && app.phase == .ready })
    }

    @Test func oneControlMovesOnceAndRequiresAFreshSpaceToClick() throws {
        let controls = Cell(), window = FrontWindow(frame: Cell.frame)
        let app = try choose(controls, window: window)
        try #require(app.eventually(1) { app.mouse.sent == ["move"] },
                     "hits \(controls.hits), status \(texts(app)), sent \(app.mouse.sent)")
        #expect(controls.hits >= 4 && app.phase == .previewing)
        #expect(window.isWatching && app.windows?.isObserving == false)
        #expect(abs(app.mouse.position.x - 34) <= 1 && abs(app.mouse.position.y - 28) <= 1)
        #expect(app.drawing.contains { if case .strokeRoundedRect(let r, _, _, _) = $0 {
            r.width > 36 && r.width < 50 && r.height > 28 && r.height < 40
        } else { false } })
        app.tap(Key.space)
        try #require(app.eventually(1) { app.phase == .ready && !window.isWatching })
        #expect(app.mouse.clicks == 1 && !app.mouse.isPressed)
        #expect(window.expectedReadings == [app.mouse.position])
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func severalControlsWaitForTabAndSpace() throws {
        let controls = Cell([Cell.left, Cell.right])
        let app = try choose(controls)
        try #require(app.eventually(1) { texts(app).contains { $0.contains("1 of 2") } }, "status \(texts(app))")
        #expect(app.mouse.sent.isEmpty)
        app.tap(15) // Tab
        #expect(texts(app).contains { $0.contains("2 of 2") })
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 1 && !app.mouse.isPressed })
        #expect(abs(app.mouse.position.x - 86) <= 1)
    }

    @Test func unusableBoundsCannotTurnTwoControlsIntoOne() throws {
        let controls = Cell([DesktopRect(x: 14, y: 12, width: 0, height: 20), Cell.right])
        let app = try choose(controls)
        try #require(app.eventually { controls.hits == 1 })
        app.settle()
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
        #expect(LinuxControlReader.deadline(from: .max - 1, budget: 20) == .max)
    }

    @Test func uniquenessLostBeforeMoveStopsThePointer() throws {
        let controls = Cell()
        controls.replaceAfterHit([Cell.left, Cell.right])
        let app = try choose(controls)
        app.settle()
        #expect(controls.hits >= 3)
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
    }

    @Test func previewNeverMovesOrClicksAndChangingModeDropsTheTarget() throws {
        let controls = Cell(), window = FrontWindow(frame: Cell.frame)
        let app = try choose(controls, window: window, preview: true)
        try #require(app.eventually(1) { controls.hits == 1 && window.isWatching })
        app.tap(Key.space)
        #expect(app.mouse.sent.isEmpty)
        app.onUI { $0.setSelectionGuidanceMode(.exactGrid, automaticMove: true) }
        #expect(app.eventually(1) { app.phase == .ready && !window.isWatching })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func disabledAfterTheAutomaticMoveRefusesConfirmation() throws {
        let controls = Cell(), app = try choose(controls)
        try #require(app.eventually(1) { app.mouse.sent == ["move"] })
        controls.disable()
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.sent == ["move"])
        app.tap(Key.esc)
    }

    @Test func highlightOnlyDoesNotMoveUntilConfirmation() throws {
        let controls = Cell(), app = try AppRig(windowSource: FrontWindow(frame: Cell.frame),
                                                guidedConnect: { _, _ in controls })
        app.onUI { $0.setSelectionGuidanceMode(.guided, automaticMove: false) }
        try #require(app.openGrid())
        app.tap(Key.a)
        app.tap(Key.a)
        try #require(app.eventually { texts(app).contains { $0.contains("Target found") } })
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.space)
        #expect(app.eventually { app.phase == .ready })
        #expect(app.mouse.sent == ["move", "down", "up"])
    }

    @Test func manualAssistStillWorksWhileAutomaticGuidanceIsOff() throws {
        let controls = Cell(), app = try AppRig(windowSource: FrontWindow(frame: Cell.frame),
                                                guidedConnect: { _, _ in controls })
        app.onUI { $0.setSelectionGuidanceMode(.exactGrid, automaticMove: false) }
        try #require(app.openGrid())
        app.tap(Key.a)
        app.tap(Key.a)
        #expect(controls.hits == 0)
        app.tap(46) // C
        try #require(app.eventually(1) { texts(app).contains { $0.contains("Target found") } }, "saw \(texts(app))")
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 1 && !app.mouse.isPressed })
    }

    @Test func windowGridGuidanceBorrowsAndReleasesTheRightWindow() throws {
        let window = FrontWindow(frame: Cell.frame), controls = Cell()
        let app = try AppRig(windowSource: window, guidedConnect: { _, _ in controls })
        try #require(app.openGrid())
        app.tap(Key.rightCtrl)
        try #require(app.eventually(1) { app.windows?.isObserving == true && app.phase == .previewing })
        app.tap(Key.a)
        app.tap(Key.a)
        try #require(app.eventually(1) { app.mouse.sent == ["move"] }, "saw \(texts(app))")
        #expect(app.windows?.isObserving == true)
        window.moved()
        try #require(app.eventually { app.phase == .ready && !window.isWatching })
        app.read()
        #expect(app.kernel.grabbed.isEmpty && app.mouse.clicks == 0)
    }

    @Test func finalChoiceUsesTheNearbyControlAndWaitsForSpace() throws {
        let controls = Cell(), window = FrontWindow(frame: Cell.frame)
        let app = try choose(controls, window: window)
        try #require(app.eventually { app.mouse.sent == ["move"] })
        app.tap(Key.a) // refine the original cell, do not confirm the suggestion
        try #require(app.eventually(1) { texts(app).contains { $0.contains("Target found") } },
                     "saw \(texts(app))")
        #expect(app.mouse.clicks == 0)
        app.mouse.setOnReading { controls.disable() }
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.clicks == 0 && !app.mouse.isPressed)
        app.tap(Key.esc)
    }
}
