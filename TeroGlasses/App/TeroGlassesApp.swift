import SwiftUI
import MWDATCore

@main
struct TeroGlassesApp: App {
    init() {
        do {
            try Wearables.configure()
        } catch {
            // Config.xcconfig / Info.plist MWDAT keys are missing or malformed — nothing
            // glasses-related will work until this is fixed, but let the app still launch.
            print("[TeroGlassesApp] Wearables.configure() failed: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
                .onOpenURL { url in
                    Task {
                        do {
                            let handled = try await Wearables.shared.handleUrl(url)
                            print("[TeroGlassesApp] Handled URL (\(handled)): \(url)")
                        } catch {
                            print("[TeroGlassesApp] Failed to handle URL \(url): \(error)")
                        }
                    }
                }
        }
    }
}
