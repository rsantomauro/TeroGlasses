import Foundation
import ParakeetTDT

/// Lazy-loading wrapper around ParakeetTDT for transcribing a captured command's audio.
/// Multilingual (unlike a locale-locked Apple SFSpeechRecognizer) — this is what actually
/// understands the command, in whatever language it was spoken in.
actor ParakeetSTT {
    static let shared = ParakeetSTT()

    private var transcriber: ParakeetTranscriber?
    private var loadTask: Task<ParakeetTranscriber, Error>?

    /// Kick off the ~450MB model download/load early (e.g. at app launch) so the first real
    /// command doesn't have to wait for it.
    func preload() {
        _ = loadTask ?? {
            let task = Task { try await ParakeetTranscriber.fromHuggingFace(computeUnits: .gpu) }
            loadTask = task
            return task
        }()
    }

    /// Transcribe 16kHz mono float samples captured for one command.
    func transcribe(samples: [Float]) async throws -> String {
        let transcriber = try await resolvedTranscriber()
        let result = try transcriber.transcribe(samples: samples)
        return result.text
    }

    private func resolvedTranscriber() async throws -> ParakeetTranscriber {
        if let transcriber { return transcriber }
        preload()
        let loaded = try await loadTask!.value
        transcriber = loaded
        return loaded
    }
}
