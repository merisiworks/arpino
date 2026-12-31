/// The five held Free Mode button origins. Construction checks uniqueness;
/// callers must jointly validate all held keys and action compatibility before
/// adopting this value in a configuration snapshot.
public struct FreeModeButtonBindings: Equatable, Sendable {
    static let configurationLeaves = [
        ("freeMode", "primaryButtonKey"), ("freeMode", "secondaryButtonKey"),
        ("freeMode", "middleButtonKey"), ("freeMode", "backButtonKey"),
        ("freeMode", "forwardButtonKey"),
    ]
    private let keys: [String]
    private static let buttons: [FreeModeButton] = [.primary, .secondary, .middle, .back, .forward]

    private init(keys: [String]) { self.keys = keys }

    public static let macOSDefault = FreeModeButtonBindings(keys: ["Space", "R", "E", "Q", "F"])

    /// Checks duplicate button origins before any routing dictionary is made.
    /// Supported keys, reserved keys, other held groups and actions are the
    /// responsibility of the joint configuration validator.
    static func uniqueKeys(
        primary: String, secondary: String, middle: String, back: String, forward: String
    ) -> FreeModeButtonBindings? {
        let keys = [primary, secondary, middle, back, forward]
        guard Set(keys).count == keys.count else { return nil }
        return FreeModeButtonBindings(keys: keys)
    }

    public func physicalKey(for button: FreeModeButton) -> String {
        switch button {
        case .primary: keys[0]
        case .secondary: keys[1]
        case .middle: keys[2]
        case .back: keys[3]
        case .forward: keys[4]
        }
    }

    public var buttonKeys: [String: FreeModeButton] {
        Dictionary(uniqueKeysWithValues: zip(keys, Self.buttons))
    }

    public var guidanceLabel: String {
        keys.map(InOverlayActionBindings.displayName(forPhysicalKey:)).joined(separator: "/")
    }

    /// A distinct confirm key can finish a single click and exit Free Mode.
    /// Existing held keys (including a primary button on Return) keep priority.
    static func clickAndExitKey(in policy: IdleInputPolicy) -> String? {
        let key = policy.inOverlayActions.confirmKey
        guard key != policy.cancellationKey, key != policy.gridModeKey,
              policy.freeModeDirectionKeys[key] == nil, policy.freeModeSpeedKeys[key] == nil,
              policy.freeModeScrollDirectionKeys[key] == nil, policy.freeModeButtonKeys[key] == nil
        else { return nil }
        return separateConfirmationKey(policy.inOverlayActions)
    }

    static func clickAndExitKey(in bindings: FreeModeKeyBindings,
                                actions: InOverlayActionBindings) -> String? {
        guard !bindings.boundKeys.contains(actions.confirmKey),
              bindings.buttons.buttonKeys[actions.confirmKey] == nil else { return nil }
        return separateConfirmationKey(actions)
    }

    private static func separateConfirmationKey(_ actions: InOverlayActionBindings) -> String? {
        let key = actions.confirmKey
        guard !actions.isLegacyClickLayout, actions.dragControl?.key != key,
              InOverlayActionBindings.reservedKeys[key] == nil else { return nil }
        return key
    }

    /// Only primary may share confirmation or direct primary single click.
    /// Check every matching role, including the independently intercepted drag.
    public static func isActionCompatible(
        button: FreeModeButton, key: String, actions: InOverlayActionBindings
    ) -> Bool {
        for command in InOverlayActionBindings.Command.allCases where actions.physicalKey(for: command) == key {
            guard button == .primary && (command == .confirmSelected || command == .primarySingle) else {
                return false
            }
        }
        return true
    }

    public func isActionCompatible(with actions: InOverlayActionBindings) -> Bool {
        Self.buttons.allSatisfy { Self.isActionCompatible(button: $0, key: physicalKey(for: $0), actions: actions) }
    }
}
