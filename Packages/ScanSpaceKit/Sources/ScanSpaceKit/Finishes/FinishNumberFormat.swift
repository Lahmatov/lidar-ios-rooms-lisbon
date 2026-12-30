import Foundation

/// Reads the numbers users type into the finish editor.
public enum FinishNumberParser {
    /// A non-negative number from `text`, or `nil` when it is not one.
    ///
    /// Works the same in every locale, so "2,5" and "2.5" both give 2.5 whatever the
    /// phone's region is:
    /// - spaces (also non-breaking ones) and apostrophes are ignored;
    /// - a single comma or dot is the decimal separator;
    /// - when both occur, the last one is the decimal separator and the other one
    ///   groups digits ("1.234,5" and "1,234.5" both give 1234.5);
    /// - a separator that occurs more than once groups digits ("1.234.567").
    ///
    /// Signs, exponents, hexadecimal and words such as "nan" are rejected.
    public static func parse(_ text: String) -> Double? {
        var cleaned = ""
        for character in text where !character.isWhitespace && character != "'" && character != "\u{2019}" {
            cleaned.append(character)
        }
        guard !cleaned.isEmpty else { return nil }
        let commaCount = cleaned.filter { $0 == "," }.count
        let dotCount = cleaned.filter { $0 == "." }.count
        var normalized = cleaned
        if commaCount > 0, dotCount > 0 {
            guard let lastComma = cleaned.lastIndex(of: ","), let lastDot = cleaned.lastIndex(of: ".") else { return nil }
            if lastComma > lastDot {
                guard commaCount == 1 else { return nil }
                normalized = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                guard dotCount == 1 else { return nil }
                normalized = cleaned.replacingOccurrences(of: ",", with: "")
            }
        } else if commaCount == 1 {
            normalized = cleaned.replacingOccurrences(of: ",", with: ".")
        } else if commaCount > 1 {
            normalized = cleaned.replacingOccurrences(of: ",", with: "")
        } else if dotCount > 1 {
            normalized = cleaned.replacingOccurrences(of: ".", with: "")
        }
        var hasDigit = false
        for character in normalized {
            if character.isASCII && character.isNumber {
                hasDigit = true
            } else if character != "." {
                return nil
            }
        }
        guard hasDigit, let value = Double(normalized), value.isFinite else { return nil }
        return value
    }
}

/// Formats the numbers of the finish editor and the estimate. Values are stored in
/// metric units; lengths the user edits go through `LengthUnit`, like everywhere else.
public enum FinishNumberFormat {
    /// Shown for a value that is missing or not finite.
    public static let placeholder = "–"

    /// `value` with up to `maxFractionDigits` fraction digits, the locale's decimal
    /// separator and no grouping (so the text can be parsed back).
    public static func string(_ value: Double, maxFractionDigits: Int = 2, locale: Locale = .current) -> String {
        guard value.isFinite else { return placeholder }
        let digits = Swift.max(0, maxFractionDigits)
        return value.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(locale))
    }

    /// e.g. "3.2 L", "12.45 m²", "8.6 m", "1.5 kg".
    public static func quantity(_ value: Double, unit: QuantityUnit, locale: Locale = .current) -> String {
        guard value.isFinite else { return placeholder }
        let digits: Int
        switch unit {
        case .litre, .kilogram: digits = 1
        case .squareMeter, .meter: digits = 2
        }
        return "\(string(value, maxFractionDigits: digits, locale: locale)) \(unit.symbol)"
    }

    /// A fraction as a percentage, e.g. 0.1 as "10 %".
    public static func percent(_ fraction: Double, locale: Locale = .current) -> String {
        guard fraction.isFinite else { return placeholder }
        return "\(string(fraction * 100, maxFractionDigits: 1, locale: locale)) %"
    }

    public static func money(_ price: FurniturePrice, locale: Locale = .current) -> String {
        price.amount.formatted(.currency(code: price.currencyCode).locale(locale))
    }

    public static func money(_ total: MoneyTotal, locale: Locale = .current) -> String {
        total.amount.formatted(.currency(code: total.currencyCode).locale(locale))
    }
}
