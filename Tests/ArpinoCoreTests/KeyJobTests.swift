import Testing
@testable import ArpinoCore

/// The settings file gives each job a key. In one mode, a key has one job, and the check of the file is the only place
/// that sees to it. `SettingsProblemTests` has the sentences for a key that is taken.
@Suite("The jobs of the keys")
struct KeyJobTests {
    private func accepts(_ values: [SettingsPlace: JSONValue]) -> Bool { (try? ArpinoSettings.with(values)) != nil }

    // MARK: Keys and jobs

    @Test("A file changes only the keys that it names")
    func namedKeys() throws {
        let settings = try ArpinoSettings.with(["actions.click": "F8", "freeMode.keys.up": "O"]).runtime
        for command in ActionCommand.allCases {
            #expect(settings.actionKeys[command] == (command == .click ? "F8" : ActionKeys.defaults[command]))
        }
        for job in FreeModeJob.allCases {
            #expect(settings.freeMode.keys[job] == (job == .move(.up) ? "O" : FreeModeKeys.defaults[job]))
        }
    }

    @Test("Every key press finds the job of its key")
    func jobOfAKey() {
        for command in ActionCommand.allCases {
            #expect(ActionKeys.defaults.job(of: ActionKeys.defaults[command]) == command)
        }
        for job in FreeModeJob.allCases { #expect(FreeModeKeys.defaults.job(of: FreeModeKeys.defaults[job]) == job) }
        #expect(ActionKeys.defaults.job(of: "A") == nil && FreeModeKeys.defaults.job(of: "P") == nil)
    }

    @Test("Each click key brings its own click, and the other action keys bring none")
    func clicks() {
        let clicks: [ActionCommand: PointerSelection] = [
            .click: PointerSelection(button: .primary, clickCount: .one),
            .doubleClick: PointerSelection(button: .primary, clickCount: .two),
            .rightClick: PointerSelection(button: .secondary, clickCount: .one),
            .middleClick: PointerSelection(button: .middle, clickCount: .one),
        ]
        for command in ActionCommand.allCases { #expect(command.clickSelection == clicks[command], "\(command)") }
    }

    // MARK: One key, one job

    /// The settings that take one key, by the mode in which the key works.
    private static let inTheGrid = ActionCommand.allCases.map(\.settingsPlace) + ["drag.key", "grid.repeatKey"]
    private static let inFreeMode = FreeModeJob.allCases.map(\.settingsPlace) + ["drag.key", "actions.confirm"]

    /// The keys with a job in the defaults, and a few without one.
    private static let keys: [String] = {
        let taken = (inTheGrid + inFreeMode).compactMap { place -> String? in
            guard case .string(let key)? = SettingsRules.defaults[place] else { return nil }
            return key
        }
        return Set(taken + GridKeyMatrix.defaults.keys + KeyNames.fixedJobs.keys
                   + ["I", "P", "1", "Quote", "F5", "F13"])
            .sorted()
    }()

    /// The same rule as in the check of the file, in other words.
    private func mayHave(_ key: String, _ place: SettingsPlace) -> Bool {
        let isInTheGrid = Self.inTheGrid.contains(place), isInFreeMode = Self.inFreeMode.contains(place)
        func others(_ places: [SettingsPlace]) -> [SettingsPlace] {
            places.filter { $0 != place && SettingsRules.defaults[$0] == .string(key) }
        }
        if isInTheGrid {
            if GridKeyMatrix.defaults.keys.contains(key) || !others(Self.inTheGrid).isEmpty { return false }
            if KeyNames.fixedJobs[key] != nil, !(place == "grid.repeatKey" && key == "Tab") { return false }
        }
        if isInFreeMode {
            let mayShare: SettingsPlace? = switch place {
            case "actions.confirm": "freeMode.keys.leftButton"
            case "freeMode.keys.leftButton": "actions.confirm"
            default: nil
            }
            if others(Self.inFreeMode).contains(where: { $0 != mayShare }) { return false }
            // Escape closes Free Mode, and G goes back to the grid. M opens Free Mode from the grid, so here it can
            // only scroll.
            if key == "Escape" || key == "G" || key == "M" && !place.description.contains(".scroll") { return false }
        }
        return true
    }

    @Test("A setting accepts every key that has no other job in the same mode", arguments: Set(inTheGrid + inFreeMode))
    func oneJob(place: SettingsPlace) {
        for key in Self.keys { #expect(accepts([place: .string(key)]) == mayHave(key, place), "\(place) \(key)") }
    }

    /// Movement with the arrow keys, and other keys that one mode gives up for the other.
    private static let layouts: [[SettingsPlace: JSONValue]] = [
        ["freeMode.keys.up": "ArrowUp", "freeMode.keys.down": "ArrowDown", "freeMode.keys.left": "ArrowLeft",
         "freeMode.keys.right": "ArrowRight"],
        ["freeMode.keys.up": "U", "drag": .null],
        ["actions.nextClickCount": "A", "grid.keys": ["Quote S D F", "G H J K", "L Semicolon Q W", "E R T Y"]],
        ["actions.click": "J", "actions.rightClick": "K", "actions.doubleClick": "L",
         "grid.keys": ["A S D F", "G H 1 2", "3 Semicolon Q W", "E R T Y"]],
    ]

    @Test("A key that its job gives up is free, and the grid and Free Mode can use the same key", arguments: layouts)
    func freeKeys(values: [SettingsPlace: JSONValue]) { #expect(accepts(values)) }

    // MARK: Single keys

    @Test("A file without a drag key has the default one, and null turns it off")
    func dragKey() throws {
        func dragControl(_ values: [SettingsPlace: JSONValue]) throws -> DragControl? {
            try ArpinoSettings.with(values).runtime.dragControl
        }
        #expect(try dragControl([:]) == DragControl(key: "U", gesture: .toggle))
        #expect(try dragControl(["drag": .null]) == nil)
        #expect(try dragControl(["drag.key": "I"]) == DragControl(key: "I", gesture: .toggle))
        #expect(try dragControl(["drag.gesture": "hold"]) == DragControl(key: "U", gesture: .hold))
    }

    @Test("Tab repeats the last click of Continuous Grid, and any other free key can")
    func repeatKey() throws {
        #expect(RuntimeSettings.testing.repeatKey == "Tab")
        #expect(try RuntimeSettings.testing(["grid.repeatKey": "Comma"]).repeatKey == "Comma")
    }

    @Test("In Free Mode, the confirm key clicks and closes the mode, unless it is the key of the left button")
    func clickAndExitKey() throws {
        #expect(RuntimeSettings.testing.clickAndExitKey == "Return")
        #expect(try RuntimeSettings.testing(["freeMode.keys.leftButton": "Return"]).clickAndExitKey == nil)
    }
}
