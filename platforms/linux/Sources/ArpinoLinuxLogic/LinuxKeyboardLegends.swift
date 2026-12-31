import MerisiCore

/// KWin can keep several groups in one keymap. Like the Mac, follow the
/// Latin layout the user switches to when the active script is different.
/// Remember only a group number. Read its symbols again on a new map.
public struct LinuxKeyboardLegends {
    private var lastLatin: UInt32?

    public init() {}

    public mutating func legend(
        group: UInt32, count: UInt32,
        install: ([String: String], [String: String]) -> Void = { _, _ in },
        symbol: (UInt32, UInt16, Bool) -> UInt32
    ) -> KeyLegend {
        // Bound the fallback scan to XKB's layout limit, including v2.
        guard group < count, count <= 32 else { install([:], [:]); return .unitedStates }
        func latin(_ index: UInt32) -> KeyLegend? {
            var plain = [String: String](), shifted = [String: String]()
            for code in UInt16(1)...88 {
                guard let name = LinuxKeyTable.name(code), KeyLegend.printableKeys.contains(name) else { continue }
                func glyph(_ shift: Bool) -> String? {
                    let value = symbol(index, code, shift)
                    guard value != 0, let character = Unicode.Scalar(value) else { return nil }
                    return String(character)
                }
                plain[name] = glyph(false)
                shifted[name] = glyph(true)
            }
            // Check the unmodified alphabet before Core fills missing keys
            // with US labels. Number rows are shared across many scripts.
            let letters = plain.values.compactMap(\.first).filter(\.isLetter)
            guard letters.filter(\.isASCII).count * 2 > letters.count else { return nil }
            install(plain, shifted)
            return KeyLegend.make(characters: plain, shiftedCharacters: shifted)
        }
        if let current = latin(group) {
            lastLatin = group
            return current
        }
        if let lastLatin, lastLatin != group, lastLatin < count, let previous = latin(lastLatin) {
            return previous
        }
        for index in 0..<count where index != group && index != lastLatin {
            if let first = latin(index) {
                lastLatin = index
                return first
            }
        }
        lastLatin = nil
        install([:], [:])
        return .unitedStates
    }
}
