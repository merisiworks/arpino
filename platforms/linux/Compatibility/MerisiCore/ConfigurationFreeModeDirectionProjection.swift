import Foundation

/// The four held Free Mode movement keys of one accepted configuration.
/// A value exists only after validation, so the kernel policy and every
/// presentation read the same immutable map; nothing here dispatches input.
public struct FreeModeDirectionBindings: Equatable, Sendable {
    public enum ValidationError: Error, Equatable, Sendable {
        /// The production adapter never emits this physical name.
        case unsupportedKey(FreeModeDirection, String)
        /// Escape, Pause, contrast or a Free/Grid handoff key keeps its role.
        case reservedKey(FreeModeDirection, String)
        /// A live Free Mode button, speed or scroll key, or an in-overlay
        /// action or drag key, would shadow or be shadowed by this direction.
        case conflictingKey(FreeModeDirection, String)
        /// Every direction sharing the key, in `FreeModeDirection.allCases` order.
        case duplicateKey(String, [FreeModeDirection])
    }

    /// Schema leaves of `freeMode` this projection owns, in direction order.
    static let configurationLeaves = [
        ("freeMode", "upKey"),
        ("freeMode", "downKey"),
        ("freeMode", "leftKey"),
        ("freeMode", "rightKey"),
    ]

    public let upKey: String
    public let downKey: String
    public let leftKey: String
    public let rightKey: String

    fileprivate init(upKey: String, downKey: String, leftKey: String, rightKey: String) {
        self.upKey = upKey
        self.downKey = downKey
        self.leftKey = leftKey
        self.rightKey = rightKey
    }

    /// The packaged W/S/A/D map every configuration without a change keeps.
    public static let macOSDefault = FreeModeDirectionBindings(
        upKey: "W", downKey: "S", leftKey: "A", rightKey: "D"
    )

    /// Validates all four keys together against the packaged J/K/L/; speed
    /// and M/,/./slash scroll keys; a partly valid map is never returned.
    /// Configurations that move those keys use `FreeModeKeyBindings.validated`.
    public static func validated(
        upKey: String,
        downKey: String,
        leftKey: String,
        rightKey: String,
        inOverlayActions: InOverlayActionBindings
    ) -> Result<FreeModeDirectionBindings, ValidationError> {
        let candidate = FreeModeDirectionBindings(
            upKey: upKey, downKey: downKey, leftKey: leftKey, rightKey: rightKey
        )
        switch FreeModeKeyBindings.validated(
            directions: candidate, speeds: .macOSDefault, scroll: .macOSDefault,
            actions: inOverlayActions
        ) {
        case .success:
            return .success(candidate)
        case .failure(let error):
            // Directions are checked first, so a speed or scroll error means
            // every direction passed; those fixed keys were never this API's.
            guard let directionError = error.directionError else {
                return .success(candidate)
            }
            return .failure(directionError)
        }
    }

    public func physicalKey(for direction: FreeModeDirection) -> String {
        switch direction {
        case .up: upKey
        case .down: downKey
        case .left: leftKey
        case .right: rightKey
        }
    }

    /// The kernel policy's held-direction map. Validation guarantees four
    /// distinct keys, so no direction is lost.
    public var directionKeys: [String: FreeModeDirection] {
        Dictionary(uniqueKeysWithValues: FreeModeDirection.allCases.map {
            (physicalKey(for: $0), $0)
        })
    }

    /// Menu text for the movement keys. The default keeps its established
    /// "WASD" wording; any other map names each key with its direction.
    public var guidanceLabel: String {
        // The short wording names US characters, so it is used only where
        // the keyboard in use prints those same characters.
        let legend = KeyLegends.current
        let printedAsUS = ["W", "A", "S", "D"].allSatisfy { legend.glyph(forKey: $0) == $0 }
        guard self != .macOSDefault || !printedAsUS else { return "WASD" }
        let keys = FreeModeDirection.allCases.map {
            InOverlayActionBindings.displayName(forPhysicalKey: physicalKey(for: $0))
        }
        return keys.joined(separator: "/") + " (up/down/left/right)"
    }
}

