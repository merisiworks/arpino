import Foundation

/// Independently opt-in primary drag control. Toggle/Hold affects only this key.
public struct DragControl: Codable, Equatable, Sendable {
    public enum Gesture: String, Codable, CaseIterable, Sendable { case toggle, hold }
    public let key: String
    public let gesture: Gesture
    public init(key: String = "U", gesture: Gesture = .toggle) {
        self.key = key
        self.gesture = gesture
    }
    public static let recommended = DragControl()
}

/// The unmodified grid/Guided keys that confirm, cycle, or directly choose a
/// pointer action. Each key is a physical position emitted by the production
/// MacInputEventAdapter.
///
/// A configuration that does not declare `inOverlayActions` projects to
/// `.legacy`, which is exactly the hard-coded preview behavior. Nothing here
/// migrates a stored configuration, dispatches input, or grants output.
public struct InOverlayActionBindings: Equatable, Sendable {
    public enum Command: String, CaseIterable, Equatable, Sendable {
        /// Performs the currently selected action, button, and click count.
        case confirmSelected
        case primarySingle
        case primaryDouble
        case middleSingle
        case actionCycle
        case buttonCycle
        case clickCountCycle
        case drag

        /// The one admitted action a direct key overrides the preview
        /// selection with. Confirmation and cycles have none.
        public var explicitSelection: PointerSelection? {
            switch self {
            case .primarySingle:
                PointerSelection(action: .click, button: .primary, clickCount: 1)
            case .primaryDouble:
                PointerSelection(action: .click, button: .primary, clickCount: 2)
            case .middleSingle:
                PointerSelection(action: .click, button: .middle, clickCount: 1)
            case .confirmSelected, .actionCycle, .buttonCycle, .clickCountCycle, .drag:
                nil
            }
        }
    }

    /// Grid keys an action binding may never take over.
    public enum ReservedRole: String, Equatable, Sendable {
        case selection
        case displayNavigation
        case nudge
        case undo
        case cancel
        case candidateCycle
        case assist
        case freeModeHandoff
        case continuousToggle
        case contrastToggle
        case pause
        case freeModeControl
    }

    public enum Diagnostic: Equatable, Sendable {
        case unsupportedKey(Command, String)
        case reservedKey(Command, String, ReservedRole)
        /// Every command sharing the key, in `Command.allCases` order.
        case duplicateKey(String, [Command])
    }

    public struct ValidationError: Error, Equatable, Sendable {
        public let diagnostics: [Diagnostic]
    }

    public let dragControl: DragControl?
    public let confirmKey: String
    public let actionCycleKey: String
    public let buttonCycleKey: String
    public let clickCountCycleKey: String
    public let primarySingleKey: String?
    public let primaryDoubleKey: String?
    public let middleSingleKey: String?

    private init(
        confirmKey: String,
        actionCycleKey: String,
        buttonCycleKey: String,
        clickCountCycleKey: String,
        primarySingleKey: String?,
        primaryDoubleKey: String?,
        middleSingleKey: String?,
        dragControl: DragControl? = nil
    ) {
        self.dragControl = dragControl
        self.confirmKey = confirmKey
        self.actionCycleKey = actionCycleKey
        self.buttonCycleKey = buttonCycleKey
        self.clickCountCycleKey = clickCountCycleKey
        self.primarySingleKey = primarySingleKey
        self.primaryDoubleKey = primaryDoubleKey
        self.middleSingleKey = middleSingleKey
    }

    /// The preview behavior every configuration without the extension keeps:
    /// Space acts with the current selection; Z, X, and V cycle it.
    public static let legacy = InOverlayActionBindings(
        confirmKey: "Space",
        actionCycleKey: "Z",
        buttonCycleKey: "X",
        clickCountCycleKey: "V",
        primarySingleKey: nil,
        primaryDoubleKey: nil,
        middleSingleKey: nil
    )

