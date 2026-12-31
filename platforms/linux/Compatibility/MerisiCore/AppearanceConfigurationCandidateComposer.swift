import Foundation

/// Purely composes a complete typed appearance edit onto an accepted
/// normalized configuration. Persistence and application policy belong to the
/// callers; this type only returns a compiler-approved canonical candidate.
public enum AppearanceConfigurationCandidateComposer {
    public enum Rejection: Equatable, Sendable, CustomStringConvertible,
        CustomReflectable {
        case sourceAppearanceProjectionFailed
        case appearanceEncodingFailed
        case compiler([ConfigurationDiagnostic])
        case appearanceProjectionFailed
        case standardTheme([VisualThemeDiagnostic])
        case highContrastTheme([VisualThemeDiagnostic])
        case unsupportedChange

        public var description: String {
            "AppearanceConfigurationCandidateComposer.Rejection"
        }

        public var customMirror: Mirror {
            Mirror(self, children: EmptyCollection<(label: String?, value: Any)>(), displayStyle: .enum)
        }
    }

    public enum Result: Equatable, Sendable, CustomStringConvertible,
        CustomReflectable {
        case accepted(NormalizedConfiguration)
        case rejected(Rejection)

        public var normalizedConfiguration: NormalizedConfiguration? {
            guard case .accepted(let configuration) = self else { return nil }
            return configuration
        }

        public var rejection: Rejection? {
            guard case .rejected(let rejection) = self else { return nil }
            return rejection
        }

        public var description: String {
            "AppearanceConfigurationCandidateComposer.Result"
        }

        public var customMirror: Mirror {
            Mirror(self, children: EmptyCollection<(label: String?, value: Any)>(), displayStyle: .enum)
        }
    }

    public static func compose(
        source: NormalizedConfiguration,
        appearance: VisualThemeInput,
        preparedMacOSDefault: ConfigurationCompiler.PreparedMacOSDefault
    ) -> Result {
        guard case .success = source.appearanceInput() else {
            return .rejected(.sourceAppearanceProjectionFailed)
        }
        guard let candidateData = candidateData(
            source: source,
            appearance: appearance
        ) else {
            return .rejected(.appearanceEncodingFailed)
        }

        let compilation = ConfigurationCompiler.compile(
            document: ConfigurationDocument(data: candidateData),
            preparedMacOSDefault: preparedMacOSDefault
        )
        guard let candidate = compilation.normalizedConfiguration else {
            return .rejected(.compiler(compilation.diagnostics))
        }
        guard case .success(let projected) = candidate.appearanceInput() else {
            return .rejected(.appearanceProjectionFailed)
        }
        guard projected == appearance else {
            return .rejected(.appearanceProjectionFailed)
        }
        let standardThemeResult = VisualThemeCompiler.compile(
            generation: 1,
            input: projected,
            systemAppearance: SystemAppearance()
        )
        guard case .compiled = standardThemeResult else {
            return .rejected(.standardTheme(standardThemeResult.diagnostics))
        }
        let highContrastResult = VisualThemeCompiler.compile(
            generation: 1,
            input: projected,
            systemAppearance: SystemAppearance(highContrast: true)
        )
        guard case .compiled = highContrastResult else {
            return .rejected(.highContrastTheme(highContrastResult.diagnostics))
        }
        guard candidate.isAppearanceOnly(comparedTo: source) else {
            return .rejected(.unsupportedChange)
        }
        return .accepted(candidate)
    }

