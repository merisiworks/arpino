import Testing
@testable import ArpinoCore

// What a key does in the running app when the settings give it another job in Free Mode.

private extension RuntimeStage {
    /// The settings with these values. Clicks are off, so a key shows its job and nothing moves.
    convenience init(_ values: [SettingsPlace: JSONValue]) throws {
        self.init(try .testing(values), clicksAreOn: false)
    }

    /// What the held keys do, as the overlay shows it. Nil if Free Mode is not open.
    var held: FreeModeHeldKeys? { frame?.freeMode?.keys }
}

private extension FreeModeHeldKeys {
    /// Only one key is held, and it has this job.
    init(_ job: FreeModeJob) {
        self.init()
        switch job {
        case .move(let direction): heldDirections = [direction]
        case .speed(let speed): heldSpeedModifiers = [speed]
        case .scroll(let direction): heldScrollDirections = [direction]
        case .button(let button): heldButton = button
        }
    }
}

/// Up and down change places, and so do the slowest and the fastest speed.
private let swappedKeys: [SettingsPlace: JSONValue] = [
    "freeMode.keys.up": "S", "freeMode.keys.down": "W", "freeMode.keys.slow": "Semicolon", "freeMode.keys.fast8x": "J",
]

@Test("In Free Mode each key does the job that the settings give it. A key without a job goes to the app", arguments: [
    [:],
    swappedKeys,
    // The directions and the speeds change places.
    [
        "freeMode.keys.up": "J", "freeMode.keys.down": "K", "freeMode.keys.left": "L",
        "freeMode.keys.right": "Semicolon", "freeMode.keys.slow": "W", "freeMode.keys.fast2x": "S",
        "freeMode.keys.fast4x": "A", "freeMode.keys.fast8x": "D",
    ],
    // Every job gets a new key, and none of the default keys is left.
    [
        "freeMode.keys.up": "ArrowUp", "freeMode.keys.down": "ArrowDown", "freeMode.keys.left": "ArrowLeft",
        "freeMode.keys.right": "ArrowRight", "freeMode.keys.slow": "T", "freeMode.keys.fast2x": "Y",
        "freeMode.keys.fast4x": "H", "freeMode.keys.fast8x": "C", "freeMode.keys.scrollUp": "U",
        "freeMode.keys.scrollDown": "I", "freeMode.keys.scrollLeft": "O", "freeMode.keys.scrollRight": "P",
        "freeMode.keys.leftButton": "Return", "freeMode.keys.rightButton": "Quote",
        "freeMode.keys.middleButton": "Minus", "freeMode.keys.backButton": "LeftBracket",
        "freeMode.keys.forwardButton": "RightBracket", "drag": .null,
    ],
] as [[SettingsPlace: JSONValue]])
func customKeysInFreeMode(values: [SettingsPlace: JSONValue]) throws {
    let stage = try RuntimeStage(values)
    let keys = stage.environment.settings.freeMode.keys
    let usedKeys = FreeModeJob.allCases.map { keys[$0] }
    let freeKeys = FreeModeJob.allCases.map { FreeModeKeys.defaults[$0] }.filter { !usedKeys.contains($0) }

    // While no mode is open, Arpino takes none of them.
    for key in usedKeys + freeKeys {
        #expect(stage.press(key) == .passThrough, "\(key)")
        #expect(stage.release(key) == .passThrough, "\(key)")
    }

    stage.openFreeMode()
    #expect(stage.held == FreeModeHeldKeys())
    for (job, key) in zip(FreeModeJob.allCases, usedKeys) {
        #expect(stage.press(key) == .consume, "\(key)")
        #expect(stage.held == FreeModeHeldKeys(job), "\(key)")
        #expect(stage.release(key) == .consume, "\(key)")
        #expect(stage.held == FreeModeHeldKeys(), "\(key)")
    }
    for key in freeKeys {
        #expect(stage.press(key) == .passThrough, "\(key)")
        #expect(stage.held == FreeModeHeldKeys(), "\(key)")
        #expect(stage.release(key) == .passThrough, "\(key)")
    }
}

@Test("A key that is down while the settings give it a new job does nothing until it is pressed again")
func keyIsDownWhileItsJobChanges() throws {
    let stage = try RuntimeStage([:])
    stage.openFreeMode()
    for key in ["W", "J"] { #expect(stage.press(key) == .consume) }
    #expect(stage.held?.heldDirections == [.up])
    #expect(stage.held?.heldSpeedModifiers == [.slow])
    stage.tap("Escape")

    let changed = stage.environment.with(\.settings, try .testing(swappedKeys)).with(\.configurationGeneration, 8)
    #expect(stage.runtime.adoptEnvironmentIfIdle(changed))
    stage.openFreeMode()
    #expect(stage.held == FreeModeHeldKeys())
    // The app in front never saw the press, so it must not see the release.
    for key in ["J", "W"] { #expect(stage.release(key) == .consume) }
    #expect(stage.held == FreeModeHeldKeys())

    for key in ["W", "J"] { #expect(stage.press(key) == .consume) }
    #expect(stage.held?.heldDirections == [.down])
    #expect(stage.held?.heldSpeedModifiers == [.fast8])
}
