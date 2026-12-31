import Foundation

public struct SystemAppearance: Equatable, Sendable {
    public let highContrast: Bool
    public let reduceTransparency: Bool
    public let reduceMotion: Bool
    public let reducedEffects: Bool

    public init(
        highContrast: Bool = false,
        reduceTransparency: Bool = false,
        reduceMotion: Bool = false,
        reducedEffects: Bool = false
    ) {
        self.highContrast = highContrast
        self.reduceTransparency = reduceTransparency
        self.reduceMotion = reduceMotion
        self.reducedEffects = reducedEffects
    }
}

public enum VisualThemePreset: String, CaseIterable, Equatable, Sendable {
    case merisiMidnight
}

public enum VisualTypographyRole: String, Equatable, Sendable {
    case systemCompact
}

public enum VisualBackdropStyle: String, Equatable, Sendable {
    case solid
    case systemTranslucent
}

public struct VisualShadow: Equatable, Sendable {
    public let color: String
    public let radius: Double
    public let offsetX: Double
    public let offsetY: Double

    public init(
        color: String,
        radius: Double = 2,
        offsetX: Double = 0,
        offsetY: Double = 1
    ) {
        self.color = color
        self.radius = radius
        self.offsetX = offsetX
        self.offsetY = offsetY
    }
}

public struct VisualThemeInput: Equatable, Sendable {
    public struct Backdrop: Equatable, Sendable {
        public let style: VisualBackdropStyle
        public let tint: String
        public let solidFallback: String
        public let masterOpacity: Double
        public let panelShadow: VisualShadow

        public init(
            style: VisualBackdropStyle = .systemTranslucent,
            tint: String = "#08111AB8",
            solidFallback: String = "#08111AF2",
            masterOpacity: Double = 1,
            panelShadow: VisualShadow = VisualShadow(
                color: "#00000066",
                radius: 10,
                offsetX: 0,
                offsetY: 3
            )
        ) {
            self.style = style
            self.tint = tint
            self.solidFallback = solidFallback
            self.masterOpacity = masterOpacity
            self.panelShadow = panelShadow
        }
    }

    public struct Grid: Equatable, Sendable {
        public let primaryStroke: String
        public let mutedStroke: String
        public let selectedFill: String
        public let subgridStroke: String
        public let lineWidth: Double
        public let subgridLineWidth: Double
        /// Owner-facing "Rainbow edge glow" switch. Independent of UI
        /// animations, which only decide whether the glow blooms or is static.
        public let rainbowEdgeGlow: Bool

        public init(
            primaryStroke: String = "#22D3EE",
            mutedStroke: String = "#64748B99",
            selectedFill: String = "#0E749066",
            subgridStroke: String = "#94A3B880",
            lineWidth: Double = 1.25,
            subgridLineWidth: Double = 0.75,
            rainbowEdgeGlow: Bool = true
        ) {
            self.primaryStroke = primaryStroke
            self.mutedStroke = mutedStroke
            self.selectedFill = selectedFill
            self.subgridStroke = subgridStroke
            self.lineWidth = lineWidth
            self.subgridLineWidth = subgridLineWidth
            self.rainbowEdgeGlow = rainbowEdgeGlow
        }
    }

    public struct Text: Equatable, Sendable {
        public let primary: String
        public let secondary: String
        public let muted: String
        public let backing: String
        public let outline: String
        public let typographyRole: VisualTypographyRole
        public let fontSize: Double
        public let fontWeight: Int
        public let shadow: VisualShadow

        public init(
            primary: String = "#F8FAFC",
            secondary: String = "#CBD5E1",
            muted: String = "#94A3B8",
            backing: String = "#020617D9",
            outline: String = "#020617",
            typographyRole: VisualTypographyRole = .systemCompact,
            fontSize: Double = 14,
            fontWeight: Int = 600,
            shadow: VisualShadow = VisualShadow(
                color: "#000000B3",
                radius: 2,
                offsetX: 0,
                offsetY: 1
            )
        ) {
            self.primary = primary
            self.secondary = secondary
            self.muted = muted
            self.backing = backing
            self.outline = outline
            self.typographyRole = typographyRole
            self.fontSize = fontSize
            self.fontWeight = fontWeight
            self.shadow = shadow
        }
    }

    public struct Cursor: Equatable, Sendable {
        public let defaultColor: String
        public let move: String
        public let drag: String
        public let alternate: String
        public let size: Double
        public let strokeWidth: Double
        public let shadow: VisualShadow

        public init(
            defaultColor: String = "#F8FAFC",
            move: String = "#22D3EE",
            drag: String = "#FB7185",
            alternate: String = "#A78BFA",
            size: Double = 16,
            strokeWidth: Double = 2,
            shadow: VisualShadow = VisualShadow(
                color: "#00000099",
                radius: 3,
                offsetX: 0,
                offsetY: 1
            )
        ) {
            self.defaultColor = defaultColor
            self.move = move
            self.drag = drag
            self.alternate = alternate
            self.size = size
            self.strokeWidth = strokeWidth
            self.shadow = shadow
        }
    }

    public struct States: Equatable, Sendable {
        public let modal: String
        public let success: String
        public let warning: String
        public let error: String
        public let paused: String
        public let secureInput: String
        public let configurationError: String

        public init(
            modal: String = "#F59E0B",
            success: String = "#34D399",
            warning: String = "#FBBF24",
            error: String = "#FB7185",
            paused: String = "#94A3B8",
            secureInput: String = "#C4B5FD",
            configurationError: String = "#FDA4AF"
        ) {
            self.modal = modal
            self.success = success
            self.warning = warning
            self.error = error
            self.paused = paused
            self.secureInput = secureInput
            self.configurationError = configurationError
        }
    }

    public struct Motion: Equatable, Sendable {
        public let selectionMilliseconds: Int
        public let respectReduceMotion: Bool
        /// Fixed overlay entrance length used while UI animations are on.
        public static let entranceMilliseconds: UInt64 = 600
        /// Owner-facing "UI animations" switch. Off restores immediate
        /// appearance; macOS Reduce Motion always wins when it is on.
        public let uiAnimations: Bool
        public let gridOpeningStyle: GridOpeningStyle

        public init(
            selectionMilliseconds: Int = 80,
            respectReduceMotion: Bool = true,
            uiAnimations: Bool = true,
            gridOpeningStyle: GridOpeningStyle = .current
        ) {
            self.selectionMilliseconds = selectionMilliseconds
            self.respectReduceMotion = respectReduceMotion
            self.uiAnimations = uiAnimations
            self.gridOpeningStyle = gridOpeningStyle
        }
    }

    public struct HighContrast: Equatable, Sendable {
        public let backdropTint: String
        public let solidFallback: String
        public let primaryStroke: String
        public let mutedStroke: String
        public let selectedFill: String
        public let primaryText: String
        public let secondaryText: String
        public let mutedText: String
        public let labelBacking: String
        public let labelOutline: String
        public let modal: String
        public let warning: String
        public let error: String
        public let lineWidth: Double
        public let subgridLineWidth: Double

