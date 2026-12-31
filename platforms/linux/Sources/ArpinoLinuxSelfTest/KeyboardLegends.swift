import ArpinoLinuxNative
import Foundation
import MerisiCore

/// The nested compositor is started with these three keymaps and without
/// any access to a real keyboard. Each probe names a physical US position.
func checkKeyboardLegends() -> Int32 {
    guard ProcessInfo.processInfo.environment["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true
    else { report("Keyboard legends", "skipped", "needs the isolated window-check.py desktop"); return 3 }
    do {
        let compositor = try LinuxCompositor()
        let us = compositor.legend(group: 0), german = compositor.legend(group: 1), french = compositor.legend(group: 2)
        for (layout, key, glyph) in [(us, "Y", "Y"), (us, "Semicolon", ";"),
                                     (german, "Y", "Z"), (german, "Z", "Y"), (german, "Semicolon", "Ö"),
                                     (french, "A", "Q"), (french, "Q", "A"), (french, "1", "&")] {
            try require(layout.glyph(forKey: key) == glyph,
                        "\(key) should show \(glyph), got \(layout.glyph(forKey: key))")
        }
        try require(german.searchCharacter(forKey: "Z") == "y", "search did not follow the layout")
        try require(compositor.legend(group: .max).glyph(forKey: "Y") == "Y", "missing map fallback")
        if ProcessInfo.processInfo.environment["XKB_DEFAULT_OPTIONS"] == "grp:lshift_toggle" {
            try require(!LinuxSelectionMonitor.available(), "layout-switching Left Shift was allowed")
            report("Range selection", "passed", "Left Shift assigned to layout switching was refused")
        } else {
            guard let monitor = LinuxSelectionMonitor(), monitor.isNeutral() else {
                throw Failed("no neutral modifier state for US, German and French")
            }
            try require(!monitor.hasOnlyShift(waitForPress: true), "an absent Shift was reported as pressed")
            report("Range selection", "passed", "ordinary map verified, missing Shift timed out")
        }
        report("Keyboard legends", "passed", "US, German and French labels from the Wayland keymap")
        return 0
    } catch {
        report("Keyboard legends", "FAILED", "\(error)")
        return 1
    }
}

/// Real seat maps in scripts/linux/keyboard-layouts.sh. Every probe uses a
/// physical key and some of them deliberately have no unmodified text.
private let keycaps: [String: [String: String]] = [
    "es": ["Semicolon": "Ñ", "Quote": "´", "Minus": "'"],
    "it": ["Semicolon": "ò", "Quote": "à", "Equal": "ì"],
    "pt": ["Semicolon": "Ç", "RightBracket": "´", "Backslash": "~"],
    "br": ["Semicolon": "Ç", "LeftBracket": "´", "RightBracket": "[", "Quote": "~"],
    "gb": ["Backslash": "#", "A": "A"],
    "dk": ["Semicolon": "Æ", "Quote": "Ø", "RightBracket": "¨"],
    "fo": ["Semicolon": "Æ", "Quote": "Ø", "RightBracket": "Ð"],
    "is": ["Grave": "˚", "Semicolon": "Æ", "Quote": "´", "Slash": "Þ"],
    "se": ["Semicolon": "Ö", "Quote": "Ä", "LeftBracket": "Å"],
    "no": ["Semicolon": "Ø", "Quote": "Æ", "RightBracket": "¨"],
    "fi": ["Semicolon": "Ö", "Quote": "Ä", "Equal": "´"],
    "ch": ["Y": "Z", "Equal": "^", "RightBracket": "¨"],
    "be": ["A": "Q", "Q": "A", "LeftBracket": "^", "Backslash": "µ"],
    "cz": ["Y": "Z", "Equal": "´", "Backslash": "¨"],
    "tr": ["Semicolon": "Ş", "Period": "Ç", "LeftBracket": "Ğ"],
    "hu": ["Y": "Z", "Semicolon": "É", "Quote": "Á"],
    "jp": ["LeftBracket": "@", "RightBracket": "[", "Backslash": "]"],
    "kr": ["A": "A", "Y": "Y", "Semicolon": ";"],
    "cn": ["A": "A", "Y": "Y", "Semicolon": ";"],
    "nl": ["Grave": "@", "LeftBracket": "¨", "Quote": "´"],
    "us:dvorak": ["Q": "'", "W": ",", "S": "O", "Slash": "Z"],
    "us:colemak": ["E": "F", "T": "G", "S": "R", "Semicolon": "O"],
    "us:intl": ["Quote": "´", "A": "A"],
    "us:workman": ["W": "D", "E": "R", "S": "S", "D": "H"],
    "fr:bepo": ["Q": "B", "W": "É", "Y": "^", "A": "A"],
    "ca:fr": ["LeftBracket": "^", "RightBracket": "¸", "Slash": "É"],
    "de:neo": ["Q": "X", "A": "U", "RightBracket": "´"],
    "us:dvp": ["Q": ";", "S": "O", "Slash": "Z"]
]

func checkLayoutVariants() -> Int32 {
    let env = ProcessInfo.processInfo.environment
    guard env["WAYLAND_DISPLAY"]?.hasPrefix("arpino-nested-") == true,
          let layouts = env["XKB_DEFAULT_LAYOUT"]?.components(separatedBy: ",")
    else { report("Keyboard layouts", "skipped", "needs keyboard-layouts.sh"); return 3 }
    do {
        let seat = try LinuxCompositor()
        if layouts == ["ru", "de", "fr", "gr"] {
            let first = seat.legend(group: 0)
            try require(first.glyph(forKey: "Z") == "Y", "did not find the first Latin layout")
            let french = seat.legend(group: 2)
            try require(french.glyph(forKey: "A") == "Q" && french.searchCharacter(forKey: "2") == "e",
                        "expected French glyphs and accent folding")
            try require(seat.legend(group: 3) == french && seat.legend(group: 0) == french,
                        "Greek or Russian lost the most recent Latin layout")
            report("Keyboard layouts", "passed", "Russian, German, French and Greek layout switching")
            return 0
        }
        let variants = env["XKB_DEFAULT_VARIANT"]?.components(separatedBy: ",") ?? []
        var checked = [String]()
        for (index, layout) in layouts.enumerated() {
            let variant = index < variants.count ? variants[index] : ""
            let name = variant.isEmpty ? layout : layout + ":" + variant
            guard let expected = keycaps[name] else { throw Failed("missing probes for \(name)") }
            let legend = seat.legend(group: UInt32(index))
            for (key, cap) in expected {
                let value = legend.glyph(forKey: key)
                try require(value == cap, "\(name) \(key) should show \(cap), got \(value)")
            }
            let unique = Set(KeyLegend.printableKeys.map(legend.glyph(forKey:)))
            try require(unique.count == KeyLegend.printableKeys.count, "duplicate key in \(name)")
            checked.append(name)
        }
        report("Keyboard layouts", "passed", checked.joined(separator: ", "))
        return 0
    } catch {
        report("Keyboard layouts", "FAILED", "\(error)")
        return 1
    }
}
