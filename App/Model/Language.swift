import Foundation
import ObjectiveC

/// The languages TapPony ships, for the in-app picker in Settings (same approach as PGPony).
/// `nativeName` is never localized: "Deutsch" reads "Deutsch" whatever the app's language is.
enum SupportedLanguage: String, CaseIterable, Identifiable {
    case en = "en"
    case de = "de"
    case es = "es"
    case fr = "fr"
    case ptBR = "pt-BR"
    case ru = "ru"
    case zhHans = "zh-Hans"

    var id: String { rawValue }

    var nativeName: String {
        switch self {
        case .en: return "English"
        case .de: return "Deutsch"
        case .es: return "Español"
        case .fr: return "Français"
        case .ptBR: return "Português (Brasil)"
        case .ru: return "Русский"
        case .zhHans: return "简体中文"
        }
    }

    /// First launch: the phone's preferred languages, snapped to what TapPony has.
    /// "pt-PT" goes to Brazilian Portuguese, "es-MX" to Spanish, "en-GB" to English.
    /// Traditional Chinese ("zh-Hant", "zh-TW", "zh-HK", "zh-MO") stays English rather
    /// than getting Simplified text.
    static func detect() -> SupportedLanguage {
        for preferred in Locale.preferredLanguages {
            if let exact = SupportedLanguage(rawValue: preferred) { return exact }
            let parts = preferred.split(separator: "-").map { $0.lowercased() }
            guard let lang = parts.first else { continue }
            switch lang {
            case "en": return .en
            case "de": return .de
            case "es": return .es
            case "fr": return .fr
            case "pt": return .ptBR
            case "ru": return .ru
            case "zh":
                let rest = parts.dropFirst()
                if rest.contains("hans") { return .zhHans }
                if rest.contains("hant") || rest.contains(where: { ["tw", "hk", "mo"].contains($0) }) { continue }
                return .zhHans
            default: continue
            }
        }
        return .en
    }
}

// MARK: - Imperative lookups follow the in-app language
//
// SwiftUI Text re-localizes on a switch through the root view's \.locale and .id().
// String(localized:) reads Bundle.main, whose language Foundation fixes at launch, so
// Bundle.main is pointed at the chosen language's .lproj here. Same code as PGPony.

private var kLanguageBundleKey: UInt8 = 0
private var kLanguageCodeKey: UInt8 = 0

private final class AppLanguageBundle: Bundle {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let bundle = objc_getAssociatedObject(self, &kLanguageBundleKey) as? Bundle {
            return bundle.localizedString(forKey: key, value: value, table: tableName)
        }
        // English is the catalog's source language and may have no .lproj, so the key is the text.
        if let code = objc_getAssociatedObject(self, &kLanguageCodeKey) as? String, code.hasPrefix("en") {
            if let value, !value.isEmpty { return value }
            return key
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }

    override var preferredLocalizations: [String] {
        if let code = objc_getAssociatedObject(self, &kLanguageCodeKey) as? String, !code.isEmpty {
            return code.hasPrefix("en") ? ["en"] : [code, "en"]
        }
        return super.preferredLocalizations
    }
}

extension Bundle {
    /// Points Bundle.main's string lookups at `code`. Safe to call at launch and on every change.
    static func setAppLanguage(_ code: String) {
        if !(Bundle.main is AppLanguageBundle) {
            object_setClass(Bundle.main, AppLanguageBundle.self)
        }
        objc_setAssociatedObject(Bundle.main, &kLanguageBundleKey, languageBundle(for: code), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        objc_setAssociatedObject(Bundle.main, &kLanguageCodeKey, code, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func languageBundle(for code: String) -> Bundle? {
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"), let b = Bundle(path: path) { return b }
        let langOnly = String(code.prefix(2))
        if langOnly != code, let path = Bundle.main.path(forResource: langOnly, ofType: "lproj"), let b = Bundle(path: path) { return b }
        return nil
    }
}