        public init(
            backdropTint: String = "#020617F0",
            solidFallback: String = "#020617FC",
            primaryStroke: String = "#00E5FF",
            mutedStroke: String = "#CBD5E1",
            selectedFill: String = "#155E75CC",
            primaryText: String = "#FFFFFF",
            secondaryText: String = "#F1F5F9",
            mutedText: String = "#E2E8F0",
            labelBacking: String = "#000000F2",
            labelOutline: String = "#000000",
            modal: String = "#FFB000",
            warning: String = "#FFD84D",
            error: String = "#FF5C7A",
            lineWidth: Double = 2,
            subgridLineWidth: Double = 1.25
        ) {
            self.backdropTint = backdropTint
            self.solidFallback = solidFallback
            self.primaryStroke = primaryStroke
            self.mutedStroke = mutedStroke
            self.selectedFill = selectedFill
            self.primaryText = primaryText
            self.secondaryText = secondaryText
            self.mutedText = mutedText
            self.labelBacking = labelBacking
            self.labelOutline = labelOutline
            self.modal = modal
            self.warning = warning
            self.error = error
            self.lineWidth = lineWidth
            self.subgridLineWidth = subgridLineWidth
        }
    }

    public let preset: VisualThemePreset
    public let backdrop: Backdrop
    public let grid: Grid
    public let text: Text
    public let cursor: Cursor
    public let states: States
    public let motion: Motion
    public let highContrast: HighContrast
    /// Owner-facing "Show on-screen hints" switch. Off hides only optional
    /// key instructions in the overlay status row; target letters, state,
    /// safety cues and accessibility text are unaffected.
    public let showOnScreenHints: Bool

    public init(
        preset: VisualThemePreset = .merisiMidnight,
        backdrop: Backdrop = Backdrop(),
        grid: Grid = Grid(),
        text: Text = Text(),
        cursor: Cursor = Cursor(),
        states: States = States(),
        motion: Motion = Motion(),
        highContrast: HighContrast = HighContrast(),
        showOnScreenHints: Bool = true
    ) {
        self.preset = preset
        self.backdrop = backdrop
        self.grid = grid
        self.text = text
        self.cursor = cursor
        self.states = states
        self.motion = motion
        self.highContrast = highContrast
        self.showOnScreenHints = showOnScreenHints
    }

    public static let merisiMidnight = VisualThemeInput()
}

public enum VisualThemeDiagnosticField: String, Hashable, Sendable {
    case backdropTint = "appearance.backdrop.tint"
    case backdropSolidFallback = "appearance.backdrop.solidFallback"
    case backdropMasterOpacity = "appearance.backdrop.masterOpacity"
    case backdropPanelShadowColor = "appearance.backdrop.panelShadow.color"
    case backdropPanelShadowRadius = "appearance.backdrop.panelShadow.radius"
    case backdropPanelShadowOffsetX = "appearance.backdrop.panelShadow.offsetX"
    case backdropPanelShadowOffsetY = "appearance.backdrop.panelShadow.offsetY"
    case gridPrimaryStroke = "appearance.grid.primaryStroke"
    case gridMutedStroke = "appearance.grid.mutedStroke"
    case gridSelectedFill = "appearance.grid.selectedFill"
    case gridSubgridStroke = "appearance.grid.subgridStroke"
    case gridLineWidth = "appearance.grid.lineWidth"
    case gridSubgridLineWidth = "appearance.grid.subgridLineWidth"
    case textPrimary = "appearance.text.primary"
    case textSecondary = "appearance.text.secondary"
    case textMuted = "appearance.text.muted"
    case textBacking = "appearance.text.backing"
    case textOutline = "appearance.text.outline"
    case textFontSize = "appearance.text.fontSize"
    case textFontWeight = "appearance.text.fontWeight"
    case textShadowColor = "appearance.text.shadow.color"
    case textShadowRadius = "appearance.text.shadow.radius"
    case textShadowOffsetX = "appearance.text.shadow.offsetX"
    case textShadowOffsetY = "appearance.text.shadow.offsetY"
    case cursorDefault = "appearance.cursor.default"
    case cursorMove = "appearance.cursor.move"
    case cursorDrag = "appearance.cursor.drag"
    case cursorAlternate = "appearance.cursor.alternate"
    case cursorSize = "appearance.cursor.size"
    case cursorStrokeWidth = "appearance.cursor.strokeWidth"
    case cursorShadowColor = "appearance.cursor.shadow.color"
    case cursorShadowRadius = "appearance.cursor.shadow.radius"
    case cursorShadowOffsetX = "appearance.cursor.shadow.offsetX"
    case cursorShadowOffsetY = "appearance.cursor.shadow.offsetY"
    case statesModal = "appearance.states.modal"
    case statesSuccess = "appearance.states.success"
    case statesWarning = "appearance.states.warning"
    case statesError = "appearance.states.error"
    case statesPaused = "appearance.states.paused"
    case statesSecureInput = "appearance.states.secureInput"
    case statesConfigurationError = "appearance.states.configurationError"
    case motionSelectionMilliseconds = "appearance.motion.selectionMilliseconds"
    case motionRespectReduceMotion = "appearance.motion.respectReduceMotion"
    case highContrastBackdropTint = "appearance.highContrast.backdropTint"
    case highContrastSolidFallback = "appearance.highContrast.solidFallback"
    case highContrastPrimaryStroke = "appearance.highContrast.primaryStroke"
    case highContrastMutedStroke = "appearance.highContrast.mutedStroke"
    case highContrastSelectedFill = "appearance.highContrast.selectedFill"
    case highContrastPrimaryText = "appearance.highContrast.primaryText"
    case highContrastSecondaryText = "appearance.highContrast.secondaryText"
    case highContrastMutedText = "appearance.highContrast.mutedText"
    case highContrastLabelBacking = "appearance.highContrast.labelBacking"
    case highContrastLabelOutline = "appearance.highContrast.labelOutline"
    case highContrastModal = "appearance.highContrast.modal"
    case highContrastWarning = "appearance.highContrast.warning"
    case highContrastError = "appearance.highContrast.error"
    case highContrastLineWidth = "appearance.highContrast.lineWidth"
    case highContrastSubgridLineWidth = "appearance.highContrast.subgridLineWidth"
}

public enum VisualThemeDiagnosticCode: String, Hashable, Sendable {
    case invalidColor
    case insufficientContrast
    case insufficientHighContrast
    case nonFiniteNumber
    case outOfRange
    case invalidIncrement
    case requiredValue
}

public struct VisualThemeDiagnostic: Equatable, Hashable, Sendable {
    public let field: VisualThemeDiagnosticField
    public let code: VisualThemeDiagnosticCode

    public init(
        field: VisualThemeDiagnosticField,
        code: VisualThemeDiagnosticCode
    ) {
        self.field = field
        self.code = code
    }
}

enum VisualThemeContrast {
    struct EncodedSRGBColor: Equatable, Sendable {
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double

        func multiplyingAlpha(by multiplier: Double) -> Self {
            Self(
                red: red,
                green: green,
                blue: blue,
                alpha: alpha * multiplier
            )
        }

        func composited(over destination: Self) -> Self {
            let outputAlpha = alpha + destination.alpha * (1 - alpha)
            guard outputAlpha > 0 else {
                return Self(red: 0, green: 0, blue: 0, alpha: 0)
            }

            return Self(
                red: (
                    red * alpha
                        + destination.red * destination.alpha * (1 - alpha)
                ) / outputAlpha,
                green: (
                    green * alpha
                        + destination.green * destination.alpha * (1 - alpha)
                ) / outputAlpha,
                blue: (
                    blue * alpha
                        + destination.blue * destination.alpha * (1 - alpha)
                ) / outputAlpha,
                alpha: outputAlpha
            )
        }
    }

    static func parse(_ value: String) -> EncodedSRGBColor? {
        let bytes = Array(value.utf8)
        guard (bytes.count == 7 || bytes.count == 9), bytes.first == 35 else {
            return nil
        }
        guard
            let red = component(bytes[1], bytes[2]),
            let green = component(bytes[3], bytes[4]),
            let blue = component(bytes[5], bytes[6])
        else {
            return nil
        }
        let alpha: UInt8
        if bytes.count == 9 {
            guard let parsedAlpha = component(bytes[7], bytes[8]) else {
                return nil
            }
            alpha = parsedAlpha
        } else {
            alpha = 255
        }

        return EncodedSRGBColor(
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            alpha: Double(alpha) / 255
        )
    }

