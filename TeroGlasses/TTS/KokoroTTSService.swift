import Foundation
import AVFoundation
import NaturalLanguage
import MLX
import KokoroSwift

/// On-device neural TTS (Kokoro-82M, via MLX) — speaks Ollama's replies through whatever the
/// audio session is routed to (the glasses' speaker, when they're connected). Runs fully offline
/// once the model is downloaded, so replying doesn't depend on any other network round trip.
@MainActor
final class KokoroTTSService: ObservableObject {
    static let shared = KokoroTTSService()

    static let defaultVoice = "af_heart"

    private let sampleRate = Double(KokoroTTS.Constants.samplingRate)

    private static let modelFileName = "kokoro-v1_0.safetensors"
    private static let hfBase = "https://huggingface.co/prince-canuma/Kokoro-82M/resolve/main"

    private var storageDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KokoroTTS", isDirectory: true)
    }
    private var modelURL: URL { storageDir.appendingPathComponent(Self.modelFileName) }
    private func voiceURL(_ name: String) -> URL {
        storageDir.appendingPathComponent("voices", isDirectory: true).appendingPathComponent("\(name).safetensors")
    }

    var isModelReady: Bool { FileManager.default.fileExists(atPath: modelURL.path) }

    @Published private(set) var isDownloading = false
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var isSpeaking = false

    private var engine: KokoroTTS?
    private var voiceCache: [String: MLXArray] = [:]

    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var playbackReady = false

    private init() {
        try? FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
    }

    // MARK: - Model download

    /// The model is ~600MB — idempotent, and expected to be triggered explicitly from the UI
    /// (with a progress bar) rather than silently on first use, since that would otherwise block
    /// the very first spoken reply on a multi-minute download with no feedback.
    func downloadModel() async throws {
        guard !isModelReady else { return }
        isDownloading = true
        downloadProgress = 0
        defer { isDownloading = false }

        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        try await download(from: "\(Self.hfBase)/\(Self.modelFileName)", to: modelURL) { [weak self] progress in
            self?.downloadProgress = progress
        }
    }

    private func ensureVoice(_ name: String) async throws -> MLXArray {
        if let cached = voiceCache[name] { return cached }

        let url = voiceURL(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await download(from: "\(Self.hfBase)/voices/\(name).safetensors", to: url) { _ in }
        }

        let arrays = try MLX.loadArrays(url: url)
        guard let voice = arrays["voice"] ?? arrays.values.first else {
            throw TTSError.badVoice(name)
        }
        voiceCache[name] = voice
        return voice
    }

    private func ensureEngine() throws -> KokoroTTS {
        if let engine { return engine }
        guard isModelReady else { throw TTSError.modelMissing }
        let created = KokoroTTS(modelPath: modelURL, g2p: .misaki)
        engine = created
        return created
    }

    // MARK: - Speak

    /// Synthesizes and plays `text` sentence by sentence, only returning once every sentence has
    /// actually finished playing (not just been scheduled). ConversationEngine awaits this before
    /// re-arming wake-word listening — otherwise the glasses' mic would pick up the assistant's
    /// own voice coming back out of the speaker and could misfire on it.
    ///
    /// No-ops quietly if the model isn't downloaded yet, so a reply that can't be spoken doesn't
    /// block the conversation — it's still visible as text in the UI.
    func speak(_ text: String, voice: String = KokoroTTSService.defaultVoice) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, isModelReady else { return }

        isSpeaking = true
        defer { isSpeaking = false }

        do {
            let voiceArray = try await ensureVoice(voice)
            let tts = try ensureEngine()
            let language: Language = voice.first == "b" ? .enGB : .enUS

            for sentence in sentences(in: clean) {
                let samples: [Float] = try await Task.detached(priority: .userInitiated) {
                    let (audio, _) = try tts.generateAudio(voice: voiceArray, language: language, text: sentence)
                    return audio
                }.value
                guard !samples.isEmpty else { continue }
                await play(samples)
            }
        } catch {
            print("[KokoroTTSService] speak failed: \(error)")
        }
    }

    func stop() {
        if playbackReady { playerNode.stop() }
        isSpeaking = false
    }

    private func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var result: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            result.append(String(text[range]))
            return true
        }
        return result.isEmpty ? [text] : result
    }

    // MARK: - Playback (24kHz mono float from Kokoro)

    private func play(_ samples: [Float]) async {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { ptr in
            buffer.floatChannelData?[0].update(from: ptr.baseAddress!, count: samples.count)
        }

        if !playbackReady {
            audioEngine.attach(playerNode)
            audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: format)
            playbackReady = true
        }
        do {
            if !audioEngine.isRunning { try audioEngine.start() }
        } catch {
            print("[KokoroTTSService] audio engine start failed: \(error)")
            return
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            playerNode.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { _ in
                Task { @MainActor in continuation.resume() }
            }
            playerNode.play()
        }
    }

    // MARK: - Storage management

    func downloadedSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: storageDir, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            total += Int64((try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    func deleteModel() {
        engine = nil
        voiceCache.removeAll()
        MLX.GPU.clearCache()
        try? FileManager.default.removeItem(at: storageDir)
        try? FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        downloadProgress = 0
    }

    // MARK: - Downloader

    private func download(from urlString: String, to destination: URL, onProgress: @escaping (Double) -> Void) async throws {
        guard let url = URL(string: urlString) else { throw TTSError.badURL }
        let (tempURL, response) = try await URLSession.shared.download(for: URLRequest(url: url))
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw TTSError.download((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            try? FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: tempURL, to: destination)
        onProgress(1)
    }

    enum TTSError: LocalizedError {
        case modelMissing
        case badVoice(String)
        case badURL
        case download(Int)

        var errorDescription: String? {
            switch self {
            case .modelMissing: return "The Kokoro voice model hasn't been downloaded yet."
            case .badVoice(let name): return "Couldn't load voice \"\(name)\"."
            case .badURL: return "Invalid download URL."
            case .download(let code): return "Voice model download failed (HTTP \(code))."
            }
        }
    }
}
