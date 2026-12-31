import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing
@testable import ArpinoLinuxLogic

/// One active application. No control names or input contents are available.
class Controls: LinuxAccessibleApplication, @unchecked Sendable {
    enum Change { case none, move, replace, disable, hide, changeRole, inactive, twoWindows, wrongSize, incomplete, cycle }
    private let lock = NSLock()
    private let role: TargetControlRole
    init(role: TargetControlRole = .button) { self.role = role }
    private var changed = Change.none
    private var changesAtHit: Int?
    private var hits = 0
    var hitCount: Int { lock.withLock { hits } }
    var change: Change { lock.withLock { changed } }
    func set(_ change: Change) { lock.withLock { changed = change } }
    func blockHit(_ number: Int) { lock.withLock { changesAtHit = number } }

    func setDeadline(_ deadline: UInt64) {}
    func children(of path: String?, limit: Int) throws -> [String] {
        guard let path else { return change == .twoWindows ? ["root", "other"] : ["root"] }
        guard path == "root" else { throw LinuxControlReadError.incomplete }
        switch change {
        case .cycle: return ["first", "root"]
        case .incomplete: return ["first", "missing"]
        case .replace: return ["new"]
        default: return ["first"]
        }
    }

    func facts(_ path: String) throws -> LinuxAccessibleFacts {
        let state = change
        if path == "root" || path == "other" {
            return LinuxAccessibleFacts(kind: .window, nativeRole: 20, active: state != .inactive,
                                        visible: true, sensitive: true)
        }
        guard path != "missing" else { throw LinuxControlReadError.incomplete }
        return LinuxAccessibleFacts(kind: .control(role), nativeRole: state == .changeRole ? 44 : 43,
                                    active: false, visible: state != .hide, sensitive: state != .disable)
    }

    func bounds(_ path: String) throws -> DesktopRect {
        if path == "root" { return DesktopRect(x: 0, y: 0, width: change == .wrongSize ? 950 : 960, height: 540) }
        return DesktopRect(x: 50, y: change == .move ? 70 : 50, width: 100, height: 60)
    }

    func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) -> Bool {
        lock.withLock {
            hits += 1
            return changesAtHit != hits && window == "root" && control == (changed == .replace ? "new" : "first")
                && point == DesktopPoint(x: 101, y: 80)
        }
    }
}

/// One button in the top left area, plus a panel with enough buttons to
/// overflow the whole window. Only the first can be reached through area A.
private final class CrowdedControls: Controls, @unchecked Sendable {
    override func children(of path: String?, limit: Int) throws -> [String] {
        if path == "root" { return ["first"] + (0..<128).map(String.init) }
        return try super.children(of: path, limit: limit)
    }

    override func bounds(_ path: String) throws -> DesktopRect {
        guard let n = Int(path) else { return try super.bounds(path) }
        return DesktopRect(x: 270 + 40 * Double(n % 16), y: 40 + 54 * Double(n / 16), width: 32, height: 32)
    }

    override func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) -> Bool {
        if Int(control) != nil { return true }
        return super.hit(window: window, control: control, at: point, role: role)
    }
}

private final class ListControls: Controls, LinuxButtonNaming, @unchecked Sendable {
    init() { super.init(role: .selectableItem) }

    override func children(of path: String?, limit: Int) throws -> [String] {
        if path == "first" { return change == .replace ? ["newLabel"] : ["label"] }
        if path == "root" { return ["first"] }
        return try super.children(of: path, limit: limit)
    }

    override func facts(_ path: String) throws -> LinuxAccessibleFacts {
        if path == "label" || path == "newLabel" {
            let kind: LinuxAccessibleFacts.Kind = change == .changeRole ? .control(.button) : .decoration
            return LinuxAccessibleFacts(kind: kind, nativeRole: 5, active: false, visible: true, sensitive: true)
        }
        return try super.facts(path)
    }

    override func hit(window: String, control: String, at point: DesktopPoint, role: TargetControlRole) -> Bool {
        if role == .button { return control == "label" && change == .changeRole }
        return role == .selectableItem && control == "first" && point == DesktopPoint(x: 101, y: 80)
    }

    func buttonName(_ path: String, nativeRole: UInt32) throws -> String? {
        if path != "label" || change != .changeRole { Issue.record("read a list item's name") }
        return "Button"
    }
}