    static func linearizedSRGB(_ channel: Double) -> Double {
        if channel <= 0.04045 {
            return channel / 12.92
        }
        return pow((channel + 0.055) / 1.055, 2.4)
    }

    static func contrastRatio(
        foreground: EncodedSRGBColor,
        background: EncodedSRGBColor
    ) -> Double {
        let foregroundLuminance = luminance(foreground)
        let backgroundLuminance = luminance(background)
        let lighter = max(foregroundLuminance, backgroundLuminance)
        let darker = min(foregroundLuminance, backgroundLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func meetsMinimum(ratio: Double, minimum: Double) -> Bool {
        ratio >= minimum
    }

    private static func luminance(_ color: EncodedSRGBColor) -> Double {
        0.2126 * linearizedSRGB(color.red)
            + 0.7152 * linearizedSRGB(color.green)
            + 0.0722 * linearizedSRGB(color.blue)
    }

    private static func component(_ high: UInt8, _ low: UInt8) -> UInt8? {
        guard let highNibble = nibble(high), let lowNibble = nibble(low) else {
            return nil
        }
        return highNibble * 16 + lowNibble
    }

    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57:
            byte - 48
        case 65...70:
            byte - 55
        case 97...102:
            byte - 87
        default:
            nil
        }
    }
}

public enum VisualThemeCompilationResult: Equatable, Sendable {
    case compiled(VisualTheme)
    case retainedLastKnownGood(VisualTheme, diagnostics: [VisualThemeDiagnostic])
    case rejected([VisualThemeDiagnostic])

    public var theme: VisualTheme? {
        switch self {
        case .compiled(let theme), .retainedLastKnownGood(let theme, _):
            theme
        case .rejected:
            nil
        }
    }

    public var diagnostics: [VisualThemeDiagnostic] {
        switch self {
        case .compiled:
            []
        case .retainedLastKnownGood(_, let diagnostics), .rejected(let diagnostics):
            diagnostics
        }
    }
}

/// Immutable, renderer-neutral roles for an opaque Practice stage.
public struct PracticeStageFeedbackStyle: Equatable, Sendable {
    public let fill: String
    public let badgeText: String
    public let label: String
    public let nonColorCue: OverlayNonColorCue

    fileprivate init(
        fill: String,
        badgeText: String,
        label: String,
        nonColorCue: OverlayNonColorCue
    ) {
        self.fill = fill
        self.badgeText = badgeText
        self.label = label
        self.nonColorCue = nonColorCue
    }
}

public struct PracticeStageTheme: Equatable, Sendable {
    public let generation: UInt64
    public let foundationColor: String
    public let foundationOpacity: Double
    public let requiredContentOpacity: Double
    public let transitionMilliseconds: UInt64
    public let gridStroke: String
    public let subgridStroke: String
    public let selectedFill: String
    public let gridLineWidth: Double
    public let subgridLineWidth: Double
    public let targetBoundary: String
    public let primaryText: String
    public let labelBacking: String
    public let labelOutline: String
    public let badgeText: String
    public let typographyRole: VisualTypographyRole
    public let fontSize: Double
    public let fontWeight: Int
    public let success: String
    public let error: String
    public let warning: String
    public let neutral: String

    fileprivate init(
        generation: UInt64,
        foundationColor: String,
        foundationOpacity: Double,
        requiredContentOpacity: Double,
        transitionMilliseconds: UInt64,
        gridStroke: String,
        subgridStroke: String,
        selectedFill: String,
        gridLineWidth: Double,
        subgridLineWidth: Double,
        targetBoundary: String,
        primaryText: String,
        labelBacking: String,
        labelOutline: String,
        badgeText: String,
        typographyRole: VisualTypographyRole,
        fontSize: Double,
        fontWeight: Int,
        success: String,
        error: String,
        warning: String,
        neutral: String
    ) {
        self.generation = generation
        self.foundationColor = foundationColor
        self.foundationOpacity = foundationOpacity
        self.requiredContentOpacity = requiredContentOpacity
        self.transitionMilliseconds = transitionMilliseconds
        self.gridStroke = gridStroke
        self.subgridStroke = subgridStroke
        self.selectedFill = selectedFill
        self.gridLineWidth = gridLineWidth
        self.subgridLineWidth = subgridLineWidth
        self.targetBoundary = targetBoundary
        self.primaryText = primaryText
        self.labelBacking = labelBacking
        self.labelOutline = labelOutline
        self.badgeText = badgeText
        self.typographyRole = typographyRole
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.success = success
        self.error = error
        self.warning = warning
        self.neutral = neutral
    }

    public func feedbackStyle(
        for feedback: PracticeStageFeedback
    ) -> PracticeStageFeedbackStyle {
        let fill = switch feedback {
        case .neutral, .cancelled:
            neutral
        case .correct:
            success
        case .resolvedWrong:
            error
        case .recovery:
            warning
        }
        return PracticeStageFeedbackStyle(
            fill: fill,
            badgeText: badgeText,
            label: feedback.label,
            nonColorCue: feedback.nonColorCue
        )
    }
}

public enum PracticeStageThemeCompilationResult: Equatable, Sendable {
    case compiled(PracticeStageTheme)
    case rejected([VisualThemeDiagnostic])

    public var theme: PracticeStageTheme? {
        guard case .compiled(let theme) = self else { return nil }
        return theme
    }
}

fileprivate struct VisualThemeCompilationProvenance: Equatable, Sendable {
    let input: VisualThemeInput
    let configuredHighContrast: Bool
    let systemAppearance: SystemAppearance

    // Recovery metadata is not part of an immutable resolved theme's identity.
    static func == (_ lhs: Self, _ rhs: Self) -> Bool {
        true
    }
}

/// Resolved selection emphasis belongs to the theme, not the native renderer.
/// The existing primary-stroke token supplies its color; no new config field.
public struct VisualSelectionFeedback: Equatable, Sendable {
    public let shadow: VisualShadow
    public let restingOpacity: Double
    public let peakOpacity: Double
    public let milliseconds: UInt64
}

/// Presentation-only multicolor glow around the overlay window edge: a bright
/// edge with a short smooth falloff inward.
/// Nil on the resolved theme when the owner turns the glow off. The palette is
/// fixed: it decorates the perimeter and never carries semantic state.
public struct VisualEdgeGlow: Equatable, Sendable {
    /// Ordered around the perimeter: blue, purple, pink, amber.
    public static let palette = ["#5B8CFFFF", "#A06BFFFF", "#FF6FB1FF", "#FFB547FF"]

    public let colors: [String]
    /// Depth of the band from the window edge inward, in points.
    public let width: Double
    public let restingOpacity: Double
    public let peakOpacity: Double
    /// One-shot bloom length on the entrance clock; zero means a static glow.
    public let bloomMilliseconds: UInt64
}

/// Presentation-only depth for the center-out grid entrance.
public struct VisualGridEntranceDepth: Equatable, Sendable {
    public let depthFraction: Double
    public let perspectiveFraction: Double
}

/// Missing v1 configuration fields retain Current. Supplied values are strict.
public enum GridOpeningStyle: String, Codable, CaseIterable, Sendable, Hashable {
    case current
    case renderBuckets2D
}

