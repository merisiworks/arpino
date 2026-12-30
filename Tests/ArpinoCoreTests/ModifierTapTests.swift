import Testing
@testable import ArpinoCore

/// In the default settings, a tap of the right Command key opens the grid, and one of the right Option key opens Quick
/// Mode. For what a tap does while a mode is open, see `ModeChangeTests`.
@Suite("Taps of a modifier key")
struct ModifierTapTests {
    private let stage = RuntimeStage(
        .testing.withTaps(grid: .oneCommandTap, quick: .oneOptionTap), displays: .twoDisplays)

    // MARK: What a tap opens

    @Test("One tap opens the grid on the display where the pointer is", arguments: [(1_400.0, 1), (1_500, 2)])
    func grid(x: Double, display: UInt32) {
        stage.pointer.location = DesktopPoint(x: x, y: 100)
        stage.tap(.oneCommandTap)
        #expect(stage.frame?.content == .grid(.fullGrid) && stage.frame?.geometry.scope == .display)
        #expect(stage.frame?.geometry.display.id == display)
    }

    @Test("Another tap opens Quick Mode in the front window")
    func quickMode() throws {
        stage.tap(.oneOptionTap)
        #expect(stage.frame == nil)
        let window = try stage.windows.latest().find()
        #expect(stage.frame?.quickMode != nil && stage.frame?.geometry == window.geometry)
    }

    /// The person taps with one finger and types with another one.
    @Test("The very next key already belongs to the grid")
    func nextKey() {
        stage.runtime.handleTap(.oneCommandTap)
        #expect(stage.runtime.handleKey(.down("A")) == .consume)
        #expect(stage.frame?.stage == .rowSelected)
    }

    @Test("A tap that the settings do not name does nothing")
    func unknownTap() {
        let stage = RuntimeStage(.testing.withTaps(grid: .twoOptionTaps))
        for tap in [.oneOptionTap, .oneCommandTap, .twoCommandTaps] as [ModifierActivationGesture] { stage.tap(tap) }
        stage.expectAtRest()
        #expect(stage.screen.events.isEmpty)
        stage.tap(.twoOptionTaps)
        #expect(stage.frame?.content == .grid(.fullGrid))
    }

    // MARK: Between the display and the front window

    @Test("In an open grid, its tap goes to the front window and back to the display, and the overlay says so")
    func otherScope() throws {
        stage.tap(.oneCommandTap)
        #expect(stage.frame?.statusText.contains("Tap Right Command again for the front window") == true)
        stage.tap(.oneCommandTap)
        #expect(stage.frame == nil, "the grid closes at once")

        try stage.windows.latest().find()
        #expect(stage.frame?.geometry.scope == .window)
        #expect(stage.frame?.statusText.contains("Tap Right Command again for the whole display") == true)
        // The second of two quick taps is a double tap.
        stage.tap(.twoCommandTaps)
        #expect(stage.frame?.geometry.scope == .display && stage.frame?.content == .grid(.fullGrid))
        #expect(stage.windows.all.count == 1)
    }

    @Test("Once a letter is typed, the overlay says no more about that tap, but it still works")
    func otherScopeAfterALetter() throws {
        stage.tap(.oneCommandTap)
        stage.tap("A")
        #expect(stage.frame?.statusText.contains("again for") == false)
        stage.tap(.oneCommandTap)
        try stage.windows.latest().find()
        #expect(stage.frame?.geometry.scope == .window && stage.frame?.stage == .fullGrid)
    }

    // MARK: A bad moment

    /// Why no tap can open anything.
    enum Hindrance: CaseIterable {
        case pause, lostPermission, secureTyping, keyRecording, quit
        /// Arpino has just lost the permission and does not know it yet.
        case unknownLossOfPermission

        func begin(on stage: RuntimeStage) {
            switch self {
            case .pause: stage.runtime.setPaused(true)
            case .lostPermission: stage.runtime.handleSafetyFailure(.permissionLost)
            case .secureTyping: stage.secureTypingIsOn.value = true
            case .keyRecording: stage.runtime.setKeyRecording(true)
            case .quit: stage.runtime.prepareForTermination { _ in }
            case .unknownLossOfPermission: stage.hasPermission.value = false
            }
        }
    }

    @Test("While Arpino cannot open anything, a tap does nothing", arguments: Hindrance.allCases)
    func hindered(by hindrance: Hindrance) {
        hindrance.begin(on: stage)
        stage.tap(.oneCommandTap)
        #expect(stage.press("A") == .passThrough)
        #expect(stage.frame == nil && stage.screen.events.isEmpty)
    }

    @Test("The first tap after a password has been typed counts")
    func afterAPassword() {
        stage.secureTypingIsOn.value = true
        stage.runtime.protectedInputDidBegin()
        stage.tap(.oneCommandTap)
        #expect(stage.frame == nil)
        stage.secureTypingIsOn.value = false
        stage.tap(.oneCommandTap)
        #expect(stage.frame?.content == .grid(.fullGrid))
    }
}
