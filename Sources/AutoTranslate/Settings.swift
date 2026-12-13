import Foundation
import Security

enum EngineMode: String, CaseIterable, Identifiable {
    case hybrid, cloud, local
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hybrid: return "Гибрид"
        case .cloud: return "Только облако"
        case .local: return "Только офлайн"
        }
    }
}

enum CloudProvider: String, CaseIterable, Identifiable {
    case anthropic, openai
    var id: String { rawValue }
    var title: String { self == .anthropic ? "Claude (Anthropic)" : "OpenAI" }
    var defaultModel: String { self == .anthropic ? "claude-haiku-4-5" : "gpt-4o-mini" }
}

struct Language: Hashable {
    let code: String
    let name: String   // для промпта: «на английский язык»
}

enum Languages {
    static let all: [Language] = [
        Language(code: "en", name: "английский"),
        Language(code: "de", name: "немецкий"),
        Language(code: "fr", name: "французский"),
        Language(code: "es", name: "испанский"),
        Language(code: "it", name: "итальянский"),
        Language(code: "tr", name: "турецкий"),
        Language(code: "uz", name: "узбекский"),
        Language(code: "zh", name: "китайский"),
        Language(code: "ar", name: "арабский"),
        Language(code: "ko", name: "корейский"),
        Language(code: "ja", name: "японский"),
    ]
    static func name(_ code: String) -> String { all.first { $0.code == code }?.name ?? code }
}

/// Все настройки приложения. Ключи API хранятся в Связке ключей, остальное — в UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var correctionEnabled: Bool { didSet { d.set(correctionEnabled, forKey: "correctionEnabled") } }
    @Published var translateMode: Bool { didSet { d.set(translateMode, forKey: "translateMode") } }
    @Published var snippetsEnabled: Bool { didSet { d.set(snippetsEnabled, forKey: "snippetsEnabled") } }
    /// Исправлять/переводить и в однострочных полях (поиск, формы). По умолчанию — нет.
    @Published var singleLineFields: Bool { didSet { d.set(singleLineFields, forKey: "singleLineFields") } }
    @Published var pauseDelay: Double { didSet { d.set(pauseDelay, forKey: "pauseDelay") } }
    @Published var targetLanguage: String { didSet { d.set(targetLanguage, forKey: "targetLanguage") } }
    @Published var engineMode: EngineMode { didSet { d.set(engineMode.rawValue, forKey: "engineMode") } }
    @Published var provider: CloudProvider { didSet { d.set(provider.rawValue, forKey: "provider") } }
    @Published var anthropicModel: String { didSet { d.set(anthropicModel, forKey: "anthropicModel") } }
    @Published var openaiModel: String { didSet { d.set(openaiModel, forKey: "openaiModel") } }
    @Published var ollamaModel: String { didSet { d.set(ollamaModel, forKey: "ollamaModel") } }
    @Published var excludedApps: [String] { didSet { d.set(excludedApps, forKey: "excludedApps") } }

    let sourceLanguage = "ru"
    private var keyCache: [CloudProvider: String] = [:]

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: [
            "correctionEnabled": true,
            "translateMode": false,
            "snippetsEnabled": true,
            "singleLineFields": false,
            "pauseDelay": 0.8,
            "targetLanguage": "en",
            "engineMode": EngineMode.hybrid.rawValue,
            "provider": CloudProvider.anthropic.rawValue,
            "anthropicModel": CloudProvider.anthropic.defaultModel,
            "openaiModel": CloudProvider.openai.defaultModel,
            "ollamaModel": "qwen2.5:7b",
            "excludedApps": [
                "com.apple.Terminal", "com.googlecode.iterm2", "com.apple.dt.Xcode",
                "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", // Cursor
                "com.1password.1password", "com.apple.keychainaccess",
            ],
        ])
        correctionEnabled = d.bool(forKey: "correctionEnabled")
        translateMode = d.bool(forKey: "translateMode")
        snippetsEnabled = d.bool(forKey: "snippetsEnabled")
        singleLineFields = d.bool(forKey: "singleLineFields")
        pauseDelay = d.double(forKey: "pauseDelay")
        targetLanguage = d.string(forKey: "targetLanguage") ?? "en"
        engineMode = EngineMode(rawValue: d.string(forKey: "engineMode") ?? "") ?? .hybrid
        provider = CloudProvider(rawValue: d.string(forKey: "provider") ?? "") ?? .anthropic
        anthropicModel = d.string(forKey: "anthropicModel") ?? CloudProvider.anthropic.defaultModel
        openaiModel = d.string(forKey: "openaiModel") ?? CloudProvider.openai.defaultModel
        ollamaModel = d.string(forKey: "ollamaModel") ?? "qwen2.5:7b"
        excludedApps = d.stringArray(forKey: "excludedApps") ?? []
    }

    func model(for p: CloudProvider) -> String {
        let m = (p == .anthropic ? anthropicModel : openaiModel).trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? p.defaultModel : m
    }

    func apiKey(for p: CloudProvider) -> String {
        if let k = keyCache[p] { return k }
        let k = Keychain.get(p.rawValue) ?? ""
        keyCache[p] = k
        return k
    }

    func setAPIKey(_ key: String, for p: CloudProvider) {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(k, account: p.rawValue)
        keyCache[p] = k
        objectWillChange.send()
    }
}

enum Keychain {
    static let service = "com.bahtier.autotranslate"

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func get(_ account: String) -> String? {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, account: String) {
        SecItemDelete(base(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base(account)
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
