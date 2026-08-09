import Foundation
import AVFoundation
import Speech

/// Orchestrates the voice pipeline: listen for "Hey Tero" using Apple's on-device speech
/// recognizer (cheap, always-on, fine for spotting a short fixed phrase), then record the
/// command that follows and hand it to Parakeet for accurate multilingual transcription.
///
/// Apple's recognizer runs continuously for BOTH jobs — wake-word spotting and, once triggered,
/// end-of-speech detection (via isFinal / a silence timeout) — but its own transcribed text is
/// only trusted for the wake word. The actual command text always comes from Parakeet, run on the
/// raw audio captured during the same turn.
@MainActor
final class ConversationEngine: ObservableObject {
    enum State: Equatable {
        case idle
        case listening
        case recordingCommand
        case transcribing
        case responding
        case speaking
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastCommand: String = ""
    @Published private(set) var lastReply: String = ""
    @Published var errorMessage: String?

    /// "hey tero" tested badly in Spanish: the recognizer kept hearing "tero" as "cero" (zero) —
    /// a much more common word wins over an acoustically-similar rare one — and "hey" doesn't
    /// match well against a Spanish acoustic model either. Pinned to en-US + "Hey Jarvis" (a
    /// well-known, cleanly-recognized phrase) to validate the pipeline; revisit the Spanish wake
    /// word separately once this baseline is confirmed working.
    private let wakeWordLocale = Locale(identifier: "en-US")
    private let wakeWordPhrase = "hey jarvis"

    private lazy var speechRecognizer = SFSpeechRecognizer(locale: wakeWordLocale)
    private let parakeetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognitionGeneration = 0
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?

    private var chimePlayer: AVAudioPlayerNode?
    private var chimeBuffer: AVAudioPCMBuffer?

    private var commandSamples: [Float] = []
    private var silenceTimer: Timer?
    /// Applied once real speech has been detected this turn — short, so it cuts promptly once
    /// you stop talking.
    private let silenceTimeout: TimeInterval = 1.2
    /// Applied at the very start of the turn, before any speech has been detected — the chime
    /// itself takes ~200ms, plus normal human reaction time to notice it and start talking, so
    /// silenceTimeout alone was cutting recording off before the user had said anything.
    private let initialSilenceTimeout: TimeInterval = 2.5
    private var hasDetectedSpeechThisTurn = false
    /// commandSamples.count at the moment speech was last detected — lets us drop the trailing
    /// silenceTimeout worth of near-silence before handing audio to Parakeet. Feeding an RNN-T
    /// decoder a tail of silence/room-noise is a known way to send it into a stuck repeated-word
    /// loop, and we deliberately over-record that silence just to detect the pause in the first
    /// place, so it has to be trimmed back out afterward.
    private var lastSpeechSampleIndex = 0
    private let trailingPaddingDuration: TimeInterval = 0.3

    /// Hard cap regardless of the silence gate below — a noisy input (e.g. the glasses' Bluetooth
    /// mic's background hiss) can keep RMS above the "still speaking" threshold indefinitely,
    /// which would otherwise leave recording stuck forever with the silence timer endlessly reset.
    private var recordingMaxTimer: Timer?
    private let recordingMaxDuration: TimeInterval = 12

    /// Exponential moving average of ambient RMS energy, updated continuously while `.listening`
    /// (i.e. before the wake word — mostly background noise). Used instead of a fixed threshold
    /// because the glasses' Bluetooth mic has a much higher noise floor than the phone's, and a
    /// fixed threshold tuned for one was either deaf or permanently "hearing speech" on the other.
    private var noiseFloor: Float = 0.01
    /// Threshold is `noiseFloor * speechMultiplier`, floored at `minSpeechThreshold` — relative
    /// instead of a fixed additive margin, because the Bluetooth mic's overall signal level runs
    /// much quieter than the phone's, so a fixed margin tuned for one was too high for the other.
    private let speechMultiplier: Float = 3.5
    private let minSpeechThreshold: Float = 0.004