final class NamedControls: Controls, LinuxButtonNaming, @unchecked Sendable {
    private let access = NSLock()
    private var title: String? = "Sávé"
    private var calls = 0
    private var protected = false
    private var protectOnRead = false
    private var stalled = false
    let reading = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    var requests: Int { access.withLock { calls } }

    func rename(_ value: String?) { access.withLock { title = value } }
    func stallName() { access.withLock { stalled = true } }
    func addPassword(duringName: Bool = false) {
        access.withLock {
            protected = !duringName
            protectOnRead = duringName
        }
    }

    override func children(of path: String?, limit: Int) throws -> [String] {
        var nodes = try super.children(of: path, limit: limit)
        if path == "root", access.withLock({ protected }) { nodes.append("password") }
        return nodes
    }

    override func facts(_ path: String) throws -> LinuxAccessibleFacts {
        if path == "password" {
            return .init(kind: .protectedInput, nativeRole: 90, active: false, visible: true, sensitive: true)
        }
        return try super.facts(path)
    }

    func buttonName(_ path: String, nativeRole: UInt32) throws -> String? {
        if access.withLock({ stalled }) {
            reading.signal()
            _ = resume.wait(timeout: .now() + 2)
        }
        return access.withLock {
            calls += 1
            if protectOnRead { protected = true }
            return title
        }
    }
}

private final class ShiftProbe: LinuxSelectionShiftProbe {
    let neutral: Bool
    let held: @Sendable (Bool) -> Bool
    init(neutral: Bool = true, held: @escaping @Sendable (Bool) -> Bool = { _ in true }) {
        self.neutral = neutral
        self.held = held
    }
    func isNeutral() -> Bool { neutral }
    func hasOnlyShift(waitForPress: Bool) -> Bool { held(waitForPress) }
}

@Suite("Linux Quick Mode")
struct LinuxQuickTests {
    private func texts(_ app: AppRig) -> [String] {
        app.drawing.compactMap { if case .text(let label) = $0 { label.string } else { nil } }
    }

    private func open(_ controls: Controls, pointer: WindowsPointerActionsPreference? = nil,
                      makeShiftProbe: (@Sendable () -> (any LinuxSelectionShiftProbe)?)? = nil) throws -> AppRig {
        let app = try AppRig(windowSource: FrontWindow(), pointerActions: pointer,
                             quickConnect: { pid, _ in pid == 42 ? controls : nil }, makeShiftProbe: makeShiftProbe)
        app.tap(100) // Right Alt
        try #require(app.eventually(1) { texts(app).contains("A") }, "Missing label, saw \(texts(app))")
        #expect(app.kernel.grabbed == [Rig.board])
        return app
    }

