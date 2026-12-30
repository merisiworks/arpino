import Carbon.HIToolbox
import Foundation
@testable import ArpinoCore
import Testing

@testable import ArpinoMac

/// These read macOS's own data for layouts this Mac is not set to. Nothing here changes the keyboard layout in use,
/// observes a key or posts one.
@Suite(.serialized)
@MainActor
struct MacKeyboardLegendTests {
    /// The three families of keyboards, each with a number that macOS gives to one of them. Which one is attached to
    /// this Mac does not matter here.
    private enum Keyboard: UInt32 { case ansi = 40, iso, jis }

    private func names(_ legend: KeyLegend) -> [String] { KeyLegend.printableKeys.map(legend.glyph(forKey:)) }

    private func legend(_ identifier: String, on keyboard: Keyboard = .ansi) throws -> KeyLegend {
        let wanted = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(identifier)"]
        let sources = TISCreateInputSourceList(wanted as CFDictionary, true)?.takeRetainedValue()
        let source = try #require((sources as? [TISInputSource])?.first)
        let layout = try #require(TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData))
        return MacKeyboardLegend.legend(
            layoutData: Unmanaged<CFData>.fromOpaque(layout).takeUnretainedValue() as Data,
            keyboardType: keyboard.rawValue)
    }

    @Test("Every printable key has a key code")
    func printableKeysHaveAKeyCode() {
        for key in KeyLegend.printableKeys { #expect(MacInputEventAdapter.keyCodes[key] != nil, "\(key)") }
    }

    @Test("US, British, ABC and Australian keyboards keep the US key names",
          arguments: ["US", "British", "ABC", "Australian", "USExtended"])
    func englishLayouts(identifier: String) throws {
        #expect(try names(legend(identifier)) == names(.unitedStates))
        #expect(try names(legend(identifier, on: .iso)) == names(.unitedStates))
    }

    @Test("With the US layout, a Japanese keyboard has other names for five keys, and Arpino shows these")
    func japaneseKeyboard() throws {
        let legend = try legend("US", on: .jis)
        #expect(["LeftBracket", "RightBracket", "Quote", "Backslash", "Equal"].map(legend.glyph(forKey:))
            == ["@", "[", ":", "]", "^"])
        #expect(zip(names(legend), names(.unitedStates)).count(where: !=) == 5)
    }

    @Test("German: Y and Z trade places and the umlaut keys show their capitals")
    func german() throws {
        let german = try legend("German")
        #expect(german.glyph(forKey: "Y") == "Z")
        #expect(german.glyph(forKey: "Z") == "Y")
        #expect(german.glyph(forKey: "Semicolon") == "Ö")
        #expect(german.glyph(forKey: "Quote") == "Ä")
        #expect(german.glyph(forKey: "LeftBracket") == "Ü")
        #expect(german.glyph(forKey: "Minus") == "ß")
        #expect(german.glyph(forKey: "Slash") == "-")
        #expect(german.glyph(forKey: "A") == "A")
        #expect(german.searchText(forKey: "Semicolon") == "o")
        #expect(german.searchText(forKey: "Y") == "z")
        #expect(german.searchText(forKey: "Minus") == "ss")
    }

    @Test("French: A and Q, Z and W trade places, and M sits on the home row")
    func french() throws {
        let french = try legend("French")
        #expect(french.glyph(forKey: "A") == "Q")
        #expect(french.glyph(forKey: "Q") == "A")
        #expect(french.glyph(forKey: "W") == "Z")
        #expect(french.glyph(forKey: "Z") == "W")
        #expect(french.glyph(forKey: "Semicolon") == "M")
        #expect(french.glyph(forKey: "M") == ",")
        #expect(french.glyph(forKey: "Slash") == "=")
        #expect(french.glyph(forKey: "2") == "é")
        #expect(french.searchText(forKey: "Semicolon") == "m")
        #expect(french.searchText(forKey: "M") == nil)
        #expect(french.searchText(forKey: "2") == "e")
        #expect(french.searchText(forKey: "2", with: [.shift]) == "2")
        // The 16 grid keys keep their places and each shows a different name.
        let grid = GridKeyMatrix.defaults.keys.map(french.glyph(forKey:))
        #expect(grid == ["Q", "S", "D", "F", "G", "H", "J", "K", "L", "M", "A", "Z", "E", "R", "T", "Y"])
    }