    /// The profile the packaged default declares for new installs.
    public static let directClickDefault = InOverlayActionBindings(
        confirmKey: "Return",
        actionCycleKey: "PageUp",
        buttonCycleKey: "PageDown",
        clickCountCycleKey: "V",
        primarySingleKey: "Space",
        primaryDoubleKey: "Z",
        middleSingleKey: "X"
    )

    /// Physical names the production adapter emits that an unmodified
    /// in-overlay binding may use; reserved roles are checked separately.
    public static let supportedPhysicalKeys: Set<String> = Set(
        "A S D F G H J K L Q W E R T Y U O N P Z X C V B I M 0 1 2 3 4 5 6 7 8 9 F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 Space Return PageUp PageDown Semicolon LeftBracket RightBracket Minus Equal Grave Quote Backslash Delete Tab Comma Period Slash Escape ArrowUp ArrowDown ArrowLeft ArrowRight".split(separator: " ").map(String.init)
    )

    /// Derived from the grid configuration the runtime installs, so a
    /// binding can never shadow a live non-action grid command.
    public static let reservedKeys: [String: ReservedRole] = {
        let grid = GridInteractionConfiguration.macOSDefault
        var result: [String: ReservedRole] = [:]
        func reserve(_ keys: some Sequence<String>, _ role: ReservedRole) {
            for key in keys where result[key] == nil { result[key] = role }
        }
        reserve(grid.physicalKeyMatrix.flatMap { $0 }, .selection)
        reserve(grid.displayCycleKeys.keys.sorted(), .displayNavigation)
        reserve(grid.nudgeArrowKeys.keys.sorted(), .nudge)
        reserve([grid.undoKey], .undo)
        reserve(["Escape"], .cancel)
        reserve(["Tab"], .candidateCycle)
        reserve([grid.assistKey], .assist)
        reserve([grid.freeModeKey, grid.gridModeKey], .freeModeHandoff)
        reserve([grid.continuousToggleKey], .continuousToggle)
        reserve(["Backslash"], .contrastToggle)
        reserve(["P"], .pause)
        reserve(["I", "Comma", "Period", "Slash"], .freeModeControl)
        return result
    }()

    public static func validated(
        confirmKey: String,
        actionCycleKey: String,
        buttonCycleKey: String,
        clickCountCycleKey: String,
        primarySingleKey: String?,
        primaryDoubleKey: String?,
        middleSingleKey: String?,
        dragControl: DragControl? = nil
    ) -> Result<InOverlayActionBindings, ValidationError> {
        let candidate = InOverlayActionBindings(
            confirmKey: confirmKey,
            actionCycleKey: actionCycleKey,
            buttonCycleKey: buttonCycleKey,
            clickCountCycleKey: clickCountCycleKey,
            primarySingleKey: primarySingleKey,
            primaryDoubleKey: primaryDoubleKey,
            middleSingleKey: middleSingleKey,
            dragControl: dragControl
        )
        let diagnostics = candidate.diagnostics
        guard diagnostics.isEmpty else {
            return .failure(ValidationError(diagnostics: diagnostics))
        }
        return .success(candidate)
    }

    public func physicalKey(for command: Command) -> String? {
        switch command {
        case .drag: dragControl?.key
        case .confirmSelected: confirmKey
        case .primarySingle: primarySingleKey
        case .primaryDouble: primaryDoubleKey
        case .middleSingle: middleSingleKey
        case .actionCycle: actionCycleKey
        case .buttonCycle: buttonCycleKey
        case .clickCountCycle: clickCountCycleKey
        }
    }

    /// Validation guarantees at most one command per key.
    public func command(forPhysicalKey key: String) -> Command? {
        Command.allCases.first { physicalKey(for: $0) == key }
    }

    public var boundKeys: Set<String> {
        Set(Command.allCases.compactMap(physicalKey(for:)))
    }

    /// The key status text names for acting with the selected action.
    public var confirmKeyName: String {
        Self.displayName(forPhysicalKey: confirmKey)
    }

    /// The key status text names for clicking a found button or exact spot:
    /// the direct primary click when bound, otherwise confirmation.
    public var clickKeyName: String {
        Self.displayName(forPhysicalKey: primarySingleKey ?? confirmKey)
    }

