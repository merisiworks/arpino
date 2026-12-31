import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing
@testable import ArpinoLinuxLogic

/// A Wayland surface with a shadow at 145% scale. Extents are logical,
/// but the only point the application accepts is in surface device pixels.
private final class FirefoxControls: LinuxButtonNaming, @unchecked Sendable {
    let isGecko = true
    var emptyFrame = false
    var missingDocument = false
    var covered = false
    var protected = false
    var nameReads = 0
    var buttonBounds = DesktopRect(x: 96, y: 292, width: 180, height: 60)
    let windowBounds = DesktopRect(x: 26, y: 22, width: 1291, height: 1048)

    func setDeadline(_ deadline: UInt64) {}
    func children(of path: String?, limit: Int) throws -> [String] {
        if path == nil { return ["window"] }
        if path == "window" {
            defer { emptyFrame = false }
            return emptyFrame ? [] : ["page"]
        }
        guard path == "page", !missingDocument else { throw LinuxControlReadError.incomplete }
        return ["button", "offscreen", "collapsed"] + (protected ? ["password"] : [])
    }
    func facts(_ path: String) throws -> LinuxAccessibleFacts {
        let kind: LinuxAccessibleFacts.Kind
        switch path {
        case "window": kind = .window
        case "page": kind = .container
        case "button": kind = .control(.button)
        case "password": kind = .protectedInput
        default: kind = .control(.link)
        }
        return .init(kind: kind, nativeRole: 71, active: path == "window", visible: true, sensitive: true)
    }
    func bounds(_ path: String) throws -> DesktopRect {
        switch path {
        case "window": return windowBounds
        case "button": return buttonBounds
        case "offscreen": return DesktopRect(x: 100, y: 1500, width: 90, height: 40)
        case "collapsed": return DesktopRect(x: -1, y: -1, width: -1, height: -1)
        default: throw LinuxControlReadError.incomplete
        }
    }
    func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) throws -> Bool {
        !covered && window == "window" && control == "button" && role == .button &&
            point == DesktopPoint(x: 269, y: 466)
    }
    func buttonName(_ path: String, nativeRole: UInt32) throws -> String? {
        nameReads += 1
        #expect(path == "button")
        return "Confirm"
    }
}

@Suite("Firefox control discovery")
struct LinuxFirefoxTests {
    private func frontWindow() throws -> LinuxObservedWindow {
        let output = LinuxOutput(name: "DP-1", modeWidth: 3840, modeHeight: 2160,
                                 logicalX: 0, logicalY: 0, logicalWidth: 2648, logicalHeight: 1490)
        let frame = DesktopRect(x: 678, y: 220, width: 1291.724, height: 1048.966)
        let layout = try #require(LinuxDisplayLayout(outputs: [output]))
        let snapshot = try #require(WindowsDisplayMapper.snapshot(
            monitors: layout.monitors, generation: 8, desktopContextGeneration: 3))
        guard case .available(let geometry) = LinuxWindowGeometry.resolve(
            frame: frame, layout: layout, snapshot: snapshot, id: 1) else { throw LinuxControlReadError.unavailable }
        let origin = DesktopPoint(x: 651.793, y: 197.241)
        let client = try #require(LinuxWindowClient(pid: 51, frame: frame, bufferOrigin: origin))
        return LinuxObservedWindow(geometry: geometry, client: client, current: { true })
    }

    @Test func onlyTheMeasuredWindowCanUseItsBufferOffset() throws {
        let window = try frontWindow()
        let app = FirefoxControls()
        #expect(window.matchesRoot(app.windowBounds, gecko: true))
        #expect(!window.matchesRoot(app.windowBounds, gecko: false))
        let client = DesktopRect(x: 0, y: 0, width: 1291, height: 1048)
        #expect(window.matchesRoot(client, gecko: false))
        #expect(!window.matchesRoot(client, gecko: true))
        #expect(!window.matchesRoot(DesktopRect(x: 26, y: 22, width: 1293, height: 1048), gecko: true))
        #expect(!window.matchesRoot(DesktopRect(x: 25, y: 22, width: 1291, height: 1048), gecko: true))
        #expect(LinuxWindowClient(pid: 51, frame: client, bufferOrigin: DesktopPoint(x: .nan, y: 0)) == nil)
        let elsewhere = DesktopPoint(x: 1024, y: 500)
        #expect(window.hitPoint(elsewhere, in: app.buttonBounds, gecko: true) == nil)
    }

    @Test func delayedTreeAndUnrenderedLinksDoNotHideAVisibleButton() throws {
        let app = FirefoxControls()
        app.emptyFrame = true
        let reader = LinuxControlReader(app: app, window: try frontWindow(), now: { 0 })
        let result = try reader.discover(generation: 1, area: nil, search: .labels, deadline: .max, current: { true })
        #expect(result.controls.count == 1)
        let button = try #require(result.controls.first)
        #expect(button.local == DesktopPoint(x: 269, y: 466))
        #expect(reader.verify(button, root: result.root, deadline: .max))
        let names = reader.buttonNames(result, deadline: .max, current: { true })
        #expect(names[button.candidate.token] == "Confirm")
        app.covered = true
        #expect(!reader.verify(button, root: result.root, deadline: .max))
        #expect(reader.buttonNames(result, deadline: .max, current: { true }).isEmpty)
        app.covered = false
        app.protected = true
        #expect(reader.buttonNames(result, deadline: .max, current: { true }).isEmpty)
        #expect(app.nameReads == 1)
        app.buttonBounds = DesktopRect(x: 96, y: 296, width: 180, height: 60)
        #expect(!reader.verify(button, root: result.root, deadline: .max))
    }

    @Test func anEmptyWindowCannotExtendItsDeadline() throws {
        let app = FirefoxControls()
        app.emptyFrame = true
        let reader = LinuxControlReader(app: app, window: try frontWindow(), now: { 100 })
        #expect(throws: LinuxControlReadError.timedOut) {
            try reader.discover(generation: 1, area: nil, search: .labels, deadline: 105, current: { true })
        }
    }

    @Test func missingSubtreesAndUnrecognizedBoundsStillAbortTheScan() throws {
        let app = FirefoxControls()
        let reader = LinuxControlReader(app: app, window: try frontWindow(), now: { 0 })
        app.missingDocument = true
        #expect(throws: LinuxControlReadError.incomplete) {
            try reader.discover(generation: 1, area: nil, search: .labels, deadline: .max, current: { true })
        }
        app.missingDocument = false
        app.buttonBounds = DesktopRect(x: 0, y: 0, width: -1, height: -1)
        #expect(throws: LinuxControlReadError.incomplete) {
            try reader.discover(generation: 2, area: nil, search: .labels, deadline: .max, current: { true })
        }
        #expect(app.nameReads == 0)
    }
}