    /// The native Settings transaction is the sole caller allowed to change
    /// activation. Compose appearance first, then prove that the second edit
    /// changes only the supported press binding.
    public static func composeSettings(
        source: NormalizedConfiguration,
        appearance: VisualThemeInput,
        activation: InputChord,
        windowActivation: InputChord? = nil,
        quickActivation: InputChord? = nil,
        dialogActivation: InputChord? = nil,
        activationGestures: ActivationGestureBindings? = nil,
        inOverlayActions: InOverlayActionBindings? = nil,
        preparedMacOSDefault: ConfigurationCompiler.PreparedMacOSDefault
    ) -> Result {
        guard let sourceShortcuts = source.activationShortcuts() else { return .rejected(.unsupportedChange) }
        // Nil keeps the source's gestures exactly. An explicit value that
        // returns a gesture-bound mode to a chord must name that chord; the
        // inactive placeholder chord is never adopted silently.
        let gestures = activationGestures ?? sourceShortcuts.gestures
        if activationGestures != nil {
            let source = sourceShortcuts.gestures
            if (source.window != nil && gestures.window == nil && windowActivation == nil) ||
                (source.quick != nil && gestures.quick == nil && quickActivation == nil) ||
                (source.dialog != nil && gestures.dialog == nil && dialogActivation == nil) {
                return .rejected(.unsupportedChange)
            }
        }
        let requested = ActivationShortcuts(display: activation, window: windowActivation ?? sourceShortcuts.window,
                                            quick: quickActivation ?? sourceShortcuts.quick,
                                            dialog: dialogActivation ?? sourceShortcuts.dialog,
                                            gestures: gestures)
        func encode(_ chord: InputChord, _ gesture: ModifierActivationGesture?) -> ConfigurationJSONValue {
            if let gesture {
                return .object(["trigger": .string(gesture.tap.rawValue),
                                "modifier": .string(gesture.modifier.rawValue)])
            }
            return .object([
                "key": .string(chord.physicalKey),
                "modifiers": .array(chord.modifiers.map(\.rawValue).sorted().map { .string($0) }),
                "trigger": .string("press")
            ])
        }
        guard case .success(let sourceActions) = source.inOverlayActionBindings(),
              requested.isValid,
              case .accepted(let appearanceCandidate) = compose(
                source: source,
                appearance: appearance,
                preparedMacOSDefault: preparedMacOSDefault
              ),
              var parser = ConfigurationJSONParser(data: appearanceCandidate.canonicalJSON()),
              case .object(var root) = parser.parseDocument()
        else { return .rejected(.unsupportedChange) }
        root["activation"] = encode(activation, gestures.display)
        // An unchanged omitted chord stays absent (legacy JSON is preserved);
        // a gesture is always written in full.
        if windowActivation != nil || gestures.window != nil {
            root["windowActivation"] = encode(requested.window, gestures.window)
        }
        if quickActivation != nil || gestures.quick != nil {
            root["quickActivation"] = encode(requested.quick, gestures.quick)
        }
        if dialogActivation != nil || gestures.dialog != nil {
            root["dialogActivation"] = encode(requested.dialog, gestures.dialog)
        }
        if let inOverlayActions {
            if let drag = inOverlayActions.dragControl {
                root["dragControl"] = .object(["key": .string(drag.key), "gesture": .string(drag.gesture.rawValue)])
            } else { root.removeValue(forKey: "dragControl") }
            if inOverlayActions.isLegacyClickLayout {
                root.removeValue(forKey: "inOverlayActions")
            } else {
                guard let primarySingleKey = inOverlayActions.primarySingleKey,
                      let primaryDoubleKey = inOverlayActions.primaryDoubleKey,
                      let middleSingleKey = inOverlayActions.middleSingleKey else {
                    return .rejected(.unsupportedChange)
                }
                root["inOverlayActions"] = .object([
                    "confirmKey": .string(inOverlayActions.confirmKey),
                    "actionCycleKey": .string(inOverlayActions.actionCycleKey),
                    "buttonCycleKey": .string(inOverlayActions.buttonCycleKey),
                    "clickCountCycleKey": .string(inOverlayActions.clickCountCycleKey),
                    "primarySingleKey": .string(primarySingleKey),
                    "primaryDoubleKey": .string(primaryDoubleKey),
                    "middleSingleKey": .string(middleSingleKey),
                ])
            }
        }
        let compiled = ConfigurationCompiler.compile(
            document: ConfigurationDocument(data: ConfigurationJSONValue.object(root).canonicalJSON),
            preparedMacOSDefault: preparedMacOSDefault
        )
        guard let candidate = compiled.normalizedConfiguration else {
            return .rejected(.compiler(compiled.diagnostics))
        }
        guard candidate.activationShortcuts() == requested,
              case .success(let projectedActions) = candidate.inOverlayActionBindings(),
              projectedActions == (inOverlayActions ?? sourceActions),
              candidate.isSettingsOnly(comparedTo: source)
        else { return .rejected(.unsupportedChange) }
        return .accepted(candidate)
    }

