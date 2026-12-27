import Foundation

/// Publishes the printer to the relay server: the status every few seconds, camera pictures only while a phone is watching.
@MainActor
final class RemoteViewModel: ObservableObject {
    enum Link: Equatable {
        case off, connecting, online
        case failed(String)
    }

    private static let statusInterval: Duration = .seconds(3)
    private static let longestRetry = 30.0
    private static let frameInterval: TimeInterval = 0.35
    private static let frameSide = 1280
    private static let frameQuality = 0.6

    @Published private(set) var pairing: RelayPairing?
    @Published private(set) var link = Link.off
    @Published private(set) var isWatched = false
    @Published private(set) var isBusy = false
    @Published private(set) var errorMessage: String?

    private let printer: PrinterViewModel
    private let camera: CameraViewModel
    private let watch: PrintWatchViewModel
    private let sleepBlocker = SleepBlocker()
    private var statusTask: Task<Void, Never>?
    private var frameTask: Task<Void, Never>?

    init(printer: PrinterViewModel, camera: CameraViewModel, watch: PrintWatchViewModel) {
        self.printer = printer
        self.camera = camera
        self.watch = watch
        pairing = SecretStore.read(.relayPairing).flatMap { try? JSONDecoder().decode(RelayPairing.self, from: $0) }
    }

    func start() {
        stop()
        guard let pairing else { return }
        link = .connecting
        let client = RelayClient(server: pairing.server, token: pairing.agentToken)
        statusTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let isReached = await self?.publishStatus(client) else { return }
                failures = isReached ? 0 : failures + 1
                let delay: Duration = isReached ? Self.statusInterval : .seconds(min(Self.longestRetry, 3 * pow(2, Double(min(failures, 5)))))
                try? await Task.sleep(for: delay)
            }
        }
    }

    func stop() {
        statusTask?.cancel()
        statusTask = nil
        setWatched(false, client: nil)
        sleepBlocker.set(false, reason: "")
        link = .off
    }

    func connect(server text: String, setupKey: String) {
        guard let server = RelayPairing.serverURL(from: text) else {
            errorMessage = String(localized: "Enter an https address. Plain http works on the local network only.")
            return
        }
        let name = printer.displayName
        run { [weak self] in
            let pairing = try await RelayClient.register(at: server, setupKey: setupKey.trimmingCharacters(in: .whitespacesAndNewlines), name: name)
            try self?.keep(pairing)
            self?.start()
        }
    }

    /// Phones that used the old code are signed out.
    func renewCode() {
        guard let pairing else { return }
        run { [weak self] in
            var renewed = pairing
            renewed.viewerToken = try await RelayClient(server: pairing.server, token: pairing.agentToken).renewViewerToken()
            try self?.keep(renewed)
        }
    }

    func disconnect() {
        guard let pairing else { return }
        stop()
        run { [weak self] in
            do {
                try await RelayClient(server: pairing.server, token: pairing.agentToken).remove()
            } catch let failure as RelayFailure where failure.isRejection {
                // The server had already forgotten this Mac.
            } catch {
                self?.start()
                throw error
            }
            try self?.keep(nil)
        }
    }

    private func keep(_ pairing: RelayPairing?) throws {
        try SecretStore.save(pairing.map { try JSONEncoder().encode($0) }, as: .relayPairing)
        self.pairing = pairing
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        Task {
            do { try await work() } catch { errorMessage = error.localizedDescription }
            isBusy = false
        }
    }

    /// `nil` ends the loop: the server no longer accepts this Mac.
    private func publishStatus(_ client: RelayClient) async -> Bool? {
        sleepBlocker.set(printer.hasActiveJob, reason: "Showing a print on the phone")
        let report = PhoneReport.make(status: printer.status, phase: printer.phase, watch: watch.report, cameraName: camera.sharedCamera?.name)
        let body = RelayClient.statusBody(name: printer.displayName, status: report)
        do {
            let isWatched = try await client.publish(status: body)
            guard !Task.isCancelled else { return nil }
            setLink(.online)
            setWatched(isWatched, client: client)
            return true
        } catch {
            guard !Task.isCancelled else { return nil }
            setLink(.failed(error.localizedDescription))
            setWatched(false, client: nil)
            return (error as? RelayFailure)?.isRejection == true ? nil : false
        }
    }

    private func setLink(_ link: Link) {
        if self.link != link { self.link = link }
    }

    private func setWatched(_ isWatched: Bool, client: RelayClient?) {
        if self.isWatched != isWatched { self.isWatched = isWatched }
        guard isWatched, let client else {
            frameTask?.cancel()
            frameTask = nil
            return
        }
        guard frameTask == nil else { return }
        frameTask = Task { [weak self] in await self?.streamFrames(client) }
    }

    /// One picture at a time and always the newest one, so a slow uplink lowers the frame rate and not the freshness.
    private func streamFrames(_ client: RelayClient) async {
        var sent: Data?
        while !Task.isCancelled {
            let startedAt = Date()
            do {
                let picture = try await camera.sharedPicture(maxAge: 3)
                if picture != sent, let jpeg = await PictureScaler.jpeg(picture, longestSide: Self.frameSide, quality: Self.frameQuality) {
                    _ = try await client.publish(frame: jpeg)
                    sent = picture
                }
            } catch {
                try? await Task.sleep(for: .seconds(3))
            }
            let rest = Self.frameInterval - Date().timeIntervalSince(startedAt)
            try? await Task.sleep(for: .seconds(max(0.05, rest)))
        }
    }
}