    @Test func labelAloneOnlyPreviewsAndSpaceConfirmsOneClick() throws {
        let controls = Controls(), app = try open(controls)
        app.tap(Key.a)
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.space)
        try #require(app.eventually(1) { app.mouse.sent.contains("up") })
        #expect(app.mouse.sent == ["move", "down", "up"])
        #expect(app.mouse.position == DesktopPoint(x: 501, y: 380))
        #expect(controls.hitCount >= 3)
        #expect(app.eventually { app.phase == .ready })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func altTabRetiresAQuickLabelBeforeTheNextApplicationReceivesSpace() throws {
        let app = try open(Controls())
        app.tap(Key.a)
        app.edge(56, true)
        app.tap(15)
        app.edge(56, false)
        app.tap(Key.space)
        #expect(app.eventually { app.phase == .ready && app.drawing.isEmpty })
        #expect(app.mouse.sent.isEmpty && app.kernel.grabbed.isEmpty)
        #expect(app.kernel.desktop.log.suffix(6) == ["56 down", "15 down", "15 up", "56 up", "57 down", "57 up"])
    }

    @Test func selectableItemNeedsOneFreshLabelAndNeverAdvertisesAnUnsupportedRange() throws {
        let app = try open(ListControls())
        app.tap(Key.a)
        #expect(!texts(app).joined().lowercased().contains("extend selection"))
        app.tap(15) // Tab would arm a Shift-click on macOS.
        try #require(app.eventually { texts(app).joined().contains("Range selection unavailable") })
        app.tap(Key.space)
        #expect(app.mouse.sent.isEmpty && app.phase == .previewing)
        app.tap(Key.a)
        app.tap(Key.space)
        #expect(app.eventually { app.mouse.sent == ["move", "down", "up"] })
        #expect(app.eventually { app.phase == .ready })
    }

    private func extend(_ app: AppRig) throws {
        app.tap(Key.a)
        try #require(app.eventually { texts(app).joined().contains("Tab to extend selection") })
        app.tap(15)
        try #require(app.eventually { texts(app).joined().contains("Extend selection") })
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func rangeSelectionHoldsOnlyShiftForOnePrimaryClick() throws {
        let app = try open(ListControls(), makeShiftProbe: { ShiftProbe() })
        try extend(app)
        app.tap(Key.space)
        try #require(app.eventually { app.mouse.sent.last == "shift-up" }, "Got \(app.mouse.sent)")
        #expect(app.mouse.sent == ["move", "shift-down", "down", "up", "shift-up"])
        #expect(app.eventually { app.phase == .ready })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func tabAgainReturnsToSingleSelectionAndEscapeCancels() throws {
        for cancel in [true, false] {
            let app = try open(ListControls(), makeShiftProbe: { Issue.record("unexpected Shift"); return nil })
            try extend(app)
            if cancel { app.tap(Key.esc) }
            else {
                app.tap(15)
                try #require(app.eventually { texts(app).joined().contains("Tab to extend selection") })
                app.tap(Key.space)
            }
            #expect(app.eventually { app.phase == .ready })
            #expect(app.mouse.sent == (cancel ? [] : ["move", "down", "up"]))
        }
    }

    @Test func missingProbeOrNonNeutralKeyboardCannotFallBackToAPlainClick() throws {
        for missing in [true, false] {
            let app = try open(ListControls(), makeShiftProbe: { missing ? nil : ShiftProbe(neutral: false) })
            try extend(app)
            app.tap(Key.space)
            try #require(app.eventually { app.mouse.sent == ["move"] })
            app.settle()
            #expect(app.mouse.sent == ["move"])
        }
    }

    @Test func missingAcknowledgementOrNewModifierReleasesShiftWithoutPressing() throws {
        for acknowledged in [true, false] {
            let app = try open(ListControls(), makeShiftProbe: { ShiftProbe { waiting in waiting && acknowledged } })
            try extend(app)
            app.tap(Key.space)
            try #require(app.eventually { app.mouse.sent.last == "shift-up" })
            #expect(app.mouse.sent == ["move", "shift-down", "shift-up"])
        }
    }

    @Test func theFinalLiveControlCheckRunsAfterShift() throws {
        for change in [Controls.Change.move, .disable, .replace, .inactive] {
            let controls = ListControls()
            let app = try open(controls, makeShiftProbe: {
                ShiftProbe { waiting in
                    if !waiting { controls.set(change) }
                    return true
                }
            })
            try extend(app)
            app.tap(Key.space)
            try #require(app.eventually { app.mouse.sent.last == "shift-up" })
            #expect(controls.change == change)
            #expect(app.mouse.sent == ["move", "shift-down", "shift-up"])
        }
    }

    @Test func cancellingWhileAwaitingShiftOnlySendsTheRelease() throws {
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let app = try open(ListControls(), makeShiftProbe: {
            ShiftProbe { waiting in
                if waiting { entered.signal(); _ = resume.wait(timeout: .now() + 2) }
                return true
            }
        })
        defer { resume.signal() }
        try extend(app)
        app.tap(Key.space)
        try #require(entered.wait(timeout: .now() + 1) == .success)
        app.tap(Key.esc)
        resume.signal()
        try #require(app.eventually { app.mouse.sent.last == "shift-up" })
        #expect(app.mouse.sent == ["move", "shift-down", "shift-up"])
    }

    @Test func aRowWithAnEmbeddedActionLabelsTheActionOnly() throws {
        let controls = ListControls()
        controls.set(.changeRole)
        let app = try open(controls)
        #expect(!texts(app).contains("S"))
        app.tap(Key.a)
        app.tap(Key.space)
        #expect(app.eventually { app.mouse.sent == ["move", "down", "up"] })
    }

    @Test func changedItemContentsCannotAuthorizeAnOldLabel() throws {
        for change in [Controls.Change.replace, .changeRole] {
            let controls = ListControls(), app = try open(controls)
            app.tap(Key.a)
            app.mouse.setOnReading { controls.set(change) }
            app.tap(Key.space)
            try #require(app.eventually { controls.change == change })
            app.settle()
            #expect(app.mouse.sent == ["move"])
            app.tap(Key.esc)
        }
    }

    @Test func badgesStayReadableOverButtonTextWithoutCoveringTheWindow() throws {
        let app = try open(Controls())
        #expect(!app.drawing.contains { if case .edgeGlow = $0 { true } else { false } })
        let backgrounds = app.drawing.compactMap { command -> WindowsDrawRect? in
            if case .fillRoundedRect(let box, _, let color) = command {
                #expect(color.alpha >= 0.9)
                return box
            }
            return nil
        }
        #expect(backgrounds.count == 2)
        #expect(backgrounds.allSatisfy { $0.height < 100 })
        #expect(app.drawing.contains {
            if case .text(let label) = $0 { return label.string == "A" && label.color.alpha >= 0.9 }
            return false
        })
        app.tap(Key.esc)
    }

    private func search(_ controls: NamedControls) throws -> AppRig {
        let app = try open(controls)
        try #require(app.eventually(1) { texts(app).contains { $0.lowercased().contains("search") } })
        app.tap(53) // Slash
        app.tap(Key.s)
        app.tap(Key.a)
        try #require(texts(app).contains { $0.lowercased().contains("search sa") }, "saw \(texts(app))")
        #expect(!texts(app).contains { $0.contains("Sávé") })
        #expect(app.mouse.sent.isEmpty)
        return app
    }

    @Test func searchingAButtonCheckboxOrRadioNeedsFreshSpaceAndFreshName() throws {
        for role in [TargetControlRole.button, .checkBox, .radioButton] {
            let controls = NamedControls(role: role), app = try search(controls)
            app.tap(Key.space)
            try #require(app.eventually(1) { app.mouse.clicks == 1 })
            #expect(app.mouse.sent == ["move", "down", "up"])
            #expect(controls.requests >= 3)
        }
    }

    @Test func backspaceCorrectsSearchAndAnEmptySearchReturnsToLabels() throws {
        let controls = NamedControls(), app = try search(controls)
        app.tap(Key.d)
        #expect(texts(app).contains { $0.contains("No matches") })
        app.tap(14)
        #expect(texts(app).contains("A"))
        for _ in 0..<3 { app.tap(14) }
        #expect(texts(app).contains { $0.contains("Type a label") || $0.contains("[/] Search") }, "saw \(texts(app))")
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
    }

    @Test func anIdenticallyFoldedButDifferentNameCanNeverAuthorizeAClick() throws {
        let controls = NamedControls(), app = try search(controls)
        controls.rename("Save")
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.sent.isEmpty && controls.requests == 2)
        app.tap(Key.esc)
    }

    @Test func nameDisappearingOrPasswordAppearingAfterTheMoveRefusesButtonDown() throws {
        for addPassword in [false, true] {
            let controls = NamedControls(), app = try search(controls)
            app.mouse.setOnReading {
                if addPassword { controls.addPassword() } else { controls.rename(nil) }
            }
            app.tap(Key.space)
            app.settle()
            #expect(app.mouse.sent == ["move"])
            app.tap(Key.esc)
        }
    }

    @Test func noNameRequestsForFieldsLinksOrSelectedValues() throws {
        for role in [TargetControlRole.textField, .link, .menuButton, .popUpButton] {
            let controls = NamedControls(role: role), app = try open(controls)
            #expect(controls.requests == 0)
            #expect(!texts(app).contains { $0.lowercased().contains("search") })
            app.tap(Key.esc)
        }
    }

    @Test func passwordBeforeOrDuringReadDropsAllSearchButKeepsTheLabels() throws {
        for duringName in [false, true] {
            let controls = NamedControls()
            controls.addPassword(duringName: duringName)
            let app = try open(controls)
            app.settle()
            #expect(controls.requests == (duringName ? 1 : 0))
            #expect(!texts(app).contains { $0.lowercased().contains("search") })
            #expect(texts(app).contains("A"))
            app.tap(Key.esc)
        }
    }

    @Test func slowOptionalNameCannotDelayLabelsOrLoseTheTypedSelection() throws {
        let controls = NamedControls()
        controls.stallName()
        defer { controls.resume.signal() }
        let app = try open(controls)
        try #require(controls.reading.wait(timeout: .now() + 1) == .success)
        app.tap(Key.a)
        try #require(texts(app).contains { $0.contains("Checking controls") })
        app.tap(Key.space)
        #expect(app.mouse.sent.isEmpty)
        Thread.sleep(forTimeInterval: 0.1) // past the optional name budget
        controls.resume.signal()
        try #require(app.eventually(1) {
            texts(app).contains { $0.contains("Typed A") && !$0.contains("Checking controls") }
        })
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.space)
        try #require(app.eventually(1) { app.mouse.clicks == 1 })
        #expect(controls.requests == 1)
    }

    @Test func escapeDuringNameLookupReleasesAllKeyboardsAndDiscardsTheResult() throws {
        let controls = NamedControls()
        controls.stallName()
        defer { controls.resume.signal() }
        let app = try open(controls)
        try #require(controls.reading.wait(timeout: .now() + 1) == .success)
        app.tap(Key.esc)
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        controls.resume.signal()
        app.settle()
        #expect(app.drawing.isEmpty && app.mouse.sent.isEmpty)
    }

    @Test func overlongAndMultilineNamesAreNotOffered() throws {
        for name in [String(repeating: "x", count: QuickModeSearch.maximumNameLength + 1), "Save\nCopy"] {
            let controls = NamedControls()
            controls.rename(name)
            let app = try open(controls)
            app.settle()
            #expect(controls.requests == 1)
            #expect(!texts(app).contains { $0.lowercased().contains("search") })
            app.tap(Key.esc)
        }
    }

    @Test func oldLabelsCannotAuthorizeAChangedControlOrWindow() throws {
        for change in [Controls.Change.move, .replace, .disable, .hide, .changeRole, .inactive, .twoWindows, .wrongSize] {
            let controls = Controls(), app = try open(controls)
            app.tap(Key.a)
            controls.set(change)
            app.tap(Key.space)
            app.settle()
            #expect(app.mouse.sent.isEmpty, "submitted for \(String(describing: change))")
            app.tap(Key.esc)
        }
    }

    @Test func hitLossAfterMovingCannotPostAPress() throws {
        let controls = Controls(), app = try open(controls)
        app.mouse.setOnReading { controls.set(.replace) }
        app.tap(Key.a)
        app.tap(Key.space)
        app.settle()
        #expect(controls.change == .replace)
        #expect(app.mouse.sent == ["move"])
        app.tap(Key.esc)
    }

    @Test func previewModeKeepsTheMouseStill() throws {
        let controls = Controls()
        let app = try open(controls, pointer: .init(savedOn: false, save: { _ in true }, show: { _ in }))
        app.tap(Key.a)
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.sent.isEmpty)
        #expect(controls.hitCount == 1)
        app.tap(Key.esc)
    }

    @Test func aFailedProbeStaysRefused() throws {
        let controls = Controls(), app = try open(controls)
        controls.blockHit(3) // discovery and confirmation pass, submission probe refuses
        app.tap(Key.a)
        app.tap(Key.space)
        app.settle()
        #expect(controls.hitCount == 3)
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
    }

    @Test func discoveryRacingEscapeCannotReturnOldLabels() throws {
        let started = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        let controls = Controls()
        let app = try AppRig(windowSource: FrontWindow(), quickConnect: { _, _ in
            started.signal()
            _ = proceed.wait(timeout: .now() + 1)
            return controls
        })
        app.tap(100)
        try #require(started.wait(timeout: .now() + 1) == .success)
        app.tap(Key.esc)
        #expect(app.phase == .ready)
        #expect(app.kernel.grabbed.isEmpty)
        proceed.signal()
        app.settle()
        #expect(app.phase == .ready && app.drawing.isEmpty)
        #expect(app.mouse.sent.isEmpty && controls.hitCount == 0)
    }

    @Test func noLabelsFromAPartialOrCyclicScan() throws {
        for change in [Controls.Change.incomplete, .cycle] {
            let controls = Controls()
            controls.set(change)
            let app = try AppRig(windowSource: FrontWindow(), quickConnect: { _, _ in controls })
            app.tap(100)
            try #require(app.eventually(1) { texts(app).contains { $0.contains("incomplete") } })
            #expect(controls.hitCount == 1 && !texts(app).contains("A"))
            app.tap(Key.a)
            app.tap(Key.space)
            #expect(app.mouse.sent.isEmpty)
            app.tap(Key.esc)
        }
    }

    @Test func tabChoosesAnAreaInACrowdedWindowAndBackspaceRestoresTheWholeWindow() throws {
        let controls = CrowdedControls()
        let app = try AppRig(windowSource: FrontWindow(), quickConnect: { _, _ in controls })
        app.tap(100)
        func has(_ phrase: String) -> Bool { texts(app).contains { $0.contains(phrase) } }
        try #require(app.eventually(1) { has("Too many controls") })
        for attempt in 0..<2 {
            app.tap(15) // Tab
            try #require(app.eventually(1) { has("Choose an area") && texts(app).contains("Y") })
            app.tap(Key.a)
            try #require(app.eventually(1) { texts(app).contains("A") && !texts(app).contains("Y") })
            if attempt == 0 {
                app.tap(14)
                try #require(app.eventually(1) { has("Too many controls") })
            }
        }
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.a)
        app.tap(Key.space)
        try #require(app.eventually(1) { app.mouse.clicks == 1 })
        #expect(app.mouse.position == DesktopPoint(x: 501, y: 380))
    }

    @Test func tabCanRetireALoadingCatalogAndEmptyAreasCannotClick() throws {
        let ready = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        let controls = Controls()
        let app = try AppRig(windowSource: FrontWindow(), quickConnect: { _, _ in
            ready.signal()
            _ = proceed.wait(timeout: .now() + 1)
            return controls
        })
        defer { proceed.signal() }
        app.tap(100)
        try #require(ready.wait(timeout: .now() + 1) == .success)
        app.tap(15)
        try #require(app.eventually(1) { texts(app).contains("Y") })
        app.tap(Key.s) // the only button lives in A
        proceed.signal()
        proceed.signal()
        try #require(app.eventually(1) { texts(app).contains { $0.contains("No supported controls") } })
        #expect(controls.hitCount == 0 && !texts(app).contains("A"))
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.esc)
    }

    @Test func scrollEndsContinuousQuickButLeavesAnOrdinaryPreview() throws {
        let app = try open(Controls(role: .checkBox))
        app.kernel.pointer(.scroll)
        app.read()
        #expect(app.phase == .previewing)
        app.tap(48) // B
        try #require(texts(app).contains { $0.contains("Repeat checkboxes") })
        app.kernel.pointer(.scroll)
        app.read()
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func rightAltChordDoesNotOpenOrQueryControls() throws {
        let controls = Controls()
        let app = try AppRig(windowSource: FrontWindow(), quickConnect: { _, _ in controls })
        app.edge(100, true)
        app.tap(Key.a)
        app.edge(100, false)
        app.settle()
        #expect(app.phase == .ready && app.drawing.isEmpty)
        #expect(controls.hitCount == 0 && app.kernel.grabbed.isEmpty)
    }

    @Test func openingQuickByShortcutWaitsForNeutralAndUsesTheWindowProvider() throws {
        let controls = Controls()
        let app = try AppRig(windowSource: FrontWindow(), quickConnect: { _, _ in controls },
                             customConfiguration: LinuxShortcutTests.configuration("quickActivation"))
        app.edge(Key.leftCtrl, true)
        app.edge(Key.leftShift, true)
        app.tap(Key.m)
        app.edge(Key.leftShift, false)
        #expect(app.kernel.grabbed.isEmpty && !app.windows!.isObserving && controls.hitCount == 0)
        app.edge(Key.leftCtrl, false)
        try #require(app.eventually(1) { self.texts(app).contains("A") })
        #expect(app.kernel.grabbed == [Rig.board] && app.mouse.sent.isEmpty)
        app.tap(Key.esc)
        #expect(app.eventually(1) { app.phase == .ready && !app.windows!.isObserving })
    }

    @Test func repeatedCheckboxesRequireANewLabelAndConfirmation() throws {
        let controls = Controls(role: .checkBox), app = try open(controls)
        app.tap(48)
        app.tap(Key.a)
        app.tap(Key.space)
        try #require(app.eventually { app.mouse.clicks == 1 && texts(app).contains("A") })
        app.tap(Key.space)
        app.settle()
        #expect(app.mouse.clicks == 1)
        app.tap(Key.a)
        app.tap(Key.space)
        #expect(app.eventually(1) { app.mouse.clicks == 2 && !app.mouse.isPressed })
        app.tap(Key.esc)
    }
}
