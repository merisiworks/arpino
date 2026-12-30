import Testing
@testable import ArpinoCore

@Test("The hint of Free Mode names every key with its job")
func freeModeKeyHint() throws {
    #expect(OverlayFreeMode.keyHint(for: .defaults) == "WASD to move · M , to scroll · . / to scroll sideways"
        + " · J K L ; for speed · Space R E Q F for the buttons · G for the grid")

    // A name with a space in it needs commas around it.
    let own = try RuntimeSettings.testing([
        "freeMode.keys.up": "ArrowUp", "freeMode.keys.right": "Quote", "freeMode.keys.scrollUp": "U",
        "freeMode.keys.scrollDown": "P", "drag": .null,
    ])
    #expect(OverlayFreeMode.keyHint(for: own.freeMode.keys, exitKey: own.clickAndExitKey)
        == "Up Arrow, A, S, ' to move · U P to scroll · . / to scroll sideways"
        + " · J K L ; for speed · Space R E Q F for the buttons · Return to click and close · G for the grid")
}
