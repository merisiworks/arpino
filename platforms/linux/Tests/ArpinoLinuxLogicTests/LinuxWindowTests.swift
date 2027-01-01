import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Synchronization
import Testing
@testable import ArpinoLinuxLogic

final class FrontWindow: LinuxWindowSource, @unchecked Sendable {
    static let frame = DesktopRect(x: 400, y: 300, width: 960, height: 540)
    private let lock = NSLock()
    private var observation: (Int32, @Sendable () -> Void)?
    private let beforeRead: @Sendable () -> Void
    private let frame: DesktopRect?
    private let coveredAfter: Int
    private var targets = [DesktopPoint]()
    private var cursorTargets = [DesktopPoint]()
    var checked: [DesktopPoint] { lock.withLock { targets } }
    var expectedReadings: [DesktopPoint] { lock.withLock { cursorTargets } }
    var isWatching: Bool { lock.withLock { observation != nil } }

    init(frame: DesktopRect? = FrontWindow.frame, coveredAfter: Int = .max,
         beforeRead: @escaping @Sendable () -> Void = {}) {
        self.frame = frame
        self.coveredAfter = coveredAfter
        self.beforeRead = beforeRead
    }

    func watch(_ id: Int32, changed: @escaping @Sendable () -> Void) -> DesktopRect? {
        lock.withLock { observation = (id, changed) }
        beforeRead()
        return frame
    }

    func check(_ id: Int32, at point: DesktopPoint, cursorAt: DesktopPoint?) -> DesktopRect? {
        lock.withLock {
            targets.append(point)
            if let cursorAt { cursorTargets.append(cursorAt) }
            return observation?.0 == id && targets.count <= coveredAfter ? frame : nil
        }
    }

    func client(_ id: Int32) -> LinuxWindowClient? {
        lock.withLock {
            guard observation?.0 == id, let frame else { return nil }
            return LinuxWindowClient(pid: 42, frame: frame)
        }
    }

    func unwatch(_ id: Int32) { lock.withLock { if observation?.0 == id { observation = nil } } }
    func moved() { lock.withLock { observation?.1 }?() }
}

@Suite("Linux Window Grid")
struct LinuxWindowTests {
    private static let first = LinuxOutput(name: "DP-1", modeWidth: 1920, modeHeight: 1080,
                                          logicalX: 0, logicalY: 0, logicalWidth: 1920, logicalHeight: 1080)
    private static let second = LinuxOutput(name: "DP-2", modeWidth: 3840, modeHeight: 2160,
                                           logicalX: 1920, logicalY: 100, logicalWidth: 2648, logicalHeight: 1490)

    private func resolve(_ rect: DesktopRect, outputs: [LinuxOutput] = [first, second]) -> LinuxWindowGeometry.Resolution {
        let layout = LinuxDisplayLayout(outputs: outputs)!
        let snapshot = WindowsDisplayMapper.snapshot(monitors: layout.monitors, generation: 8, desktopContextGeneration: 3)!
        return LinuxWindowGeometry.resolve(frame: rect, layout: layout, snapshot: snapshot, id: 12)
    }