public struct VisualTheme: Equatable, Sendable {
    public let generation: UInt64
    public let isHighContrast: Bool
    public let usesNativeTranslucency: Bool
    public let transitionMilliseconds: UInt64
    /// Overlay entrance duration; zero when UI animations are off or macOS
    /// Reduce Motion is on.
    public let entranceMilliseconds: UInt64
    public let gridOpeningStyle: GridOpeningStyle
    /// Initial drawing scale for line-path expansion; model/target geometry stays final.
    public let entranceGridStartScale: Double
    /// Nil when motion is disabled; distances are fractions of the full field extent.
    public let entranceGridDepth: VisualGridEntranceDepth?
    /// Nil when the rainbow edge glow is off; static when motion is disabled.
    public let edgeGlow: VisualEdgeGlow?
    /// False hides optional instruction fragments from the visual status row.
    public let showsOnScreenHints: Bool
    public let backdropTint: String
    public let solidBackdrop: String
    public let primaryStroke: String
    public let mutedStroke: String
    public let selectedFill: String
    public let subgridStroke: String
    public let primaryText: String
    public let secondaryText: String
    public let mutedText: String
    public let labelBacking: String
    public let labelOutline: String
    public let typographyRole: VisualTypographyRole
    public let fontSize: Double
    public let fontWeight: Int
    public let lineWidth: Double
    public let subgridLineWidth: Double
    public let reticleColor: String
    public let cursorMoveColor: String
    public let cursorDragColor: String
    public let cursorAlternateColor: String
    public let reticleSize: Double
    public let reticleStrokeWidth: Double
    public let modalStateColor: String
    public let successStateColor: String
    public let warningStateColor: String
    public let errorStateColor: String
    public let pausedStateColor: String
    public let secureInputStateColor: String
    public let configurationErrorStateColor: String
    public let masterOpacity: Double
    public let panelShadow: VisualShadow
    public let textShadow: VisualShadow
    public let cursorShadow: VisualShadow
    public let selectionFeedback: VisualSelectionFeedback
    fileprivate let compilationProvenance: VisualThemeCompilationProvenance

    fileprivate init(
        generation: UInt64,
        isHighContrast: Bool,
        usesNativeTranslucency: Bool,
        transitionMilliseconds: UInt64,
        entranceMilliseconds: UInt64,
        gridOpeningStyle: GridOpeningStyle,
        entranceGridStartScale: Double,
        entranceGridDepth: VisualGridEntranceDepth?,
        edgeGlow: VisualEdgeGlow?,
        showsOnScreenHints: Bool,
        backdropTint: String,
        solidBackdrop: String,
        primaryStroke: String,
        mutedStroke: String,
        selectedFill: String,
        subgridStroke: String,
        primaryText: String,
        secondaryText: String,
        mutedText: String,
        labelBacking: String,
        labelOutline: String,
        typographyRole: VisualTypographyRole,
        fontSize: Double,
        fontWeight: Int,
        lineWidth: Double,
        subgridLineWidth: Double,
        reticleColor: String,
        cursorMoveColor: String,
        cursorDragColor: String,
        cursorAlternateColor: String,
        reticleSize: Double,
        reticleStrokeWidth: Double,
        modalStateColor: String,
        successStateColor: String,
        warningStateColor: String,
        errorStateColor: String,
        pausedStateColor: String,
        secureInputStateColor: String,
        configurationErrorStateColor: String,
        masterOpacity: Double,
        panelShadow: VisualShadow,
        textShadow: VisualShadow,
        cursorShadow: VisualShadow,
        selectionFeedback: VisualSelectionFeedback,
        compilationProvenance: VisualThemeCompilationProvenance
    ) {
        self.generation = generation
        self.isHighContrast = isHighContrast
        self.usesNativeTranslucency = usesNativeTranslucency
        self.transitionMilliseconds = transitionMilliseconds
        self.entranceMilliseconds = entranceMilliseconds
        self.gridOpeningStyle = gridOpeningStyle
        self.entranceGridStartScale = entranceGridStartScale
        self.entranceGridDepth = entranceGridDepth
        self.edgeGlow = edgeGlow
        self.showsOnScreenHints = showsOnScreenHints
        self.backdropTint = backdropTint
        self.solidBackdrop = solidBackdrop
        self.primaryStroke = primaryStroke
        self.mutedStroke = mutedStroke
        self.selectedFill = selectedFill
        self.subgridStroke = subgridStroke
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.mutedText = mutedText
        self.labelBacking = labelBacking
        self.labelOutline = labelOutline
        self.typographyRole = typographyRole
        self.fontSize = fontSize
        self.fontWeight = fontWeight
        self.lineWidth = lineWidth
        self.subgridLineWidth = subgridLineWidth
        self.reticleColor = reticleColor
        self.cursorMoveColor = cursorMoveColor
        self.cursorDragColor = cursorDragColor
        self.cursorAlternateColor = cursorAlternateColor
        self.reticleSize = reticleSize
        self.reticleStrokeWidth = reticleStrokeWidth
        self.modalStateColor = modalStateColor
        self.successStateColor = successStateColor
        self.warningStateColor = warningStateColor
        self.errorStateColor = errorStateColor
        self.pausedStateColor = pausedStateColor
        self.secureInputStateColor = secureInputStateColor
        self.configurationErrorStateColor = configurationErrorStateColor
        self.masterOpacity = masterOpacity
        self.panelShadow = panelShadow
        self.textShadow = textShadow
        self.cursorShadow = cursorShadow
        self.selectionFeedback = selectionFeedback
        self.compilationProvenance = compilationProvenance
    }
}

public enum VisualThemeCompiler {
    /// Compiles an opaque, motion-free foundation without changing live-theme state.
    public static func compilePracticeStage(
        from theme: VisualTheme
    ) -> PracticeStageThemeCompilationResult {
        let provenance = theme.compilationProvenance
        let normalAppearance = SystemAppearance(
            highContrast: false,
            reduceTransparency: provenance.systemAppearance.reduceTransparency,
            reduceMotion: provenance.systemAppearance.reduceMotion,
            reducedEffects: provenance.systemAppearance.reducedEffects
        )
        let highContrastAppearance = SystemAppearance(
            highContrast: true,
            reduceTransparency: provenance.systemAppearance.reduceTransparency,
            reduceMotion: provenance.systemAppearance.reduceMotion,
            reducedEffects: provenance.systemAppearance.reducedEffects
        )
        let normal = compileValidated(
            generation: theme.generation,
            input: provenance.input,
            configuredHighContrast: false,
            systemAppearance: normalAppearance
        )
        let highContrast = compileValidated(
            generation: theme.generation,
            input: provenance.input,
            configuredHighContrast: true,
            systemAppearance: highContrastAppearance
        )
        let diagnostics = practiceDiagnostics(for: normal)
            + practiceDiagnostics(for: highContrast)
        guard diagnostics.isEmpty else {
            return .rejected(Array(Set(diagnostics)).sorted {
                if $0.field.rawValue != $1.field.rawValue {
                    return $0.field.rawValue < $1.field.rawValue
                }
                return $0.code.rawValue < $1.code.rawValue
            })
        }
        return .compiled(PracticeStageTheme(
            generation: theme.generation, foundationColor: String(theme.solidBackdrop.prefix(7)) + "FF",
            foundationOpacity: 1, requiredContentOpacity: 1, transitionMilliseconds: 0,
            gridStroke: theme.mutedStroke, subgridStroke: theme.subgridStroke,
            selectedFill: theme.selectedFill, gridLineWidth: theme.lineWidth,
            subgridLineWidth: theme.subgridLineWidth, targetBoundary: theme.primaryText,
            primaryText: theme.primaryText, labelBacking: theme.labelBacking,
            labelOutline: theme.labelOutline, badgeText: theme.labelOutline,
            typographyRole: theme.typographyRole, fontSize: theme.fontSize,
            fontWeight: theme.fontWeight,
            success: theme.successStateColor, error: theme.errorStateColor,
            warning: theme.warningStateColor, neutral: theme.primaryStroke
        ))
    }