    @Test("Spanish, Italian, Portuguese and Brazilian keep the letters and name their own key",
          arguments: [
              ("Spanish-ISO", "Ñ", "n"), ("Spanish", "Ñ", "n"),
              ("Italian-Pro", "ò", "o"), ("Italian", "M", "m"),
              ("Portuguese", "Ç", "c"), ("Brazilian-ABNT2", "Ç", "c"), ("Brazilian-Pro", ";", nil),
          ] as [(String, String, String?)])
    func romanceLayouts(identifier: String, homeRowKey: String, typed: String?) throws {
        let legend = try legend(identifier)
        #expect(legend.glyph(forKey: "Semicolon") == homeRowKey)
        #expect(legend.searchText(forKey: "Semicolon") == typed)
        for letter in ["S", "D", "F", "G", "H", "J", "K", "L", "E", "R", "T", "Y"] {
            #expect(legend.glyph(forKey: letter) == letter)
        }
    }

    /// If two keys of a layout had the same name, Arpino would show the US names for all keys. So the numbers say how
    /// many of the 47 names are not the US ones, on an ANSI, an ISO and a JIS keyboard.
    private nonisolated static let layouts: [(String, [Int])] = [
        ("US", [0, 0, 5]), ("British", [0, 0, 0]), ("ABC", [0, 0, 5]), ("German", [11, 11, 11]),
        ("French", [26, 26, 26]), ("French-PC", [25, 25, 25]), ("Spanish-ISO", [9, 9, 9]), ("Spanish", [7, 7, 7]),
        ("Italian-Pro", [9, 9, 9]), ("Italian", [22, 22, 22]), ("Portuguese", [8, 8, 8]),
        ("Brazilian-ABNT2", [7, 7, 7]), ("Brazilian-Pro", [0, 0, 5]), ("Russian", [34, 34, 34]),
        ("ABC-AZERTY", [26, 26, 26]), ("ABC-QWERTZ", [11, 11, 11]), ("Swedish-Pro", [9, 9, 9]), ("Dutch", [0, 0, 0]),
        ("SwissGerman", [11, 11, 11]), ("SwissFrench", [11, 11, 11]), ("Canadian-CSA", [6, 6, 6]),
        ("Polish", [13, 13, 13]), ("Turkish-QWERTY-PC", [11, 11, 11]), ("Dvorak", [33, 33, 33]),
        ("Colemak", [17, 17, 22]),
    ]

    @Test("With every checked layout, each printable key has a name of its own, on all three kinds of keyboards",
          arguments: layouts)
    func everyLayout(identifier: String, ownNames: [Int]) throws {
        let legends = try [Keyboard.ansi, .iso, .jis].map { try names(legend(identifier, on: $0)) }
        #expect(legends.map { zip($0, names(.unitedStates)).count(where: !=) } == ownNames)
        #expect(legends.allSatisfy { Set($0).count == 47 && $0.allSatisfy { $0.count == 1 } })
    }

    /// On a Hungarian keyboard, the 0 is on a key that only an ISO keyboard has. On a Lithuanian one, the digits need
    /// Option. The digits of the keypad do not count here.
    @Test("With every Latin layout, each digit and each letter can be typed into a search",
          arguments: [
              "US", "British", "ABC", "German", "French", "French-PC", "French-numerical", "Belgian", "Czech",
              "Czech-QWERTY", "Slovak", "Hungarian", "Spanish-ISO", "Spanish", "Italian-Pro", "Italian", "Portuguese",
              "Brazilian-ABNT2", "Brazilian-Pro", "ABC-AZERTY", "ABC-QWERTZ", "Swedish-Pro", "Dutch", "SwissGerman",
              "SwissFrench", "Canadian-CSA", "Polish", "PolishPro", "Turkish-QWERTY-PC", "Lithuanian", "Dvorak",
              "Colemak",
          ])
    func searchOfEveryLayout(identifier: String) throws {
        let legend = try legend(identifier, on: .iso)
        let typed = Set((KeyLegend.printableKeys + KeyLegend.extraKeys).flatMap { key in
            KeyLegend.levels.compactMap { legend.searchText(forKey: key, with: $0) }
        })
        let missing = "abcdefghijklmnopqrstuvwxyz0123456789".map(String.init).filter { !typed.contains($0) }
        #expect(missing == [], "\(identifier)")
    }

