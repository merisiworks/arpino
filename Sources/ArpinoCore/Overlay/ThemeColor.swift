import Foundation

/// A color of the settings file: `#RRGGBB` or `#RRGGBBAA`, in sRGB. The parts go from 0 to 1.
public struct ThemeColor: Equatable, Sendable {
    public let red, green, blue, alpha: Double

    static let black = ThemeColor(red: 0, green: 0, blue: 0, alpha: 1)

    private init(red: Double, green: Double, blue: Double, alpha: Double) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    /// Nil if the text is no color.
    public init?(_ text: String) {
        let digits = text.dropFirst()
        guard text.first == "#", [6, 8].contains(digits.utf8.count), digits.allSatisfy(\.isHexDigit),
              let value = UInt64(digits, radix: 16) else { return nil }
        let number = digits.utf8.count == 8 ? value : value << 8 | 0xFF
        func part(_ shift: UInt64) -> Double { Double(number >> shift & 0xFF) / 255 }
        self.init(red: part(24), green: part(16), blue: part(8), alpha: part(0))
    }

    /// The same color without its transparency.
    public var opaque: ThemeColor { ThemeColor(red: red, green: green, blue: blue, alpha: 1) }

    /// The same color with this share of its opacity.
    public func faded(to share: Double) -> ThemeColor {
        ThemeColor(red: red, green: green, blue: blue, alpha: alpha * share)
    }

    /// What a person sees where this color lies on an opaque one.
    func on(_ below: ThemeColor) -> ThemeColor {
        func mixed(_ part: KeyPath<ThemeColor, Double>) -> Double {
            self[keyPath: part] * alpha + below[keyPath: part] * (1 - alpha)
        }
        return ThemeColor(red: mixed(\.red), green: mixed(\.green), blue: mixed(\.blue), alpha: 1)
    }

    /// The contrast of a text on its plate, as the Web Content Accessibility Guidelines define it. The plate lies on
    /// the opaque backdrop. Nil if one of the texts is no color.
    ///
    /// The opacity of the grid does not count. It makes a letter as transparent as its plate.
    static func contrast(of text: String, on plate: String, over backdrop: String) -> Double? {
        guard let text = ThemeColor(text), let plate = ThemeColor(plate), let backdrop = ThemeColor(backdrop)
        else { return nil }
        let background = plate.on(backdrop.opaque)
        let luminances = [text.on(background).luminance, background.luminance].sorted()
        return (luminances[1] + 0.05) / (luminances[0] + 0.05)
    }

    private var luminance: Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
