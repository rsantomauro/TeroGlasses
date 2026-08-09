import SwiftUI

/// Home screen: the tero on its own background, the live listening state, and nothing else —
/// everything you configure once (LLM, voice model, pairing, camera) lives in SettingsView so
/// this screen stays about the one thing you actually do here, talk to it.
struct ContentView: View {
    @StateObject private var glasses = GlassesManager.shared
    @StateObject private var conversation = ConversationEngine()
    @StateObject private var settings = SettingsStore.shared
    @StateObject private var connectivity = LLMConnectivityMonitor.shared

    @State private var heardPulse = false
    @State private var showingSettings = false

    var body: some View {
        ZStack {
            backgroundGradient
                .ignoresSafeArea()

            VStack(spacing: 24) {
                topBar

                Spacer(minLength: 0)

                Image("TeroHero")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 260)

                Spacer(minLength: 0)

                voiceCard
                    .padding(.horizontal)
            }
            .padding(.bottom, 16)
        }
        .task {
            connectivity.start()
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .onChange(of: conversation.state) { _, newState in
            guard newState == .recordingCommand else { return }
            heardPulse = false
            DispatchQueue.main.async { heardPulse = true }
        }
    }

    // MARK: - Background

    private var backgroundGradient: some View {
        LinearGradient(
            colors: [Color(red: 0.06, green: 0.06, blue: 0.09), Color(red: 0.14, green: 0.09, blue: 0.05)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .padding(10)
                    .background(.black.opacity(0.35), in: Circle())
            }

            Spacer()

            titleView

            Spacer()

            HStack(spacing: 10) {
                StatusIcon(systemName: "eyeglasses", isActive: !glasses.pairedDevices.isEmpty)
                StatusIcon(systemName: "brain.head.profile", isActive: connectivity.isReachable)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var titleView: some View {
        (Text("Tero").foregroundStyle(.orange) + Text("Glasses").foregroundStyle(.white))
            .font(.system(.title3, design: .rounded, weight: .bold))
    }

    // MARK: - Voice card

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Circle()
                    .fill(stateColor)
                    .frame(width: 14, height: 14)
                    .scaleEffect(heardPulse ? 1.8 : 1)
                    .opacity(heardPulse ? 0 : 1)
                    .animation(heardPulse ? .easeOut(duration: 0.6) : nil, value: heardPulse)
                Text(stateLabel)
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
            }

            Toggle("Listening for \"Hey Jarvis\"", isOn: Binding(
                get: { conversation.state != .idle },
                set: { on in toggleListening(on) }
            ))
            .tint(.orange)

            Toggle("Use glasses mic", isOn: $settings.preferGlassesMic)
                .tint(.orange)
            Text(settings.preferGlassesMic
                 ? "Fully hands-free, but drains the glasses' battery while listening."
                 : "Uses the phone's mic instead — saves the glasses' battery, but you need to be near the phone.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))

            if !conversation.lastCommand.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("You said").font(.caption).foregroundStyle(.white.opacity(0.6))
                    Text(conversation.lastCommand).foregroundStyle(.white)
                }
            }

            if !conversation.lastReply.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tero says").font(.caption).foregroundStyle(.white.opacity(0.6))
                    Text(conversation.lastReply).foregroundStyle(.white)
                }
            }

            if let error = conversation.errorMessage {
                Text(error).foregroundStyle(.red)
            }
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private var stateColor: Color {
        switch conversation.state {
        case .idle: .gray
        case .listening: .blue
        case .recordingCommand: .green
        case .transcribing: .orange
        case .responding: .purple
        case .speaking: .pink
        }
    }

    private var stateLabel: String {
        switch conversation.state {
        case .idle: "Not listening"
        case .listening: "Listening for \"Hey Jarvis\"…"
        case .recordingCommand: "Heard you! Recording…"
        case .transcribing: "Transcribing…"
        case .responding: "Thinking…"
        case .speaking: "Speaking…"
        }
    }

    private func toggleListening(_ on: Bool) {
        guard on else {
            conversation.stop()
            return
        }
        Task {
            guard await conversation.requestAuthorization() else {
                conversation.errorMessage = "Speech recognition not authorized"
                return
            }
            do {
                try conversation.start()
            } catch {
                conversation.errorMessage = "Failed to start listening: \(error)"
            }
        }
    }
}

/// Small round status dot used for the glasses-pairing and AI-connectivity indicators — gray
/// when off/disconnected, green when active, matching the requested at-a-glance semantics.
private struct StatusIcon: View {
    let systemName: String
    let isActive: Bool

    var body: some View {
        Image(systemName: systemName)
            .font(.subheadline)
            .foregroundStyle(isActive ? .green : .gray)
            .padding(8)
            .background(.black.opacity(0.35), in: Circle())
    }
}

#Preview {
    ContentView()
}
