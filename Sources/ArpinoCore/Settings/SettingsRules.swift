/// Every key of the settings file, in the order of `docs/configuration.md`. The defaults, the check of a file, the JSON
/// Schema and the output of `Arpino defaults` come from this table. After a change, write the schema again:
/// `Arpino schema > docs/config.schema.json`.
enum SettingsRules {
    static let all: [SettingsKey] = [
        .init("$schema", "The address of the JSON Schema, for your editor. Arpino never opens it.",
              .text(upTo: 1_000), nil),
        .init("schemaVersion", "The version of this file format.", .version, 1),
        .init("shortcuts", "The shortcuts that work in every app.", shortcuts),
        .init("grid", "The keys of the grid.", [
            .init("keys", "The 16 keys that choose a row, a column and a small cell, in this order. "
                + "The labels of Quick Mode use them too.",
                  .gridKeys, ["A S D F", "G H J K", "L Semicolon Q W", "E R T Y"]),
            .init("repeatKey", "Repeats the last click in Continuous Grid.", .key(.repeatAction), "Tab"),
        ]),
        .init("actions", "The keys that act in the grid and in Quick Mode.", actions),
        .init("nudge", "Moves the chosen spot, or the pointer in Free Mode, in small steps.", [
            .init("step", "The length of a step, in points. With Shift, an arrow key makes ten steps.",
                  .whole(1...100), 1),
            .init("wasd", "true: W, A, S and D nudge too while you hold a click key.", .boolean, false),
            .init("holdMilliseconds", "How long you hold a click key before W, A, S and D nudge.",
                  .whole(100...1_000), 180),
        ]),
        .init("drag", "The key that drags. null: no key drags.", [
            .init("key", "Picks up and drops.", .key(.actionInBothModes), "U"),
            .init("gesture", "toggle: tap to pick up, tap to drop. hold: hold to carry, release to drop.",
                  .oneOf(["toggle", "hold"]), "toggle"),
        ], orNull: true),
        .init("freeMode", "Free Mode, which moves the pointer while you hold a key.", freeMode),
        .init("controls", "How Arpino finds buttons and other controls.", [
            .init("guided", "true: after you choose a spot, Arpino looks for a control there and suggests it.",
                  .boolean, true),
            .init("moveToOnlyControl", "true: the pointer goes by itself to the only control in a chosen square, "
                + "if Arpino could check the whole window.", .boolean, true),
            .init("askChromiumApps", "true: Arpino asks apps built on Chromium, such as Slack and Spotify, to describe "
                + "their controls.", .boolean, true),
        ]),
        .init("loupe", "Shows the chosen square larger.", [
            .init("enabled", "true: the loupe is on. It needs the Screen Recording permission.", .boolean, false),
            .init("magnification", "How much larger.", .number(1.1...2.5), 1.5),
        ]),
        .init("appearance", "The look of the overlay.", appearance),
    ]

    /// All defaults, as in a file that has every key.
    static let defaults = all.standard

    /// Every single setting. The drag key and its gesture are one, because `null` turns off both. The colors of a look
    /// are one, because a colorway replaces them together.
    static let places = places(of: all, in: "")

    private static func places(of keys: [SettingsKey], in parent: SettingsPlace) -> [SettingsPlace] {
        keys.filter { $0.standard != nil }.flatMap { key -> [SettingsPlace] in
            let place = parent.appending(key.name)
            guard case .object(let keys) = key.rule, keys.contains(where: { $0.standard != nil })
            else { return [place] }
            return places(of: keys, in: place)
        }
    }

    // MARK: - Keys

    private static let shortcuts: [SettingsKey] = [
        .init("grid", "Opens the grid. A tap of a modifier key, a key with modifiers, or F13 to F20.",
              .shortcut(orTap: true), "tap rightCommand"),
        .init("quickMode", "Opens Quick Mode. null: no shortcut.",
              .orNull(.shortcut(orTap: true)), "tap rightOption"),
        .init("freeMode", "Opens Free Mode. null: no shortcut.", .orNull(.shortcut(orTap: true)), .null),
        .init("pause", "Pauses and resumes Arpino. It cannot be a tap.",
              .shortcut(orTap: false), "control+option+command+P"),
    ]

