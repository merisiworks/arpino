/// What the kernel says one /dev/input/event node can do.
public struct LinuxDeviceDescription: Equatable, Sendable {
    public var name: String
    public var physicalPath: String
    public var keys: Set<UInt16>
    public var relativeAxes: Set<UInt16>
    public var absoluteAxes: Set<UInt16>

    public init(
        name: String, physicalPath: String = "", keys: Set<UInt16> = [],
        relativeAxes: Set<UInt16> = [], absoluteAxes: Set<UInt16> = []
    ) {
        self.name = name
        self.physicalPath = physicalPath
        self.keys = keys
        self.relativeAxes = relativeAxes
        self.absoluteAxes = absoluteAxes
    }

    /// The codes in a sysfs capability file: hexadecimal words of 64 bits, the
    /// highest first.
    public static func codes(sysfs text: String) -> Set<UInt16> {
        var codes: Set<UInt16> = []
        for (index, word) in text.split(whereSeparator: \.isWhitespace).reversed().enumerated() {
            guard let bits = UInt64(word, radix: 16) else { continue }
            for bit in 0..<64 where bits & (1 << UInt64(bit)) != 0 { codes.insert(UInt16(index * 64 + bit)) }
        }
        return codes
    }
}

public enum LinuxDeviceRole: Equatable, Sendable {
    /// Read while idle, taken exclusively while a session is active.
    case keyboard
    /// Watched only while a tap may be in progress: whatever is pressed or
    /// turned on it then, also a key, means that the tap was not one by itself.
    /// Never taken exclusively.
    case pointer
    /// Something else with keys (volume buttons, a game controller). Watched
    /// in the same way, but it may be out of reach.
    case other
    /// Nothing can be pressed on it, or it is Arpino's own.
    case ignored

    /// Without this one Arpino cannot know what the person does.
    public var isEssential: Bool { self == .keyboard || self == .pointer }
}

public enum LinuxDeviceClassifier {
    /// The physical path of every virtual device Arpino makes starts with this.
    public static let ownPathPrefix = "works.merisi.arpino"

    private static let lettersAndSpace: Set<UInt16> =
        Set(16...25).union(30...38).union(44...50).union([57])
    private static let relativeX: UInt16 = 0, relativeY: UInt16 = 1
    private static let horizontalWheel: UInt16 = 6, verticalWheel: UInt16 = 8
    // ABS_X, ABS_Y and the multitouch position axes.
    private static let positionAxes: Set<UInt16> = [0, 1, 0x35, 0x36]

    public static func role(of device: LinuxDeviceDescription) -> LinuxDeviceRole {
        // Arpino must never read what it sends.
        guard !device.physicalPath.hasPrefix(ownPathPrefix) else { return .ignored }
        let movesPointer = !device.relativeAxes.isDisjoint(with: [relativeX, relativeY])
            || !device.absoluteAxes.isDisjoint(with: positionAxes)
        // A keyboard has all the letters and cannot move a pointer. A mouse
        // with macro keys, or a keyboard with a built-in touchpad on the same
        // node, moves one, and taking it would freeze the pointer.
        //
        // Mouse-button codes alone do not disqualify a node: the keyboard that
        // remote desktop hosts create declares every code there is. If such a
        // button is ever really pressed, `LinuxKeyCustody` gives the node up.
        if !movesPointer, lettersAndSpace.isSubset(of: device.keys) { return .keyboard }
        if device.keys.contains(LinuxKeyTable.leftMouseButton)
            || !device.relativeAxes.isDisjoint(with: [horizontalWheel, verticalWheel]) {
            return .pointer
        }
        return device.keys.isEmpty ? .ignored : .other
    }
}
