import Foundation

/// Talks directly to a self-hosted Ollama server — no gateway in between. Ollama's HTTP API
/// already gives us streaming and a models list, which is all we were using OpenClaw for.
final class OllamaClient: LLMClient {
    private let baseURL: URL
    private let model: String
    private let session: URLSession

    /// How long Ollama keeps the model loaded after the last request. Applied to both chat() and
    /// warmup() so a warmup, once it lands, keeps paying off across a whole back-and-forth
    /// instead of unloading again after Ollama's 5-minute default.
    private let keepAliveDuration = "10m"

    /// The model has no idea its replies are about to be read aloud by a TTS engine rather than
    /// displayed as text — left to its own defaults it reaches for markdown, headers, tables, and
    /// emoji, none of which mean anything spoken out loud. This steers it toward short, plain,
    /// conversational answers instead.
    private let systemPrompt = """
    You are a voice assistant. The user is speaking to you through smart glasses, and your reply \
    will be read aloud by a text-to-speech engine — it will never be displayed as text. \
    Respond in plain spoken sentences only: no markdown, no headers, no bullet points or numbered \
    lists, no tables, no emoji, no links, no code blocks. Keep answers short and conversational — \
    usually one to three sentences — and only go longer if the user explicitly asks for more detail.
    """

    init(baseURL: URL, model: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.model = model
        self.session = session
    }

    /// Hits GET /api/tags — cheap, and doubles as a model-availability check (no need for a
    /// separate round trip to confirm the configured model is actually pulled on that server).
    func testConnection() async throws -> LLMConnectionStatus {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
        request.timeoutInterval = 6

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OllamaError.unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw OllamaError.badResponse(status: (response as? HTTPURLResponse)?.statusCode ?? -1, body: String(data: data, encoding: .utf8) ?? "")
        }

        let tags = try JSONDecoder().decode(TagsResponse.self, from: data)
        let names = tags.models.map(\.name)
        let modelAvailable = names.contains { $0 == model || $0.hasPrefix(model + ":") }
        return LLMConnectionStatus(modelAvailable: modelAvailable, availableModels: names)
    }

    func chat(message: String) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Generous: a locally-hosted model can take a while to respond, especially the first
        // request after Ollama has to load it into memory.
        request.timeoutInterval = 120

        let body = ChatRequest(
            model: model,
            messages: [
                .init(role: "system", content: systemPrompt),
                .init(role: "user", content: message)
            ],
            stream: false,
            keepAlive: keepAliveDuration
        )
        request.httpBody = try JSONEncoder().encode(body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OllamaError.unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw OllamaError.badResponse(status: (response as? HTTPURLResponse)?.statusCode ?? -1, body: String(data: data, encoding: .utf8) ?? "")
        }

        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        return decoded.message.content
    }

    /// Hits /api/generate with no "prompt" field — Ollama's documented way to force a model into
    /// memory without actually running inference. Best-effort: swallows failures since the worst
    /// case is just that the next real chat() call pays the load cost itself.
    func warmup() async {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/generate"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 120

        do {
            request.httpBody = try JSONEncoder().encode(WarmupRequest(model: model, keepAlive: keepAliveDuration))
            _ = try await session.data(for: request)
        } catch {
            // Not surfaced — this is a latency optimization, not a required step.
        }
    }

    // MARK: - Wire types

    private struct ChatMessage: Codable {
        let role: String
        let content: String
    }

    private struct ChatRequest: Encodable {
        let model: String
        let messages: [ChatMessage]
        let stream: Bool
        let keepAlive: String

        enum CodingKeys: String, CodingKey {
            case model, messages, stream
            case keepAlive = "keep_alive"
        }
    }

    private struct WarmupRequest: Encodable {
        let model: String
        let keepAlive: String

        enum CodingKeys: String, CodingKey {
            case model
            case keepAlive = "keep_alive"
        }
    }

    private struct ChatResponse: Decodable {
        let message: ChatMessage
    }

    private struct TagsResponse: Decodable {
        struct Model: Decodable { let name: String }
        let models: [Model]
    }
}

enum OllamaError: LocalizedError {
    case unreachable(String)
    case badResponse(status: Int, body: String)

    var errorDescription: String? {
        switch self {
        case .unreachable(let reason):
            return "Couldn't reach Ollama: \(reason)"
        case .badResponse(let status, let body):
            let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return "Ollama returned HTTP \(status)\(trimmedBody.isEmpty ? "" : ": \(trimmedBody.prefix(300))")"
        }
    }
}
