import Foundation

public struct ConfigurationDocument: Sendable {
    fileprivate let data: Data

    public init(data: Data) {
        self.data = data
    }

    var exactBytesForTesting: Data {
        data
    }
}

public enum PlatformProfile: String, Equatable, Sendable {
    case macOS = "macos"
    case windows
    case linux
}

public struct NormalizedConfiguration: Equatable, Sendable {
    private let canonicalData: Data

    fileprivate init(canonicalData: Data) {
        self.canonicalData = canonicalData
    }

    public func canonicalJSON() -> Data {
        canonicalData
    }
}

public enum ConfigurationDiagnosticField: String, Equatable, Sendable {
    case document
    case schemaVersion
    case platformProfile
    case defaultProfileVersion
}

public enum ConfigurationDiagnosticCode: String, Equatable, Sendable {
    case documentInvalidType = "configuration.document.invalidType"
    case schemaVersionUnsupported = "configuration.schemaVersion.unsupported"
    case platformProfileMismatch = "configuration.platformProfile.mismatch"
    case defaultProfileVersionUnsupported = "configuration.defaultProfileVersion.unsupported"
}

public struct ConfigurationDiagnostic: Equatable, Sendable {
    public let field: ConfigurationDiagnosticField
    public let code: ConfigurationDiagnosticCode

    init(field: ConfigurationDiagnosticField, code: ConfigurationDiagnosticCode) {
        self.field = field
        self.code = code
    }
}

public struct ConfigurationCompilationResult: Equatable, Sendable {
    private let acceptedConfiguration: NormalizedConfiguration?
    private let rejectionDiagnostics: [ConfigurationDiagnostic]

    fileprivate init(accepted configuration: NormalizedConfiguration) {
        acceptedConfiguration = configuration
        rejectionDiagnostics = []
    }

    fileprivate init(rejected diagnostics: [ConfigurationDiagnostic]) {
        acceptedConfiguration = nil
        rejectionDiagnostics = diagnostics
    }

    public var normalizedConfiguration: NormalizedConfiguration? {
        acceptedConfiguration
    }

    public var diagnostics: [ConfigurationDiagnostic] {
        rejectionDiagnostics
    }

    public func canonicalJSON() -> Data {
        if let acceptedConfiguration {
            let prefix = Data("{\"normalizedConfiguration\":".utf8)
            let configuration = acceptedConfiguration.canonicalJSON()
            let suffix = Data(",\"outcome\":\"accepted\"}".utf8)
            var result = Data()
            result.reserveCapacity(prefix.count + configuration.count + suffix.count)
            result.append(prefix)
            result.append(configuration)
            result.append(suffix)
            return result
        }
        let canonicalDiagnostics = rejectionDiagnostics.map { diagnostic in
            "{\"code\":\"\(diagnostic.code.rawValue)\",\"field\":\"\(diagnostic.field.rawValue)\"}"
        }.joined(separator: ",")
        return Data(
            "{\"diagnostics\":[\(canonicalDiagnostics)],\"outcome\":\"rejected\"}".utf8
        )
    }
}

public enum ConfigurationCompiler {
    /// Strict syntax/header inspection without completing or accepting a
    /// document. Unknown fields do not hide a recognizable foreign header.
    public struct StoredDocumentInspection: Sendable {
        public let canonicalJSON: Data
        public let schemaVersion: Int64?
        public let defaultProfileVersion: Int64?
        public let platformProfile: String?
        public let hasUnsupportedVersion: Bool
    }

    public static func inspectStoredDocument(_ document: ConfigurationDocument) -> StoredDocumentInspection? {
        guard var parser = ConfigurationJSONParser(data: document.data),
              let value = parser.parseDocument(), case .object(let root) = value
        else { return nil }
        let profile: String?
        if case .string(let name) = root["platformProfile"] { profile = name }
        else { profile = nil }
        func unsupportedVersion(_ key: String) -> Bool {
            guard case .number = root[key] else { return false }
            return root[key]?.strictIntegerValue != 1
        }
        return StoredDocumentInspection(canonicalJSON: value.canonicalJSON,
            schemaVersion: root["schemaVersion"]?.strictIntegerValue,
            defaultProfileVersion: root["defaultProfileVersion"]?.strictIntegerValue,
            platformProfile: profile,
            hasUnsupportedVersion: unsupportedVersion("schemaVersion") || unsupportedVersion("defaultProfileVersion"))
    }