    public static func displayName(forPhysicalKey key: String) -> String {
        switch key {
        case "PageUp": "Page Up"
        case "PageDown": "Page Down"
        case "ArrowUp": "Up Arrow"
        case "ArrowDown": "Down Arrow"
        case "ArrowLeft": "Left Arrow"
        case "ArrowRight": "Right Arrow"
        default: KeyLegends.glyph(forKey: key)
        }
    }

    public var isLegacyClickLayout: Bool {
        confirmKey == Self.legacy.confirmKey && actionCycleKey == Self.legacy.actionCycleKey
            && buttonCycleKey == Self.legacy.buttonCycleKey && clickCountCycleKey == Self.legacy.clickCountCycleKey
            && primarySingleKey == nil && primaryDoubleKey == nil && middleSingleKey == nil
    }

    public func withDragControl(_ control: DragControl?) -> Result<Self, ValidationError> {
        Self.validated(confirmKey: confirmKey, actionCycleKey: actionCycleKey,
            buttonCycleKey: buttonCycleKey, clickCountCycleKey: clickCountCycleKey,
            primarySingleKey: primarySingleKey, primaryDoubleKey: primaryDoubleKey,
            middleSingleKey: middleSingleKey, dragControl: control)
    }

    private var diagnostics: [Diagnostic] {
        var result: [Diagnostic] = []
        var commandsByKey: [String: [Command]] = [:]
        var keyOrder: [String] = []
        for command in Command.allCases {
            guard let key = physicalKey(for: command) else { continue }
            if !Self.supportedPhysicalKeys.contains(key) {
                result.append(.unsupportedKey(command, key))
            } else if command == .drag,
                      GridInteractionConfiguration.macOSDefault.freeModeButtonKeys[key] != nil {
                result.append(.reservedKey(command, key, .freeModeControl))
            } else if let role = Self.reservedKeys[key] {
                result.append(.reservedKey(command, key, role))
            }
            if commandsByKey[key] == nil { keyOrder.append(key) }
            commandsByKey[key, default: []].append(command)
        }
        for key in keyOrder {
            if let commands = commandsByKey[key], commands.count > 1 {
                result.append(.duplicateKey(key, commands))
            }
        }
        return result
    }
}

public enum ConfigurationInOverlayActionProjectionError: Error, Equatable, Sendable {
    case malformed
    case invalid(InOverlayActionBindings.ValidationError)
}

public extension NormalizedConfiguration {
    /// An absent extension is the legacy profile, never the packaged one.
    /// The compiler preserves that absence; see `ConfigurationCompiler`.
    func inOverlayActionBindings() -> Result<
        InOverlayActionBindings, ConfigurationInOverlayActionProjectionError
    > {
        struct Root: Decodable {
            let inOverlayActions: Bindings?
            let dragControl: DragControl?
        }
        struct Bindings: Decodable {
            let confirmKey: String
            let actionCycleKey: String
            let buttonCycleKey: String
            let clickCountCycleKey: String
            let primarySingleKey: String
            let primaryDoubleKey: String
            let middleSingleKey: String
        }
        let root: Root
        do {
            root = try JSONDecoder().decode(Root.self, from: canonicalJSON())
        } catch {
            return .failure(.malformed)
        }
        guard let bindings = root.inOverlayActions else {
            return InOverlayActionBindings.legacy.withDragControl(root.dragControl)
                .mapError(ConfigurationInOverlayActionProjectionError.invalid)
        }
        return InOverlayActionBindings.validated(
            confirmKey: bindings.confirmKey,
            actionCycleKey: bindings.actionCycleKey,
            buttonCycleKey: bindings.buttonCycleKey,
            clickCountCycleKey: bindings.clickCountCycleKey,
            primarySingleKey: bindings.primarySingleKey,
            primaryDoubleKey: bindings.primaryDoubleKey,
            middleSingleKey: bindings.middleSingleKey,
            dragControl: root.dragControl
        ).mapError(ConfigurationInOverlayActionProjectionError.invalid)
    }
}
