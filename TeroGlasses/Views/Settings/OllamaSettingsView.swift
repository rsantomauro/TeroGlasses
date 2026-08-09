import SwiftUI

/// Configure + test the self-hosted Ollama backend, and make it the active AI provider.
struct OllamaSettingsView: View {
    @StateObject private var settings = SettingsStore.shared
    @State private var isTesting = false
    @State private var testResult: String?

    var body: some View {
        List {
            Section {
                TextField("http://100.x.x.x:11434", text: $settings.ollamaBaseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Model (e.g. qwen3:4b)", text: $settings.ollamaModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section {
                Button {
                    test()
                } label: {
                    if isTesting {
                        ProgressView()
                    } else {
                        Text("Test connection")
                    }
                }
                .disabled(isTesting || settings.ollamaBaseURL.isEmpty)

                if let testResult {
                    Text(testResult)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    settings.llmProvider = .ollama
                } label: {
                    if settings.llmProvider == .ollama {
                        Label("Active provider", systemImage: "checkmark.circle.fill")
                    } else {
                        Text("Use Ollama")
                    }
                }
                .disabled(settings.llmProvider == .ollama)
            }
        }
        .navigationTitle("Ollama")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        guard let client = settings.makeOllamaClient() else {
            testResult = "⚠️ That doesn't look like a valid URL."
            return
        }
        isTesting = true
        testResult = nil
        Task {
            defer { isTesting = false }
            do {
                let status = try await client.testConnection()
                if status.modelAvailable {
                    testResult = "✅ Reachable — \"\(settings.ollamaModel)\" is installed."
                } else {
                    let available = status.availableModels.isEmpty ? "(none)" : status.availableModels.joined(separator: ", ")
                    testResult = "⚠️ Reachable, but \"\(settings.ollamaModel)\" isn't installed there. Available: \(available)"
                }
            } catch {
                testResult = "❌ \(error.localizedDescription)"
            }
        }
    }
}

#Preview {
    NavigationStack { OllamaSettingsView() }
}
