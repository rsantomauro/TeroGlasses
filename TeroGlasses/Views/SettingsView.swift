import SwiftUI

/// Configuration + diagnostics — everything you set up once and rarely touch again, kept off the
/// home screen so that screen can stay focused on "just talk to it".
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var glasses = GlassesManager.shared
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var kokoro = KokoroTTSService.shared

    @State private var ttsDownloadError: String?

    var body: some View {
        NavigationStack {
            List {
                Section("AI Provider") {
                    NavigationLink {
                        OllamaSettingsView()
                    } label: {
                        providerRow(.ollama)
                    }

                    if #available(iOS 26.0, *) {
                        NavigationLink {
                            AppleIntelligenceSettingsView()
                        } label: {
                            providerRow(.appleIntelligence)
                        }
                    } else {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(LLMProvider.appleIntelligence.displayName)
                                Text("Requires iOS 26").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                    }
                }

                Section("Voice reply (Kokoro)") {
                    if kokoro.isModelReady {
                        LabeledContent("Model", value: "Downloaded")
                        if kokoro.isSpeaking {
                            HStack {
                                ProgressView()
                                Text("Speaking…")
                            }
                        }
                    } else if kokoro.isDownloading {
                        ProgressView(value: kokoro.downloadProgress) {
                            Text("Downloading voice model…")
                        }
                    } else {
                        Button("Download voice model (~600 MB)") {
                            downloadTTSModel()
                        }
                        Text("One-time download — replies are spoken fully offline afterward.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    if let ttsDownloadError {
                        Text(ttsDownloadError).foregroundStyle(.red)
                    }
                }

                Section("Registration") {
                    LabeledContent("State", value: glasses.registrationState.description)
                    if glasses.isRegistered {
                        Button("Unregister", role: .destructive) {
                            Task { await glasses.unregister() }
                        }
                    } else {
                        Button("Register with Meta AI") {
                            Task { await glasses.register() }
                        }
                    }
                }

                Section("Paired devices") {
                    if glasses.pairedDevices.isEmpty {
                        Text("None yet").foregroundStyle(.secondary)
                    } else {
                        ForEach(glasses.pairedDevices, id: \.self) { device in
                            Text("\(device)")
                        }
                    }
                }

                Section("Camera") {
                    Toggle("Streaming", isOn: Binding(
                        get: { glasses.isStreaming },
                        set: { on in Task { on ? await glasses.startStreaming() : await glasses.stopStreaming() } }
                    ))
                    .disabled(glasses.primaryDevice == nil)

                    Button("Capture photo") {
                        Task { await glasses.capturePhoto() }
                    }
                    .disabled(!glasses.isStreaming)

                    if let photo = glasses.lastPhoto {
                        Image(uiImage: photo)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 240)
                    }
                }

                if let error = glasses.lastError {
                    Section("Last error") {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func providerRow(_ provider: LLMProvider) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(provider.displayName)
                Text(provider.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if settings.llmProvider == provider {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
    }

    private func downloadTTSModel() {
        ttsDownloadError = nil
        Task {
            do {
                try await kokoro.downloadModel()
            } catch {
                ttsDownloadError = error.localizedDescription
            }
        }
    }
}

#Preview {
    SettingsView()
}