    /// Validates a complete untrusted document without using it as defaults.
    /// Explicitly optional legacy extensions may remain absent.
    public static func compileCompleteMacOSDocument(_ document: ConfigurationDocument) -> ConfigurationCompilationResult {
        compileCompleteDocument(document, requestedPlatform: .macOS)
    }

    /// The Windows counterpart. Windows documents are always complete: the
    /// loader never merges them with a packaged default, so no prepared path.
    public static func compileCompleteWindowsDocument(_ document: ConfigurationDocument) -> ConfigurationCompilationResult {
        compileCompleteDocument(document, requestedPlatform: .windows)
    }

    public static func compileCompleteDocument(
        _ document: ConfigurationDocument, requestedPlatform: PlatformProfile
    ) -> ConfigurationCompilationResult {
        compilationResult(for: validate(document: document,
            requestedPlatform: requestedPlatform, completeness: .complete))
    }

    public struct PreparedMacOSDefault: Sendable, CustomStringConvertible,
        CustomDebugStringConvertible, CustomReflectable {
        fileprivate let state: ConfigurationDocumentValidation

        public var description: String {
            "ConfigurationCompiler.PreparedMacOSDefault"
        }

        public var debugDescription: String {
            description
        }

        public var customMirror: Mirror {
            Mirror(
                self,
                children: EmptyCollection<(label: String?, value: Any)>(),
                displayStyle: .struct
            )
        }
    }

    public static func prepareMacOSDefault(
        document: ConfigurationDocument
    ) -> PreparedMacOSDefault {
        PreparedMacOSDefault(state: validate(
            document: document,
            requestedPlatform: .macOS,
            completeness: .complete
        ))
    }

    /// Resolves only the already-validated packaged document itself. A sparse
    /// stored candidate must still use `compile(document:preparedMacOSDefault:)`
    /// so absent opt-in fields retain their legacy meaning.
    public static func normalizedPreparedMacOSDefault(
        _ preparedMacOSDefault: PreparedMacOSDefault
    ) -> NormalizedConfiguration? {
        compilationResult(for: preparedMacOSDefault.state).normalizedConfiguration
    }

    public static func compile(
        document: ConfigurationDocument,
        requestedPlatform: PlatformProfile
    ) -> ConfigurationCompilationResult {
        compilationResult(for: validate(
            document: document,
            requestedPlatform: requestedPlatform,
            completeness: .schemaDocument
        ))
    }

    public static func compile(
        document candidate: ConfigurationDocument,
        preparedMacOSDefault: PreparedMacOSDefault
    ) -> ConfigurationCompilationResult {
        switch preparedMacOSDefault.state {
        case .rejected(let diagnostics):
            return compilationResult(for: .rejected(diagnostics))
        case .accepted(let defaultValue):
            switch validate(
                document: candidate,
                requestedPlatform: .macOS,
                completeness: .sparseCandidate
            ) {
            case .rejected(let diagnostics):
                return compilationResult(for: .rejected(diagnostics))
            case .accepted(let candidateValue):
                let completedValue = complete(
                    default: withoutUndeclaredOptInFields(defaultValue, candidate: candidateValue),
                    with: candidateValue
                )
                return compilationResult(for: validate(
                    value: completedValue,
                    requestedPlatform: .macOS,
                    completeness: .complete
                ))
            }
        }
    }

