import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var isChinese: Bool {
        switch self {
        case .zhHans:
            return true
        case .en:
            return false
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return preferred.hasPrefix("zh")
        }
    }

    func displayTitle(in current: AppLanguage) -> String {
        switch self {
        case .system:
            return current.isChinese ? "跟随系统" : "System Default"
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }

    static let userDefaultsKey = "dsw.appLanguage"

    static func loadSaved() -> AppLanguage {
        if let raw = UserDefaults.standard.string(forKey: userDefaultsKey),
           let lang = AppLanguage(rawValue: raw) {
            return lang
        }
        return .system
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.userDefaultsKey)
    }
}

extension AppLanguage {
    func t(_ zh: String, _ en: String) -> String {
        isChinese ? zh : en
    }
}
