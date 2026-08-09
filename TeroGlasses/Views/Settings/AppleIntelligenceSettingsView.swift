import SwiftUI

/// Test Apple Intelligence's on-device availability, and make it the active AI provider. No
/// fields to fill in — there's nothing to configure, only whether it's available on this device.
@available(iOS 26.0, *)
struct AppleIntelligenceSettingsView: View {
    @StateObject private var settings = SettingsStore.shared
    @State private var isTesting = false
    @State private var testResult: String?

    private let client = AppleIntelligenceClient()

    var body: some View {
        List {
            Section {
                Text("Runs entirely on this device — no server, no network, nothing leaves your phone. Requires Apple Intelligence to be turned on in Settings, on compatible hardware.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    test()
                } label: {
                    if isTesting {
                        ProgressView()
                    } else {
                        Text("Test availability")
                    }
                }
                .disabled(isTesting)

                if let testResult {
                    Text(testResult)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    settings.llmProvider = .appleIntelligence
                } label: {
                    if settings.llmProvider == .appleIntelligence {
                        Label("Active provider", systemImage: "checkmark.circle.fill")
                    } else {
                        Text("Use Apple Intelligence")
                    }
                }
                .disabled(settings.llmProvider == .appleIntelligence)
            }
        }
        .navigationTitle("Apple Intelligence")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func test() {
        isTesting = true
        testResult = nil
        Task {
            defer { isTesting = false }
            do {
                _ = try await client.testConnection()
                testResult = "✅ Apple Intelligence is available on this device."
            } catch {
                testResult = "❌ \(error.localizedDescription)"
            }
        }
    }
}