    private static func practiceDiagnostics(
        for theme: VisualTheme
    ) -> [VisualThemeDiagnostic] {
        let code: VisualThemeDiagnosticCode = theme.isHighContrast
            ? .insufficientHighContrast
            : .insufficientContrast
        let primaryField: VisualThemeDiagnosticField = theme.isHighContrast
            ? .highContrastPrimaryText
            : .textPrimary
        let backingField: VisualThemeDiagnosticField = theme.isHighContrast
            ? .highContrastLabelBacking
            : .textBacking
        let selectedField: VisualThemeDiagnosticField = theme.isHighContrast
            ? .highContrastSelectedFill
            : .gridSelectedFill
        let neutralField: VisualThemeDiagnosticField = theme.isHighContrast
            ? .highContrastPrimaryStroke
            : .gridPrimaryStroke
        let warningField: VisualThemeDiagnosticField = theme.isHighContrast
            ? .highContrastWarning
            : .statesWarning
        let errorField: VisualThemeDiagnosticField = theme.isHighContrast
            ? .highContrastError
            : .statesError
        guard let foundation = VisualThemeContrast.parse(theme.solidBackdrop),
              let primary = VisualThemeContrast.parse(theme.primaryText),
              let backing = VisualThemeContrast.parse(theme.labelBacking),
              let badgeText = VisualThemeContrast.parse(theme.labelOutline),
              let selected = VisualThemeContrast.parse(theme.selectedFill),
              let neutral = VisualThemeContrast.parse(theme.primaryStroke),
              let success = VisualThemeContrast.parse(theme.successStateColor),
              let error = VisualThemeContrast.parse(theme.errorStateColor),
              let warning = VisualThemeContrast.parse(theme.warningStateColor) else {
            return [VisualThemeDiagnostic(
                field: .backdropSolidFallback,
                code: .invalidColor
            )]
        }
        let opaqueFoundation = VisualThemeContrast.EncodedSRGBColor(
            red: foundation.red,
            green: foundation.green,
            blue: foundation.blue,
            alpha: 1
        )
        let minimum = theme.isHighContrast ? 7.0 : 4.5
        var diagnostics: [VisualThemeDiagnostic] = []

        func requireContrast(
            foreground: VisualThemeContrast.EncodedSRGBColor,
            background: VisualThemeContrast.EncodedSRGBColor,
            field: VisualThemeDiagnosticField
        ) {
            let resolvedBackground = background.composited(over: opaqueFoundation)
            let resolvedForeground = foreground.composited(over: resolvedBackground)
            guard !VisualThemeContrast.meetsMinimum(
                ratio: VisualThemeContrast.contrastRatio(
                    foreground: resolvedForeground,
                    background: resolvedBackground
                ),
                minimum: minimum
            ) else { return }
            diagnostics.append(VisualThemeDiagnostic(field: field, code: code))
        }

        requireContrast(foreground: primary, background: backing, field: backingField)
        requireContrast(foreground: primary, background: selected, field: selectedField)
        requireContrast(foreground: primary, background: opaqueFoundation, field: primaryField)
        requireContrast(foreground: badgeText, background: neutral, field: neutralField)
        requireContrast(foreground: badgeText, background: success, field: .statesSuccess)
        requireContrast(foreground: badgeText, background: error, field: errorField)
        requireContrast(foreground: badgeText, background: warning, field: warningField)
        return diagnostics
    }
    public static func compile(
        generation: UInt64,
        appearance: SystemAppearance
    ) -> VisualTheme {
        compileValidated(
            generation: generation,
            input: .merisiMidnight,
            configuredHighContrast: false,
            systemAppearance: appearance
        )
    }

    public static func compile(
        generation: UInt64,
        preset: VisualThemePreset,
        configuredHighContrast: Bool,
        systemAppearance: SystemAppearance
    ) -> VisualTheme {
        switch preset {
        case .merisiMidnight:
            compileValidated(
                generation: generation,
                input: .merisiMidnight,
                configuredHighContrast: configuredHighContrast,
                systemAppearance: systemAppearance
            )
        }
    }

    public static func compile(
        generation: UInt64,
        input: VisualThemeInput,
        configuredHighContrast: Bool = false,
        systemAppearance: SystemAppearance,
        lastKnownGood: VisualTheme? = nil
    ) -> VisualThemeCompilationResult {
        let diagnostics: [VisualThemeDiagnostic]
        switch input.preset {
        case .merisiMidnight:
            diagnostics = validate(input)
        }
        guard diagnostics.isEmpty else {
            if let lastKnownGood {
                let provenance = lastKnownGood.compilationProvenance
                let retained = provenance.systemAppearance == systemAppearance
                    ? lastKnownGood
                    : compileValidated(
                        generation: generation,
                        input: provenance.input,
                        configuredHighContrast: provenance.configuredHighContrast,
                        systemAppearance: systemAppearance
                    )
                return .retainedLastKnownGood(
                    retained,
                    diagnostics: diagnostics
                )
            }
            return .rejected(diagnostics)
        }

        return .compiled(compileValidated(
            generation: generation,
            input: input,
            configuredHighContrast: configuredHighContrast,
            systemAppearance: systemAppearance
        ))
    }

    /// The solid fallback with its alpha forced to fully opaque. A value that
    /// does not parse is returned unchanged so validation still reports it.
    static func opaqueSolidFallback(_ value: String) -> String {
        guard value.utf8.count == 9, VisualThemeContrast.parse(value) != nil else { return value }
        return String(value.prefix(7)) + "FF"
    }