    private static func candidateData(
        source: NormalizedConfiguration,
        appearance: VisualThemeInput
    ) -> Data? {
        guard
            var sourceParser = ConfigurationJSONParser(data: source.canonicalJSON()),
            case .object(var root) = sourceParser.parseDocument(),
            let appearanceValue = encodeAppearance(appearance)
        else { return nil }
        root["appearance"] = appearanceValue
        return ConfigurationJSONValue.object(root).canonicalJSON
    }

    // Internal for Core tests; this remains a closed JSON value and never
    // exposes Foundation dictionaries or raw configuration bytes.
    static func encodeAppearance(_ input: VisualThemeInput) -> ConfigurationJSONValue? {
        guard let data = try? JSONEncoder().encode(EncodedAppearance(input)),
              var parser = ConfigurationJSONParser(data: data)
        else { return nil }
        return parser.parseDocument()
    }
}

private struct EncodedAppearance: Encodable {
    let preset: String
    let backdrop: Backdrop
    let grid: Grid
    let text: Text
    let cursor: Cursor
    let states: States
    let motion: Motion
    let highContrast: HighContrast
    let showOnScreenHints: Bool

    init(_ input: VisualThemeInput) {
        preset = input.preset.rawValue
        backdrop = Backdrop(input.backdrop)
        grid = Grid(input.grid)
        text = Text(input.text)
        cursor = Cursor(input.cursor)
        states = States(input.states)
        motion = Motion(input.motion)
        highContrast = HighContrast(input.highContrast)
        showOnScreenHints = input.showOnScreenHints
    }

    struct Shadow: Encodable {
        let color: String
        let radius: Double
        let offsetX: Double
        let offsetY: Double

        init(_ value: VisualShadow) {
            color = value.color
            radius = value.radius
            offsetX = value.offsetX
            offsetY = value.offsetY
        }
    }
    struct Backdrop: Encodable {
        let style: String
        let tint: String
        let solidFallback: String
        let masterOpacity: Double
        let panelShadow: Shadow

        init(_ value: VisualThemeInput.Backdrop) {
            style = value.style.rawValue
            tint = value.tint
            solidFallback = value.solidFallback
            masterOpacity = value.masterOpacity
            panelShadow = Shadow(value.panelShadow)
        }
    }
    struct Grid: Encodable {
        let primaryStroke: String
        let mutedStroke: String
        let selectedFill: String
        let subgridStroke: String
        let lineWidth: Double
        let subgridLineWidth: Double
        let rainbowEdgeGlow: Bool

        init(_ value: VisualThemeInput.Grid) {
            primaryStroke = value.primaryStroke
            mutedStroke = value.mutedStroke
            selectedFill = value.selectedFill
            subgridStroke = value.subgridStroke
            lineWidth = value.lineWidth
            subgridLineWidth = value.subgridLineWidth
            rainbowEdgeGlow = value.rainbowEdgeGlow
        }
    }
    struct Text: Encodable {
        let primary: String
        let secondary: String
        let muted: String
        let backing: String
        let outline: String
        let typographyRole: String
        let fontSize: Double
        let fontWeight: Int
        let shadow: Shadow

        init(_ value: VisualThemeInput.Text) {
            primary = value.primary
            secondary = value.secondary
            muted = value.muted
            backing = value.backing
            outline = value.outline
            typographyRole = value.typographyRole.rawValue
            fontSize = value.fontSize
            fontWeight = value.fontWeight
            shadow = Shadow(value.shadow)
        }
    }
    struct Cursor: Encodable {
        let `default`: String
        let move: String
        let drag: String
        let alternate: String
        let size: Double
        let strokeWidth: Double
        let shadow: Shadow

        init(_ value: VisualThemeInput.Cursor) {
            `default` = value.defaultColor
            move = value.move
            drag = value.drag
            alternate = value.alternate
            size = value.size
            strokeWidth = value.strokeWidth
            shadow = Shadow(value.shadow)
        }
    }
    struct States: Encodable {
        let modal: String
        let success: String
        let warning: String
        let error: String
        let paused: String
        let secureInput: String
        let configurationError: String

