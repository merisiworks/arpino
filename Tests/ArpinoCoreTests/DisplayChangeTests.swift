import Testing
@testable import ArpinoCore

/// On which display the grid opens, and how it goes to another one.
@Suite("The grid on several displays")
struct DisplayChangeTests {
    @Test("The grid opens where the pointer is. If macOS does not say that, it opens on the main display", arguments: [
        (DesktopPoint(x: 100, y: 100), 1), (DesktopPoint(x: 1_300, y: 100), 2), (DesktopPoint(x: 3_599, y: 799), 3),
        (nil, 3),
    ] as [(DesktopPoint?, UInt32)])
    func opening(pointer: DesktopPoint?, display: UInt32) {
        let stage = RuntimeStage(displays: threeDisplays)
        stage.pointer.location = pointer
        stage.openGrid()
        #expect(stage.frame?.geometry.scope == .display && stage.frame?.geometry.display.id == display)
    }

    @Test("macOS is asked where the pointer is only for the keys of a mode, so that typing never waits for the answer")
    func pointerRead() {
        let reads = Locked(0)
        let runtime = AppRuntime(
            safetyKernel: SafetyKernel.withoutOutput(), overlayPresenter: RecordingOverlayPresenter(),
            pointerLocation: {
                reads.increment()
                return nil
            })
        runtime.start(environment: .ready)
        runtime.tap("A")
        #expect(reads.value == 0)
        _ = runtime.handleKey(.shortcutDown)
        #expect(reads.value == 1)
        // The press and the release can both act. A repeat does nothing here, and Escape does the same everywhere.
        for event in [KeyEvent.down("A"), .repeated("A"), .up("A")] { _ = runtime.handleKey(event) }
        #expect(reads.value == 3)
        runtime.tap("Escape")
        runtime.tap("A")
        #expect(reads.value == 3)
    }

    @Test("The bracket keys go to the next display on the right or on the left, round and round")
    func roundAndRound() {
        let stage = RuntimeStage(displays: threeDisplays)
        stage.openGrid()
        var displays: [UInt32?] = []
        for key in ["RightBracket", "RightBracket", "RightBracket", "LeftBracket", "LeftBracket"] {
            stage.tap(key)
            displays.append(stage.frame?.geometry.display.id)
        }
        #expect(displays == [2, 3, 1, 3, 2])
    }

    @Test("The grid on the next display begins anew. Only the chosen click stays")
    func nextDisplay() throws {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.openGrid()
        stage.tap("PageDown", "V", "A", "RightBracket")
        let frame = try #require(stage.frame)
        #expect(frame.content == .grid(.fullGrid) && frame.selectedRegion == nil)
        #expect(frame.action == .click(.secondary, .two))
        stage.tap("A", "Return")
        #expect(stage.pointer.primitives == .click(.secondary, count: 2, at: DesktopPoint(x: 2_160, y: 28)))
        stage.expectAtRest()
    }

    @Test("With one display, the bracket keys do nothing", arguments: ["LeftBracket", "RightBracket"])
    func oneDisplay(key: String) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A")
        let frame = stage.frame
        stage.tap(key)
        #expect(stage.frame == frame)
    }

    @Test("While a click is on its way, the grid does not go to another display")
    func duringAClick() {
        let stage = RuntimeStage(displays: .twoDisplays)
        stage.openGrid()
        stage.pointer.once(.preparing) { stage.meanwhile(.down("RightBracket")) }
        stage.tap("Return")
        #expect(stage.pointer.primitives == .click(at: DesktopPoint(x: 720, y: 450)))
        stage.expectAtRest()
    }
}

/// Three displays of 1200 by 800 points beside each other. The last one is the main display.
private let threeDisplays = DisplaySnapshot(
    generation: 11,
    displays: (0..<3).map {
        DisplayDescriptor(id: $0 + 1, frame: DesktopRect(x: Double($0) * 1_200, y: 0, width: 1_200, height: 800))
    },
    mainDisplayID: 3)
