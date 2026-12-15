import Foundation

enum AppLanguage: String, CaseIterable, Codable {
    case system
    case english = "en"
    case french = "fr"
    case simplifiedChinese = "zh-Hans"

    var title: String {
        switch self {
        case .system: String(localized: "Follow macOS")
        case .english: "English"
        case .french: "Français"
        case .simplifiedChinese: "简体中文"
        }
    }

    // Only the menu bar app owns the override. Never copy the global language
    // list into its preferences: removing the override should follow macOS again.
    private static let key = "AppleLanguages"

    static func selection(in defaults: UserDefaults, domain: String) -> Self {
        guard let languages = defaults.persistentDomain(forName: domain)?[key] as? [String],
              let first = languages.first else { return .system }
        let language = Locale.Language(identifier: first)
        switch language.languageCode?.identifier {
        case "en": return .english
        case "fr": return .french
        case "zh" where language.script?.identifier == "Hans": return .simplifiedChinese
        default: return .system
        }
    }

    func save(in defaults: UserDefaults) {
        if self == .system {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set([rawValue], forKey: Self.key)
        }
    }
}
