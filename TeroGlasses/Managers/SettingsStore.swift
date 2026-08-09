import Foundation

/// Lightweight persisted app settings — UserDefaults-backed, no framework needed yet at this scale.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard
    private let preferGlassesMicKey = "preferGlassesMic"
    private let ollamaBaseURLKey = "ollamaBaseURL"
    private let ollamaModelKey = "ollamaModel"
    private let llmProviderKey = "llmProvider"

    /// true (default): the glasses' Bluetooth mic stays active the whole time we're listening for
    /// "Hey Tero" — fully hands-free, but that continuous Bluetooth audio streaming drains the
    /// glasses' (small) battery fast. false: use the phone's own mic for the whole voice
    /// interaction instead — the glasses' mic/battery is never touched, at the cost of needing to
    /// be near the phone to be heard.
    @Published var preferGlassesMic: Bool {
        didSet { defaults.set(preferGlassesMic, forKey: preferGlassesMicKey) }
    }

    /// e.g. "http://100.x.x.x:11434" — the self-hosted Ollama server, typically reached over the
    /// WireGuard VPN. Left empty by default so the app never silently talks to a hardcoded host.
    @Published var ollamaBaseURL: String {
        didSet { defaults.set(ollamaBaseURL, forKey: ollamaBaseURLKey) }
    }

    @Published var ollamaModel: String {
        didSet { defaults.set(ollamaModel, forKey: ollamaModelKey) }
    }

    @Published var llmProvider: LLMProvider {
        didSet { defaults.set(llmProvider.rawValue, forKey: llmProviderKey) }
    }

    private init() {
        preferGlassesMic = defaults.object(forKey: preferGlassesMicKey) as? Bool ?? true
        ollamaBaseURL = defaults.string(forKey: ollamaBaseURLKey) ?? ""
        ollamaModel = defaults.string(forKey: ollamaModelKey) ?? "qwen3"
        llmProvider = LLMProvider(rawValue: defaults.string(forKey: llmProviderKey) ?? "") ?? .ollama
    }

    /// nil when the configured URL is empty or malformed — callers should treat that as "not
    /// configured yet" rather than trying to hit an invalid address.
    func makeOllamaClient() -> OllamaClient? {
        let trimmed = ollamaBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil, url.host != nil else { return nil }
        return OllamaClient(baseURL: url, model: ollamaModel)
    }

    /// Resolves whichever provider is currently active. nil when that provider isn't usable right
    /// now (Ollama has no valid URL configured, or Apple Intelligence needs iOS 26+) — callers
    /// should treat that the same as "not configured yet", not as an error.
    func makeLLMClient() -> (any LLMClient)? {
        switch llmProvider {
        case .ollama:
            return makeOllamaClient()
        case .appleIntelligence:
            if #available(iOS 26.0, *) {
                return AppleIntelligenceClient()
            } else {
                return nil
            }
        }
    }
}
