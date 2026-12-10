import Foundation

enum AppLanguage: String, CaseIterable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"
}

enum L10n {
    static let languageDefaultsKey = "np_app_language"

    static var current: AppLanguage {
        get {
            guard let raw = UserDefaults.standard.string(forKey: languageDefaultsKey),
                  let lang = AppLanguage(rawValue: raw) else {
                return .system
            }
            return lang
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: languageDefaultsKey)
        }
    }

    static var resolvedIsChinese: Bool {
        switch current {
        case .zhHans:
            return true
        case .en:
            return false
        case .system:
            let preferred = (Locale.preferredLanguages.first ?? "").lowercased()
            return preferred.hasPrefix("zh")
        }
    }

    static func tr(_ zh: String, _ en: String) -> String {
        resolvedIsChinese ? zh : en
    }
}