    private var wakeWordRefreshTimer: Timer?
    private let wakeWordSessionMaxDuration: TimeInterval = 8

    /// Speech recognition authorization is required before start() will get any audio results.
    func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func start() throws {
        guard audioEngine == nil else { return }

        guard let speechRecognizer, speechRecognizer.isAvailable else {
            throw ConversationEngineError.speechRecognizerUnavailable(wakeWordLocale.identifier)
        }

        try AudioSessionManager.activate(preferGlassesMic: SettingsStore.shared.preferGlassesMic)
        Task { await ParakeetSTT.shared.preload() }

        let engine = AVAudioEngine()
        audioEngine = engine

        let inputFormat = engine.inputNode.outputFormat(forBus: 0)
        self.inputFormat = inputFormat
        converter = AVAudioConverter(from: inputFormat, to: parakeetFormat)

        engine.inputNode.removeTap(onBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            Task { @MainActor in self?.handleBuffer(buffer) }
        }

        // Chime playback shares this same engine/session so it comes out of whatever the mic
        // is also routed through — the glasses' speaker, when they're the connected device.
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let mixerFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.connect(player, to: engine.mainMixerNode, format: mixerFormat)
        chimePlayer = player
        chimeBuffer = ChimeTone.wakeWordDetected(format: mixerFormat)

        engine.prepare()
        try engine.start()

        startWakeWordRecognition()
        state = .listening
    }

    func stop() {
        recognitionGeneration += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil

        silenceTimer?.invalidate()
        silenceTimer = nil
        recordingMaxTimer?.invalidate()
        recordingMaxTimer = nil
        wakeWordRefreshTimer?.invalidate()
        wakeWordRefreshTimer = nil
        chimePlayer = nil
        chimeBuffer = nil
        AudioSessionManager.deactivate()
        state = .idle
    }

    // MARK: - Wake word

    private func startWakeWordRecognition() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .search
        request.contextualStrings = [wakeWordPhrase, "hey", "jarvis"]
        recognitionRequest = request

