import Foundation

/// Abstraction over "send text, get a reply" so a second backend (Kilo Code, a cloud model, etc.)
/// can be added later without touching ConversationEngine — today there's only OllamaClient.
protocol LLMClient {
    /// Confirms the server is reachable and reports which models it actually has installed.
    func testConnection() async throws -> LLMConnectionStatus
    func chat(message: String) async throws -> String
    /// Fire-and-forget: asks the server to load the model into memory now, so a chat() call made
    /// shortly after doesn't pay that load cost on top of the user's wait. Best-effort — a failed
    /// warmup just means the following chat() eats the load time itself, nothing breaks.
    func warmup() async
}

struct LLMConnectionStatus {
    let modelAvailable: Bool
    let availableModels: [String]
}