        init(_ value: VisualThemeInput.States) {
            modal = value.modal
            success = value.success
            warning = value.warning
            error = value.error
            paused = value.paused
            secureInput = value.secureInput
            configurationError = value.configurationError
        }
    }
    struct Motion: Encodable {
        let selectionMilliseconds: Int
        let respectReduceMotion: Bool
        let uiAnimations: Bool
        let gridOpeningStyle: GridOpeningStyle

        init(_ value: VisualThemeInput.Motion) {
            selectionMilliseconds = value.selectionMilliseconds
            respectReduceMotion = value.respectReduceMotion
            uiAnimations = value.uiAnimations
            gridOpeningStyle = value.gridOpeningStyle
        }
    }
    struct HighContrast: Encodable {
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

        init(_ value: VisualThemeInput.HighContrast) {
            backdropTint = value.backdropTint
            solidFallback = value.solidFallback
            primaryStroke = value.primaryStroke
            mutedStroke = value.mutedStroke
            selectedFill = value.selectedFill
            primaryText = value.primaryText
            secondaryText = value.secondaryText
            mutedText = value.mutedText
            labelBacking = value.labelBacking
            labelOutline = value.labelOutline
            modal = value.modal
            warning = value.warning
            error = value.error
            lineWidth = value.lineWidth
            subgridLineWidth = value.subgridLineWidth
        }
    }
}

/// The two Free Mode behavior values native Settings may edit. Ranges mirror
/// the compiler schema; every composed candidate is still compiled.
public struct FreeModeBehaviorSettings: Equatable, Sendable {
    /// `freeMode.baseLogicalUnitsPerSecond`: points per second before the
    /// Slow/Fast modifiers, in the schema's exclusive-zero range.
    public static let maximumCursorSpeed: Double = 10_000
    /// `scroll.lineStep`: lines per accepted scroll key press.
    public static let scrollLinesRange = FreeModeLineScrollPolicy.stepRange

    public let cursorSpeed: Double
    public let scrollLines: Int

    public init?(cursorSpeed: Double, scrollLines: Int) {
        guard cursorSpeed.isFinite, cursorSpeed > 0,
              cursorSpeed <= Self.maximumCursorSpeed,
              Self.scrollLinesRange.contains(scrollLines)
        else { return nil }
        self.cursorSpeed = cursorSpeed
        self.scrollLines = scrollLines
    }
}

public extension NormalizedConfiguration {
    /// Projects only through the runtime's existing motion and scroll
    /// projections, so Settings shows exactly what a new session would use.
    func freeModeBehaviorSettings() -> FreeModeBehaviorSettings? {
        guard case .success(let motion) = freeModeMotionInput(),
              case .success(let scroll) = freeModeScrollInput()
        else { return nil }
        return FreeModeBehaviorSettings(
            cursorSpeed: motion.baseLogicalUnitsPerSecond,
            scrollLines: scroll.lineStep
        )
    }

    /// True when every normalized field other than the two Settings behavior
    /// leaves is byte-identical to `baseline`.
    func isBehaviorOnly(comparedTo baseline: NormalizedConfiguration) -> Bool {
        isUnchanged(
            comparedTo: baseline,
            removingLeaves: BehaviorConfigurationCandidateComposer.leaves,
            removesSettingsRoots: false
        )
    }

    /// True when every normalized field other than the three Nudge leaves is
    /// byte-identical to `baseline`.
    func isNudgeOnly(comparedTo baseline: NormalizedConfiguration) -> Bool {
        isUnchanged(
            comparedTo: baseline,
            removingLeaves: NudgeConfigurationCandidateComposer.leaves,
            removesSettingsRoots: false
        )
    }

    /// True when the seventeen held Free Mode keys validate together and every
    /// other normalized field is byte-identical to `baseline`.
    func isFreeModeKeysOnly(comparedTo baseline: NormalizedConfiguration) -> Bool {
        guard case .success = freeModeKeyBindings() else { return false }
        return isUnchanged(
            comparedTo: baseline,
            removingLeaves: FreeModeKeyBindings.configurationLeaves,
            removesSettingsRoots: false
        )
    }