/// The four held Free Mode speed keys of one accepted configuration. A value
/// outside the packaged default exists only inside validated
/// `FreeModeKeyBindings`.
public struct FreeModeSpeedBindings: Equatable, Sendable {
    /// Schema leaves of `freeMode` this projection owns, in modifier order.
    static let configurationLeaves = [
        ("freeMode", "slowKey"),
        ("freeMode", "fast2Key"),
        ("freeMode", "fast4Key"),
        ("freeMode", "fast8Key"),
    ]

    public let slowKey: String
    public let fast2Key: String
    public let fast4Key: String
    public let fast8Key: String

    fileprivate init(slowKey: String, fast2Key: String, fast4Key: String, fast8Key: String) {
        self.slowKey = slowKey
        self.fast2Key = fast2Key
        self.fast4Key = fast4Key
        self.fast8Key = fast8Key
    }

    /// The packaged J/K/L/; map every configuration without a change keeps.
    public static let macOSDefault = FreeModeSpeedBindings(
        slowKey: "J", fast2Key: "K", fast4Key: "L", fast8Key: "Semicolon"
    )

    public func physicalKey(for modifier: FreeModeSpeedModifier) -> String {
        switch modifier {
        case .slow: slowKey
        case .fast2: fast2Key
        case .fast4: fast4Key
        case .fast8: fast8Key
        }
    }

    /// The kernel policy's held-speed map. Validation guarantees four
    /// distinct keys, so no modifier is lost.
    public var speedKeys: [String: FreeModeSpeedModifier] {
        Dictionary(uniqueKeysWithValues: FreeModeSpeedModifier.allCases.map {
            (physicalKey(for: $0), $0)
        })
    }
}

/// The four held Free Mode scroll keys of one accepted configuration. A value
/// outside the packaged default exists only inside validated
/// `FreeModeKeyBindings`.
public struct FreeModeScrollBindings: Equatable, Sendable {
    /// Schema leaves of `freeMode` this projection owns, in direction order.
    static let configurationLeaves = [
        ("freeMode", "scrollUpKey"),
        ("freeMode", "scrollDownKey"),
        ("freeMode", "scrollLeftKey"),
        ("freeMode", "scrollRightKey"),
    ]

    public let upKey: String
    public let downKey: String
    public let leftKey: String
    public let rightKey: String

    fileprivate init(upKey: String, downKey: String, leftKey: String, rightKey: String) {
        self.upKey = upKey
        self.downKey = downKey
        self.leftKey = leftKey
        self.rightKey = rightKey
    }

    /// The packaged M/Comma/Period/Slash map every configuration without a
    /// change keeps. Scroll up shares M with Free Mode entry on purpose.
    public static let macOSDefault = FreeModeScrollBindings(
        upKey: "M", downKey: "Comma", leftKey: "Period", rightKey: "Slash"
    )

    public func physicalKey(for direction: FreeModeScrollDirection) -> String {
        switch direction {
        case .up: upKey
        case .down: downKey
        case .left: leftKey
        case .right: rightKey
        }
    }

    /// The kernel policy's held-scroll map. Validation guarantees four
    /// distinct keys, so no direction is lost.
    public var scrollDirectionKeys: [String: FreeModeScrollDirection] {
        Dictionary(uniqueKeysWithValues: FreeModeScrollDirection.allCases.map {
            (physicalKey(for: $0), $0)
        })
    }

    /// Menu text for the scroll keys. The default keeps its established
    /// "M/, vertical and ./ horizontal" wording; any other map names each
    /// up/down and left/right pair.
    public var guidanceLabel: String {
        let legend = KeyLegends.current
        let printedAsUS = ["M", "Comma", "Period", "Slash"].allSatisfy {
            legend.glyph(forKey: $0) == KeyLegend.unitedStatesGlyph(forKey: $0)
        }
        guard self != .macOSDefault || !printedAsUS else { return "M/, vertical and ./ horizontal" }
        return "\(verticalLabel) vertical and \(horizontalLabel) horizontal"
    }

    /// Display names of the up/down and left/right pairs, e.g. "U/N".
    public var verticalLabel: String {
        InOverlayActionBindings.displayName(forPhysicalKey: upKey) + "/"
            + InOverlayActionBindings.displayName(forPhysicalKey: downKey)
    }

    public var horizontalLabel: String {
        InOverlayActionBindings.displayName(forPhysicalKey: leftKey) + "/"
            + InOverlayActionBindings.displayName(forPhysicalKey: rightKey)
    }
}

