import Foundation
import FoundationModels

/// On-device LLM via Apple's Foundation Models framework — no server, no network, nothing leaves
/// the phone. Only available on compatible hardware with Apple Intelligence turned on, hence the
/// iOS 26 availability guard: the rest of the app targets iOS 18, so this has to degrade instead
/// of raising the floor for everyone just for one optional provider.
@available(iOS 26.0, *)
final class AppleIntelligenceClient: LLMClient {
    /// Same intent as OllamaClient's system prompt: the model has no idea its reply is about to
    /// be spoken by a TTS engine unless told so.
    private let systemPrompt = """
    You are a voice assistant. The user is speaking to you through smart glasses, and your reply \
    will be read aloud by a text-to-speech engine — it will never be displayed as text. \
    Respond in plain spoken sentences only: no markdown, no headers, no bullet points or numbered \
    lists, no tables, no emoji, no links, no code blocks. Keep answers short and conversational — \
    usually one to three sentences — and only go longer if the user explicitly asks for more detail.
    """

    func testConnection() async throws -> LLMConnectionStatus {
        switch SystemLanguageModel.default.availability {
        case .available:
            return LLMConnectionStatus(modelAvailable: true, availableModels: ["Apple Intelligence"])
        case .unavailable(let reason):
            throw AppleIntelligenceError.unavailable(String(describing: reason))
        }
    }

    func chat(message: String) async throws -> String {
        guard case .available = SystemLanguageModel.default.availability else {
            throw AppleIntelligenceError.unavailable("not available on this device")
        }
        let session = LanguageModelSession(instructions: systemPrompt)
        let response = try await session.respond(to: message)
        return response.content
    }

    func warmup() async {
        guard case .available = SystemLanguageModel.default.availability else { return }
        let session = LanguageModelSession(instructions: systemPrompt)
        session.prewarm()
    }
}

@available(iOS 26.0, *)
enum AppleIntelligenceError: LocalizedError {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            return "Apple Intelligence isn't available: \(reason)"
        }
    }
}
