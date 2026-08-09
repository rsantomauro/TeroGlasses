import Foundation

/// Which backend answers voice commands. Kept as an explicit choice (not just "whichever client
/// resolves") so Settings can show a real provider list — the flexibility the whole LLMClient
/// abstraction exists for in the first place.
enum LLMProvider: String, CaseIterable {
    case ollama
    case appleIntelligence

    var displayName: String {
        switch self {
        case .ollama: return "Ollama"
        case .appleIntelligence: return "Apple Intelligence"
        }
    }

    var subtitle: String {
        switch self {
        case .ollama: return "Self-hosted, over your network"
        case .appleIntelligence: return "On-device, fully private"
        }
    }
}
