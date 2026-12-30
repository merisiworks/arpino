import AppKit
@testable import ArpinoCore
@testable import ArpinoMac
import Testing

@MainActor
@Suite("The Appearance pane")
struct SettingsAppearanceTests {
    // MARK: Sliders

    @Test("A slider that moves changes only the preview. When the person lets go of it, this is one step")
    func slider() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        for opacity in [0.6, 0.7, 0.8] {
            person.editor.slide(to: ["appearance.opacity": JSONValue(opacity)], in: .opacity)
            #expect(try person.settings == .defaults && person.previewShows(["appearance.opacity": JSONValue(opacity)]))
            #expect(try person.control("appearance.opacity").textValue == "\(Int(opacity * 100))")
        }
        person.editor.takeSlider()
        #expect(person.settings.appearance.opacity == 0.8)
        person.choose(.undo)
        #expect(try person.settings == .defaults && person.title(of: .undo) == nil && person.previewShows([:]))
        // The real slider tells the editor of both ends.
        try person.use("Grid opacity", "accessibilityPerformIncrement")
        #expect(person.settings.appearance.opacity > 0.5 && person.editor.slider == nil)
        #expect(person.title(of: .undo) == "Undo Change Grid Opacity")
    }

    @Test("With the border, the lines between the cells keep their share, in each look for itself")
    func lineThickness() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        try person.type("2.5", in: "appearance.lineWidth")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.appearance.standard.lineWidth == 2.5)
        #expect(person.settings.appearance.standard.cellLineWidth == 1.5)
        #expect(person.settings.appearance.highContrast == ArpinoSettings.defaults.appearance.highContrast)
    }

    @Test("Lines as thick as the border stay so up to the thickest one of each look", arguments: [
        (OverlayLook.standard, "appearance.lineWidth", 10.0),
        (OverlayLook.highContrast, "appearance.highContrast.lineWidth", 12.0),
    ])
    func thickestLines(look: OverlayLook, place: String, thickest: Double) async throws {
        let person = try await SettingsPerson(#"""
            { "appearance": {
              "lineWidth": 9, "cellLineWidth": 9, "highContrast": { "lineWidth": 9, "cellLineWidth": 9 }
            } }
            """#, showing: .appearance)
        person.editor.look = look
        try person.type("\(Int(thickest))", in: place)
        try person.press(.keyReturn, "\r")
        #expect(person.settings.appearance[look].lineWidth == thickest)
        #expect(person.settings.appearance[look].cellLineWidth == thickest)
    }

    // MARK: Colorways

    @Test("A new colorway drops the colors that are not saved. A number or a slider is saved first, as its own step")
    func colorwayWhileOthersWait() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        person.editor.colorPause = .seconds(60)
        // The contrast is too low, so this one waits. The other one could still change in the panel.
        try person.type("#808080", in: "appearance.colors.selection")
        try person.press(.keyReturn, "\r")
        try person.pick("#AA8855", for: "Structure color")
        #expect(person.editor.colors.count == 2)
        try person.type("24", in: "appearance.fontSize")
        person.editor.choose(.gorp)
        let appearance = person.settings.appearance
        #expect(appearance.colorway == .gorp && appearance.fontSize == 24 && appearance.standard.colors.isEmpty)
        #expect(person.editor.typed.isEmpty && person.editor.colors.isEmpty && person.title(of: .redo) == nil)

        person.choose(.undo)
        #expect(person.settings.appearance.colorway == .arpino && person.settings.appearance.fontSize == 24)
        person.choose(.undo)
        #expect(person.settings == .defaults && person.title(of: .undo) == nil)

        person.editor.slide(to: ["appearance.opacity": 0.8], in: .opacity)
        person.editor.choose(.gorp)
        #expect(person.settings.appearance.opacity == 0.8 && person.settings.appearance.colorway == .gorp)
    }

    @Test("A new colorway also drops a color that somebody still types")
    func colorwayWhileAColorIsTyped() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance), place = "appearance.colors.backdrop"
        try person.type("#123456", in: place)
        person.editor.choose(.gorp)
        #expect(person.editor.typed.isEmpty && person.settings.appearance.colorway == .gorp)
        try person.press(.keyReturn, "\r")
        #expect(person.settings.appearance.standard.colors.isEmpty && person.editor.colors.isEmpty)
        #expect(try person.text(in: place) != "#123456")
        person.choose(.undo)
        #expect(person.settings == .defaults && person.title(of: .undo) == nil)
    }

    // MARK: Colors

    @Test("A color from the picker counts when no other one follows, as one step. It stands for all parts of its row")
    func pickedColor() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        person.editor.colorPause = .milliseconds(1)
        for color in ["#AA8855", "#BB9966"] { try person.pick(color, for: "Structure color") }
        #expect(person.settings == .defaults)
        #expect(try person.previewShows(
            ["appearance.colors": ["border": "#BB9966", "lines": "#BB9966", "smallLines": "#BB9966"]]))
        #expect(await eventually { person.settings != .defaults })
        #expect(person.settings.appearance.standard.colors
            == [.border: "#BB9966", .lines: "#BB9966", .smallLines: "#BB9966"])
        #expect(try person.control("appearance.colorway").textValue == "Custom")
        person.choose(.undo)
        #expect(person.settings == .defaults && person.title(of: .undo) == nil)
        #expect(try person.control("appearance.colorway").textValue == "Arpino")
    }

    @Test("A color that makes a text unreadable is not saved, and the preview keeps the last look. Undo drops it")
    func unreadableColor() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        let readable: [SettingsPlace: JSONValue] = ["appearance.colors.selection": "#60606066"]
        let unreadable = "#808080", withoutHints: [SettingsPlace: JSONValue] = ["appearance.hints": false]
        person.editor.attempt(readable, name: "", at: "appearance.colors.selection")
        try person.type(unreadable, in: "appearance.colors.selection")
        try person.press(.keyReturn, "\r")
        let refusal = try #require(person.editor.refusal(at: "appearance.colors.selection"))
        #expect(refusal.hasPrefix("Not saved yet. The contrast of the labels on the selection color is "))
        #expect(person.shows(refusal) && person.settings == .defaults && person.announcements == [refusal])
        #expect(try person.control("appearance.colors.selection").textValue == unreadable)
        #expect(try person.previewShows(readable))

        // Other settings do not wait for it.
        try person.use("On-screen hints")
        #expect(!person.settings.appearance.showsHints && person.shows(refusal))
        #expect(try person.previewShows(readable.merging(withoutHints) { $1 }))
        person.choose(.undo)
        #expect(!person.shows(refusal) && !person.settings.appearance.showsHints)
        #expect(try person.previewShows(withoutHints))
        await person.waitForTheFile()
        #expect(person.folder.text()?.contains("colors") == false)
    }

    @Test("An unreadable color is saved as soon as another one makes the text readable. Then both are one step")
    func pairOfColors() async throws {
        let person = try await SettingsPerson(
            ##"{ "appearance": { "colors": { "labels": "#C0C0C0" } } }"##, showing: .appearance)
        try person.type("#606060", in: "appearance.colors.selection")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.appearance.standard.colors == [.labels: "#C0C0C0"])
        // This one has nothing to do with it.
        try person.type("#BB9966", in: "appearance.colors.border")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.appearance.standard.colors[.border] == "#BB9966")
        #expect(person.settings.appearance.standard.colors[.selection] == nil)

        try person.type("#FFFFFF", in: "appearance.colors.labels")
        try person.press(.keyReturn, "\r")
        #expect(person.settings.appearance.standard.colors[.selection] == "#606060")
        #expect(person.settings.appearance.standard.colors[.labels] == "#FFFFFF")
        #expect(person.editor.colors.isEmpty)
        person.choose(.undo)
        #expect(person.settings.appearance.standard.colors[.selection] == nil)
        #expect(person.settings.appearance.standard.colors[.labels] == "#C0C0C0")
    }

    @Test("Undo drops one unreadable color after the other, and the last one goes first")
    func severalUnreadableColors() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        for (color, place) in [
            ("#FFFFFF", "appearance.colors.backdrop"), ("#F8F8F8", "appearance.colors.selection"),
        ] {
            try person.type(color, in: place)
            try person.press(.keyReturn, "\r")
        }
        #expect(person.settings == .defaults && person.editor.colors.count == 2)
        #expect(person.title(of: .undo) == "Undo Change Selection Color")
        person.choose(.undo)
        #expect(try person.text(in: "appearance.colors.backdrop") == "#FFFFFF")
        #expect(try person.text(in: "appearance.colors.selection") != "#F8F8F8")
        #expect(person.title(of: .undo) == "Undo Change Backdrop Color")
        person.choose(.undo)
        #expect(person.editor.colors.isEmpty && person.title(of: .undo) == nil)
        #expect(try person.previewShows([:]))
    }

    @Test("An unreadable color is out of date when a Redo has changed the same color")
    func redoBelowAnUnreadableColor() async throws {
        let person = try await SettingsPerson("{}", showing: .appearance), place = "appearance.colors.selection"
        try person.type("#606060", in: place)
        try person.press(.keyReturn, "\r")
        person.choose(.undo)
        try person.type("#F8F8F8", in: place)
        try person.press(.keyReturn, "\r")
        #expect(person.settings == .defaults && person.editor.colors.count == 1)
        person.choose(.redo)
        #expect(person.settings.appearance.standard.colors[.selection] == "#606060")
        #expect(try person.text(in: place) == "#606060" && person.editor.colors.isEmpty)
    }

    @Test("Undo drops a number and a color that are not saved in the same way", arguments: [true, false])
    func numberAndColor(numberIsFirst: Bool) async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        var entries = [("appearance.fontSize", "900", "Undo Change Grid Label Size"),
                       ("appearance.colors.selection", "#F8F8F8", "Undo Change Selection Color")]
        if !numberIsFirst { entries.reverse() }
        for (place, text, _) in entries {
            try person.type(text, in: place)
            try person.press(.keyReturn, "\r")
        }
        #expect(person.settings == .defaults)
        for (place, text, title) in entries.reversed() {
            #expect(try person.title(of: .undo) == title && person.text(in: place) == text)
            person.choose(.undo)
            #expect(try person.text(in: place) != text)
        }
        #expect(person.title(of: .undo) == nil)
    }

    @Test("If the parts of a row have different colors, the window says that a change counts for all", arguments: [
        (##"{ "border": "#BB9966" }"##, true),
        (##"{ "border": "#BB9966", "lines": "#BB9966", "smallLines": "#AA8855" }"##, true),
        (##"{ "border": "#BB9966", "lines": "#bb9966", "smallLines": "#BB9966" }"##, false),
        (##"{ "selection": "#606060" }"##, false),
    ])
    func severalColorsOfARow(colors: String, isSaid: Bool) async throws {
        let person = try await SettingsPerson(
            "{ \"appearance\": { \"colors\": \(colors) } }", showing: .appearance)
        let note = "Your settings file gives these parts different colors: border, lines, and smallLines. "
            + "A color that you choose here counts for all of them."
        #expect(person.shows(note) == isSaid)
        try person.type("#AA8855", in: "appearance.colors.border")
        try person.press(.keyReturn, "\r")
        #expect(!person.shows(note))
    }

    @Test("Closing the window saves the last color and drops an unreadable one", arguments: [true, false])
    func closing(isReadable: Bool) async throws {
        let person = try await SettingsPerson("{}", showing: .appearance)
        person.editor.colorPause = .seconds(60)
        try person.pick(isReadable ? "#606060" : "#FFFFFF", for: "Selection color")
        #expect(person.settings == .defaults)
        person.window.close()
        #expect(person.settings.appearance.standard.colors == (isReadable ? [.selection: "#606060"] : [:]))
        #expect(person.editor.colors.isEmpty)
    }

    @Test("A colorway takes the place of the person's own colors in both looks. This is one step")
    func colorway() async throws {
        let white = ##""colors": { "labels": "#FFFFFF" }"##
        let person = try await SettingsPerson(
            "{ \"appearance\": { \(white), \"highContrast\": { \(white) } } }", showing: .appearance)
        let old = person.settings
        person.editor.choose(.dracula)
        let appearance = person.settings.appearance
        #expect(appearance.colorway == .dracula && appearance.standard.colors.isEmpty
            && appearance.highContrast.colors.isEmpty)
        #expect(try person.control("appearance.colorway").textValue == "Dracula")
        person.choose(.undo)
        #expect(person.settings == old && person.title(of: .undo) == nil)
    }

    // MARK: The preview

    @Test("The preview names the person's own click key")
    func clickKeyOfThePreview() async throws {
        let person = try await SettingsPerson(#"{ "actions": { "click": "O" } }"#, showing: .appearance)
        #expect(person.view(OverlayPreviewView.self)?.shown?.visibleStatusText == "Target selected · O to click")
    }

    @Test("The preview plays the opening of the grid after a change of the colorway or of an effect, and only then",
          arguments: [true, false])
    func preview(reducesMotion: Bool) throws {
        let view = OverlayPreviewView()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 400)
        func show(_ values: [SettingsPlace: JSONValue]) throws {
            view.show(OverlayPreview(
                settings: try SettingsDocument.new.changed(by: .values(values)).settings, keyboardLayout: .unitedStates,
                macOS: SystemAppearance(reduceMotion: reducesMotion)))
            view.layoutSubtreeIfNeeded()
        }
        func isMoving(_ layer: CALayer?) -> Bool {
            layer?.animationKeys()?.isEmpty == false || layer?.sublayers?.contains(where: isMoving) == true
        }
        /// When the chosen square of the sample lights up.
        func lightsUpAt() -> CFTimeInterval? {
            view.layer?.layer(named: OverlayLayerName.selectedRegion)?
                .animation(forKey: "arpino.overlay.selection")?.beginTime
        }
        try show([:])
        #expect(view.running == nil && view.layer?.sublayers?.isEmpty == false)
        let first = lightsUpAt()
        #expect((first == nil) == reducesMotion)
        try show(["appearance.fontSize": 20])
        #expect(view.running == nil && lightsUpAt() == first)
        try show(["appearance.fontSize": 20, "appearance.colorway": "dracula"])
        #expect((view.running == nil) == reducesMotion && (lightsUpAt() == first) == reducesMotion)
        let start = view.running?.start
        try show(["appearance.fontSize": 24, "appearance.colorway": "dracula"])
        #expect(view.running?.start == start, "The opening goes on")
        #expect(isMoving(view.layer) == !reducesMotion)
        try show(["appearance.fontSize": 24, "appearance.colorway": "dracula", "appearance.animations": false])
        #expect(!isMoving(view.layer))
    }
}

private extension SettingsPerson {
    /// Whether the preview draws the look of the defaults with these values.
    func previewShows(_ values: [SettingsPlace: JSONValue]) throws -> Bool {
        layOut()
        let settings = try SettingsDocument.new.changed(by: .values(values)).settings
        let mac = MacSystemAppearanceProvider.current()
        return view(OverlayPreviewView.self)?.shown?.theme == VisualTheme(settings.appearance, macOS: SystemAppearance(
            highContrast: false, reduceTransparency: mac.reduceTransparency, reduceMotion: mac.reduceMotion))
    }
}
