import AVFoundation

/// Configures the shared AVAudioSession for hands-free voice interaction — routed through the
/// glasses' Bluetooth mic/speaker when they're the active audio device, falling back to the
/// phone's own mic/speaker otherwise.
enum AudioSessionManager {
    /// - Parameter preferGlassesMic: false forces the phone's built-in mic even when the glasses
    ///   are connected — keeps their Bluetooth radio from streaming audio the whole time we're
    ///   listening for the wake word, which is what actually drains their battery.
    static func activate(preferGlassesMic: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.allowBluetoothHFP, .defaultToSpeaker, .mixWithOthers]
        )
        try session.setActive(true)

        if !preferGlassesMic, let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try session.setPreferredInput(builtInMic)
        } else if preferGlassesMic {
            // Let the system route to whatever's active (glasses, if connected) instead of
            // pinning to a specific input left over from a previous battery-saver session.
            try session.setPreferredInput(nil)
        }
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// True when the currently active input route is the glasses (Bluetooth HFP), not the phone mic.
    static var isUsingGlassesMic: Bool {
        AVAudioSession.sharedInstance().currentRoute.inputs.contains { $0.portType == .bluetoothHFP }
    }
}
