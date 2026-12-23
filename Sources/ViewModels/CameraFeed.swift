import AppKit
import Foundation

/// Live picture of one camera. Reconnects by itself, so every configured camera can run side by side.
@MainActor
final class CameraFeed: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case connecting
        case live
        case reconnecting
        case paused
        case failed(String)
        case needsPassword
    }

    private static let stallTimeout: TimeInterval = 10
    private static let failuresBeforeOffline = 3
    private static let maximumRetryDelay = 30.0

    @Published private(set) var image: NSImage?
    @Published private(set) var lastFrameAt: Date?
    @Published private(set) var phase = Phase.connecting {
        didSet { if phase != oldValue { onPhaseChange() } }
    }

    private(set) var profile: CameraProfile
    private(set) var latestJPEG: Data?

    private let printerHost: @MainActor () -> String
    private let refreshInterval: @MainActor () -> Double
    private let onPhaseChange: @MainActor () -> Void
    private var task: Task<Void, Never>?
    private var consecutiveFailures = 0
    private var streamedURL: String?

    init(
        profile: CameraProfile,
        printerHost: @escaping @MainActor () -> String,
        refreshInterval: @escaping @MainActor () -> Double,
        onPhaseChange: @escaping @MainActor () -> Void
    ) {
        self.profile = profile
        self.printerHost = printerHost
        self.refreshInterval = refreshInterval
        self.onPhaseChange = onPhaseChange
    }

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    /// True while there is a picture worth showing, including brief dropouts.
    var hasPicture: Bool {
        switch phase {
        case .live, .reconnecting: return true
        case .paused: return image != nil
        case .connecting, .failed, .needsPassword: return false
        }
    }

    func start() {
        task?.cancel()
        consecutiveFailures = 0
        phase = image == nil ? .connecting : .reconnecting
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.runOnce() else { return }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        clearPicture()
        phase = .connecting
    }

    func pause() {
        task?.cancel()
        task = nil
        phase = .paused
    }

    func update(_ profile: CameraProfile) {
        self.profile = profile
        clearPicture()
    }

    /// Restarts the printer's own camera when it is down or the printer moved to another address.
    func printerDidConnect() {
        guard profile.brand == .cc2Internal, task != nil else { return }
        if phase != .live || profile.streamURL(printerHost: printerHost()) != streamedURL { start() }
    }

    /// Returns the delay before the next attempt, or nil when retrying is pointless.
    private func runOnce() async -> Double? {
        do {
            if profile.brand == .cc2Internal {
                try await stream()
            } else {
                let jpeg = try await SnapshotService.capture(from: profile, printerHost: printerHost())
                guard let frame = await Self.decode(jpeg) else { throw CameraError.invalidFrame }
                receive(frame)
            }
            return max(0.25, refreshInterval())
        } catch {
            return fail(error)
        }
    }

    private func stream() async throws {
        let urlString = profile.streamURL(printerHost: printerHost())
        streamedURL = urlString
        guard let url = URL(string: urlString) else { throw CameraError.invalidURL(urlString) }

        let source = MJPEGStream()
        // Only the newest frame is kept, so a busy interface skips frames instead of falling behind.
        let (frames, continuation) = AsyncThrowingStream<CameraFrame, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        source.start(
            url: url,
            onFrame: { if let frame = CameraFrame(jpeg: $0) { continuation.yield(frame) } },
            onFailure: { continuation.finish(throwing: CameraError.streamFailed($0)) }
        )
        let startedAt = Date()
        let watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                let lastActivity = max(self.lastFrameAt ?? startedAt, startedAt)
                if Date().timeIntervalSince(lastActivity) > Self.stallTimeout {
                    continuation.finish(throwing: CameraError.timedOut(urlString))
                }
            }
        }
        defer {
            watchdog.cancel()
            source.stop()
        }
        for try await frame in frames { receive(frame) }
        try Task.checkCancellation()
        throw CameraError.timedOut(urlString)
    }

    @concurrent
    private nonisolated static func decode(_ jpeg: Data) async -> CameraFrame? {
        CameraFrame(jpeg: jpeg)
    }

    private func receive(_ frame: CameraFrame) {
        guard !Task.isCancelled else { return }
        image = frame.image
        latestJPEG = frame.jpeg
        lastFrameAt = Date()
        consecutiveFailures = 0
        phase = .live
    }

    private func fail(_ error: Error) -> Double? {
        guard !Task.isCancelled else { return nil }
        consecutiveFailures += 1
        let isOffline = image == nil || consecutiveFailures >= Self.failuresBeforeOffline

        // Cameras lock the account after repeated bad logins, so a refused password is never retried automatically.
        if isOffline, CameraError.isAuthenticationFailure(error) {
            clearPicture()
            phase = .needsPassword
            task = nil
            return nil
        }
        if isOffline {
            clearPicture()
            phase = .failed(error.localizedDescription)
        } else {
            phase = .reconnecting
        }
        return min(Self.maximumRetryDelay, pow(2, Double(min(consecutiveFailures, 5))))
    }

    private func clearPicture() {
        image = nil
        latestJPEG = nil
        lastFrameAt = nil
    }
}

struct CameraFrame: Sendable {
    let image: NSImage
    let jpeg: Data

    init?(jpeg: Data) {
        guard let image = FrameDecoder.image(from: jpeg) else { return nil }
        self.image = image
        self.jpeg = jpeg
    }
}
