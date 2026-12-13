import Foundation
import NaturalLanguage

public enum LanguageManager {
    private static let table: [(name: String, code: String, short: String?)] = [
        ("Arabic (Egypt)", "ar_EG", nil), ("Arabic (Saudi Arabia)", "ar_SA", nil),
        ("Bulgarian (Bulgaria)", "bg_BG", nil), ("Bengali (Bangladesh)", "bn_BD", nil),
        ("Bengali (India)", "bn_IN", nil), ("Catalan (Spain)", "ca_ES", nil),
        ("Czech (Czechia)", "cs_CZ", nil), ("Danish (Denmark)", "da_DK", nil),
        ("German (Germany)", "de_DE", "de"), ("Greek (Greece)", "el_GR", nil),
        ("Spanish (Mexico)", "es_MX", "es"), ("Estonian (Estonia)", "et_EE", nil),
        ("Persian (Farsi)", "fa_IR", nil), ("Finnish (Finland)", "fi_FI", nil),
        ("Filipino (Tagalog)", "fil_PH", nil), ("French (Canada)", "fr_CA", nil),
        ("French (France)", "fr_FR", "fr"), ("Gujarati (India)", "gu_IN", nil),
        ("Hebrew (Israel)", "he_IL", nil), ("Hindi (India)", "hi_IN", nil),
        ("Croatian (Croatia)", "hr_HR", nil), ("Hungarian (Hungary)", "hu_HU", nil),
        ("Indonesian (Indonesia)", "id_ID", nil), ("Icelandic (Iceland)", "is_IS", nil),
        ("Italian (Italy)", "it_IT", nil), ("Japanese (Japan)", "ja_JP", "ja"),
        ("Kannada (India)", "kn_IN", nil), ("Korean (South Korea)", "ko_KR", "ko"),
        ("Lithuanian (Lithuania)", "lt_LT", nil), ("Latvian (Latvia)", "lv_LV", nil),
        ("Malayalam (India)", "ml_IN", nil), ("Marathi (India)", "mr_IN", nil),
        ("Dutch (Netherlands)", "nl_NL", nil), ("Norwegian (Norway)", "no_NO", nil),
        ("Punjabi (India)", "pa_IN", nil), ("Polish (Poland)", "pl_PL", nil),
        ("Portuguese (Brazil)", "pt_BR", nil), ("Portuguese (Portugal)", "pt_PT", nil),
        ("Romanian (Romania)", "ro_RO", nil), ("Russian (Russia)", "ru_RU", "ru"),
        ("Slovak (Slovakia)", "sk_SK", nil), ("Slovenian (Slovenia)", "sl_SI", nil),
        ("Serbian (Serbia)", "sr_RS", nil), ("Swedish (Sweden)", "sv_SE", nil),
        ("Swahili (Kenya)", "sw_KE", nil), ("Swahili (Tanzania)", "sw_TZ", nil),
        ("Tamil (India)", "ta_IN", nil), ("Telugu (India)", "te_IN", nil),
        ("Thai (Thailand)", "th_TH", nil), ("Turkish (Turkey)", "tr_TR", nil),
        ("Ukrainian (Ukraine)", "uk_UA", nil), ("Urdu (Pakistan)", "ur_PK", nil),
        ("Vietnamese (Vietnam)", "vi_VN", nil), ("Chinese (Simplified)", "zh_CN", "zh"),
        ("Chinese (Traditional)", "zh_TW", "zh-tw"), ("Zulu (South Africa)", "zu_ZA", nil),
        ("English", "en", "en")
    ]

    public static let supportedLanguages: [String] = table.map(\.name).sorted()
    private static let nameToCode: [String: String] = Dictionary(uniqueKeysWithValues: table.map { ($0.name, $0.code) })
    private static let codeToName: [String: String] = Dictionary(uniqueKeysWithValues: table.map { ($0.code, $0.name) })
    private static let shortMapping: [String: String] = Dictionary(uniqueKeysWithValues: table.compactMap { t in t.short.map { (t.name, $0) } })
    private static let enLocale = Locale(identifier: "en")

    public static func getCode(for name: String) -> String { nameToCode[name] ?? name.lowercased() }

    public static func getShortCode(for name: String) -> String {
        if let s = shortMapping[name] { return s }
        if let code = nameToCode[name] { return code.lowercased().replacingOccurrences(of: "_", with: "-") }
        return String(name.prefix(2)).lowercased()
    }

    public static func getName(for code: String) -> String? {
        if let exact = codeToName[code] { return exact }
        if code == "zh-Hant" || code == "zh_TW" { return "Chinese (Traditional)" }
        if code.hasPrefix("zh") { return "Chinese (Simplified)" }
        if code.hasPrefix("en") { return "English" }
        return enLocale.localizedString(forLanguageCode: code)?.capitalized
    }

    public static func autoSwitchTarget(detected: String, currentTarget: String) -> String {
        guard detected == currentTarget else { return currentTarget }
        return detected == "English" ? "Chinese (Simplified)" : "English"
    }

    public static func detectLanguage(for text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let r = NLLanguageRecognizer(); r.processString(text)
        return r.dominantLanguage.flatMap { getName(for: $0.rawValue) }
    }

    public static func detectLanguageCode(for text: String) -> String {
        let r = NLLanguageRecognizer(); r.processString(text)
        guard let code = r.dominantLanguage?.rawValue else { return "en" }
        if code == "zh-Hant" { return "zh_TW" }
        if code.hasPrefix("zh") { return "zh_CN" }
        return code
    }
}