    @Test func mixedScaleWithANonzeroOriginUsesTheCorrectDisplayAndPixel() throws {
        let frame = DesktopRect(x: 2134.5, y: 305.25, width: 800, height: 504.5)
        guard case .available(let geometry) = resolve(frame) else { Issue.record("valid window refused"); return }
        #expect(geometry.entry.output.name == "DP-2")
        let bounds = geometry.targetFrame
        let center = try #require(geometry.destination(DesktopPoint(
            x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2)))
        #expect(abs(center.x - 2534.5) < 0.5)
        #expect(abs(center.y - 557.5) < 0.5)
        #expect(geometry.destination(DesktopPoint(x: bounds.maxX, y: bounds.y)) == nil)
        #expect(geometry.destination(WindowsPhysicalPixel(x: 500, y: 500)) == nil)
        #expect(geometry.authority.activeWindowCandidate?.desktopContextGeneration == 3)
    }

    @Test func bracketKeysChangeDisplayAndKeepTheWindowOnItsOwnOutput() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.second, Self.first]))
        let window = FrontWindow()
        let app = try AppRig(windowSource: window, layout: layout)
        try #require(app.openGrid())
        try #require(app.eventually { app.drawingOutput == Self.first.name })
        app.tap(27) // RightBracket
        try #require(app.eventually { app.drawingOutput == Self.second.name })
        app.tap(26) // LeftBracket
        try #require(app.eventually { app.drawingOutput == Self.first.name })
        app.tap(27)
        try #require(app.eventually { app.drawingOutput == Self.second.name })
        app.tap(Key.rightCtrl)
        #expect(app.eventually { window.isWatching && app.drawingOutput == Self.first.name })
        app.tap(Key.esc)
        #expect(app.eventually { app.drawingOutput == nil })
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func clipsAtTheScreenEdgeButNeverGuessesAcrossScreens() {
        guard case .available(let clipped) = resolve(DesktopRect(x: -90, y: 0, width: 200, height: 250)) else {
            Issue.record("visible part refused"); return
        }
        #expect(clipped.targetFrame == DesktopRect(x: 0, y: 0, width: 110, height: 250))
        guard case .failure(.spanningDisplays) = resolve(DesktopRect(x: 1500, y: 120, width: 700, height: 400))
        else { Issue.record("a spanning window was accepted"); return }
        for bad in [DesktopRect(x: 1, y: 2, width: 20, height: 600),
                    DesktopRect(x: .nan, y: 0, width: 700, height: 400),
                    DesktopRect(x: -800, y: 0, width: 100, height: 200)] {
            guard case .failure(.unavailable) = resolve(bad) else { Issue.record("accepted \(bad)"); continue }
        }
    }

    private func openWindow(_ app: AppRig) throws {
        try #require(app.openGrid())
        app.tap(Key.rightCtrl)
        try #require(app.eventually(1) { app.phase == .previewing && app.windows?.isObserving == true })
        #expect(app.kernel.grabbed == [Rig.board])
    }

    @Test func secondTapScopesTheOverlayAndThirdTapRestoresTheWholeDisplay() throws {
        let window = FrontWindow(), app = try AppRig(windowSource: window)
        try openWindow(app)
        #expect(app.drawing.contains { if case .fillRoundedRect(let r, _, _) = $0 { r.x == 400 && r.y == 300 && r.width == 960 && r.height == 540 } else { false } })
        app.tap(Key.rightCtrl)
        #expect(app.eventually { app.phase == .previewing && !window.isWatching })
        #expect(app.drawing.contains { if case .fillRoundedRect(let r, _, _) = $0 { r.width == 1920 && r.height == 1080 } else { false } })
        app.tap(Key.esc)
        #expect(app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func theMacPerimeterFollowsTheWindowAndDisappearsOnSelectionOrFreeMode() throws {
        let app = try AppRig(windowSource: FrontWindow())
        try openWindow(app)
        let list = app.drawing
        guard list.count > 2, case .fillRoundedRect(let panel, _, _) = list[0],
              case .edgeGlow(let rect, let radius, let depth, let opacity, let colors) = list[1],
              case .strokeRoundedRect = list[2] else {
            Issue.record("Missing glow between backdrop and grid"); return
        }
        #expect(rect == panel && rect == WindowsDrawRect(x: 400, y: 300, width: 960, height: 540))
        #expect(radius == 12 && depth == 16 && opacity == 0.36)
        #expect(colors == VisualEdgeGlow.palette.compactMap(WindowsDrawColor.init(hex:)))
        func hasGlow() -> Bool { app.drawing.contains { if case .edgeGlow = $0 { true } else { false } } }
        app.tap(Key.a)
        #expect(app.eventually { !app.drawing.isEmpty && !hasGlow() })
        app.tap(Key.esc)
        try #require(app.openGrid())
        #expect(hasGlow())
        app.tap(Key.m)
        #expect(app.eventually { !hasGlow() })
        app.tap(Key.esc)
    }

    @Test func gridInstructionsClearTheLastRowAndBottomRightSelection() throws {
        for (w, h, logicalWidth, logicalHeight) in [(1024, 600, 1024, 600), (1280, 720, 1280, 720),
            (1920, 1080, 1280, 720), (1920, 1080, 1920, 1080), (3840, 2160, 2649, 1490)] {
            let output = LinuxOutput(name: "desk", modeWidth: Int32(w), modeHeight: Int32(h),
                                     logicalX: 0, logicalY: 0, logicalWidth: Int32(logicalWidth),
                                     logicalHeight: Int32(logicalHeight))
            let layout = try #require(LinuxDisplayLayout(outputs: [output]))
            let app = try AppRig(layout: layout)
            func labelsAndStatus() -> [WindowsDrawText] {
                app.drawing.compactMap { if case .text(let text) = $0 { text } else { nil } }
            }
            func check(_ count: Int) throws {
                try #require(app.eventually { labelsAndStatus().count == count + 1 })
                let labels = labelsAndStatus()
                let status = try #require(labels.last).box
                #expect(status.width > 0 && status.height >= 16 && status.x >= 0 && status.y >= 0)
                #expect(status.maxX <= Double(w) && status.maxY <= Double(h))
                let covered = labels.dropLast().filter {
                    let box = $0.box
                    return box.maxX > status.x && box.x < status.maxX && box.maxY > status.y && box.y < status.maxY
                }
                #expect(covered.isEmpty)
            }
            try #require(app.openGrid())
            try check(256)
            app.tap(21) // Y, last row
            try check(16)
            app.tap(21) // Y, last column
            try #require(app.eventually { (labelsAndStatus().first?.box.x ?? 0) > Double(w) * 0.9 })
            try check(16)
            app.tap(Key.esc)
        }
    }

    @Test func windowStatusPrefersAboveThenBelowThenBetweenGridRows() throws {
        func status(_ frame: DesktopRect) throws -> WindowsDrawRect {
            let app = try AppRig(windowSource: FrontWindow(frame: frame))
            try openWindow(app)
            defer { app.tap(Key.esc) }
            let text = try #require(app.drawing.compactMap { command -> WindowsDrawText? in
                if case .text(let text) = command, text.string.hasPrefix("Window · ") { return text }
                return nil
            }.last)
            #expect(text.box.x >= 0 && text.box.maxX <= 1920 && text.box.y >= 0 && text.box.maxY <= 1080)
            return text.box
        }
        let above = try status(FrontWindow.frame)
        #expect(above.maxY < FrontWindow.frame.y)
        let below = try status(DesktopRect(x: 0, y: 0, width: 240, height: 300))
        #expect(below.y > 300)
        let inside = try status(DesktopRect(x: 0, y: 0, width: 1920, height: 1080))
        #expect(inside.maxY < 1080 && inside.y > 900)
    }

    @Test func aimingAndConfirmingInTheWindowUsesItsOriginAndChecksAgainBeforePress() throws {
        let window = FrontWindow(), app = try AppRig(windowSource: window)
        try openWindow(app)
        app.tap(Key.a); app.tap(Key.s)
        #expect(app.mouse.sent.isEmpty)
        app.tap(Key.space)
        try #require(app.eventually(1) { app.phase == .ready })
        #expect(app.mouse.sent == ["move", "down", "up"])
        #expect(window.checked.count == 2)
        #expect(window.expectedReadings == [app.mouse.position])
        #expect(abs(app.mouse.position.x - 580) <= 1)
        #expect(abs(app.mouse.position.y - 334) <= 1)
        #expect(window.checked.allSatisfy { FrontWindow.frame.contains($0) })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test(arguments: [0, 1])
    func coveredBeforeOrAfterTheMoveNeverClicks(_ allowedChecks: Int) throws {
        let window = FrontWindow(coveredAfter: allowedChecks), app = try AppRig(windowSource: window)
        try openWindow(app)
        app.tap(Key.a); app.tap(Key.s); app.tap(Key.space)
        try #require(app.eventually(1) { app.phase == .ready && !window.isWatching })
        app.read()
        #expect(app.mouse.sent == (allowedChecks == 0 ? [] : ["move"]))
        #expect(app.kernel.grabbed.isEmpty)
    }

    @Test func focusOrGeometryChangeRetiresTheGridAndReleasesTheKeyboard() throws {
        let window = FrontWindow(), app = try AppRig(windowSource: window)
        try openWindow(app)
        window.moved()
        #expect(app.eventually { app.phase == .ready && app.drawing.isEmpty })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
        app.tap(Key.space)
        #expect(app.mouse.sent.isEmpty)
        #expect(app.kernel.desktop.log.suffix(2) == ["57 down", "57 up"])
    }

    @Test(arguments: [false, true])
    func aPhysicalPressReturnsTypingToTheDesktop(_ windowGrid: Bool) throws {
        let window = FrontWindow(), app = try AppRig(windowSource: window)
        if windowGrid { try openWindow(app) } else { try #require(app.openGrid()) }
        app.tap(Key.a)
        #expect(app.rounds.isWatchingPointers)
        app.kernel.pointer(.scroll)
        app.kernel.pointer(.button(index: 2, isDown: false))
        app.read()
        #expect(app.phase == .previewing && app.kernel.grabbed == [Rig.board])
        app.kernel.pointer(.button(index: 0, isDown: true))
        app.kernel.pointer(.button(index: 0, isDown: false))
        app.read()
        #expect(app.eventually { app.phase == .ready && app.drawing.isEmpty && !window.isWatching })
        #expect(app.kernel.grabbed.isEmpty && !app.rounds.isWatchingPointers)
        app.tap(Key.a)
        #expect(app.kernel.desktop.log.suffix(2) == ["30 down", "30 up"])
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func aLostMousePressCannotLeaveAnUncommittedGridOpen() throws {
        let app = try AppRig()
        try #require(app.openGrid())
        app.kernel.pointer(nil)
        app.read()
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func noActiveWindowLeavesNoSessionOrWaitingGrab() throws {
        let app = try AppRig(windowSource: FrontWindow(frame: nil))
        try #require(app.openGrid())
        app.tap(Key.rightCtrl)
        #expect(app.eventually(1) { app.phase == .ready && app.windows?.isObserving == false })
        app.read()
        #expect(app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func lateWindowCannotReopenAfterInputWhileWaiting() throws {
        let barrier = DispatchSemaphore(value: 0)
        let window = FrontWindow { _ = barrier.wait(timeout: .now() + 1) }
        let app = try AppRig(windowSource: window)
        try #require(app.openGrid())
        app.tap(Key.rightCtrl)
        try #require(app.eventually(0.1) { window.isWatching })
        #expect(app.kernel.grabbed == [Rig.board])
        app.tap(Key.esc)
        barrier.signal()
        #expect(app.eventually(1) { !window.isWatching })
        app.read()
        #expect(app.phase == .ready)
        #expect(app.kernel.grabbed.isEmpty)
        #expect(app.mouse.sent.isEmpty)
    }

    @Test func onlyAConfirmedGuidedSuggestionCanConstrainADisplayGridPress() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.first]))
        let window = FrontWindow()
        let provider = LinuxWindowProvider(source: window, layout: { layout }, now: { 1 })
        let display = WindowsDisplayMapper.logicalFrame(of: layout.monitors[0])
        let lease = try #require(provider.guidanceWindow(in: display))
        let outside = WindowsPhysicalPixel(x: 4, y: 5)
        #expect(!provider.isObserving && provider.permitsPress(at: outside))
        #expect(window.checked.isEmpty)
        try #require(lease.arm())
        #expect(!provider.permitsPress(at: outside))
        #expect(provider.permitsPress(at: WindowsPhysicalPixel(x: 550, y: 500)))
        #expect(window.expectedReadings.count == 1)
        lease.finish()
        #expect(!lease.arm() && provider.permitsPress(at: outside))
    }

    @Test func rescalingAnotherOutputRetiresAnUnmovedWindowAndItsProof() throws {
        let original = try #require(LinuxDisplayLayout(outputs: [Self.first, Self.second]))
        let current = Mutex<LinuxDisplayLayout?>(original)
        let snapshot = try #require(WindowsDisplayMapper.snapshot(
            monitors: original.monitors, generation: 2, desktopContextGeneration: 3))
        let provider = LinuxWindowProvider(source: FrontWindow(), layout: { current.withLock { $0 } }, now: { 5 })
        let acquired = Mutex<(any RuntimeWindowSessionAuthorizing)?>(nil)
        let answer = Mutex<(any RuntimeWindowSubmissionAuthorizing)?>(nil)
        let done = DispatchSemaphore(value: 0)
        let task = provider.acquire(in: snapshot, invalidated: { done.signal() }) { result in
            if case .available(let session) = result { acquired.withLock { $0 = session } }
            done.signal()
        }
        defer { task.cancel() }
        try #require(done.wait(timeout: .now() + 1) == .success)
        let session = try #require(acquired.withLock { $0 })
        session.prepareSubmission(target: DesktopPoint(x: 800, y: 500)) { proof in
            answer.withLock { $0 = proof }
            done.signal()
        }
        try #require(done.wait(timeout: .now() + 1) == .success)
        let proof = try #require(answer.withLock { $0 })
        #expect(proof.isCurrent)
        var second = Self.second
        second.logicalWidth = second.modeWidth
        second.logicalHeight = second.modeHeight
        current.withLock { $0 = LinuxDisplayLayout(outputs: [Self.first, second]) }
        #expect(!session.isCurrent && !proof.isCurrent)
        provider.displaysChanged()
        current.withLock { $0 = original }
        #expect(done.wait(timeout: .now() + 1) == .success)
        #expect(!session.isCurrent && !proof.isCurrent && !provider.isObserving)
    }

    @Test func aProofExpiresFromTheStartOfTheReadAndDoesNotSurviveASecondRead() throws {
        let layout = try #require(LinuxDisplayLayout(outputs: [Self.first]))
        let snapshot = try #require(WindowsDisplayMapper.snapshot(
            monitors: layout.monitors, generation: 2, desktopContextGeneration: 3))
        let window = FrontWindow(), done = DispatchSemaphore(value: 0)
        let clock = Mutex<UInt64>(1)
        let provider = LinuxWindowProvider(source: window, layout: { layout }, now: { clock.withLock { $0 } })
        nonisolated(unsafe) var acquired: (any RuntimeWindowSessionAuthorizing)?
        let task = provider.acquire(in: snapshot, invalidated: {}) { result in
            if case .available(let session) = result { acquired = session }
            done.signal()
        }
        defer { task.cancel() }
        try #require(done.wait(timeout: .now() + 1) == .success)
        let session = try #require(acquired)
        func confirm() throws -> any RuntimeWindowSubmissionAuthorizing {
            nonisolated(unsafe) var answer: (any RuntimeWindowSubmissionAuthorizing)?
            session.prepareSubmission(target: DesktopPoint(x: 800, y: 500)) { answer = $0; done.signal() }
            try #require(done.wait(timeout: .now() + 1) == .success)
            return try #require(answer)
        }
        let first = try confirm(), second = try confirm()
        #expect(!first.isCurrent && second.isCurrent)
        clock.withLock { $0 += 149_999_999 }
        #expect(second.isCurrent)
        clock.withLock { $0 += 1 }
        #expect(!second.isCurrent)
        let third = try confirm()
        window.moved()
        #expect(!third.isCurrent && !session.isCurrent && !provider.isObserving)
    }
}

