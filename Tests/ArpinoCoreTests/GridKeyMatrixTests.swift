import Foundation
import Testing
@testable import ArpinoCore

/// The 16 keys that choose in the grid. People change them, for example because the firmware of their keyboard has
/// another layout.
@Suite("The keys that choose in the grid")
struct GridKeyMatrixTests {
    /// G and the scroll keys of Free Mode choose here. A, S and D do not.
    static let own = GridKeyMatrix([
        ["G", "O", "N", "1"],
        ["H", "J", "K", "L"],
        ["2", "3", "4", "5"],
        ["Comma", "Period", "Slash", "I"],
    ])!

    /// The person's own grid with another key at its first place.
    private func own(startingWith key: String) -> [[String]] {
        var rows = Self.own.rows
        rows[0][0] = key
        return rows
    }

    /// These keys as the settings file has them.
    private func values(_ rows: [[String]]) -> [SettingsPlace: JSONValue] {
        // N is one of them, so another key has to right-click.
        ["grid.keys": .array(rows.map { .string($0.joined(separator: " ")) }), "actions.rightClick": "F5"]
    }

    // MARK: Which keys

    @Test("The default keys are A to semicolon and Q to Y, in this order")
    func defaults() {
        let matrix = GridKeyMatrix.defaults
        #expect(matrix.rows == [
            ["A", "S", "D", "F"], ["G", "H", "J", "K"], ["L", "Semicolon", "Q", "W"], ["E", "R", "T", "Y"],
        ])
        #expect(matrix.keys.map { matrix.index(of: $0) } == Array(0..<16))
        #expect(matrix.index(of: "Space") == nil)
    }

    @Test("A grid has four rows of four different keys")
    func shape() {
        #expect(GridKeyMatrix(Array(Self.own.rows.prefix(3))) == nil)
        #expect(GridKeyMatrix(Self.own.rows.map { $0 + ["Y"] }) == nil)
        #expect(GridKeyMatrix(own(startingWith: "H")) == nil)
        // These have sixteen different keys, but not four in each of four rows.
        #expect(GridKeyMatrix(Self.own.rows + [Self.own.rows[0]]) == nil)
        #expect(GridKeyMatrix([["G", "O", "N"], ["1", "H", "J", "K", "L"]] + Self.own.rows[2...]) == nil)
    }

    @Test("A key can choose if it prints a character and does nothing else in the grid")
    func keysThatCanChoose() throws {
        #expect(try ArpinoSettings.with(values(Self.own.rows)).runtime.gridKeys == Self.own)
        for key in ["P", "Backslash", "Minus", "9", "S"] {
            #expect(try ArpinoSettings.with(values(own(startingWith: key))).runtime.gridKeys.keys[0] == key)
        }
        let cannotChoose = ["F1", "Return", "ArrowUp", "Space", "LeftBracket", "B", "C", "M", "V", "Z", "U"]
        for key in cannotChoose + ["H"] {
            #expect(throws: SettingsProblems.self, "\(key)") { try ArpinoSettings.with(values(own(startingWith: key))) }
        }
    }

    // MARK: What they choose

    @Test("A key at another place chooses what the default key at that place chooses")
    func places() {
        var standard = GridEngine(), own = GridEngine(keyMatrix: Self.own)
        #expect(!own.handle(.selectionKey("A")).accepted)
        for (key, ownKey) in [("D", "N"), ("H", "J"), ("Y", "I")] {
            _ = standard.handle(.selectionKey(key))
            _ = own.handle(.selectionKey(ownKey))
            #expect(own.snapshot.selectedRegion == standard.snapshot.selectedRegion)
            #expect(own.snapshot.reticle == standard.snapshot.reticle)
        }
        #expect(own.snapshot.stage == .resolved)
    }

    @Test("Each label shows the keys to press, at every step")
    func labels() {
        var grid = GridEngine(keyMatrix: Self.own)
        let first = GridFrameLayout(grid.snapshot).cells
        #expect(first.count == 256)
        #expect(first.prefix(5).map(\.label) == ["GG", "GO", "GN", "G1", "GH"])
        #expect(first.last?.label == "II")
        #expect(first.first { $0.row == 12 && $0.column == 1 }?.label == ",O")
        for key in ["Comma", "O"] {
            _ = grid.handle(.selectionKey(key))
            #expect(GridFrameLayout(grid.snapshot).cells.map(\.label) == [
                "G", "O", "N", "1", "H", "J", "K", "L", "2", "3", "4", "5", ",", ".", "/", "I",
            ])
        }
    }

    @Test("The smaller grid of a window uses the first keys")
    func windowGrid() {
        var grid = GridEngine(gridResolution: GridResolution(columns: 6, rows: 4), keyMatrix: Self.own)
        #expect(GridFrameLayout(grid.snapshot).cells.prefix(6).map(\.label) == ["GG", "GO", "GN", "G1", "GH", "GJ"])
        #expect(!grid.handle(.selectionKey("H")).accepted, "H is the fifth row, and there are four")
        #expect(grid.handle(.selectionKey("1")).accepted)
    }

    // MARK: In the running app

    @Test("The person's own keys choose, in the grid, after Free Mode and in Quick Mode. The default ones do nothing")
    func runningApp() throws {
        let stage = RuntimeStage(.testing.with(\.gridKeys, Self.own))
        stage.openGrid()
        let frame = stage.frame
        #expect(stage.press("A") == .consume && stage.release("A") == .consume)
        #expect(stage.frame == frame)
        stage.tap("Period")
        #expect(stage.frame?.selectedRegion?.y == 13.0 / 16)

        // In Free Mode, W still moves up, and G goes back to the grid. There it chooses.
        stage.tap("M")
        #expect(stage.press("W") == .consume)
        stage.release("W")
        stage.tap("G", "Delete")
        #expect(stage.frame?.stage == .fullGrid)
        stage.tap("G")
        #expect(stage.frame?.selectedRegion?.y == 0)
        stage.tap("Escape")

        try stage.openQuickMode()
        #expect(stage.frame?.quickMode?.hints.map(\.text) == ["G"])
    }

    @Test("If Slash is one of them, it begins no search. Like the other letters, it chooses only labels on screen")
    func slash() throws {
        let stage = RuntimeStage(.testing.with(\.gridKeys, Self.own))
        let controls = ManualControlSearches.Controls(count: 16, names: ["Save"])
        try stage.openQuickMode(controls)
        #expect(stage.labels.contains("/"))
        // It can still be meant for the labels of before.
        stage.runtime.pageScrolled()
        try stage.controls.latest().find(controls)
        stage.tap("Slash")
        #expect(stage.chosenLabel == nil && !stage.quickStatus.contains("name"))
        stage.advance(by: .milliseconds(400))
        stage.tap("Slash")
        #expect(stage.chosenLabel == "/")
    }

    @Test("A key that no longer chooses can do something else")
    func releasedKey() throws {
        let stage = RuntimeStage(try .testing(values(Self.own.rows).merging(["actions.nextAction": "T"]) { $1 }))
        stage.openGrid()
        #expect(stage.frame?.action == .primaryClick)
        stage.tap("T")
        #expect(stage.frame?.action == .move)
    }

    @Test("New keys begin with the next grid, and a key that is still held does nothing there")
    func newKeysWhileOneIsHeld() {
        let stage = RuntimeStage()
        // A is the last key here, and the first one in the default grid.
        let rows = [["S", "D", "F", "G"], ["H", "J", "K", "L"], ["Semicolon", "Q", "W", "E"], ["R", "T", "Y", "A"]]
        let changed = stage.environment
            .with(\.settings.gridKeys, GridKeyMatrix(rows)!).with(\.configurationGeneration, 8)
        stage.openGrid()
        #expect(!stage.runtime.adoptEnvironmentIfIdle(changed))
        stage.press("A")
        #expect(stage.frame?.selectedRegion?.y == 0)
        stage.tap("Escape")

        #expect(stage.runtime.adoptEnvironmentIfIdle(changed))
        stage.openGrid()
        #expect(stage.send(.repeated("A")) == .consume && stage.release("A") == .consume)
        #expect(stage.frame?.stage == .fullGrid)
        stage.tap("A")
        #expect(stage.frame?.selectedRegion?.y == 15.0 / 16)
    }
}
