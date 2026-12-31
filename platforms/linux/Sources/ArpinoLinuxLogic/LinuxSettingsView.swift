import ArpinoCore
import Foundation
import MerisiCore

private func preview(_ theme: OverlayAppearance, _ look: OverlayLook, reducedMotion: Bool) -> [String: Any] {
    func ink(_ part: OverlayColor) -> String { theme.color(of: part, in: look) }
    return [
        "foreground": ink(.labels), "background": ink(.backdrop), "accent": ink(.border),
        "selection": ink(.selection), "labels": ink(.labelPlate), "line": ink(.lines),
        "opacity": theme.opacity, "fontSize": theme.fontSize, "width": theme[look].lineWidth,
        "duration": reducedMotion || !theme.isAnimated ? 0 : 155, "buckets": true, "startScale": 0.97,
        "reducedMotion": reducedMotion, "peakGlowOpacity": 0.65,
        "glow": theme.hasEdgeGlow ? [ink(.moveMark), ink(.dragMark), ink(.otherButtonMark), ink(.foundControl)] : [],
        "glowOpacity": 0.42
    ]
}

// Qt displays the effective colors and individual grid keys. A save sends
// back only changed fields, keeping the rest of a partial JSONC file intact.
private func controls(_ settings: ArpinoSettings) throws -> [String: Any] {
    guard var root = try JSONSerialization.jsonObject(with: Data(settings.values.line.utf8)) as? [String: Any],
          var grid = root["grid"] as? [String: Any], let rows = grid["keys"] as? [String],
          var appearance = root["appearance"] as? [String: Any],
          var high = appearance["highContrast"] as? [String: Any] else { throw LinuxSettingsError.invalid }
    grid["keys"] = rows.map { $0.split(separator: " ").map(String.init) }
    root["grid"] = grid
    func colors(_ look: OverlayLook) -> [String: String] {
        Dictionary(uniqueKeysWithValues: OverlayColor.allCases.map {
            ($0.rawValue, settings.appearance.color(of: $0, in: look))
        })
    }
    appearance["colors"] = colors(.standard)
    high["colors"] = colors(.highContrast)
    appearance["highContrast"] = high
    root["appearance"] = appearance
    return root
}

extension LinuxProfileEditor {
    package func initialControls() throws -> [String: Any] {
        let keyLabels = Dictionary(uniqueKeysWithValues: MerisiCore.KeyLegend.printableKeys.map {
            ($0, MerisiCore.KeyLegend.unitedStatesGlyph(forKey: $0))
        })
        var scanCodes = [String: String]()
        for code in UInt16(1)...190 { scanCodes[String(code + 8)] = LinuxKeyTable.name(code) }
        let palettes: [[String: Any]] = Colorway.allCases.map { palette in
            var colors = ["appearance.colorway": palette.rawValue]
            for look in OverlayLook.allCases {
                for part in OverlayColor.allCases {
                    colors[LinuxProfileEditor.prefix(look) + "." + part.rawValue] = palette.color(of: part, in: look)
                }
            }
            return ["name": palette.name, "colors": colors]
        }
        return ["palettes": palettes, "scanCodes": scanCodes, "keyLabels": keyLabels,
                              "configurationPath": configurationPath,
                              "savedFile": hasSavedConfiguration, "config": try controls(document.settings),
                              "defaults": try controls(LinuxProfile.defaults), "keys": PlatformSettings.keys]
    }

    package func respond(to operation: String) -> [String: Any] {
        do {
            switch operation {
            case "undo", "redo": try undo(redo: operation == "redo")
            default: try edit(Data(operation.utf8))
            }
            let reduced = currentLinuxAppearance().reduceMotion
            let settings = document.settings
            return ["theme": preview(settings.appearance, .standard, reducedMotion: reduced),
                                  "highContrast": preview(settings.appearance, .highContrast, reducedMotion: reduced),
                                  "config": try controls(settings), "undo": canUndo, "redo": canRedo,
                                  "savedFile": hasSavedConfiguration]
        } catch { return ["error": LinuxProfile.explanation(error)] }
    }
}
