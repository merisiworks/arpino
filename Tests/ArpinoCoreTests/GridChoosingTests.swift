import Testing
@testable import ArpinoCore

/// From the whole grid to one spot, and back. What a key does at the spot is in `GridClickTests`.
@Suite("Choosing a spot in the grid")
struct GridChoosingTests {
    // MARK: The letters

    @Test("Each letter leaves less to choose from: a row, then a cell, then a spot", arguments: everyDepth)
    func letters(_ letters: String) throws {
        let stage = stage(after: letters), frame = try #require(stage.frame)
        let grid = GridEngine.after(letters).snapshot
        #expect(frame.content == .grid(grid.stage) && frame.layout == GridFrameLayout(grid))
        #expect(frame.selectedRegion == grid.selectedRegion && frame.reticle == grid.reticle.map(frame.geometry.mark))
    }

    @Test("In fast typing, the next letter can go down before the last one is up")
    func overlappingLetters() {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.press("A")
        stage.press("Y")
        stage.release("A")
        stage.press("H")
        stage.release("Y")
        #expect(stage.frame?.stage == .resolved && stage.pointer.events.isEmpty)
        stage.release("H")
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("Fast typing does not have to wait for the overlay")
    func lateOverlay() {
        let stage = RuntimeStage()
        stage.holdFrames()
        stage.openGrid()
        stage.tap("A", "Y", "H")
        #expect(stage.frame?.stage == .resolved && stage.pointer.events.isEmpty)
        stage.showFrames()
        #expect(stage.pointer.primitives == .click(at: spot))
        stage.expectAtRest()
    }

    @Test("However long a key is held, it counts once", arguments: ["S", "Delete", "PageUp", "PageDown", "V", "B"])
    func heldKey(key: String) {
        let stage = stage(after: "A")
        stage.press(key)
        let frame = stage.frame
        for _ in 0..<3 { #expect(stage.send(.repeated(key)) == .consume) }
        stage.release(key)
        #expect(stage.frame == frame)
    }

    @Test("The status says Release to click only while a key is down that will click", arguments: ["H", "Space"])
    func releaseInTheStatus(key: String) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press(key)
        #expect(stage.frame?.statusText.hasPrefix("Release to click") == true)
        stage.tap("Delete")
        #expect(stage.frame?.statusText.contains("Release") == false)
    }

    @Test("The hints name the keys that the settings file gives")
    func namesOfTheKeys() throws {
        let stage = RuntimeStage(try .testing(["actions.confirm": "Space", "actions.click": "F8"]))
        stage.openGrid()
        #expect(stage.frame?.statusText.hasPrefix("Type a row key · F8 to click · Space: Click") == true)
    }

    @Test("A key that means nothing here changes nothing", arguments: everyDepth)
    func otherKeys(letters: String) {
        let stage = stage(after: letters), frame = stage.frame
        stage.tap("1", "P", "Home")
        #expect(stage.frame == frame && stage.phase == .modeOpen)
    }

    // MARK: Back

    @Test("Delete goes back one letter at a time")
    func delete() {
        let stage = stage(after: "ASD")
        for letters in ["AS", "A", "", ""] {
            stage.tap("Delete")
            #expect(stage.frame?.layout == GridFrameLayout(GridEngine.after(letters).snapshot))
            #expect(stage.frame?.selectedRegion == GridEngine.after(letters).snapshot.selectedRegion)
        }
        let frame = stage.frame
        stage.tap("Delete")
        #expect(stage.frame == frame, "the overlay stays as it is")
    }

    /// A slash means nothing in the grid. So Delete does not wait behind it.
    @Test("Delete also takes back a key that is still down", arguments: ["H", "Return", "Space"], [false, true])
    func deleteWhileAKeyIsDown(key: String, comesAfterASlash: Bool) {
        let stage = RuntimeStage()
        stage.openGrid()
        stage.tap("A", "Y")
        stage.press(key)
        if comesAfterASlash { stage.tap("Slash") }
        // V does nothing while a key is down that will click. After Delete, there is none.
        stage.tap("Delete", "V")
        let frame = stage.frame
        #expect(frame?.stage == .cellSelected)
        #expect(frame?.action == .click(.primary, .two))
        stage.advance(by: .seconds(1))
        stage.release(key)
        #expect(stage.frame == frame && stage.pointer.requests.isEmpty)
    }

    @Test("Escape closes the grid, however much is chosen", arguments: everyDepth)
    func escape(letters: String) {
        let stage = stage(after: letters)
        #expect(stage.press("Escape") == .consume)
        #expect(stage.phase == .ready && stage.frame == nil)
        #expect(stage.release("Escape") == .consume)
        stage.expectAtRest()
    }

    // MARK: Helpers

    /// The grid after these letters. Clicks are off, so that the last letter only shows its spot.
    private func stage(after letters: String) -> RuntimeStage {
        let stage = RuntimeStage(clicksAreOn: false)
        stage.openGrid()
        for letter in letters { stage.tap(String(letter)) }
        return stage
    }
}

/// Nothing is chosen, a row, a cell of it, or a spot of that cell.
private let everyDepth = ["", "A", "AY", "AYH"]

/// The spot of A, Y and H on the display of 1440 by 900 points.
private let spot = DesktopPoint(x: 1384, y: 21)