    private static func compileValidated(
        generation: UInt64,
        input: VisualThemeInput,
        configuredHighContrast: Bool,
        systemAppearance: SystemAppearance
    ) -> VisualTheme {
        let highContrast = configuredHighContrast || systemAppearance.highContrast
        let usesNativeTranslucency = input.backdrop.style == .systemTranslucent
            && !systemAppearance.reduceTransparency
            && !systemAppearance.reducedEffects
        let animatesInterface = input.motion.uiAnimations
            && !systemAppearance.reduceMotion
        let transitionMilliseconds = animatesInterface
            ? UInt64(input.motion.selectionMilliseconds)
            : 0
        let entranceMilliseconds = animatesInterface
            ? (input.motion.gridOpeningStyle == .renderBuckets2D ? 700 : VisualThemeInput.Motion.entranceMilliseconds)
            : 0

        let backdropTint = highContrast
            ? input.highContrast.backdropTint
            : input.backdrop.tint
        // The reduced-effects backdrop is drawn fully opaque, whatever alpha
        // the saved value carries (the editor copies the translucent tint
        // into it). Contrast is validated against this same opaque color.
        let solidBackdrop = opaqueSolidFallback(highContrast
            ? input.highContrast.solidFallback
            : input.backdrop.solidFallback)
        let primaryStroke = highContrast
            ? input.highContrast.primaryStroke
            : input.grid.primaryStroke
        let mutedStroke = highContrast
            ? input.highContrast.mutedStroke
            : input.grid.mutedStroke
        let selectedFill = highContrast
            ? input.highContrast.selectedFill
            : input.grid.selectedFill
        let subgridStroke = highContrast
            ? input.highContrast.mutedStroke
            : input.grid.subgridStroke
        let primaryText = highContrast
            ? input.highContrast.primaryText
            : input.text.primary
        let secondaryText = highContrast
            ? input.highContrast.secondaryText
            : input.text.secondary
        let mutedText = highContrast
            ? input.highContrast.mutedText
            : input.text.muted
        let labelBacking = highContrast
            ? input.highContrast.labelBacking
            : input.text.backing
        let labelOutline = highContrast
            ? input.highContrast.labelOutline
            : input.text.outline
        let lineWidth = highContrast
            ? input.highContrast.lineWidth
            : input.grid.lineWidth
        let subgridLineWidth = highContrast
            ? input.highContrast.subgridLineWidth
            : input.grid.subgridLineWidth
        let modalStateColor = highContrast
            ? input.highContrast.modal
            : input.states.modal
        let warningStateColor = highContrast
            ? input.highContrast.warning
            : input.states.warning
        let errorStateColor = highContrast
            ? input.highContrast.error
            : input.states.error

        return VisualTheme(
            generation: generation,
            isHighContrast: highContrast,
            usesNativeTranslucency: usesNativeTranslucency,
            transitionMilliseconds: transitionMilliseconds,
            entranceMilliseconds: entranceMilliseconds,
            gridOpeningStyle: input.motion.gridOpeningStyle,
            entranceGridStartScale: animatesInterface && input.motion.gridOpeningStyle == .current ? 0.035 : 1,
            entranceGridDepth: animatesInterface && input.motion.gridOpeningStyle == .current ? VisualGridEntranceDepth(
                depthFraction: 0.65, perspectiveFraction: 1.8
            ) : nil,
            edgeGlow: input.grid.rainbowEdgeGlow ? VisualEdgeGlow(
                colors: VisualEdgeGlow.palette,
                width: 16,
                restingOpacity: 0.72,
                peakOpacity: 1,
                bloomMilliseconds: entranceMilliseconds
            ) : nil,
            showsOnScreenHints: input.showOnScreenHints,
            backdropTint: normalized(backdropTint),
            solidBackdrop: normalized(solidBackdrop),
            primaryStroke: normalized(primaryStroke),
            mutedStroke: normalized(mutedStroke),
            selectedFill: normalized(selectedFill),
            subgridStroke: normalized(subgridStroke),
            primaryText: normalized(primaryText),
            secondaryText: normalized(secondaryText),
            mutedText: normalized(mutedText),
            labelBacking: normalized(labelBacking),
            labelOutline: normalized(labelOutline),
            typographyRole: input.text.typographyRole,
            fontSize: input.text.fontSize,
            fontWeight: input.text.fontWeight,
            lineWidth: lineWidth,
            subgridLineWidth: subgridLineWidth,
            reticleColor: normalized(input.cursor.defaultColor),
            cursorMoveColor: normalized(input.cursor.move),
            cursorDragColor: normalized(input.cursor.drag),
            cursorAlternateColor: normalized(input.cursor.alternate),
            reticleSize: input.cursor.size,
            reticleStrokeWidth: input.cursor.strokeWidth,
            modalStateColor: normalized(modalStateColor),
            successStateColor: normalized(input.states.success),
            warningStateColor: normalized(warningStateColor),
            errorStateColor: normalized(errorStateColor),
            pausedStateColor: normalized(input.states.paused),
            secureInputStateColor: normalized(input.states.secureInput),
            configurationErrorStateColor: normalized(input.states.configurationError),
            masterOpacity: input.backdrop.masterOpacity,
            panelShadow: normalized(input.backdrop.panelShadow),
            textShadow: normalized(input.text.shadow),
            cursorShadow: normalized(input.cursor.shadow),
            selectionFeedback: VisualSelectionFeedback(
                shadow: VisualShadow(
                    color: normalized(primaryStroke),
                    radius: max(4, min(8, lineWidth * 3)),
                    offsetX: 0,
                    offsetY: 0
                ),
                restingOpacity: 0.16,
                peakOpacity: 0.42,
                milliseconds: animatesInterface && transitionMilliseconds > 0
                    ? max(200, transitionMilliseconds) : 0
            ),
            compilationProvenance: VisualThemeCompilationProvenance(
                input: input,
                configuredHighContrast: configuredHighContrast,
                systemAppearance: systemAppearance
            )
        )
    }

    private static func validate(
        _ input: VisualThemeInput
    ) -> [VisualThemeDiagnostic] {
        var diagnostics: [VisualThemeDiagnostic] = []

        let colors: [(String, VisualThemeDiagnosticField)] = [
            (input.backdrop.tint, .backdropTint),
            (input.backdrop.solidFallback, .backdropSolidFallback),
            (input.grid.primaryStroke, .gridPrimaryStroke),
            (input.grid.mutedStroke, .gridMutedStroke),
            (input.grid.selectedFill, .gridSelectedFill),
            (input.grid.subgridStroke, .gridSubgridStroke),
            (input.text.primary, .textPrimary),
            (input.text.secondary, .textSecondary),
            (input.text.muted, .textMuted),
            (input.text.backing, .textBacking),
            (input.text.outline, .textOutline),
            (input.cursor.defaultColor, .cursorDefault),
            (input.cursor.move, .cursorMove),
            (input.cursor.drag, .cursorDrag),
            (input.cursor.alternate, .cursorAlternate),
            (input.states.modal, .statesModal),
            (input.states.success, .statesSuccess),
            (input.states.warning, .statesWarning),
            (input.states.error, .statesError),
            (input.states.paused, .statesPaused),
            (input.states.secureInput, .statesSecureInput),
            (input.states.configurationError, .statesConfigurationError),
            (input.highContrast.backdropTint, .highContrastBackdropTint),
            (input.highContrast.solidFallback, .highContrastSolidFallback),
            (input.highContrast.primaryStroke, .highContrastPrimaryStroke),
            (input.highContrast.mutedStroke, .highContrastMutedStroke),
            (input.highContrast.selectedFill, .highContrastSelectedFill),
            (input.highContrast.primaryText, .highContrastPrimaryText),
            (input.highContrast.secondaryText, .highContrastSecondaryText),
            (input.highContrast.mutedText, .highContrastMutedText),
            (input.highContrast.labelBacking, .highContrastLabelBacking),
            (input.highContrast.labelOutline, .highContrastLabelOutline),
            (input.highContrast.modal, .highContrastModal),
            (input.highContrast.warning, .highContrastWarning),
            (input.highContrast.error, .highContrastError),
        ]
        for (color, field) in colors {
            validateColor(color, field: field, into: &diagnostics)
        }

        validateShadow(
            input.backdrop.panelShadow,
            colorField: .backdropPanelShadowColor,
            radiusField: .backdropPanelShadowRadius,
            offsetXField: .backdropPanelShadowOffsetX,
            offsetYField: .backdropPanelShadowOffsetY,
            into: &diagnostics
        )
        validateShadow(
            input.text.shadow,
            colorField: .textShadowColor,
            radiusField: .textShadowRadius,
            offsetXField: .textShadowOffsetX,
            offsetYField: .textShadowOffsetY,
            into: &diagnostics
        )
        validateShadow(
            input.cursor.shadow,
            colorField: .cursorShadowColor,
            radiusField: .cursorShadowRadius,
            offsetXField: .cursorShadowOffsetX,
            offsetYField: .cursorShadowOffsetY,
            into: &diagnostics
        )

        validateNumber(
            input.backdrop.masterOpacity,
            field: .backdropMasterOpacity,
            minimum: 0.1,
            maximum: 1,
            into: &diagnostics
        )
        validateNumber(
            input.grid.lineWidth,
            field: .gridLineWidth,
            minimum: 0,
            exclusiveMinimum: true,
            maximum: 10,
            into: &diagnostics
        )
        validateNumber(
            input.grid.subgridLineWidth,
            field: .gridSubgridLineWidth,
            minimum: 0,
            exclusiveMinimum: true,
            maximum: 10,
            into: &diagnostics
        )
        validateNumber(
            input.text.fontSize,
            field: .textFontSize,
            minimum: 1.4,
            maximum: 72,
            into: &diagnostics
        )
        validateInteger(
            input.text.fontWeight,
            field: .textFontWeight,
            minimum: 100,
            maximum: 900,
            increment: 100,
            into: &diagnostics
        )
        validateNumber(
            input.cursor.size,
            field: .cursorSize,
            minimum: 6,
            maximum: 64,
            into: &diagnostics
        )
        validateNumber(
            input.cursor.strokeWidth,
            field: .cursorStrokeWidth,
            minimum: 0,
            exclusiveMinimum: true,
            maximum: 10,
            into: &diagnostics
        )
        validateInteger(
            input.motion.selectionMilliseconds,
            field: .motionSelectionMilliseconds,
            minimum: 0,
            maximum: 250,
            into: &diagnostics
        )
        if !input.motion.respectReduceMotion {
            diagnostics.append(VisualThemeDiagnostic(
                field: .motionRespectReduceMotion,
                code: .requiredValue
            ))
        }
        validateNumber(
            input.highContrast.lineWidth,
            field: .highContrastLineWidth,
            minimum: 0,
            exclusiveMinimum: true,
            maximum: 12,
            into: &diagnostics
        )
        validateNumber(
            input.highContrast.subgridLineWidth,
            field: .highContrastSubgridLineWidth,
            minimum: 0,
            exclusiveMinimum: true,
            maximum: 12,
            into: &diagnostics
        )

        let blockingFields = Set(diagnostics.map(\.field))
        validateContrast(
            input,
            blockingFields: blockingFields,
            into: &diagnostics
        )

        return Set(diagnostics).sorted {
            if $0.field.rawValue != $1.field.rawValue {
                return $0.field.rawValue < $1.field.rawValue
            }
            return $0.code.rawValue < $1.code.rawValue
        }
    }

