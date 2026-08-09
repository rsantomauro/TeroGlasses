import Foundation

/// Lightweight periodic reachability check for the home screen's status icon, for whichever
/// LLMProvider is currently active — separate from each provider's own "Test connection" button
/// in Settings, which is a manual, one-shot check with a detailed result. This just answers
/// "is it up right now", polled every 20s while the app is open.
@MainActor
final class LLMConnectivityMonitor: ObservableObject {
    static let shared = LLMConnectivityMonitor()

    @Published private(set) var isReachable = false

    private var pollTask: Task<Void, Never>?
    private let pollInterval: Duration = .seconds(20)

    private init() {}

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task {
            while !Task.isCancelled {
                await checkOnce()
                try? await Task.sleep(for: pollInterval)
            }
        }
    }

    private func checkOnce() async {
        guard let client = SettingsStore.shared.makeLLMClient() else {
            isReachable = false
            return
        }
        do {
            _ = try await client.testConnection()
            isReachable = true
        } catch {
            isReachable = false
        }
    }
}
