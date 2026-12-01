import Foundation

enum PolkamarktDisplayFormatting {
    static func decimal(_ raw: String) -> Decimal? {
        guard raw.range(
            of: #"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$"#,
            options: .regularExpression
        ) != nil else { return nil }
        return Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func probability(_ raw: String?) -> String? {
        guard let raw, let value = decimal(raw), value >= 0, value <= 1 else { return nil }
        return "\(value * 100)%"
    }
}
