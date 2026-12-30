import ArpinoCore
import Foundation

/// How the Settings window shows a number of the settings file, and what a typed text means.
struct NumberStyle: Sendable {
    /// What the number counts.
    let unit: String
    /// The arrows and the slider stop at multiples of this.
    let step: Double
    /// The ends of the slider. Nil for a number with arrows. The field takes everything that the file accepts.
    let slider: ClosedRange<Double>?
    /// The window shows 0.5 as 50 if this is 100.
    let factor: Double

    init(_ unit: String, step: Double, slider: ClosedRange<Double>? = nil, factor: Double = 1) {
        self.unit = unit
        self.step = step
        self.slider = slider
        self.factor = factor
    }

    // MARK: Text

    /// All digits, because 0.001 can mean something else than 0.
    func text(_ value: JSONValue?, locale: Locale = .current) -> String {
        guard case .number(let number)? = value else { return "" }
        return (number * Decimal(factor))
            .formatted(.number.grouping(.never).precision(.fractionLength(0...)).locale(locale))
    }

    /// The value for the file. Nil if the text is no number as people write it in this language.
    func value(of text: String, locale: Locale = .current) -> JSONValue? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let parts = text.components(separatedBy: locale.decimalSeparator ?? "."), digits = parts.joined()
        // Foundation would read "1abc" as 1, "." as 0, and a German "1.5" as 15.
        guard parts.count <= 2, !digits.isEmpty,
              digits.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains),
              let number = try? Decimal(text, format: .number.locale(locale)) else { return nil }
        return .number(number / Decimal(factor))
    }

    // MARK: Arrows and slider

    /// The number as the window shows it.
    func shown(_ value: JSONValue?) -> Double {
        guard case .number(let number)? = value else { return 0 }
        return (number as NSDecimalNumber).doubleValue * factor
    }

    /// The value for the file at the multiple of the step that is nearest to a place of the slider.
    func value(near shown: Double) -> JSONValue { value(steps: (shown / step).rounded()) }

    /// The next multiple of the step in one direction.
    func value(after value: JSONValue?, up: Bool) -> JSONValue {
        let steps = shown(value) / step
        return self.value(steps: up ? steps.rounded(.down) + 1 : steps.rounded(.up) - 1)
    }

    private func value(steps: Double) -> JSONValue {
        // The file gets 0.6 and not 0.6000000000000001.
        JSONValue((steps * step / factor * 10_000).rounded() / 10_000)
    }
}
