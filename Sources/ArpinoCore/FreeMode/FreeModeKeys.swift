/// The keys of Free Mode.
public typealias FreeModeKeys = KeyAssignments<FreeModeJob>

public enum FreeModeJob: KeyJob {
    /// Moves the pointer while the key is held.
    case move(Direction)
    /// Changes the speed while the key is held.
    case speed(FreeModeSpeedModifier)
    case scroll(Direction)
    /// Holds a mouse button down while the key is held.
    case button(PointerButton)

    public static let allCases = Direction.allCases.map(Self.move)
        + FreeModeSpeedModifier.allCases.map(Self.speed)
        + Direction.allCases.map(Self.scroll) + PointerButton.allCases.map(Self.button)

    public var settingsPlace: SettingsPlace {
        switch self {
        case .move(.up): "freeMode.keys.up"
        case .move(.down): "freeMode.keys.down"
        case .move(.left): "freeMode.keys.left"
        case .move(.right): "freeMode.keys.right"
        case .speed(.slow): "freeMode.keys.slow"
        case .speed(.fast2): "freeMode.keys.fast2x"
        case .speed(.fast4): "freeMode.keys.fast4x"
        case .speed(.fast8): "freeMode.keys.fast8x"
        case .scroll(.up): "freeMode.keys.scrollUp"
        case .scroll(.down): "freeMode.keys.scrollDown"
        case .scroll(.left): "freeMode.keys.scrollLeft"
        case .scroll(.right): "freeMode.keys.scrollRight"
        case .button(.primary): "freeMode.keys.leftButton"
        case .button(.secondary): "freeMode.keys.rightButton"
        case .button(.middle): "freeMode.keys.middleButton"
        case .button(.back): "freeMode.keys.backButton"
        case .button(.forward): "freeMode.keys.forwardButton"
        }
    }
}