/// The twelve held Free Mode movement, speed and scroll keys of one accepted
/// configuration, validated together. The kernel installs all three routing
/// maps from one value, so a half-adopted group cannot exist.
public struct FreeModeKeyBindings: Equatable, Sendable {
    public enum Role: Hashable, Sendable {
        case direction(FreeModeDirection)
        case speed(FreeModeSpeedModifier)
        case scroll(FreeModeScrollDirection)
        case button(FreeModeButton)

        /// Deterministic diagnostic order: up/down/left/right, then
        /// slow/fast2/fast4/fast8, then scroll up/down/left/right.
        public static let allCases: [Role] =
            FreeModeDirection.allCases.map(Role.direction)
            + FreeModeSpeedModifier.allCases.map(Role.speed)
            + FreeModeScrollDirection.allCases.map(Role.scroll)
            + FreeModeButton.allCases.map(Role.button)
    }

    public enum ValidationError: Error, Equatable, Sendable {
        /// The production adapter never emits this physical name.
        case unsupportedKey(Role, String)
        /// Escape, Pause, contrast or a Free/Grid handoff key keeps its role.
        case reservedKey(Role, String)
        /// A Free Mode button key, an in-overlay action or drag key, or a key
        /// of another held group would shadow this one.
        case conflictingKey(Role, String)
        /// Every role of one group sharing the key, in `Role.allCases` order.
        case duplicateKey(String, [Role])

        /// The legacy direction-only diagnostic, when a direction failed.
        var directionError: FreeModeDirectionBindings.ValidationError? {
            switch self {
            case .unsupportedKey(.direction(let direction), let key):
                return .unsupportedKey(direction, key)
            case .reservedKey(.direction(let direction), let key):
                return .reservedKey(direction, key)
            case .conflictingKey(.direction(let direction), let key):
                return .conflictingKey(direction, key)
            case .duplicateKey(let key, let roles):
                var directions: [FreeModeDirection] = []
                for role in roles {
                    guard case .direction(let direction) = role else { return nil }
                    directions.append(direction)
                }
                return .duplicateKey(key, directions)
            case .unsupportedKey(.speed, _), .reservedKey(.speed, _),
                 .conflictingKey(.speed, _),
                 .unsupportedKey(.scroll, _), .reservedKey(.scroll, _),
                 .conflictingKey(.scroll, _),
                 .unsupportedKey(.button, _), .reservedKey(.button, _),
                 .conflictingKey(.button, _):
                return nil
            }
        }
    }

    /// Schema leaves of `freeMode` this projection owns, in role order.
    public static let configurationLeaves =
        FreeModeDirectionBindings.configurationLeaves
        + FreeModeSpeedBindings.configurationLeaves
        + FreeModeScrollBindings.configurationLeaves
        + FreeModeButtonBindings.configurationLeaves

    public let directions: FreeModeDirectionBindings
    public let speeds: FreeModeSpeedBindings
    public let scroll: FreeModeScrollBindings
    public let buttons: FreeModeButtonBindings
    /// Cached kernel routing maps, derived once from the validated keys.
    public let directionKeys: [String: FreeModeDirection]
    public let speedKeys: [String: FreeModeSpeedModifier]
    public let scrollDirectionKeys: [String: FreeModeScrollDirection]
    /// All twelve keys, for action compatibility without re-validation.
    let boundKeys: Set<String>

    private init(
        directions: FreeModeDirectionBindings,
        speeds: FreeModeSpeedBindings,
        scroll: FreeModeScrollBindings,
        buttons: FreeModeButtonBindings
    ) {
        self.directions = directions
        self.speeds = speeds
        self.scroll = scroll
        self.buttons = buttons
        directionKeys = directions.directionKeys
        speedKeys = speeds.speedKeys
        scrollDirectionKeys = scroll.scrollDirectionKeys
        boundKeys = Set(directionKeys.keys).union(speedKeys.keys)
            .union(scrollDirectionKeys.keys)
    }

    /// The packaged W/S/A/D directions, J/K/L/; speeds and M/,/./slash scroll.
    public static let macOSDefault = FreeModeKeyBindings(
        directions: .macOSDefault, speeds: .macOSDefault, scroll: .macOSDefault, buttons: .macOSDefault
    )