    /// Reload admission for files written by native Settings: appearance, the
    /// four activation bindings, explicit click/drag settings, the two
    /// behavior leaves, the three Nudge leaves and the four Free Mode
    /// direction, four speed and four scroll keys may differ, as may the
    /// canonical `grid.matrix`. Compilation still validates every binding;
    /// all seventeen held keys and the matrix are exempt only while their
    /// joint projections validate.
    func isNativeSettingsScope(comparedTo baseline: NormalizedConfiguration) -> Bool {
        isSettingsScope(comparedTo: baseline, additionalLeaves: [])
    }

    /// Linux Movement also edits acceleration, idle timeout and continuous
    /// scrolling. Keep the Mac reload boundary unchanged.
    func isLinuxSettingsScope(comparedTo baseline: NormalizedConfiguration) -> Bool {
        isSettingsScope(comparedTo: baseline, additionalLeaves: [
            ("freeMode", "easeInMilliseconds"), ("freeMode", "autoOffSeconds"),
            ("scroll", "continuousLogicalUnitsPerSecond")
        ])
    }

    private func isSettingsScope(comparedTo baseline: NormalizedConfiguration,
                                 additionalLeaves: [(String, String)]) -> Bool {
        guard case .success = freeModeKeyBindings(),
              case .success = gridKeyMatrix()
        else { return false }
        return isUnchanged(
            comparedTo: baseline,
            removingLeaves: BehaviorConfigurationCandidateComposer.leaves
                + NudgeConfigurationCandidateComposer.leaves
                + FreeModeKeyBindings.configurationLeaves
                + [("grid", "matrix")] + additionalLeaves,
            removesSettingsRoots: true
        )
    }

    private func isUnchanged(
        comparedTo baseline: NormalizedConfiguration,
        removingLeaves leaves: [(String, String)],
        removesSettingsRoots: Bool
    ) -> Bool {
        guard let candidate = configurationRemovingScope(
                  self, leaves: leaves, removesSettingsRoots: removesSettingsRoots),
              let original = configurationRemovingScope(
                  baseline, leaves: leaves, removesSettingsRoots: removesSettingsRoots)
        else { return false }
        return candidate == original
    }
}

private func configurationRemovingScope(
    _ configuration: NormalizedConfiguration,
    leaves: [(String, String)],
    removesSettingsRoots: Bool
) -> Data? {
    guard var parser = ConfigurationJSONParser(data: configuration.canonicalJSON()),
          case .object(var root) = parser.parseDocument()
    else { return nil }
    for (section, leaf) in leaves {
        guard case .object(var object) = root[section] else { return nil }
        object.removeValue(forKey: leaf)
        root[section] = .object(object)
    }
    if removesSettingsRoots {
        for key in ["appearance", "activation", "windowActivation", "quickActivation", "dialogActivation",
                    "inOverlayActions", "dragControl"] {
            root.removeValue(forKey: key)
        }
    }
    return ConfigurationJSONValue.object(root).canonicalJSON
}

/// Purely composes the two typed behavior values onto an accepted normalized
/// source. Every other field, including appearance and bindings, must remain
/// byte-identical; persistence and application belong to the callers.
public enum BehaviorConfigurationCandidateComposer {
    static let leaves = [
        ("freeMode", "baseLogicalUnitsPerSecond"),
        ("scroll", "lineStep"),
    ]

    public enum Rejection: Equatable, Sendable, CustomStringConvertible,
        CustomReflectable {
        case sourceBehaviorProjectionFailed
        case behaviorEncodingFailed
        case compiler([ConfigurationDiagnostic])
        case behaviorProjectionFailed
        case unsupportedChange

        public var description: String {
            "BehaviorConfigurationCandidateComposer.Rejection"
        }

        public var customMirror: Mirror {
            Mirror(self, children: EmptyCollection<(label: String?, value: Any)>(), displayStyle: .enum)
        }
    }

