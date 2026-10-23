import Foundation
import SoraFoundation

extension Locale {
    var rLanguages: [String]? {
        [identifier]
    }
}

extension Localizable {
    var selectedLocale: Locale { localizationManager?.selectedLocale ?? Locale.current }
}

extension Bundle {
    /// The string table for `locale`, chosen the way R.swift chooses one: the exact
    /// localization ("pt-PT", "zh-Hans"), then the language ("en" for "en_US"), then the
    /// development language. A locale the app has no table for therefore reads English, not
    /// whatever language the device happens to use.
    static func localizationBundle(for locale: Locale, in bundle: Bundle = .main) -> Bundle {
        var candidates = [locale.identifier, locale.identifier.replacingOccurrences(of: "_", with: "-")]
        if let language = locale.languageCode {
            if let script = locale.scriptCode {
                candidates.append("\(language)-\(script)")
            }
            if let region = locale.regionCode {
                candidates.append("\(language)-\(region)")
            }
            candidates.append(language)
        }
        candidates.append(bundle.developmentLocalization ?? "en")

        let available = Set(bundle.localizations)
        for name in candidates where available.contains(name) {
            if let path = bundle.path(forResource: name, ofType: "lproj"),
               let localized = Bundle(path: path) {
                return localized
            }
        }
        return bundle
    }
}