@Suite("KWin window questions")
struct LinuxWindowInquiryTests {
    // The test transport answers synchronously, just as soon as the inquiry
    // releases its lock. Avoid a cycle through its stored onAsk closure.
    private final class Transport: @unchecked Sendable {
        weak var inquiry: LinuxWindowInquiry?
    }

    @Test func onlyTheRightQuestionAndWatchCanAnswerOrInvalidate() throws {
        let frame = FrontWindow.frame
        let transport = Transport()
        nonisolated(unsafe) var calls = [String](), first = 0, second = 0
        let inquiry = LinuxWindowInquiry {
            guard let inquiry = transport.inquiry, let question = inquiry.take() else { Issue.record("lost question"); return }
            calls.append(question.command)
            #expect(inquiry.take() == nil)
            inquiry.answer(question.number - 1, frame: nil)
            inquiry.answer(question.number, frame: frame)
        }
        transport.inquiry = inquiry
        let target = DesktopPoint(x: 440.5, y: 456.75)
        #expect(inquiry.watch(4) { first += 1 } == frame)
        inquiry.unwatch(4)
        #expect(inquiry.watch(5) { second += 1 } == frame)
        inquiry.invalidate(4)
        inquiry.unwatch(4)
        #expect(inquiry.check(4, at: target) == nil)
        #expect(inquiry.check(5, at: target, cursorAt: DesktopPoint(x: 441, y: 457)) == frame)
        inquiry.invalidate()
        inquiry.invalidate(5)
        #expect(first == 0 && second == 1)
        #expect(inquiry.check(5, at: target) == nil)
        #expect(calls == ["1 watch 4", "2 end 4", "3 watch 5", "4 check 5 440.5 456.75 441.0 457.0"])
    }