    public enum Result: Equatable, Sendable, CustomStringConvertible,
        CustomReflectable {
        case accepted(NormalizedConfiguration)
        case rejected(Rejection)

        public var normalizedConfiguration: NormalizedConfiguration? {
            guard case .accepted(let configuration) = self else { return nil }
            return configuration
        }

        public var description: String {
            "BehaviorConfigurationCandidateComposer.Result"
        }

        public var customMirror: Mirror {
            Mirror(self, children: EmptyCollection<(label: String?, value: Any)>(), displayStyle: .enum)
        }
    }

    public static func compose(
        source: NormalizedConfiguration,
        behavior: FreeModeBehaviorSettings,
        preparedMacOSDefault: ConfigurationCompiler.PreparedMacOSDefault
    ) -> Result {
        guard let sourceBehavior = source.freeModeBehaviorSettings() else {
            return .rejected(.sourceBehaviorProjectionFailed)
        }
        guard var parser = ConfigurationJSONParser(data: source.canonicalJSON()),
              case .object(var root) = parser.parseDocument(),
              case .object(var freeMode) = root["freeMode"],
              case .object(var scroll) = root["scroll"]
        else { return .rejected(.behaviorEncodingFailed) }
        // An unchanged value keeps the source's exact accepted lexeme.
        if behavior.cursorSpeed != sourceBehavior.cursorSpeed {
            guard let speed = number(behavior.cursorSpeed) else {
                return .rejected(.behaviorEncodingFailed)
            }
            freeMode["baseLogicalUnitsPerSecond"] = .number(speed)
        }
        if behavior.scrollLines != sourceBehavior.scrollLines {
            scroll["lineStep"] = .number(ConfigurationJSONNumber(
                integer: Int64(behavior.scrollLines)
            ))
        }
        root["freeMode"] = .object(freeMode)
        root["scroll"] = .object(scroll)

        let compilation = ConfigurationCompiler.compile(
            document: ConfigurationDocument(data: ConfigurationJSONValue.object(root).canonicalJSON),
            preparedMacOSDefault: preparedMacOSDefault
        )
        guard let candidate = compilation.normalizedConfiguration else {
            return .rejected(.compiler(compilation.diagnostics))
        }
        guard candidate.freeModeBehaviorSettings() == behavior else {
            return .rejected(.behaviorProjectionFailed)
        }
        guard candidate.isBehaviorOnly(comparedTo: source) else {
            return .rejected(.unsupportedChange)
        }
        return .accepted(candidate)
    }

    private static func number(_ value: Double) -> ConfigurationJSONNumber? {
        if value.rounded() == value, value <= FreeModeBehaviorSettings.maximumCursorSpeed {
            return ConfigurationJSONNumber(integer: Int64(value))
        }
        return ConfigurationJSONNumber(lexeme: "\(value)")
    }
}

/// The three Nudge values native Settings may edit. Ranges mirror the
/// compiler schema; every composed candidate is still compiled.
public struct NudgeBehaviorSettings: Equatable, Sendable {
    /// `pointer.nudgeStepLogicalUnits`: points per accepted arrow press, in
    /// the schema's exclusive-zero range.
    public static let maximumStep: Double = 100
    /// `grid.finalKeyHoldMilliseconds`: a hold of exactly this long counts.
    public static let holdMillisecondsRange = 100...1_000

    public let stepLogicalUnits: Double
    public let holdMilliseconds: Int
    /// `grid.enableWASDWhileHoldingSpace`; the packaged default is off.
    public let enableWASDWhileHoldingSpace: Bool

    public init?(
        stepLogicalUnits: Double,
        holdMilliseconds: Int,
        enableWASDWhileHoldingSpace: Bool
    ) {
        guard stepLogicalUnits.isFinite, stepLogicalUnits > 0,
              stepLogicalUnits <= Self.maximumStep,
              Self.holdMillisecondsRange.contains(holdMilliseconds)
        else { return nil }
        self.stepLogicalUnits = stepLogicalUnits
        self.holdMilliseconds = holdMilliseconds
        self.enableWASDWhileHoldingSpace = enableWASDWhileHoldingSpace
    }