    private static func validate(
        document: ConfigurationDocument,
        requestedPlatform: PlatformProfile,
        completeness: ConfigurationDocumentCompleteness
    ) -> ConfigurationDocumentValidation {
        guard var parser = ConfigurationJSONParser(data: document.data),
              let documentValue = parser.parseDocument()
        else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }
        return validate(
            value: documentValue,
            requestedPlatform: requestedPlatform,
            completeness: completeness
        )
    }

    private static func validate(
        value documentValue: ConfigurationJSONValue,
        requestedPlatform: PlatformProfile,
        completeness: ConfigurationDocumentCompleteness
    ) -> ConfigurationDocumentValidation {
        guard case .object(let root) = documentValue else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }

        guard root.keys.allSatisfy(rootFieldNames.contains),
              root["schemaVersion"] != nil,
              root["platformProfile"] != nil,
              root["defaultProfileVersion"] != nil
        else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }

        guard root["schemaVersion"]?.strictIntegerValue == 1 else {
            return .rejected([diagnostic(.schemaVersion, .schemaVersionUnsupported)])
        }

        guard case .string(let profileName) = root["platformProfile"],
              let documentPlatform = PlatformProfile(rawValue: profileName)
        else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }

        guard documentPlatform == requestedPlatform else {
            return .rejected([diagnostic(.platformProfile, .platformProfileMismatch)])
        }

        guard root["defaultProfileVersion"]?.strictIntegerValue == 1 else {
            return .rejected([
                diagnostic(.defaultProfileVersion, .defaultProfileVersionUnsupported),
            ])
        }

        // This opt-in names a complete gesture. Never infer a missing key or
        // Toggle/Hold choice from packaged defaults during sparse completion.
        if let drag = root["dragControl"] {
            guard case .object(let fields) = drag, fields["key"] != nil, fields["gesture"] != nil else {
                return .rejected([diagnostic(.document, .documentInvalidType)])
            }
        }

        for name in activationBindingNames {
            guard let value = root[name] else { continue }
            guard case .object(let fields) = value,
                  Self.isWellFormedActivationBinding(fields, completeness: completeness) else {
                return .rejected([diagnostic(.document, .documentInvalidType)])
            }
        }

        guard rootSchema.validates(
            documentValue,
            objectFieldRequirement: completeness.objectFieldRequirement
        ) else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }

        // A single tap is a prefix of a double tap on the same modifier.
        // Reject only this new gesture conflict here; preserve legacy chord
        // schema-versus-runtime validation boundaries.
        let gestureModifiers = activationBindingNames.compactMap { name -> String? in
            guard case .object(let fields) = root[name], isGestureBinding(fields),
                  case .string(let modifier) = fields["modifier"] else { return nil }
            return modifier
        }
        guard Set(gestureModifiers).count == gestureModifiers.count else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }
        // A key that exists only on the other platform's keyboard can never
        // open anything here, so it is a malformed binding, not a preference.
        let availableModifiers = ActivationGestureModifier.available(on: documentPlatform).map(\.rawValue)
        guard gestureModifiers.allSatisfy(availableModifiers.contains) else {
            return .rejected([diagnostic(.document, .documentInvalidType)])
        }

        // Applies to complete documents on every platform.
        // Key collisions are semantic, not expressible by the structural v1
        // schema. Reject them at the compiler boundary before an invalid
        // saved map can be adopted by the runtime or accepted by the CLI.
        if case .complete = completeness {
            let normalized = NormalizedConfiguration(canonicalData: documentValue.canonicalJSON)
            guard case .success = normalized.freeModeKeyBindings(),
                  case .success = normalized.gridKeyMatrix(),
                  normalized.hasValidDialogActivation(),
                  normalized.modalRuntimeConfiguration(generation: 0) != nil else {
                return .rejected([diagnostic(.document, .documentInvalidType)])
            }
        }

        return .accepted(documentValue)
    }

    private static func compilationResult(
        for validation: ConfigurationDocumentValidation
    ) -> ConfigurationCompilationResult {
        switch validation {
        case .accepted(let value):
            return ConfigurationCompilationResult(
                accepted: NormalizedConfiguration(canonicalData: value.canonicalJSON)
            )
        case .rejected(let diagnostics):
            return ConfigurationCompilationResult(rejected: diagnostics)
        }
    }

    private static func complete(
        default defaultValue: ConfigurationJSONValue,
        with candidateValue: ConfigurationJSONValue
    ) -> ConfigurationJSONValue {
        guard case .object(let defaultObject) = defaultValue,
              case .object(let candidateObject) = candidateValue
        else {
            return candidateValue
        }

        return .object(defaultObject.merging(candidateObject) { defaultField, candidateField in
            complete(default: defaultField, with: candidateField)
        })
    }

    /// Root extensions whose presence selects new behavior. The packaged
    /// default declares them for new installs, but completion never copies
    /// one into a candidate that does not declare it, so an existing stored
    /// configuration keeps its legacy meaning instead of silently migrating.
    private static let optInRootFieldNames: Set<String> = ["inOverlayActions", "dragControl"]

    /// What a stored file meant by the display binding before new installs
    /// moved to a tap. It completes any stored chord, so a sparse or legacy file
    /// keeps its meaning and never gains a gesture it did not declare.
    private static let legacyDisplayActivation = ConfigurationJSONValue.object([
        "key": .string("Space"),
        "modifiers": .array([.string("meta"), .string("shift")]),
        "trigger": .string("press"),
    ])

    private static func withoutUndeclaredOptInFields(
        _ defaultValue: ConfigurationJSONValue,
        candidate candidateValue: ConfigurationJSONValue
    ) -> ConfigurationJSONValue {
        guard case .object(var defaultObject) = defaultValue,
              case .object(let candidateObject) = candidateValue
        else {
            return defaultValue
        }
        for name in optInRootFieldNames where candidateObject[name] == nil {
            defaultObject.removeValue(forKey: name)
        }
        if case .object(let fields)? = defaultObject["activation"], isGestureBinding(fields) {
            defaultObject["activation"] = legacyDisplayActivation
        }
        // The packaged Quick Mode tap is for new installs only. A stored file
        // keeps its own binding, or the older key shortcut when it has none.
        if case .object(let fields)? = defaultObject["quickActivation"], isGestureBinding(fields) {
            defaultObject.removeValue(forKey: "quickActivation")
        }
        // A declared modifier gesture is complete as written. Never merge a
        // default chord key or modifiers into it.
        for name in activationBindingNames {
            if case .object(let fields) = candidateObject[name], isGestureBinding(fields) {
                defaultObject.removeValue(forKey: name)
            }
        }
        return .object(defaultObject)
    }

    private static let activationBindingNames = [
        "activation", "windowActivation", "quickActivation", "dialogActivation",
    ]

    private static func isGestureBinding(_ fields: [String: ConfigurationJSONValue]) -> Bool {
        guard case .string(let trigger) = fields["trigger"] else { return false }
        return trigger == "singleTap" || trigger == "doubleTap"
    }

    /// A gesture names exactly its trigger and side-specific modifier, with no
    /// chord key or modifiers. A chord never carries a gesture modifier.
    private static func isWellFormedActivationBinding(_ fields: [String: ConfigurationJSONValue], completeness: ConfigurationDocumentCompleteness) -> Bool {
        if isGestureBinding(fields) {
            return fields["modifier"] != nil && fields["key"] == nil && fields["modifiers"] == nil
        }
        guard fields["modifier"] == nil else { return false }
        switch completeness {
        case .sparseCandidate: return true
        case .schemaDocument: return fields["key"] != nil
        case .complete:
            return ["key", "modifiers", "trigger"].allSatisfy { fields[$0] != nil }
        }
    }

    private static let rootFieldNames = rootSchema.objectFieldNames

    private static func diagnostic(
        _ field: ConfigurationDiagnosticField,
        _ code: ConfigurationDiagnosticCode
    ) -> ConfigurationDiagnostic {
        ConfigurationDiagnostic(field: field, code: code)
    }

    private static let rootSchema: ConfigurationValueSchema = {
        func object(
            _ fields: [String: ConfigurationValueSchema],
            required: [String] = [],
            optionalWhenComplete: [String] = []
        ) -> ConfigurationValueSchema {
            .object(
                fields: fields,
                required: Set(required),
                optionalWhenComplete: Set(optionalWhenComplete)
            )
        }
        func array(
            _ item: ConfigurationValueSchema,
            minItems: Int? = nil,
            maxItems: Int? = nil,
            uniqueItems: Bool = false
        ) -> ConfigurationValueSchema {
            .array(
                item: item,
                minItems: minItems,
                maxItems: maxItems,
                uniqueItems: uniqueItems
            )
        }
        func string(
            _ allowed: [String]? = nil,
            format: ConfigurationStringFormat = .none
        ) -> ConfigurationValueSchema {
            .string(allowed: allowed.map(Set.init), format: format)
        }
        func boolean(constant: Bool? = nil) -> ConfigurationValueSchema {
            .boolean(constant: constant)
        }
        func integer(
            minimum: Int64? = nil,
            maximum: Int64? = nil,
            constant: Int64? = nil,
            multipleOf: Int64? = nil
        ) -> ConfigurationValueSchema {
            .integer(
                minimum: minimum,
                maximum: maximum,
                constant: constant,
                multipleOf: multipleOf
            )
        }
        func number(
            minimum: Double? = nil,
            exclusiveMinimum: Double? = nil,
            maximum: Double? = nil
        ) -> ConfigurationValueSchema {
            .number(
                minimum: decimal(minimum),
                exclusiveMinimum: decimal(exclusiveMinimum),
                maximum: decimal(maximum)
            )
        }
        func decimal(_ value: Double?) -> ConfigurationJSONNumber? {
            guard let value else {
                return nil
            }
            return ConfigurationJSONNumber(lexeme: String(value))
        }

        let key = string(format: .key)
        let color = string(format: .color)
        let shadow = object([
            "color": color,
            "radius": number(minimum: 0, maximum: 20),
            "offsetX": number(minimum: -20, maximum: 20),
            "offsetY": number(minimum: -20, maximum: 20),
        ])
        let binding = object([
            "key": key,
            "modifiers": array(
                string(["meta", "control", "alt", "shift", "function"]),
                uniqueItems: true
            ),
            "trigger": string(["press", "tap"]),
        ], required: ["key"])
        // Opening bindings: an ordinary chord, or a typed side-specific
        // modifier gesture. Exclusivity of the two forms is checked above.
        let activationBinding = object([
            "key": key,
            "modifiers": array(
                string(["meta", "control", "alt", "shift", "function"]),
                uniqueItems: true
            ),
            "trigger": string(["press", "tap", "singleTap", "doubleTap"]),
            // All four names are structurally valid; which two belong to the
            // document is a semantic check against its platform profile.
            "modifier": string(["rightCommand", "rightOption", "rightControl", "rightAlt"]),
        ], optionalWhenComplete: ["key", "modifiers", "modifier"])
        let grid = object([
            "matrix": array(array(key, minItems: 4, maxItems: 4), minItems: 4, maxItems: 4),
            "gridModeKey": key,
            "freeModeKey": key,
            "modalSnapKey": key,
            "previousDisplayKey": key,
            "nextDisplayKey": key,
            "undoKey": key,
            "earlyActionKey": key,
            "enableWASDWhileHoldingSpace": boolean(),
            "repeatLastActionKey": key,
            "pauseKey": key,
            "actionCycleKey": key,
            "buttonCycleKey": key,
            "clickCountCycleKey": key,
            "continuousToggleKey": key,
            "contrastToggleKey": key,
            "invalidKeyBehavior": string(["reject", "undo"]),
            "finalKeyHoldMilliseconds": integer(minimum: 100, maximum: 1_000),
        ])
        let pointer = object([
            "defaultAction": string(["click", "move", "drag"]),
            "defaultButton": string(["primary", "secondary", "middle", "back", "forward"]),
            "defaultClickCount": integer(minimum: 1, maximum: 3),
            "nudgeStepLogicalUnits": number(exclusiveMinimum: 0, maximum: 100),
            "clickDownMilliseconds": integer(minimum: 1, maximum: 100),
            "maximumInterClickMilliseconds": integer(minimum: 20, maximum: 250),
        ])
        let freeMode = object([
            "upKey": key,
            "downKey": key,
            "leftKey": key,
            "rightKey": key,
            "primaryButtonKey": key,
            "secondaryButtonKey": key,
            "middleButtonKey": key,
            "backButtonKey": key,
            "forwardButtonKey": key,
            "scrollUpKey": key,
            "scrollDownKey": key,
            "scrollLeftKey": key,
            "scrollRightKey": key,
            "slowKey": key,
            "fast2Key": key,
            "fast4Key": key,
            "fast8Key": key,
            "baseLogicalUnitsPerSecond": number(exclusiveMinimum: 0, maximum: 10_000),
            "easeInMilliseconds": integer(minimum: 0, maximum: 2_000),
            "autoOffSeconds": number(minimum: 0, maximum: 3_600),
        ])
        let scroll = object([
            "lineStep": integer(
                minimum: Int64(FreeModeLineScrollPolicy.stepRange.lowerBound),
                maximum: Int64(FreeModeLineScrollPolicy.stepRange.upperBound)
            ),
            "continuousLogicalUnitsPerSecond": number(exclusiveMinimum: 0, maximum: 10_000),
        ])
        let modalSnap = object([
            "genericConsentExperimental": boolean(),
            "showAllOnAmbiguity": boolean(constant: true),
            "confirmKey": key,
            "perMessageTimeoutMilliseconds": integer(minimum: 50, maximum: 1_000),
            "totalScanBudgetMilliseconds": integer(minimum: 100, maximum: 3_000),
            "maximumVisitedElements": integer(minimum: 10, maximum: 5_000),
            "maximumDepth": integer(minimum: 1, maximum: 100),
            "maximumChildrenPerElement": integer(minimum: 1, maximum: 1_000),
            "maximumCandidates": integer(minimum: 1, maximum: 16),
            "maximumLabelGraphemes": integer(minimum: 1, maximum: 500),
        ])
        let appearance = object([
            "preset": string(["merisiMidnight"]),
            "backdrop": object([
                "style": string(["solid", "systemTranslucent"]),
                "tint": color,
                "solidFallback": color,
                "masterOpacity": number(minimum: 0.1, maximum: 1),
                "panelShadow": shadow,
            ]),
            "grid": object([
                "primaryStroke": color,
                "mutedStroke": color,
                "selectedFill": color,
                "subgridStroke": color,
                "lineWidth": number(exclusiveMinimum: 0, maximum: 10),
                "subgridLineWidth": number(exclusiveMinimum: 0, maximum: 10),
                // Added after the v1 baseline was locked; absent means on.
                "rainbowEdgeGlow": boolean(),
            ], optionalWhenComplete: ["rainbowEdgeGlow"]),
            "text": object([
                "primary": color,
                "secondary": color,
                "muted": color,
                "backing": color,
                "outline": color,
                "typographyRole": string(["systemCompact"]),
                "fontSize": number(minimum: 1.4, maximum: 72),
                "fontWeight": integer(minimum: 100, maximum: 900, multipleOf: 100),
                "shadow": shadow,
            ]),
            "cursor": object([
                "default": color,
                "move": color,
                "drag": color,
                "alternate": color,
                "size": number(minimum: 6, maximum: 64),
                "strokeWidth": number(exclusiveMinimum: 0, maximum: 10),
                "shadow": shadow,
            ]),
            "states": object([
                "modal": color,
                "success": color,
                "warning": color,
                "error": color,
                "paused": color,
                "secureInput": color,
                "configurationError": color,
            ]),
            "motion": object([
                "selectionMilliseconds": integer(minimum: 0, maximum: 250),
                "respectReduceMotion": boolean(constant: true),
                // Added after the v1 baseline was locked; absent means on.
                "uiAnimations": boolean(),
                "gridOpeningStyle": string(["current", "renderBuckets2D"]),
            ], optionalWhenComplete: ["uiAnimations", "gridOpeningStyle"]),
            "highContrast": object([
                "backdropTint": color,
                "solidFallback": color,
                "primaryStroke": color,
                "mutedStroke": color,
                "selectedFill": color,
                "primaryText": color,
                "secondaryText": color,
                "mutedText": color,
                "labelBacking": color,
                "labelOutline": color,
                "modal": color,
                "warning": color,
                "error": color,
                "lineWidth": number(exclusiveMinimum: 0, maximum: 12),
                "subgridLineWidth": number(exclusiveMinimum: 0, maximum: 12),
            ]),
            // Added after the v1 baseline was locked; absent means shown.
            "showOnScreenHints": boolean(),
        ], optionalWhenComplete: ["showOnScreenHints"])
        let inOverlayActionKey = string(
            InOverlayActionBindings.supportedPhysicalKeys.sorted(),
            format: .key
        )
        // Added after the v1 baseline was locked; absent means the legacy
        // in-overlay keys. Collisions are rejected by the typed projection.
        let inOverlayActions = object([
            "confirmKey": inOverlayActionKey,
            "actionCycleKey": inOverlayActionKey,
            "buttonCycleKey": inOverlayActionKey,
            "clickCountCycleKey": inOverlayActionKey,
            "primarySingleKey": inOverlayActionKey,
            "primaryDoubleKey": inOverlayActionKey,
            "middleSingleKey": inOverlayActionKey,
        ])
        let behavior = object([
            "gridOneShot": boolean(),
            "modalOneShot": boolean(constant: true),
            "restoreInactiveAfterResume": boolean(constant: true),
        ])

        return object([
            "schemaVersion": integer(constant: 1),
            "platformProfile": string(["macos", "windows", "linux"]),
            "defaultProfileVersion": integer(constant: 1),
            "inputInterpretation": string(["physical", "character"]),
            "activation": activationBinding,
            "windowActivation": activationBinding,
            "quickActivation": activationBinding,
            "dialogActivation": activationBinding,
            "pauseToggle": binding,
            "grid": grid,
            "pointer": pointer,
            "freeMode": freeMode,
            "scroll": scroll,
            "modalSnap": modalSnap,
            "appearance": appearance,
            "behavior": behavior,
            "inOverlayActions": inOverlayActions,
            "dragControl": object(["key": inOverlayActionKey, "gesture": string(["toggle", "hold"])], required: ["key", "gesture"]),
        ], required: ["schemaVersion", "platformProfile", "defaultProfileVersion"], optionalWhenComplete: ["windowActivation", "quickActivation", "dialogActivation", "inOverlayActions", "dragControl"])
    }()
}