    private static func validateColor(
        _ color: String,
        field: VisualThemeDiagnosticField,
        into diagnostics: inout [VisualThemeDiagnostic]
    ) {
        guard VisualThemeContrast.parse(color) != nil else {
            diagnostics.append(VisualThemeDiagnostic(
                field: field,
                code: .invalidColor
            ))
            return
        }
    }

    private struct ContrastOperand {
        let value: String
        let field: VisualThemeDiagnosticField
    }

    private struct ContrastPair {
        let foreground: ContrastOperand
        let background: ContrastOperand
    }

    private struct ContrastBranch {
        let backdrops: [ContrastOperand]
        let pairs: [ContrastPair]
        let minimum: Double
        let code: VisualThemeDiagnosticCode
    }

    private static func validateContrast(
        _ input: VisualThemeInput,
        blockingFields: Set<VisualThemeDiagnosticField>,
        into diagnostics: inout [VisualThemeDiagnostic]
    ) {
        let standardForeground = ContrastOperand(
            value: input.text.outline,
            field: .textOutline
        )
        let highContrastForeground = ContrastOperand(
            value: input.highContrast.labelOutline,
            field: .highContrastLabelOutline
        )
        let standard = ContrastBranch(
            backdrops: [
                ContrastOperand(value: input.backdrop.tint, field: .backdropTint),
                ContrastOperand(
                    value: opaqueSolidFallback(input.backdrop.solidFallback),
                    field: .backdropSolidFallback
                ),
            ],
            pairs: [
                ContrastPair(
                    foreground: ContrastOperand(
                        value: input.text.primary,
                        field: .textPrimary
                    ),
                    background: ContrastOperand(
                        value: input.text.backing,
                        field: .textBacking
                    )
                ),
                ContrastPair(
                    foreground: ContrastOperand(
                        value: input.text.primary,
                        field: .textPrimary
                    ),
                    background: ContrastOperand(
                        value: input.grid.selectedFill,
                        field: .gridSelectedFill
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.grid.primaryStroke,
                        field: .gridPrimaryStroke
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.modal,
                        field: .statesModal
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.success,
                        field: .statesSuccess
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.warning,
                        field: .statesWarning
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.error,
                        field: .statesError
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.paused,
                        field: .statesPaused
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.secureInput,
                        field: .statesSecureInput
                    )
                ),
                ContrastPair(
                    foreground: standardForeground,
                    background: ContrastOperand(
                        value: input.states.configurationError,
                        field: .statesConfigurationError
                    )
                ),
            ],
            minimum: 4.5,
            code: .insufficientContrast
        )
        let highContrast = ContrastBranch(
            backdrops: [
                ContrastOperand(
                    value: input.highContrast.backdropTint,
                    field: .highContrastBackdropTint
                ),
                ContrastOperand(
                    value: opaqueSolidFallback(input.highContrast.solidFallback),
                    field: .highContrastSolidFallback
                ),
            ],
            pairs: [
                ContrastPair(
                    foreground: ContrastOperand(
                        value: input.highContrast.primaryText,
                        field: .highContrastPrimaryText
                    ),
                    background: ContrastOperand(
                        value: input.highContrast.labelBacking,
                        field: .highContrastLabelBacking
                    )
                ),
                ContrastPair(
                    foreground: ContrastOperand(
                        value: input.highContrast.primaryText,
                        field: .highContrastPrimaryText
                    ),
                    background: ContrastOperand(
                        value: input.highContrast.selectedFill,
                        field: .highContrastSelectedFill
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.highContrast.primaryStroke,
                        field: .highContrastPrimaryStroke
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.highContrast.modal,
                        field: .highContrastModal
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.states.success,
                        field: .statesSuccess
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.highContrast.warning,
                        field: .highContrastWarning
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.highContrast.error,
                        field: .highContrastError
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.states.paused,
                        field: .statesPaused
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.states.secureInput,
                        field: .statesSecureInput
                    )
                ),
                ContrastPair(
                    foreground: highContrastForeground,
                    background: ContrastOperand(
                        value: input.states.configurationError,
                        field: .statesConfigurationError
                    )
                ),
            ],
            minimum: 7,
            code: .insufficientHighContrast
        )

        let terminals = ["#000000FF", "#FFFFFFFF"].compactMap(
            VisualThemeContrast.parse
        )
        for branch in [standard, highContrast] {
            for backdrop in branch.backdrops {
                for pair in branch.pairs {
                    let participatingFields = [
                        backdrop.field,
                        pair.foreground.field,
                        pair.background.field,
                    ]
                    guard participatingFields.allSatisfy({
                        !blockingFields.contains($0)
                    }) else {
                        continue
                    }
                    guard
                        let backdropColor = VisualThemeContrast.parse(
                            backdrop.value
                        ),
                        let foreground = VisualThemeContrast.parse(
                            pair.foreground.value
                        ),
                        let background = VisualThemeContrast.parse(
                            pair.background.value
                        )
                    else {
                        continue
                    }

                    for terminal in terminals {
                        let surface = backdropColor.composited(over: terminal)
                        let backgroundPixel = background.composited(over: surface)
                        let foregroundPixel = foreground.composited(
                            over: backgroundPixel
                        )
                        let ratio = VisualThemeContrast.contrastRatio(
                            foreground: foregroundPixel,
                            background: backgroundPixel
                        )
                        if !VisualThemeContrast.meetsMinimum(
                            ratio: ratio,
                            minimum: branch.minimum
                        ) {
                            diagnostics.append(VisualThemeDiagnostic(
                                field: pair.background.field,
                                code: branch.code
                            ))
                        }
                    }
                }
            }
        }
    }

