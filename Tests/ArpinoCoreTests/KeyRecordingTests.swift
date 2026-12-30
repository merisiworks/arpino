import Testing
@testable import ArpinoCore

/// While a person records a key in Settings, every key belongs to the Settings window. The rest of the time the window
/// takes nothing from Arpino, so a new setting can be tried at once.
@Suite("Recording a key in Settings")
struct KeyRecordingTests {
    private let stage = RuntimeStage(.testing.withTaps(quick: .oneOptionTap))

    @Test("While a key is recorded, no shortcut and no tap opens a mode. Afterwards they work again")
    func recording() {
        stage.runtime.setKeyRecording(true)
        #expect(stage.press("Space", [.shift, .command]) == .passThrough && stage.release("Space") == .passThrough)
        stage.tap(.oneOptionTap)
        #expect(stage.frame == nil && stage.windows.all.isEmpty && stage.statuses == [.ready])

        stage.runtime.setKeyRecording(false)
        #expect(stage.press("Space", [.shift, .command]) == .consume && stage.release("Space") == .consume)
        #expect(stage.status == .modeOpen)
    }

    @Test("An open mode closes first, and a button that is down comes up")
    func openMode() {
        let stage = DragKind.toggle.begin()
        #expect(stage.pointer.heldButtons == [.primary])
        stage.runtime.setKeyRecording(true)
        stage.settle()
        stage.expectAtRest()
    }

    @Test("A window that Arpino still searches opens no mode either")
    func windowSearch() throws {
        stage.tap(.oneOptionTap)
        #expect(try stage.windows.latest().isRunning)
        stage.runtime.setKeyRecording(true)
        #expect(stage.windows.all.allSatisfy { $0.isCancelled })
        stage.expectAtRest()
    }

    @Test("A key that went down during the recording belongs to Settings until its release, also if a mode opens")
    func heldKey() {
        stage.runtime.setKeyRecording(true)
        #expect(stage.press("A") == .passThrough)
        stage.runtime.setKeyRecording(false)
        stage.openGrid()
        // macOS repeats a key that is down.
        #expect(stage.send(.repeated("A")) == .passThrough && stage.release("A") == .passThrough)
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    @Test("A pause, its end and new settings change nothing about the recording", arguments: [true, false])
    func changesMeanwhile(isPaused: Bool) {
        let runtime = stage.runtime
        runtime.setKeyRecording(true)
        if isPaused { [true, false].forEach(runtime.setPaused) }
        #expect(runtime.adoptEnvironmentIfIdle(stage.environment.with(\.configurationGeneration, 8)))
        #expect(stage.press("Space", [.shift, .command]) == .passThrough && stage.release("Space") == .passThrough)
        runtime.setKeyRecording(false)
        stage.openGrid()
        #expect(stage.status == .modeOpen)
    }
}
