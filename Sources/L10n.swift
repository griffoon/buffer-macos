import Foundation

enum AppLanguage: String, CaseIterable {
    case english = "en"
    case russian = "ru"

    var displayName: String {
        switch self {
        case .english: "English"
        case .russian: "Русский"
        }
    }

    static var current: Self {
        get { UserDefaults.standard.string(forKey: "bufferLanguage").flatMap(Self.init(rawValue:)) ?? .english }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "bufferLanguage") }
    }

    var locale: Locale { Locale(identifier: rawValue) }
}

enum L10n {
    private static let bundles: [AppLanguage: Bundle] = AppLanguage.allCases.reduce(into: [:]) { result, language in
        if let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"),
           let bundle = Bundle(url: url) {
            result[language] = bundle
        }
    }

    static func text(_ key: String) -> String {
        bundles[AppLanguage.current]?.localizedString(forKey: key, value: key, table: nil) ?? key
    }

    static func format(_ key: String, _ value: String) -> String {
        String(format: text(key), locale: AppLanguage.current.locale, value)
    }
}
