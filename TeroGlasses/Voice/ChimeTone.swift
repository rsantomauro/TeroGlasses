import AVFoundation

/// Synthesizes a short "I heard you" chime in code — no bundled sound asset needed. Plays through
/// whichever output the audio session is currently routed to (the glasses' speaker, when they're
/// the connected Bluetooth device), which doubles as the physical confirmation the user asked for.
enum ChimeTone {
    static func wakeWordDetected(format: AVAudioFormat) -> AVAudioPCMBuffer {
        // Two quick ascending notes (A5 then D6), 90ms each, with a short fade in/out so it
        // doesn't click.
        makeBuffer(format: format, notes: [(880, 0.09), (1174.66, 0.11)])
    }

    private static func makeBuffer(format: AVAudioFormat, notes: [(frequency: Double, duration: Double)]) -> AVAudioPCMBuffer {
        let sampleRate = format.sampleRate
        let totalFrames = notes.reduce(0) { $0 + Int($1.duration * sampleRate) }
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames))!
        buffer.frameLength = buffer.frameCapacity

        guard let channelData = buffer.floatChannelData else { return buffer }
        var frame = 0

        for note in notes {
            let noteFrames = Int(note.duration * sampleRate)
            let fadeFrames = min(200, noteFrames / 4)

            for i in 0..<noteFrames {
                let t = Double(i) / sampleRate
                var amplitude = 0.25
                if i < fadeFrames { amplitude *= Double(i) / Double(fadeFrames) }
                if i > noteFrames - fadeFrames { amplitude *= Double(noteFrames - i) / Double(fadeFrames) }

                let sample = Float(amplitude * sin(2 * .pi * note.frequency * t))
                for channel in 0..<Int(format.channelCount) {
                    channelData[channel][frame] = sample
                }
                frame += 1
            }
        }

        return buffer
    }
}