    /// Validates the eight movement and speed keys together with the
    /// packaged scroll keys; a partly valid map is never returned.
    public static func validated(
        upKey: String,
        downKey: String,
        leftKey: String,
        rightKey: String,
        slowKey: String,
        fast2Key: String,
        fast4Key: String,
        fast8Key: String,
        inOverlayActions: InOverlayActionBindings
    ) -> Result<FreeModeKeyBindings, ValidationError> {
        validated(
            directions: FreeModeDirectionBindings(
                upKey: upKey, downKey: downKey, leftKey: leftKey, rightKey: rightKey
            ),
            speeds: FreeModeSpeedBindings(
                slowKey: slowKey, fast2Key: fast2Key, fast4Key: fast4Key, fast8Key: fast8Key
            ),
            scroll: .macOSDefault,
            actions: inOverlayActions
        )
    }

    /// Validates all twelve keys together; a partly valid map is never returned.
    public static func validated(
        upKey: String,
        downKey: String,
        leftKey: String,
        rightKey: String,
        slowKey: String,
        fast2Key: String,
        fast4Key: String,
        fast8Key: String,
        scrollUpKey: String,
        scrollDownKey: String,
        scrollLeftKey: String,
        scrollRightKey: String,
        inOverlayActions: InOverlayActionBindings
    ) -> Result<FreeModeKeyBindings, ValidationError> {
        validated(
            directions: FreeModeDirectionBindings(
                upKey: upKey, downKey: downKey, leftKey: leftKey, rightKey: rightKey
            ),
            speeds: FreeModeSpeedBindings(
                slowKey: slowKey, fast2Key: fast2Key, fast4Key: fast4Key, fast8Key: fast8Key
            ),
            scroll: FreeModeScrollBindings(
                upKey: scrollUpKey, downKey: scrollDownKey,
                leftKey: scrollLeftKey, rightKey: scrollRightKey
            ),
            actions: inOverlayActions
        )
    }

    /// Validates all seventeen held keys together against the actions and
    /// drag key they will be installed with; a partly valid map is never
    /// returned. Only the primary button may share confirmation or the
    /// direct primary single click.
    public static func validated(
        upKey: String,
        downKey: String,
        leftKey: String,
        rightKey: String,
        slowKey: String,
        fast2Key: String,
        fast4Key: String,
        fast8Key: String,
        scrollUpKey: String,
        scrollDownKey: String,
        scrollLeftKey: String,
        scrollRightKey: String,
        primaryButtonKey: String,
        secondaryButtonKey: String,
        middleButtonKey: String,
        backButtonKey: String,
        forwardButtonKey: String,
        inOverlayActions: InOverlayActionBindings
    ) -> Result<FreeModeKeyBindings, ValidationError> {
        validated(
            directions: FreeModeDirectionBindings(
                upKey: upKey, downKey: downKey, leftKey: leftKey, rightKey: rightKey
            ),
            speeds: FreeModeSpeedBindings(
                slowKey: slowKey, fast2Key: fast2Key, fast4Key: fast4Key, fast8Key: fast8Key
            ),
            scroll: FreeModeScrollBindings(
                upKey: scrollUpKey, downKey: scrollDownKey,
                leftKey: scrollLeftKey, rightKey: scrollRightKey
            ),
            buttonNames: [
                primaryButtonKey, secondaryButtonKey, middleButtonKey, backButtonKey, forwardButtonKey,
            ],
            actions: inOverlayActions
        )
    }

    /// Combines an already validated direction map with the packaged speed
    /// and scroll keys, revalidating all twelve. Actions are checked by the
    /// runtime that installs them.
    static func withDefaultSpeeds(_ directions: FreeModeDirectionBindings) -> FreeModeKeyBindings? {
        try? validated(
            directions: directions, speeds: .macOSDefault, scroll: .macOSDefault, actions: nil
        ).get()
    }

    public func physicalKey(for role: Role) -> String {
        switch role {
        case .direction(let direction): directions.physicalKey(for: direction)
        case .speed(let modifier): speeds.physicalKey(for: modifier)
        case .scroll(let direction): scroll.physicalKey(for: direction)
        case .button(let button): buttons.physicalKey(for: button)
        }
    }