    @Test func failedHitTestsCannotChangeTheWatchedClient() throws {
        let frame = FrontWindow.frame, transport = Transport()
        let client = try #require(LinuxWindowClient(pid: 11, frame: frame))
        let other = try #require(LinuxWindowClient(pid: 12, frame: frame))
        let inquiry = LinuxWindowInquiry {
            guard let inquiry = transport.inquiry, let question = inquiry.take() else { return }
            if question.number == 2 { inquiry.answer(2, frame: nil) }
            else {
                let replaced = (3...4).contains(question.number)
                inquiry.answer(question.number, frame: frame, client: replaced ? other : client)
            }
        }
        transport.inquiry = inquiry
        let target = DesktopPoint(x: 440, y: 456)
        #expect(inquiry.watch(1, changed: {}) == frame)
        for _ in 0..<3 {
            #expect(inquiry.check(1, at: target) == nil)
            #expect(inquiry.client(1) == client)
        }
        #expect(inquiry.check(1, at: target) == frame)
    }

    private func scaledDesktop() throws -> LinuxDisplayLayout {
        try #require(LinuxDisplayLayout(outputs: [Int32(0), 1920].map { x in
            LinuxOutput(name: "Panel-\(x)", modeWidth: 3840, modeHeight: 2160, logicalX: x, logicalY: 0,
                        logicalWidth: 1920, logicalHeight: 1080)
        }))
    }

    @Test func focusTargetsUseKWinCoordinatesAndPreserveTheWindowObservation() throws {
        let transport = Transport(), frame = FrontWindow.frame
        let client = try #require(LinuxWindowClient(pid: 12, frame: frame))
        let layout = try scaledDesktop()
        let pixel = WindowsPhysicalPixel(x: layout.entries[1].monitor.monitorRect.left + 3456, y: 900)
        let point = try #require(layout.logicalPoint(of: pixel))
        #expect((3648..<3649).contains(point.x) && (450..<451).contains(point.y))
        let inquiry = LinuxWindowInquiry(limit: 0.01) {
            guard let inquiry = transport.inquiry, let question = inquiry.take() else { return }
            if [1, 3, 4].contains(question.number) {
                #expect(question.command == "\(question.number) target 0 \(point.x) \(point.y)")
                if question.number == 4 { return } // Timeout grants no exception.
                inquiry.answer(question.number, frame: nil)
            } else {
                inquiry.answer(question.number, frame: frame, client: client)
            }
        }
        transport.inquiry = inquiry
        #expect(inquiry.focusTarget(at: .init(x: -1, y: 0), in: layout) == nil)
        #expect(inquiry.focusTarget(at: pixel, in: layout) == 1)
        #expect(inquiry.watch(5, changed: {}) == frame)
        #expect(inquiry.focusTarget(at: pixel, in: layout) == 3)
        #expect(inquiry.focusTarget(at: pixel, in: layout) == nil)
        #expect(inquiry.client(5) == client)
        #expect(inquiry.check(5, at: DesktopPoint(x: 440.5, y: 456.75)) == frame)
    }

    @Test func windowQuestionsTakePriorityOverFocusTargets() throws {
        let layout = try scaledDesktop(), transport = Transport(), frame = FrontWindow.frame
        let pixel = WindowsPhysicalPixel(x: 170, y: 220)
        let inquiry = LinuxWindowInquiry {
            guard let inquiry = transport.inquiry, let question = inquiry.take() else { return }
            switch question.number {
            case 1:
                // A watch starts while the pointer worker is asking for a target.
                #expect(inquiry.watch(4, changed: {}) == frame)
            case 2:
                #expect(question.command == "2 watch 4")
                #expect(inquiry.focusTarget(at: pixel, in: layout) == nil)
                inquiry.answer(1, frame: nil) // Late reply to the cancelled question.
                inquiry.answer(2, frame: frame)
            case 3:
                #expect(inquiry.check(4, at: DesktopPoint(x: 420, y: 320)) == frame)
            case 4:
                #expect(question.command == "4 check 4 420.0 320.0")
                inquiry.answer(4, frame: frame)
            default: Issue.record("Unexpected question")
            }
        }
        transport.inquiry = inquiry
        #expect(inquiry.focusTarget(at: pixel, in: layout) == nil)
        #expect(inquiry.focusTarget(at: pixel, in: layout) == nil)
    }

    @Test func aLateAnswerCannotSatisfyANewRequest() throws {
        let transport = Transport()
        let inquiry = LinuxWindowInquiry(limit: 0.005) {
            guard let inquiry = transport.inquiry, let question = inquiry.take(), question.number > 1 else { return }
            inquiry.answer(1, frame: FrontWindow.frame)
            inquiry.answer(question.number, frame: nil)
        }
        transport.inquiry = inquiry
        #expect(inquiry.watch(1, changed: {}) == nil)
        #expect(inquiry.watch(2, changed: {}) == nil)
    }
}