    private static let actions: [SettingsKey] = [
        .init("click", "Clicks.", .key(.action), "Space"),
        .init("doubleClick", "Double-clicks.", .key(.action), "Z"),
        .init("rightClick", "Right-clicks.", .key(.action), "N"),
        .init("middleClick", "Middle-clicks.", .key(.action), "X"),
        .init("confirm", "Does the selected action. In Free Mode, it clicks and closes the mode.",
              .key(.actionInBothModes), "Return"),
        .init("nextAction", "Selects click or move.", .key(.action), "PageUp"),
        .init("nextButton", "Selects the next mouse button.", .key(.action), "PageDown"),
        .init("nextClickCount", "Selects one, two or three clicks.", .key(.action), "V"),
    ]

    private static let freeMode: [SettingsKey] = [
        .init("keys", "The keys of Free Mode.", [
            .init("up", "Moves up.", .key(.freeMode), "W"),
            .init("left", "Moves left.", .key(.freeMode), "A"),
            .init("down", "Moves down.", .key(.freeMode), "S"),
            .init("right", "Moves right.", .key(.freeMode), "D"),
            .init("slow", "One quarter of the speed.", .key(.freeMode), "J"),
            .init("fast2x", "2 times the speed.", .key(.freeMode), "K"),
            .init("fast4x", "4 times the speed.", .key(.freeMode), "L"),
            .init("fast8x", "8 times the speed.", .key(.freeMode), "Semicolon"),
            .init("leftButton", "The left mouse button.", .key(.freeMode), "Space"),
            .init("rightButton", "The right mouse button.", .key(.freeMode), "R"),
            .init("middleButton", "The middle mouse button.", .key(.freeMode), "E"),
            .init("backButton", "The Back button.", .key(.freeMode), "Q"),
            .init("forwardButton", "The Forward button.", .key(.freeMode), "F"),
            .init("scrollUp", "Scrolls up.", .key(.freeModeScroll), "M"),
            .init("scrollDown", "Scrolls down.", .key(.freeModeScroll), "Comma"),
            .init("scrollLeft", "Scrolls left.", .key(.freeModeScroll), "Period"),
            .init("scrollRight", "Scrolls right.", .key(.freeModeScroll), "Slash"),
        ]),
        .init("speed", "The speed of the pointer, in points per second.", .positive(upTo: 10_000), 600),
        .init("easeInMilliseconds", "How long the pointer takes to reach that speed.", .whole(0...2_000), 250),
        .init("scrollLines", "The lines for each press of a scroll key.", .whole(1...100), 3),
        .init("scrollSpeed", "The speed while you hold a scroll key, in points per second.",
              .positive(upTo: 10_000), 600),
        .init("closeAfterSeconds", "Free Mode closes after this time without a key. 0: it stays open.",
              .number(0...3_600), 10),
    ]

    // MARK: - Appearance

    private static let appearance: [SettingsKey] = [
        .init("colorway", "The set of colors.", .oneOf(Colorway.allCases.map(\.rawValue)), "arpino"),
        .init("opacity", "The opacity of the grid. The status, the marks and Quick Mode's labels stay as they are.",
              .number(0.1...1), 0.5),
        .init("translucent", "true: the screen behind the overlay is blurred. false: it stays sharp. "
            + "How much shows through depends on opacity.", .boolean, true),
        .init("hints", "true: the overlay shows short instructions.", .boolean, true),
        .init("animations", "true: the overlay moves when it opens and when you choose. "
            + "Reduce Motion in macOS also turns this off.", .boolean, true),
        .init("edgeGlow", "true: a colored light glows along the edge of the grid.", .boolean, true),
        .init("fontSize", "The size of the grid's labels and of the status, in points. "
            + "Quick Mode's labels have a fixed size.",
              .number(1...72), 14),
        .init("lineWidth", "The width of the border, in points.", .positive(upTo: 10), 1.25),
        .init("cellLineWidth", "The width of the lines between the squares, in points.", .positive(upTo: 10), 0.75),
        .init("markSize", "The size of the mark at the target, in points. On small cells it is smaller.",
              .number(6...64), 16),
        .init("markLineWidth", "The width of its lines, in points, but at most a quarter of its size.",
              .positive(upTo: 10), 2),
        .init("colors", "Your own colors, as #RRGGBB or #RRGGBBAA. All others come from the colorway.", colors),
        .init("highContrast", "The look while Increase Contrast is on in macOS.", [
            .init("lineWidth", "The width of the border, in points.", .positive(upTo: 12), 2),
            .init("cellLineWidth", "The width of the lines between the squares, in points.", .positive(upTo: 12), 1.25),
            .init("colors", "Your own colors for this look.", colors),
        ]),
    ]

    /// They have no default of their own, because the colorway gives it.
    private static let colors = OverlayColor.allCases.map {
        SettingsKey($0.rawValue, $0.description, .color, nil)
    }
}