    /// Re-checks these keys against the actions a composed runtime
    /// environment installs with them. Every other rule was validated once.
    func isCompatible(with inOverlayActions: InOverlayActionBindings) -> Bool {
        boundKeys.isDisjoint(with: inOverlayActions.boundKeys) && buttons.isActionCompatible(with: inOverlayActions)
    }

    /// Kernel Free Mode routing checks Escape, the drag key, Grid, buttons and
    /// speed before directions and scroll after them; each such key is taken.
    /// Grid selection letters are not: the packaged directions are W/A/S/D.
    /// Only scroll may share M, the Free Mode entry key: Grid consumes M to
    /// enter, and ordinary Free Mode routes it as scroll after that key-up.
    fileprivate static func validated(
        directions: FreeModeDirectionBindings,
        speeds: FreeModeSpeedBindings,
        scroll: FreeModeScrollBindings,
        buttonNames: [String] = ["Space", "R", "E", "Q", "F"],
        actions: InOverlayActionBindings?
    ) -> Result<FreeModeKeyBindings, ValidationError> {
        // Do not construct cached unique-key dictionaries until every raw key
        // has passed validation: duplicate input must refuse, never trap.
        func physicalKey(for role: Role) -> String {
            switch role {
            case .direction(let direction): directions.physicalKey(for: direction)
            case .speed(let modifier): speeds.physicalKey(for: modifier)
            case .scroll(let direction): scroll.physicalKey(for: direction)
            case .button(let button): buttonNames[FreeModeButton.allCases.firstIndex(of: button)!]
            }
        }
        let grid = GridInteractionConfiguration.macOSDefault
        let reservedRoles: Set<InOverlayActionBindings.ReservedRole> = [
            .cancel, .pause, .contrastToggle, .freeModeHandoff,
        ]
        let directionRoles = FreeModeDirection.allCases.map(Role.direction)
        let speedRoles = FreeModeSpeedModifier.allCases.map(Role.speed)
        let scrollRoles = FreeModeScrollDirection.allCases.map(Role.scroll)
        let buttonRoles = FreeModeButton.allCases.map(Role.button)
        for group in [directionRoles, speedRoles, scrollRoles, buttonRoles] {
            for role in group {
                let key = physicalKey(for: role)
                let sharing = group.filter { physicalKey(for: $0) == key }
                if sharing.count > 1 { return .failure(.duplicateKey(key, sharing)) }
            }
        }
        let directionKeys = Set(directionRoles.map { physicalKey(for: $0) })
        let speedKeys = Set(speedRoles.map { physicalKey(for: $0) })
        let scrollKeys = Set(scrollRoles.map { physicalKey(for: $0) })
        let buttonKeys = Set(buttonNames)
        for role in Role.allCases {
            let key = physicalKey(for: role)
            guard InOverlayActionBindings.supportedPhysicalKeys.contains(key) else {
                return .failure(.unsupportedKey(role, key))
            }
            let otherGroups: Set<String>
            let sharesEntryKey: Bool
            switch role {
            case .direction:
                otherGroups = speedKeys.union(scrollKeys).union(buttonKeys)
                sharesEntryKey = false
            case .speed:
                otherGroups = directionKeys.union(scrollKeys).union(buttonKeys)
                sharesEntryKey = false
            case .scroll:
                otherGroups = directionKeys.union(speedKeys).union(buttonKeys)
                sharesEntryKey = key == grid.freeModeKey
            case .button:
                otherGroups = directionKeys.union(speedKeys).union(scrollKeys)
                sharesEntryKey = false
            }
            // G is first reserved as a selection key, so name both handoffs.
            if !sharesEntryKey,
               key == grid.freeModeKey || key == grid.gridModeKey
                || InOverlayActionBindings.reservedKeys[key].map({ reservedRoles.contains($0) }) == true
            {
                return .failure(.reservedKey(role, key))
            }
            let actionConflict: Bool
            if let actions {
                if case .button(let button) = role {
                    actionConflict = !FreeModeButtonBindings.isActionCompatible(button: button, key: key, actions: actions)
                } else {
                    actionConflict = actions.boundKeys.contains(key)
                }
            } else { actionConflict = false }
            if actionConflict || otherGroups.contains(key) {
                return .failure(.conflictingKey(role, key))
            }
        }
        guard let buttons = FreeModeButtonBindings.uniqueKeys(primary: buttonNames[0], secondary: buttonNames[1], middle: buttonNames[2], back: buttonNames[3], forward: buttonNames[4]) else { preconditionFailure("validated button uniqueness") }
        return .success(FreeModeKeyBindings(directions: directions, speeds: speeds, scroll: scroll, buttons: buttons))
    }
}