    /// Two of its keys print the same accent.
    @Test("With the Vietnamese layout, the keys keep their US names, and a search gets what they type")
    func vietnamese() throws {
        let legend = try legend("Vietnamese")
        #expect(names(legend) == names(.unitedStates))
        // "đóng"
        #expect(["0", "O", "8", "N", "G"].map { legend.searchText(forKey: $0) } == ["d", "o", nil, "n", "g"])
    }

    @Test("With Option, a US keyboard types ß, ø and æ into a search, and an accent types nothing")
    func option() throws {
        let legend = try legend("US")
        #expect(["S", "O", "Quote", "E", "U"].map { legend.searchText(forKey: $0, with: [.option]) }
            == ["ss", "o", "ae", nil, nil])
        #expect(legend.searchText(forKey: "Quote", with: [.shift, .option]) == "ae")
    }

    @Test("Dvorak and Colemak move the letters and are followed like any other layout")
    func alternativeLetterLayouts() throws {
        let dvorak = try legend("Dvorak")
        #expect(dvorak.glyph(forKey: "S") == "O")
        #expect(dvorak.glyph(forKey: "Semicolon") == "S")
        #expect(dvorak.searchText(forKey: "Semicolon") == "s")
        let colemak = try legend("Colemak")
        #expect(colemak.glyph(forKey: "S") == "R")
        #expect(colemak.glyph(forKey: "Semicolon") == "O")
    }

    @Test("A layout in another script shows its own letters when read directly")
    func russianData() throws {
        // The app itself asks macOS for the Latin layout the person switches to, so a Russian typist sees Latin key
        // names. This checks only that reading such a layout's data is sound.
        let russian = try legend("Russian")
        #expect(russian.glyph(forKey: "A") == "Ф")
        #expect(russian.searchText(forKey: "A") == "ф")
    }

    @Test("The layout in use on this Mac gives a usable legend")
    func currentLayout() {
        let current = MacKeyboardLegend.current()
        #expect(Set(KeyLegend.printableKeys.map(current.glyph(forKey:))).count == 47)
    }

    @Test("Damaged layout data gives the US legend")
    func damagedLayoutGivesTheUSLegend() {
        let ansi = Keyboard.ansi.rawValue
        #expect(MacKeyboardLegend.legend(layoutData: Data(), keyboardType: ansi) == .unitedStates)
        // Data too short to hold a layout header is never read as one.
        #expect(MacKeyboardLegend.legend(layoutData: Data([1, 2, 3]), keyboardType: ansi) == .unitedStates)
    }

    @Test("A change of the layout changes the names of the keys, and only a real change is reported")
    func monitorFollowsChanges() async throws {
        defer { KeyLegends.install(.unitedStates) }
        let french = try legend("French")
        let layout = Locked(KeyLegend.unitedStates), changes = Locked(0), looks = Locked(0)
        let macOS = NotificationCenter()
        let monitor = MacKeyboardLegendMonitor(
            read: { looks.increment(); return layout.value }, allProcesses: macOS, onChange: { changes.increment() })
        monitor.start()
        #expect(KeyLegends.current == .unitedStates && changes.value == 0)

        /// macOS announces the layout that is in use now.
        func use(_ next: KeyLegend) async {
            let before = looks.value
            layout.value = next
            macOS.post(name: MacKeyboardLegendMonitor.layoutChanged, object: nil)
            #expect(await eventually { looks.value == before + 1 })
        }
        await use(french)
        #expect(KeyLegends.current == french && changes.value == 1)
        #expect(GridKeyMatrix.defaults.labels.first == "Q")
        // The same layout announced again changes nothing.
        await use(french)
        #expect(changes.value == 1)
        await use(.unitedStates)
        #expect(KeyLegends.current == .unitedStates && changes.value == 2)
    }

    @Test("The keys in an open Settings window change their names with the layout")
    func settingsWindow() async throws {
        let person = try await SettingsPerson("{}", showing: .shortcuts)
        #expect(try person.control("grid.keys.0").textValue == "A")
        defer { KeyLegends.install(.unitedStates) }
        KeyLegends.install(try legend("French"))
        person.controller.keyboardLayoutChanged()
        #expect(try person.control("grid.keys.0").textValue == "Q")
        #expect(try person.control("actions.doubleClick").textValue == "W")

        // These keys lock the Mac. The settings file would take them, because they are Control-Command-A there.
        try person.use("Record a shortcut for Quick Mode")
        try person.press(.keyA, "q", [.control, .command])
        #expect(person.shows("macOS uses this shortcut. Choose another one.") && person.settings == .defaults)
    }

    // MARK: A shortcut that locks the Mac on this layout

    @Test("The Settings window says which shortcuts lock the Mac on this layout",
          arguments: ["grid", "quickMode", "freeMode", "pause"])
    func settingsOfAShortcutThatLocksTheMac(key: String) async throws {
        let person = try await SettingsPerson(
            #"{ "shortcuts": { "\#(key)": "control+command+A" } }"#, showing: .shortcuts)
        defer { KeyLegends.install(.unitedStates) }
        func notes() -> Int { person.elements.count { $0.textValue == SettingsRowView.keysLockTheMac } }
        #expect(notes() == 0)
        KeyLegends.install(try legend("French"))
        person.controller.keyboardLayoutChanged()
        #expect(notes() == 1)
        KeyLegends.install(.unitedStates)
        person.controller.keyboardLayoutChanged()
        #expect(notes() == 0)
    }

    @Test("The menu names the shortcuts that work, and says why another one does not", arguments: [
        ("shortcuts.grid", "Tap Right Option for Quick Mode", "the grid"),
        ("shortcuts.quickMode", "Tap Right Command for the grid", "Quick Mode"),
        ("shortcuts.freeMode", "Tap Right Command for the grid · Tap Right Option for Quick Mode", "Free Mode"),
    ] as [(SettingsPlace, String, String)])
    func menuWithAShortcutThatLocksTheMac(place: SettingsPlace, detail: String, mode: String) throws {
        let shortcuts = try ArpinoSettings.with([place: "control+command+A"]).runtime.shortcuts
        defer { KeyLegends.install(.unitedStates) }
        func status() -> MenuStatus { MenuStatus(MenuContent(.ready, shortcuts: shortcuts)) }
        #expect(status().detail.contains("Press ⌃⌘A for \(mode)") && status().advice == nil)
        KeyLegends.install(try legend("French"))
        #expect(status().headline == "Arpino ready" && status().detail == detail)
        #expect(status().advice == "With this keyboard layout, ⌃⌘Q locks your Mac, so it doesn't open \(mode). "
            + "Choose another shortcut in Settings → Shortcuts.")
    }

    @Test("The menu says so if the only shortcut locks the Mac")
    func menuWithoutAShortcut() throws {
        let settings = try ArpinoSettings.with(["shortcuts.grid": "control+command+A", "shortcuts.quickMode": .null])
        defer { KeyLegends.install(.unitedStates) }
        KeyLegends.install(try legend("French"))
        let status = MenuStatus(MenuContent(.ready, shortcuts: settings.runtime.shortcuts))
        #expect(status.detail == "No shortcut opens a mode now." && status.advice?.contains("the grid") == true)
    }

    @Test("Getting Started never tells anybody to press keys that lock the Mac")
    func gettingStarted() throws {
        let settings = try ArpinoSettings.with([
            "shortcuts.grid": "control+command+A", "shortcuts.freeMode": "control+option+A",
        ])
        defer { KeyLegends.install(.unitedStates) }
        let way = ", type a pair of grid keys over the yellow button, then press Space."
        let before = GettingStartedState.example(settings: settings)
        #expect(before.title(of: .grid) == "Press ⌃⌘A" && before.advice.hasPrefix("A grid covers the display"))
        #expect(before.line(of: .click).text == "First turn on Pointer Actions. Press ⌃⌘A" + way)

        KeyLegends.install(try legend("French"))
        var state = GettingStartedState.example(settings: settings)
        // An open window draws itself again if this is different.
        #expect(state != before)
        let reason = "With this keyboard layout, ⌃⌘Q locks your Mac, so it doesn't open the grid. Choose another "
            + "shortcut in Settings → Shortcuts. [Open Settings]"
        #expect(state.title(of: .grid) == "Open the grid" && state.advice == reason)
        #expect(state.line(of: .click).text == "First turn on Pointer Actions. Open the grid" + way)
        state.hasOpenedGrid = true
        #expect(state.advice == reason)
        state.lastPress = .arpino
        #expect(state.advice == reason)
        #expect(state.shortcuts.map(\.keys) == ["Tap Right Option", "Press ⌃⌥Q", "Press ⌃⌥⌘P"])
    }
}
