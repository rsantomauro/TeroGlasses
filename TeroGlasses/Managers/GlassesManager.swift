import Foundation
import UIKit
import CoreMedia
import MWDATCore
import MWDATCamera

/// Owns the connection to the Ray-Ban Meta glasses via Meta's Wearables Device Access Toolkit:
/// registration with the Meta AI app, device discovery, and camera streaming/photo capture.
@MainActor
final class GlassesManager: ObservableObject {
    static let shared = GlassesManager()

    @Published private(set) var registrationState: RegistrationState = .unavailable
    @Published private(set) var pairedDevices: [DeviceIdentifier] = []
    @Published private(set) var isStreaming = false
    @Published private(set) var lastPhoto: UIImage?
    @Published private(set) var lastError: String?

    var isRegistered: Bool {
        if case .registered = registrationState { return true }
        return false
    }

    var primaryDevice: DeviceIdentifier? { pairedDevices.first }

    private let wearables = Wearables.shared
    private var stream: StreamSession?

    private var registrationWatchTask: Task<Void, Never>?
    private var devicesWatchTask: Task<Void, Never>?
    private var streamTokens: [any AnyListenerToken] = []

    /// Guards against re-requesting camera permission on every `.registered` emission —
    /// registrationStateStream() can fire more than once per session.
    private var didRequestCameraPermission = false

    private init() {
        watchRegistrationState()
        watchPairedDevices()
    }

    // MARK: - Registration

    func register() async {
        do {
            try await wearables.startRegistration()
        } catch {
            lastError = "Registration failed: \(error)"
        }
    }

    func unregister() async {
        if isStreaming { await stopStreaming() }
        do {
            try await wearables.startUnregistration()
        } catch {
            lastError = "Unregistration failed: \(error)"
        }
    }

    private func watchRegistrationState() {
        registrationWatchTask = Task {
            for await state in wearables.registrationStateStream() {
                registrationState = state
                if case .registered = state {
                    // Per Meta's DAT docs, a device won't appear in devicesStream() until camera
                    // permission has been granted at least once — request it eagerly here rather
                    // than waiting for a device to exist (which would be circular).
                    await requestCameraPermissionOnce()
                }
            }
        }
    }

    private func watchPairedDevices() {
        devicesWatchTask = Task {
            for await devices in wearables.devicesStream() {
                pairedDevices = devices
            }
        }
    }

    private func requestCameraPermissionOnce() async {
        guard !didRequestCameraPermission else { return }
        didRequestCameraPermission = true
        do {
            let status = try await wearables.checkPermissionStatus(.camera)
            if status != .granted {
                _ = try await wearables.requestPermission(.camera)
            }
        } catch {
            print("[GlassesManager] Camera permission check failed: \(error)")
        }
    }

    // MARK: - Camera streaming

    func startStreaming() async {
        guard let device = primaryDevice else {
            lastError = "No glasses paired yet"
            return
        }
        guard stream == nil else { return }

        let session = StreamSession(
            streamSessionConfig: StreamSessionConfig(videoCodec: .raw, resolution: .medium, frameRate: 30),
            deviceSelector: SpecificDeviceSelector(device: device)
        )
        stream = session
        attachStreamListeners(session)
        await session.start()
        isStreaming = true
    }

    func stopStreaming() async {
        guard let session = stream else { return }
        await session.stop()
        streamTokens.removeAll()
        stream = nil
        isStreaming = false
    }

    func capturePhoto() async {
        guard let session = stream else {
            lastError = "Start streaming before capturing a photo"
            return
        }
        do {
            try await session.capturePhoto(format: .jpeg)
        } catch {
            lastError = "Photo capture failed: \(error)"
        }
    }

    private func attachStreamListeners(_ session: StreamSession) {
        streamTokens.append(session.statePublisher.listen { [weak self] state in
            Task { @MainActor in
                if case .stopped = state { self?.isStreaming = false }
            }
        })

        streamTokens.append(session.photoDataPublisher.listen { [weak self] photo in
            Task { @MainActor in
                self?.lastPhoto = UIImage(data: photo.data)
            }
        })

        streamTokens.append(session.errorPublisher.listen { [weak self] error in
            Task { @MainActor in
                self?.lastError = "Stream error: \(error)"
            }
        })
    }
}
