import ArpinoLinuxLogic
import ArpinoWindowsLogic
import Foundation
import MerisiCore
import Testing

@Suite("Linux opening shortcuts")
struct LinuxShortcutTests {
    @Test func pauseSuggestionUsesTheAcceptedConfigurationAndXKBNames() throws {
        let suggested = LinuxPauseShortcutStore.preferredTrigger
        let app = try AppRig(customConfiguration: Self.configuration("pauseToggle", key: "F9"))
        app.onUI { assembly in
            #expect(assembly.pauseShortcut.flatMap(LinuxPauseShortcutStore.preferredTrigger) == "CTRL+SHIFT+F9")
        }
        #expect(suggested(InputChord(physicalKey: "P", modifiers: [.alt, .shift, .control])) == "CTRL+ALT+SHIFT+p")
        #expect(suggested(InputChord(physicalKey: "Semicolon", modifiers: [.alt, .meta])) == "ALT+LOGO+semicolon")
        #expect(suggested(InputChord(physicalKey: "ArrowRight", modifiers: [.control, .shift])) == "CTRL+SHIFT+Right")
        #expect(suggested(InputChord(physicalKey: "Tab", modifiers: [.alt, .shift])) == nil)
        #expect(suggested(InputChord(physicalKey: "Q", modifiers: [.control, .function])) == nil)
    }

    @Test func defaultPauseChordReachesKDEEvenDuringGridAndFreeMode() throws {
        for free in [false, true] {
            let app = try AppRig()
            app.pauseRoute.update(assignment: "Ctrl+Alt+Shift+P")
            try #require(app.openGrid())
            if free { app.tap(Key.m) }
            let chord: [UInt16] = [Key.leftCtrl, 56, Key.leftShift, 25] // Ctrl Alt Shift P
            for code in chord { app.edge(code, true) }
            for code in chord.reversed() { app.edge(code, false) }
            let expected = chord.map { "\($0) down" } + chord.reversed().map { "\($0) up" }
            #expect(Array(app.kernel.desktop.log.suffix(8)) == expected)
            #expect(app.mouse.sent.isEmpty)
            app.tap(Key.esc)
        }
    }

    @Test func theApplicationSwitcherCancelsTheGridAndKeepsTheWholeChord() throws {
        for chord: [UInt16] in [[56, 15], [56, Key.leftShift, 15], [100, 15]] {
            let app = try AppRig()
            try #require(app.openGrid())
            app.tap(Key.a)
            for code in chord { app.edge(code, true) }
            #expect(app.phase == .ready)
            // Release the modifier first. Tab up still belongs to KDE.
            for code in chord { app.edge(code, false) }
            let expected = chord.map { "\($0) down" } + chord.map { "\($0) up" }
            #expect(Array(app.kernel.desktop.log.suffix(expected.count)) == expected)
            #expect(app.kernel.grabbed.isEmpty && app.mouse.sent.isEmpty)
            #expect(app.eventually { app.drawing.isEmpty })
        }
    }

    @Test func staleAmbiguousOrPlainDesktopAssignmentsCannotReleaseAnArpinoKey() {
        let route = LinuxPauseRoute()
        let chord = InputChord(physicalKey: "P", modifiers: [.control, .alt, .shift])
        for label in ["P", "Shift+P", "Ctrl+Ctrl+Alt+Shift+P", "Ctrl+Alt+Shift+P, Ctrl+Shift+A",
                      "Ctrl+Alt+Shift+A", "Ctrl+Shift+P", "AltGr+Shift+P"] {
            route.update(assignment: label)
            #expect(!route.passes(chord))
            #expect(!route.passes(InputChord(physicalKey: "P", modifiers: [])))
        }
        route.update(assignment: "Shift+Ctrl+Alt+P")
        #expect(route.passes(chord))
        route.update(assignment: nil)
        #expect(!route.passes(chord))
    }

    static func configuration(_ name: String, key: String = "M") throws -> Data {
        let data = try Data(contentsOf: AppRig.packagedDefault)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object[name] = ["key": key, "modifiers": ["control", "shift"], "trigger": "press"] as [String: Any]
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func press(_ app: AppRig) {
        app.edge(Key.leftCtrl, true)
        app.edge(Key.leftShift, true)
        app.edge(Key.m, true)
    }

    private func release(_ app: AppRig) {
        app.edge(Key.m, false)
        app.edge(Key.leftShift, false)
        app.edge(Key.leftCtrl, false)
    }

    private func free(_ app: AppRig) -> Bool {
        app.drawing.contains { if case .text(let label) = $0 { label.string.hasPrefix("FREE") } else { false } }
    }

    @Test func directFreeIsOptInAndStartsAfterTheLastRelease() throws {
        let app = try AppRig()
        press(app)
        release(app)
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        app.onUI { #expect($0.setDirectFreeModeEnabled(true)) }
        press(app)
        app.edge(Key.leftCtrl, false)
        app.edge(Key.m, false)
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        app.edge(Key.leftShift, false)
        try #require(app.eventually(1) { self.free(app) })
        #expect(app.kernel.grabbed == [Rig.board] && app.mouse.sent.isEmpty)
        #expect(app.kernel.desktop.log.suffix(6) == ["29 down", "42 down", "50 down", "29 up", "50 up", "42 up"])
        app.onUI { #expect(!$0.setDirectFreeModeEnabled(false)) }
        app.tap(34) // G returns to Grid.
        #expect(app.eventually { !self.free(app) && app.phase == .previewing })
        app.tap(Key.esc)
        #expect(app.kernel.grabbed.isEmpty && app.mouse.sent.isEmpty)
        app.onUI { #expect($0.setDirectFreeModeEnabled(false)) }
        press(app)
        release(app)
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
    }

    @Test func configuredGridAndPauseShortcutsWinOverFree() throws {
        for name in ["activation", "pauseToggle"] {
            let app = try AppRig(directFree: true, customConfiguration: Self.configuration(name))
            app.onUI { #expect(!$0.setDirectFreeModeEnabled(true)) }
            press(app)
            release(app)
            #expect(!free(app) && app.mouse.sent.isEmpty)
            if name == "activation" {
                try #require(app.eventually { app.phase == .previewing })
                app.tap(Key.esc)
            }
            #expect(app.kernel.grabbed.isEmpty)
        }
    }

    @Test func partialChordCannotSurviveNewInputOrAChangedPreference() throws {
        let app = try AppRig(directFree: true)
        for cancel in 0...3 {
            press(app)
            switch cancel {
            case 0: app.tap(Key.s)
            case 1: app.kernel.key(Key.m, 2, on: Rig.board); app.read()
            case 2:
                app.onUI {
                    #expect($0.setDirectFreeModeEnabled(false))
                    #expect($0.setDirectFreeModeEnabled(true))
                }
            default: app.kernel.pointer(.scroll); app.read()
            }
            release(app)
            #expect(app.phase == .ready && app.kernel.grabbed.isEmpty, "interruption \(cancel)")
            #expect(app.mouse.sent.isEmpty)
        }
    }

    @Test func aFailedTakeAtReleaseIsNeverRetried() throws {
        let app = try AppRig(directFree: true)
        press(app)
        app.kernel.grabResult = .busy
        release(app)
        app.kernel.grabResult = .grabbed
        app.tap(Key.a)
        #expect(app.phase == .ready && app.kernel.grabbed.isEmpty)
        #expect(app.kernel.desktop.log.suffix(2) == ["30 down", "30 up"])
    }
}