private enum ConfigurationStringFormat: Sendable {
    case none
    case key
    case color
}

private indirect enum ConfigurationValueSchema: Sendable {
    case object(
        fields: [String: ConfigurationValueSchema],
        required: Set<String>,
        optionalWhenComplete: Set<String>
    )
    case array(
        item: ConfigurationValueSchema,
        minItems: Int?,
        maxItems: Int?,
        uniqueItems: Bool
    )
    case string(allowed: Set<String>?, format: ConfigurationStringFormat)
    case boolean(constant: Bool?)
    case integer(
        minimum: Int64?,
        maximum: Int64?,
        constant: Int64?,
        multipleOf: Int64?
    )
    case number(
        minimum: ConfigurationJSONNumber?,
        exclusiveMinimum: ConfigurationJSONNumber?,
        maximum: ConfigurationJSONNumber?
    )

    func validates(
        _ value: ConfigurationJSONValue,
        objectFieldRequirement: ConfigurationObjectFieldRequirement = .schemaRequired
    ) -> Bool {
        switch self {
        case .object(let fields, let required, let optionalWhenComplete):
            guard case .object(let object) = value else {
                return false
            }
            let hasRequiredFields: Bool
            switch objectFieldRequirement {
            case .none:
                hasRequiredFields = true
            case .schemaRequired:
                hasRequiredFields = required.allSatisfy { object[$0] != nil }
            case .all:
                hasRequiredFields = fields.keys.allSatisfy {
                    object[$0] != nil || optionalWhenComplete.contains($0)
                }
            }
            guard hasRequiredFields else {
                return false
            }
            return object.allSatisfy { key, value in
                guard let field = fields[key] else {
                    return false
                }
                return field.validates(
                    value,
                    objectFieldRequirement: objectFieldRequirement
                )
            }
        case .array(let item, let minItems, let maxItems, let uniqueItems):
            guard case .array(let values) = value,
                  minItems.map({ values.count >= $0 }) ?? true,
                  maxItems.map({ values.count <= $0 }) ?? true,
                  values.allSatisfy({ item.validates(
                      $0,
                      objectFieldRequirement: objectFieldRequirement.arrayItemRequirement
                  ) })
            else {
                return false
            }
            guard uniqueItems else {
                return true
            }
            var canonicalItems = Set<Data>()
            return values.allSatisfy { value in
                canonicalItems.insert(value.canonicalJSON).inserted
            }
        case .string(let allowed, let format):
            guard case .string(let string) = value,
                  allowed.map({ $0.contains(string) }) ?? true
            else {
                return false
            }
            switch format {
            case .none:
                return true
            case .key:
                return !string.isEmpty && string.unicodeScalars.count <= 64
            case .color:
                let bytes = string.utf8
                guard (bytes.count == 7 || bytes.count == 9), bytes.first == 35 else {
                    return false
                }
                return bytes.dropFirst().allSatisfy { byte in
                    (48...57).contains(byte)
                        || (65...70).contains(byte)
                        || (97...102).contains(byte)
                }
            }
        case .boolean(let constant):
            guard case .boolean(let boolean) = value else {
                return false
            }
            return constant.map({ $0 == boolean }) ?? true
        case .integer(let minimum, let maximum, let constant, let multipleOf):
            guard case .number(let number) = value,
                  let integer = number.integerValue,
                  minimum.map({ number.compared(to: ConfigurationJSONNumber(integer: $0)) != .orderedAscending }) ?? true,
                  maximum.map({ number.compared(to: ConfigurationJSONNumber(integer: $0)) != .orderedDescending }) ?? true,
                  constant.map({ number.compared(to: ConfigurationJSONNumber(integer: $0)) == .orderedSame }) ?? true,
                  multipleOf.map({ integer % $0 == 0 }) ?? true
            else {
                return false
            }
            return true
        case .number(let minimum, let exclusiveMinimum, let maximum):
            guard case .number(let number) = value,
                  minimum.map({ number.compared(to: $0) != .orderedAscending }) ?? true,
                  exclusiveMinimum.map({ number.compared(to: $0) == .orderedDescending }) ?? true,
                  maximum.map({ number.compared(to: $0) != .orderedDescending }) ?? true
            else {
                return false
            }
            return true
        }
    }

    var objectFieldNames: Set<String> {
        guard case .object(let fields, _, _) = self else {
            return []
        }
        return Set(fields.keys)
    }
}