        recognitionGeneration += 1
        let generation = recognitionGeneration
        recognitionTask = speechRecognizer?.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, generation == self.recognitionGeneration else { return }
                self.handleRecognition(result: result, error: error)
            }
        }

        // Without a long enough pause, a single session can run indefinitely and its transcript
        // (bestTranscription is the WHOLE session, not just the latest words) just keeps growing —
        // making the wake-word "contains" check less reliable the longer it goes. Force a fresh
        // session periodically instead of waiting on natural finality.
        scheduleWakeWordRefresh()
    }

    private func scheduleWakeWordRefresh() {
        wakeWordRefreshTimer?.invalidate()
        wakeWordRefreshTimer = Timer.scheduledTimer(withTimeInterval: wakeWordSessionMaxDuration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .listening else { return }
                self.startWakeWordRecognition()
            }
        }
    }

    private func handleRecognition(result: SFSpeechRecognitionResult?, error: Error?) {
        switch state {
        case .listening:
            let text = result?.bestTranscription.formattedString.lowercased() ?? ""
            if !text.isEmpty { print("[ConversationEngine] heard: \"\(text)\"") }
            if let error { print("[ConversationEngine] recognition error: \(error)") }

            guard text.contains(wakeWordPhrase) || (text.contains("hey") && text.contains("jarvis")) else {
                if error != nil || (result?.isFinal ?? false) { restartWakeWordRecognitionSoon() }
                return
            }
            beginRecordingCommand()

        case .recordingCommand:
            // Apple's own transcription is ignored here — only used as a proxy for "still
            // speaking" via scheduleSilenceTimer(), called from handleBuffer as audio arrives.
            if result?.isFinal ?? false { finishRecordingCommand() }

        case .idle, .transcribing, .responding, .speaking:
            break
        }
    }

    /// SFSpeechRecognizer stops after silence/finality; relaunch it while idly waiting for the
    /// wake word so it doesn't just go deaf after the first ~1 minute.
    private func restartWakeWordRecognitionSoon() {
        guard state == .listening else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.state == .listening else { return }
            self.startWakeWordRecognition()
        }
    }

    // MARK: - Command capture

    private func beginRecordingCommand() {
        wakeWordRefreshTimer?.invalidate()
        commandSamples.removeAll()
        hasDetectedSpeechThisTurn = false
        lastSpeechSampleIndex = 0
        state = .recordingCommand
        let threshold = max(noiseFloor * speechMultiplier, minSpeechThreshold)
        print("[ConversationEngine] recording started (noise floor ~\(noiseFloor), speech threshold ~\(threshold))")
        playWakeChime()

        // Fire-and-forget, overlapped with recording + transcription: by the time the command is
        // actually ready to send, the LLM should already be warmed up instead of paying that cost
        // inline with the user's request. (A no-op for providers where that doesn't apply, like
        // Apple Intelligence — LLMClient.warmup() is best-effort by design.)
        if let client = SettingsStore.shared.makeLLMClient() {
            Task { await client.warmup() }
        }
        scheduleSilenceTimer(timeout: initialSilenceTimeout)

        recordingMaxTimer?.invalidate()
        recordingMaxTimer = Timer.scheduledTimer(withTimeInterval: recordingMaxDuration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .recordingCommand else { return }
                print("[ConversationEngine] hit max recording duration (\(self.recordingMaxDuration)s), forcing cutoff")
                self.finishRecordingCommand()
            }
        }
    }

    private func playWakeChime() {
        guard let player = chimePlayer, let buffer = chimeBuffer else { return }
        player.scheduleBuffer(buffer, at: nil)
        if !player.isPlaying { player.play() }
    }

    private func handleBuffer(_ buffer: AVAudioPCMBuffer) {
        recognitionRequest?.append(buffer)

        guard let channelData = buffer.floatChannelData else { return }
        let raw = Array(UnsafeBufferPointer(start: channelData[0], count: Int(buffer.frameLength)))
        let energy = rmsEnergy(raw)

        switch state {
        case .listening:
            // Track ambient noise while we're just waiting for the wake word — this is almost
            // always background noise, not speech, so it's a good running estimate of the floor.
            noiseFloor = noiseFloor * 0.95 + energy * 0.05

        case .recordingCommand:
            // Kept at the mic's native format/rate here — converted to Parakeet's 16kHz mono in
            // ONE shot at the end (see finishRecordingCommand). Converting chunk-by-chunk through
            // a resampler and concatenating the results introduced tiny seams at each buffer
            // boundary, which was enough to send Parakeet's decoder into a stuck repeated-word loop.
            commandSamples.append(contentsOf: raw)

            // Only push the silence deadline out while there's actually sound above the ambient
            // floor — the engine delivers buffers continuously whether or not the user is
            // talking, so resetting unconditionally here meant the timer could never fire at all.
            let threshold = max(noiseFloor * speechMultiplier, minSpeechThreshold)
            if energy > threshold {
                hasDetectedSpeechThisTurn = true
                lastSpeechSampleIndex = commandSamples.count
                scheduleSilenceTimer(timeout: silenceTimeout)
            }

        case .idle, .transcribing, .responding, .speaking:
            break
        }
    }

    /// Simple RMS energy — good enough to tell "louder than ambient" from "room tone" without
    /// pulling in a real VAD model.
    private func rmsEnergy(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let meanSquare = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
        return sqrt(meanSquare)
    }

    private func scheduleSilenceTimer(timeout: TimeInterval) {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.finishRecordingCommand() }
        }
    }

    private func finishRecordingCommand() {
        guard state == .recordingCommand else { return }
        silenceTimer?.invalidate()
        recordingMaxTimer?.invalidate()
        state = .transcribing

        recognitionGeneration += 1
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil

        let rawSamples: [Float]
        if hasDetectedSpeechThisTurn {
            let paddingSamples = Int((inputFormat?.sampleRate ?? 16000) * trailingPaddingDuration)
            let cutoff = min(commandSamples.count, lastSpeechSampleIndex + paddingSamples)
            rawSamples = Array(commandSamples.prefix(cutoff))
        } else {
            rawSamples = commandSamples
        }
        commandSamples = []

        Task {
            do {
                let samples = try convertWholeRecording(rawSamples)
                let text = try await ParakeetSTT.shared.transcribe(samples: samples)
                print("[ConversationEngine] transcribed: \"\(text)\" (\(samples.count) samples)")
                lastCommand = text
                await respond(to: text)
            } catch {
                print("[ConversationEngine] transcription error: \(error)")
                errorMessage = "Transcription failed: \(error)"
            }
            // stop() may have been called mid-transcription/response/speech — don't resurrect a
            // recognizer with no audio engine feeding it.
            guard state == .transcribing || state == .responding || state == .speaking, audioEngine != nil else { return }
            state = .listening
            startWakeWordRecognition()
        }
    }

    /// Sends the transcribed command to whichever LLMProvider is active in Settings. Silently
    /// no-ops (leaves lastReply as-is) when that provider isn't usable right now, rather than
    /// surfacing that as an error on every single command.
    private func respond(to text: String) async {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            print("[ConversationEngine] skipping LLM: empty transcription")
            return
        }
        guard let client = SettingsStore.shared.makeLLMClient() else {
            print("[ConversationEngine] skipping LLM: \(SettingsStore.shared.llmProvider.displayName) isn't configured/available")
            return
        }

        let providerName = SettingsStore.shared.llmProvider.displayName
        print("[ConversationEngine] sending to \(providerName): \"\(text)\"")
        state = .responding
        do {
            let reply = try await client.chat(message: text)
            lastReply = reply
            print("[ConversationEngine] \(providerName) replied: \"\(reply)\"")

            // Waits for playback to actually finish, not just for synthesis — while state is
            // .speaking, handleBuffer/handleRecognition both ignore incoming audio, so the mic
            // hearing the glasses' own speaker output back can't misfire a false wake word.
            state = .speaking
            await KokoroTTSService.shared.speak(reply)
        } catch {
            print("[ConversationEngine] \(providerName) request failed: \(error)")
            errorMessage = "\(providerName) request failed: \(error.localizedDescription)"
        }
    }

    /// Converts the whole captured command in a single pass (native mic rate → Parakeet's 16kHz
    /// mono), instead of chunk-by-chunk, to avoid seams at buffer boundaries confusing the decoder.
    private func convertWholeRecording(_ rawSamples: [Float]) throws -> [Float] {
        guard let inputFormat, let converter, !rawSamples.isEmpty else { return [] }

        let inputBuffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(rawSamples.count))!
        inputBuffer.frameLength = inputBuffer.frameCapacity
        rawSamples.withUnsafeBufferPointer { ptr in
            inputBuffer.floatChannelData![0].update(from: ptr.baseAddress!, count: rawSamples.count)
        }

        let ratio = parakeetFormat.sampleRate / inputFormat.sampleRate
        let outputCapacity = AVAudioFrameCount(Double(rawSamples.count) * ratio) + 16
        let outputBuffer = AVAudioPCMBuffer(pcmFormat: parakeetFormat, frameCapacity: outputCapacity)!

        var conversionError: NSError?
        var consumed = false
        converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return inputBuffer
        }

        if let conversionError { throw conversionError }
        guard let channelData = outputBuffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: channelData[0], count: Int(outputBuffer.frameLength)))
    }
}

enum ConversationEngineError: LocalizedError {
    case speechRecognizerUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .speechRecognizerUnavailable(let locale):
            return "Speech recognition isn't available for \(locale) on this device right now."
        }
    }
}