    /// The existing runtime value; no pointer policy is changed here.
    public var runtimeConfiguration: NudgeConfiguration {
        NudgeConfiguration(
            finalKeyHoldNanoseconds: UInt64(holdMilliseconds) * 1_000_000,
            nudgeStepLogicalUnits: stepLogicalUnits,
            enableWASDWhileHoldingSpace: enableWASDWhileHoldingSpace
        )
    }
}

private struct ConfigurationNudgeRoot: Decodable {
    struct Grid: Decodable {
        let finalKeyHoldMilliseconds: Int
        let enableWASDWhileHoldingSpace: Bool
    }
    struct Pointer: Decodable {
        let nudgeStepLogicalUnits: Double
    }
    let grid: Grid
    let pointer: Pointer
}

public extension NormalizedConfiguration {
    /// Decodes only the three Nudge leaves, rejecting out-of-range values
    /// without clamping or default fallback.
    func nudgeBehaviorSettings() -> NudgeBehaviorSettings? {
        guard let root = try? JSONDecoder().decode(
            ConfigurationNudgeRoot.self, from: canonicalJSON()
        ) else { return nil }
        return NudgeBehaviorSettings(
            stepLogicalUnits: root.pointer.nudgeStepLogicalUnits,
            holdMilliseconds: root.grid.finalKeyHoldMilliseconds,
            enableWASDWhileHoldingSpace: root.grid.enableWASDWhileHoldingSpace
        )
    }
}

/// Purely composes the three typed Nudge values onto an accepted normalized
/// source. Every other field, including Free Mode behavior, appearance and
/// bindings, must remain byte-identical; persistence belongs to the callers.
public enum NudgeConfigurationCandidateComposer {
    public typealias Result = BehaviorConfigurationCandidateComposer.Result

    static let leaves = [
        ("pointer", "nudgeStepLogicalUnits"),
        ("grid", "finalKeyHoldMilliseconds"),
        ("grid", "enableWASDWhileHoldingSpace"),
    ]

    public static func compose(
        source: NormalizedConfiguration,
        nudge: NudgeBehaviorSettings,
        preparedMacOSDefault: ConfigurationCompiler.PreparedMacOSDefault
    ) -> Result {
        guard let sourceNudge = source.nudgeBehaviorSettings() else {
            return .rejected(.sourceBehaviorProjectionFailed)
        }
        guard var parser = ConfigurationJSONParser(data: source.canonicalJSON()),
              case .object(var root) = parser.parseDocument(),
              case .object(var pointer) = root["pointer"],
              case .object(var grid) = root["grid"]
        else { return .rejected(.behaviorEncodingFailed) }
        // An unchanged value keeps the source's exact accepted lexeme.
        if nudge.stepLogicalUnits != sourceNudge.stepLogicalUnits {
            let step = nudge.stepLogicalUnits
            guard let number = step.rounded() == step
                ? ConfigurationJSONNumber(integer: Int64(step))
                : ConfigurationJSONNumber(lexeme: "\(step)")
            else { return .rejected(.behaviorEncodingFailed) }
            pointer["nudgeStepLogicalUnits"] = .number(number)
        }
        if nudge.holdMilliseconds != sourceNudge.holdMilliseconds {
            grid["finalKeyHoldMilliseconds"] = .number(ConfigurationJSONNumber(
                integer: Int64(nudge.holdMilliseconds)
            ))
        }
        if nudge.enableWASDWhileHoldingSpace != sourceNudge.enableWASDWhileHoldingSpace {
            grid["enableWASDWhileHoldingSpace"] = .boolean(nudge.enableWASDWhileHoldingSpace)
        }
        root["pointer"] = .object(pointer)
        root["grid"] = .object(grid)

        let compilation = ConfigurationCompiler.compile(
            document: ConfigurationDocument(data: ConfigurationJSONValue.object(root).canonicalJSON),
            preparedMacOSDefault: preparedMacOSDefault
        )
        guard let candidate = compilation.normalizedConfiguration else {
            return .rejected(.compiler(compilation.diagnostics))
        }
        guard candidate.nudgeBehaviorSettings() == nudge else {
            return .rejected(.behaviorProjectionFailed)
        }
        guard candidate.isNudgeOnly(comparedTo: source) else {
            return .rejected(.unsupportedChange)
        }
        return .accepted(candidate)
    }
}