public enum ConfigurationFreeModeDirectionProjectionError: Error, Equatable, Sendable {
    case malformed
    case invalid(FreeModeDirectionBindings.ValidationError)
    /// Joint validation reported a speed-side error. Errors are reported in
    /// a fixed order, so a direction may still be invalid as well.
    case invalidSpeeds(FreeModeKeyBindings.ValidationError)
}

public enum ConfigurationFreeModeKeyProjectionError: Error, Equatable, Sendable {
    case malformed
    case invalid(FreeModeKeyBindings.ValidationError)
}

public extension NormalizedConfiguration {
    /// Projects all twelve `freeMode` direction, speed and scroll leaves, decoded once,
    /// against this same configuration's in-overlay actions. Missing,
    /// mistyped or invalid keys fail as a whole; there is no default fallback.
    func freeModeKeyBindings() -> Result<
        FreeModeKeyBindings, ConfigurationFreeModeKeyProjectionError
    > {
        struct Root: Decodable {
            let freeMode: Keys
        }
        struct Keys: Decodable {
            let upKey: String
            let downKey: String
            let leftKey: String
            let rightKey: String
            let slowKey: String
            let fast2Key: String
            let fast4Key: String
            let fast8Key: String
            let scrollUpKey: String
            let scrollDownKey: String
            let scrollLeftKey: String
            let scrollRightKey: String
            let primaryButtonKey: String
            let secondaryButtonKey: String
            let middleButtonKey: String
            let backButtonKey: String
            let forwardButtonKey: String
        }
        let keys: Keys
        do {
            keys = try JSONDecoder().decode(Root.self, from: canonicalJSON()).freeMode
        } catch {
            return .failure(.malformed)
        }
        guard case .success(let actions) = inOverlayActionBindings() else {
            return .failure(.malformed)
        }
        return FreeModeKeyBindings.validated(
            directions: FreeModeDirectionBindings(upKey: keys.upKey, downKey: keys.downKey, leftKey: keys.leftKey, rightKey: keys.rightKey),
            speeds: FreeModeSpeedBindings(slowKey: keys.slowKey, fast2Key: keys.fast2Key, fast4Key: keys.fast4Key, fast8Key: keys.fast8Key),
            scroll: FreeModeScrollBindings(upKey: keys.scrollUpKey, downKey: keys.scrollDownKey, leftKey: keys.scrollLeftKey, rightKey: keys.scrollRightKey),
            buttonNames: [keys.primaryButtonKey, keys.secondaryButtonKey, keys.middleButtonKey, keys.backButtonKey, keys.forwardButtonKey],
            actions: actions
        ).mapError(ConfigurationFreeModeKeyProjectionError.invalid)
    }

    /// The direction view of `freeModeKeyBindings()`. Directions are valid
    /// only together with the configuration's own speed keys.
    func freeModeDirectionBindings() -> Result<
        FreeModeDirectionBindings, ConfigurationFreeModeDirectionProjectionError
    > {
        switch freeModeKeyBindings() {
        case .success(let bindings):
            return .success(bindings.directions)
        case .failure(.malformed):
            return .failure(.malformed)
        case .failure(.invalid(let error)):
            return .failure(error.directionError.map(
                ConfigurationFreeModeDirectionProjectionError.invalid
            ) ?? .invalidSpeeds(error))
        }
    }
}

public extension RuntimeFreeModeConfigurationSnapshot {
    /// Binds motion/scroll and the twelve held keys from one accepted
    /// configuration to one generation. A failed key projection leaves the
    /// snapshot without bindings, which runtime adoption refuses.
    init(
        configurationGeneration: UInt64,
        normalizedConfiguration: NormalizedConfiguration,
        configuration: RuntimeFreeModeMotionConfiguration?
    ) {
        self.init(
            configurationGeneration: configurationGeneration,
            configuration: configuration,
            keyBindings: try? normalizedConfiguration.freeModeKeyBindings().get()
        )
    }
}