private enum ConfigurationDocumentCompleteness {
    case schemaDocument
    case sparseCandidate
    case complete

    var objectFieldRequirement: ConfigurationObjectFieldRequirement {
        switch self {
        case .schemaDocument:
            return .schemaRequired
        case .sparseCandidate:
            return .none
        case .complete:
            return .all
        }
    }
}

private enum ConfigurationObjectFieldRequirement {
    case none
    case schemaRequired
    case all

    var arrayItemRequirement: ConfigurationObjectFieldRequirement {
        switch self {
        case .none:
            return .all
        case .schemaRequired, .all:
            return self
        }
    }
}

fileprivate enum ConfigurationDocumentValidation: Sendable {
    case accepted(ConfigurationJSONValue)
    case rejected([ConfigurationDiagnostic])
}

private struct GridRepeatKeyProjection: Decodable {
    let grid: Grid

    struct Grid: Decodable {
        let repeatLastActionKey: String
    }
}

public extension NormalizedConfiguration {
    /// Reads only the compiler-accepted physical key. A malformed projection
    /// disables repeat instead of silently installing another binding.
    func gridRepeatKey() -> String? {
        guard let key = try? JSONDecoder().decode(
            GridRepeatKeyProjection.self, from: canonicalJSON()
        ).grid.repeatLastActionKey, !key.isEmpty else { return nil }
        return key
    }
}