    private static func validateShadow(
        _ shadow: VisualShadow,
        colorField: VisualThemeDiagnosticField,
        radiusField: VisualThemeDiagnosticField,
        offsetXField: VisualThemeDiagnosticField,
        offsetYField: VisualThemeDiagnosticField,
        into diagnostics: inout [VisualThemeDiagnostic]
    ) {
        validateColor(shadow.color, field: colorField, into: &diagnostics)
        validateNumber(
            shadow.radius,
            field: radiusField,
            minimum: 0,
            maximum: 20,
            into: &diagnostics
        )
        validateNumber(
            shadow.offsetX,
            field: offsetXField,
            minimum: -20,
            maximum: 20,
            into: &diagnostics
        )
        validateNumber(
            shadow.offsetY,
            field: offsetYField,
            minimum: -20,
            maximum: 20,
            into: &diagnostics
        )
    }

    private static func validateNumber(
        _ value: Double,
        field: VisualThemeDiagnosticField,
        minimum: Double,
        exclusiveMinimum: Bool = false,
        maximum: Double,
        into diagnostics: inout [VisualThemeDiagnostic]
    ) {
        guard value.isFinite else {
            diagnostics.append(VisualThemeDiagnostic(
                field: field,
                code: .nonFiniteNumber
            ))
            return
        }

        let belowMinimum = exclusiveMinimum ? value <= minimum : value < minimum
        guard !belowMinimum, value <= maximum else {
            diagnostics.append(VisualThemeDiagnostic(
                field: field,
                code: .outOfRange
            ))
            return
        }
    }

    private static func validateInteger(
        _ value: Int,
        field: VisualThemeDiagnosticField,
        minimum: Int,
        maximum: Int,
        increment: Int? = nil,
        into diagnostics: inout [VisualThemeDiagnostic]
    ) {
        guard (minimum...maximum).contains(value) else {
            diagnostics.append(VisualThemeDiagnostic(
                field: field,
                code: .outOfRange
            ))
            return
        }
        if let increment, value % increment != 0 {
            diagnostics.append(VisualThemeDiagnostic(
                field: field,
                code: .invalidIncrement
            ))
        }
    }

    private static func normalized(_ color: String) -> String {
        color.uppercased()
    }

    private static func normalized(_ shadow: VisualShadow) -> VisualShadow {
        VisualShadow(
            color: normalized(shadow.color),
            radius: shadow.radius,
            offsetX: shadow.offsetX,
            offsetY: shadow.offsetY
        )
    }
}

// MARK: - Appearance editor colorways

/// The shared editor presets are expressed in semantic colors. Each host
/// applies both palettes to its draft without changing typography or opacity.
public struct OverlayAppearanceSemanticColors: Equatable, Sendable {
    public let backdrop: String
    public let structure: String
    public let labels: String
    public let activeTarget: String

    public var orderedValues: [String] {
        [backdrop, structure, labels, activeTarget]
    }

    public init(
        backdrop: String,
        structure: String,
        labels: String,
        activeTarget: String
    ) {
        self.backdrop = backdrop
        self.structure = structure
        self.labels = labels
        self.activeTarget = activeTarget
    }
}

public enum OverlayAppearanceBaseColorway: CaseIterable, Hashable, Identifiable, Sendable {
    case monochrome
    case solarizedLight
    case solarizedDark
    case dracula
    case terminal
    case gorp

    public var id: Self { self }

    public var displayName: String {
        definition.displayName
    }

    public var standardColors: OverlayAppearanceSemanticColors {
        definition.standard
    }

    public var highContrastColors: OverlayAppearanceSemanticColors {
        definition.highContrast
    }

    private var definition: OverlayAppearanceBaseColorwayDefinition {
        switch self {
        case .monochrome:
            OverlayAppearanceBaseColorwayDefinition(
                displayName: "Monochrome",
                standard: OverlayAppearanceSemanticColors(
                    backdrop: "#000000B8",
                    structure: "#BFBFBFFF",
                    labels: "#F2F2F2FF",
                    activeTarget: "#3F3F3F66"
                ),
                highContrast: OverlayAppearanceSemanticColors(
                    backdrop: "#000000F0",
                    structure: "#FFFFFFFF",
                    labels: "#FFFFFFFF",
                    activeTarget: "#202020CC"
                )
            )
        case .solarizedLight:
            OverlayAppearanceBaseColorwayDefinition(
                displayName: "Solarized Light",
                standard: OverlayAppearanceSemanticColors(
                    backdrop: "#FDF6E3B8",
                    structure: "#2AA198FF",
                    labels: "#FDF6E3FF",
                    activeTarget: "#073642CC"
                ),
                highContrast: OverlayAppearanceSemanticColors(
                    backdrop: "#FDF6E3F0",
                    structure: "#93A1A1FF",
                    labels: "#FDF6E3FF",
                    activeTarget: "#002B36FF"
                )
            )
        case .solarizedDark:
            OverlayAppearanceBaseColorwayDefinition(
                displayName: "Solarized Dark",
                standard: OverlayAppearanceSemanticColors(
                    backdrop: "#002B36B8",
                    structure: "#2AA198FF",
                    labels: "#93A1A1FF",
                    activeTarget: "#073642FF"
                ),
                highContrast: OverlayAppearanceSemanticColors(
                    backdrop: "#002B36F0",
                    structure: "#93A1A1FF",
                    labels: "#FDF6E3FF",
                    activeTarget: "#002B36FF"
                )
            )
        case .dracula:
            OverlayAppearanceBaseColorwayDefinition(
                displayName: "Dracula",
                standard: OverlayAppearanceSemanticColors(
                    backdrop: "#282A36B8",
                    structure: "#BD93F9FF",
                    labels: "#F8F8F2FF",
                    activeTarget: "#44475A66"
                ),
                highContrast: OverlayAppearanceSemanticColors(
                    backdrop: "#282A36F0",
                    structure: "#BD93F9FF",
                    labels: "#F8F8F2FF",
                    activeTarget: "#44475ACC"
                )
            )
        case .terminal:
            OverlayAppearanceBaseColorwayDefinition(
                displayName: "Terminal",
                standard: OverlayAppearanceSemanticColors(
                    backdrop: "#000000B8",
                    structure: "#00FF00FF",
                    labels: "#00FF00FF",
                    activeTarget: "#00330066"
                ),
                highContrast: OverlayAppearanceSemanticColors(
                    backdrop: "#000000F0",
                    structure: "#00FF00FF",
                    labels: "#00FF00FF",
                    activeTarget: "#003300CC"
                )
            )
        case .gorp:
            // Merisi's own colorway. Provenance: THIRD_PARTY_LICENSES.md,
            // "Gorp". Beige labels, sage structure, a near-black backdrop
            // and a deepened dusty blue for the active target, so the beige
            // labels keep their contrast on the selected cell.
            OverlayAppearanceBaseColorwayDefinition(
                displayName: "Gorp",
                standard: OverlayAppearanceSemanticColors(
                    backdrop: "#14120CB8",
                    structure: "#AEC3BAFF",
                    labels: "#D7D2CCFF",
                    activeTarget: "#34485CCC"
                ),
                highContrast: OverlayAppearanceSemanticColors(
                    backdrop: "#14120CF0",
                    structure: "#AEC3BAFF",
                    labels: "#F2EFEAFF",
                    activeTarget: "#2E3F50CC"
                )
            )
        }
    }
}

private struct OverlayAppearanceBaseColorwayDefinition: Sendable {
    let displayName: String
    let standard: OverlayAppearanceSemanticColors
    let highContrast: OverlayAppearanceSemanticColors
}
