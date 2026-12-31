import Foundation

/// Failure to project an already-normalized configuration into the typed
/// appearance input. A normalized value produced by `ConfigurationCompiler`
/// should always project successfully; this remains a closed failure so a
/// future schema/compiler change cannot reach the renderer as an untyped value.
public enum ConfigurationAppearanceProjectionError: Error, Equatable, Sendable {
    case malformed
}

public extension NormalizedConfiguration {
    /// Returns the complete typed appearance section. The JSON boundary is
    /// decoded once into private Codable value types; renderers never receive
    /// a dictionary or raw configuration data.
    func appearanceInput() -> Result<VisualThemeInput, ConfigurationAppearanceProjectionError> {
        do {
            let root = try JSONDecoder().decode(
                ConfigurationAppearanceRoot.self,
                from: canonicalJSON()
            )
            guard let input = root.appearance.visualThemeInput else {
                return .failure(.malformed)
            }
            return .success(input)
        } catch {
            return .failure(.malformed)
        }
    }

    /// C17 supports appearance-only edits. This compares every normalized
    /// top-level field except `appearance` against the packaged baseline.
    func isAppearanceOnly(comparedTo baseline: NormalizedConfiguration) -> Bool {
        guard
            var candidateParser = ConfigurationJSONParser(data: canonicalJSON()),
            case .object(var candidate) = candidateParser.parseDocument(),
            var baselineParser = ConfigurationJSONParser(data: baseline.canonicalJSON()),
            case .object(var defaultValue) = baselineParser.parseDocument()
        else {
            return false
        }
        candidate.removeValue(forKey: "appearance")
        defaultValue.removeValue(forKey: "appearance")
        return ConfigurationJSONValue.object(candidate).canonicalJSON
            == ConfigurationJSONValue.object(defaultValue).canonicalJSON
    }
}

private struct ConfigurationAppearanceRoot: Decodable {
    let appearance: ConfigurationAppearanceValue
}

private struct ConfigurationAppearanceValue: Decodable {
    let preset: String
    let backdrop: Backdrop
    let grid: Grid
    let text: Text
    let cursor: Cursor
    let states: States
    let motion: Motion
    let highContrast: HighContrast
    // Absent in normalized documents built from older baselines.
    let showOnScreenHints: Bool?

    struct Backdrop: Decodable {
        let style: String
        let tint: String
        let solidFallback: String
        let masterOpacity: Double
        let panelShadow: Shadow
    }

    struct Grid: Decodable {
        let primaryStroke: String
        let mutedStroke: String
        let selectedFill: String
        let subgridStroke: String
        let lineWidth: Double
        let subgridLineWidth: Double
        // Absent in normalized documents built from older baselines.
        let rainbowEdgeGlow: Bool?
    }

    struct Text: Decodable {
        let primary: String
        let secondary: String
        let muted: String
        let backing: String
        let outline: String
        let typographyRole: String
        let fontSize: Double
        let fontWeight: Int
        let shadow: Shadow
    }

    struct Cursor: Decodable {
        let `default`: String
        let move: String
        let drag: String
        let alternate: String
        let size: Double
        let strokeWidth: Double
        let shadow: Shadow
    }

    struct States: Decodable {
        let modal: String
        let success: String
        let warning: String
        let error: String
        let paused: String
        let secureInput: String
        let configurationError: String
    }

    struct Motion: Decodable {
        let selectionMilliseconds: Int
        let respectReduceMotion: Bool
        // Absent in normalized documents built from older baselines.
        let uiAnimations: Bool?
        let gridOpeningStyle: GridOpeningStyle?
    }

    struct HighContrast: Decodable {
        let backdropTint: String
        let solidFallback: String
        let primaryStroke: String
        let mutedStroke: String
        let selectedFill: String
        let primaryText: String
        let secondaryText: String
        let mutedText: String
        let labelBacking: String
        let labelOutline: String
        let modal: String
        let warning: String
        let error: String
        let lineWidth: Double
        let subgridLineWidth: Double
    }

    struct Shadow: Decodable {
        let color: String
        let radius: Double
        let offsetX: Double
        let offsetY: Double
    }

    var visualThemeInput: VisualThemeInput? {
        guard let preset = VisualThemePreset(rawValue: preset),
              let backdropStyle = VisualBackdropStyle(rawValue: backdrop.style),
              let typographyRole = VisualTypographyRole(rawValue: text.typographyRole)
        else {
            return nil
        }
        return VisualThemeInput(
            preset: preset,
            backdrop: .init(
                style: backdropStyle,
                tint: backdrop.tint,
                solidFallback: backdrop.solidFallback,
                masterOpacity: backdrop.masterOpacity,
                panelShadow: backdrop.panelShadow.visualShadow
            ),
            grid: .init(
                primaryStroke: grid.primaryStroke,
                mutedStroke: grid.mutedStroke,
                selectedFill: grid.selectedFill,
                subgridStroke: grid.subgridStroke,
                lineWidth: grid.lineWidth,
                subgridLineWidth: grid.subgridLineWidth,
                rainbowEdgeGlow: grid.rainbowEdgeGlow ?? true
            ),
            text: .init(
                primary: text.primary,
                secondary: text.secondary,
                muted: text.muted,
                backing: text.backing,
                outline: text.outline,
                typographyRole: typographyRole,
                fontSize: text.fontSize,
                fontWeight: text.fontWeight,
                shadow: text.shadow.visualShadow
            ),
            cursor: .init(
                defaultColor: cursor.default,
                move: cursor.move,
                drag: cursor.drag,
                alternate: cursor.alternate,
                size: cursor.size,
                strokeWidth: cursor.strokeWidth,
                shadow: cursor.shadow.visualShadow
            ),
            states: .init(
                modal: states.modal,
                success: states.success,
                warning: states.warning,
                error: states.error,
                paused: states.paused,
                secureInput: states.secureInput,
                configurationError: states.configurationError
            ),
            motion: .init(
                selectionMilliseconds: motion.selectionMilliseconds,
                respectReduceMotion: motion.respectReduceMotion,
                uiAnimations: motion.uiAnimations ?? true,
                gridOpeningStyle: motion.gridOpeningStyle ?? .current
            ),
            highContrast: .init(
                backdropTint: highContrast.backdropTint,
                solidFallback: highContrast.solidFallback,
                primaryStroke: highContrast.primaryStroke,
                mutedStroke: highContrast.mutedStroke,
                selectedFill: highContrast.selectedFill,
                primaryText: highContrast.primaryText,
                secondaryText: highContrast.secondaryText,
                mutedText: highContrast.mutedText,
                labelBacking: highContrast.labelBacking,
                labelOutline: highContrast.labelOutline,
                modal: highContrast.modal,
                warning: highContrast.warning,
                error: highContrast.error,
                lineWidth: highContrast.lineWidth,
                subgridLineWidth: highContrast.subgridLineWidth
            ),
            showOnScreenHints: showOnScreenHints ?? true
        )
    }
}

private extension ConfigurationAppearanceValue.Shadow {
    var visualShadow: VisualShadow {
        VisualShadow(
            color: color,
            radius: radius,
            offsetX: offsetX,
            offsetY: offsetY
        )
    }
}
