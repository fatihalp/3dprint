import AppKit
import Foundation

@MainActor
final class CameraViewModel: ObservableObject {
    enum Phase: Equatable {
        case connecting
        case live
        case paused
        case failed(String)
        case needsPassword
    }

    static let refreshIntervals: [Double] = [0.5, 1, 2, 5]
    private static let toastDuration: Duration = .seconds(2.8)

    @Published private(set) var cameras: [CameraProfile]
    @Published private(set) var selectedID: UUID?
    @Published private(set) var phase = Phase.connecting
    @Published private(set) var image: NSImage?
    @Published private(set) var lastFrameAt: Date?
    @Published private(set) var toast: String?
    @Published var refreshInterval = 1.0
    @Published var fillsFrame = false
    @Published var isManagerPresented = false
    @Published var passwordDraft = ""

    private let repository = CameraRepository()
    private let stream = MJPEGStream()
    private let printerHost: @MainActor () -> String
    private var feedTask: Task<Void, Never>?
    private var feedGeneration = 0
    private var latestJPEG: Data?
    private var toastTask: Task<Void, Never>?

    init(printerHost: @escaping @MainActor () -> String) {
        self.printerHost = printerHost
        let profiles = repository.loadProfiles()
        cameras = profiles
        let savedID = repository.loadSelectedID()
        selectedID = profiles.contains { $0.id == savedID } ? savedID : profiles.first?.id
    }

    var activeCamera: CameraProfile? {
        cameras.first { $0.id == selectedID } ?? cameras.first
    }

    var canSaveSnapshot: Bool { image != nil }

    func start() {
        restartFeed()
    }

    func stop() {
        cancelFeed()
    }

    func refresh() {
        restartFeed()
    }

    func togglePause() {
        if phase == .paused {
            restartFeed()
        } else {
            cancelFeed()
            phase = .paused
        }
    }

    func select(_ id: UUID) {
        guard id != selectedID else { return }
        activate(id)
    }

    func save(_ profile: CameraProfile) {
        if let index = cameras.firstIndex(where: { $0.id == profile.id }) {
            cameras[index] = profile
        } else {
            cameras.append(profile)
        }
        repository.save(cameras)
        activate(profile.id)
    }

    func delete(_ id: UUID) {
        guard cameras.count > 1 else { return }
        cameras.removeAll { $0.id == id }
        repository.save(cameras)
        if selectedID == id { activate(cameras.first?.id) }
    }

    func submitPassword() {
        guard !passwordDraft.isEmpty, var camera = activeCamera else { return }
        camera.password = passwordDraft
        passwordDraft = ""
        save(camera)
    }

    func saveSnapshot() {
        guard let data = latestJPEG,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let url = downloads.appendingPathComponent("printer_cam_\(Format.fileStamp(Date())).jpg")
        do {
            try data.write(to: url)
            showToast("Saved to Downloads")
        } catch {
            showToast("Save failed: \(error.localizedDescription)")
        }
    }

    private func activate(_ id: UUID?) {
        selectedID = id
        repository.saveSelectedID(id)
        image = nil
        latestJPEG = nil
        restartFeed()
    }

    private func restartFeed() {
        cancelFeed()
        guard let camera = activeCamera else {
            phase = .failed("No camera configured.")
            return
        }
        phase = .connecting
        if camera.brand == .cc2Internal {
            startStream(camera)
        } else {
            startPolling(camera)
        }
    }

    private func cancelFeed() {
        feedGeneration += 1
        feedTask?.cancel()
        feedTask = nil
        stream.stop()
    }

    private func startStream(_ camera: CameraProfile) {
        let urlString = camera.streamURL(printerHost: printerHost())
        guard let url = URL(string: urlString) else {
            phase = .failed(CameraError.invalidURL(urlString).localizedDescription)
            return
        }
        let generation = feedGeneration
        stream.start(
            url: url,
            onFrame: { [weak self] jpeg in
                guard let image = FrameDecoder.image(from: jpeg) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(image, jpeg: jpeg, generation: generation) } }
            },
            onFailure: { [weak self] message in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.fail(CameraError.streamFailed(message), generation: generation) } }
            }
        )
    }

    private func startPolling(_ camera: CameraProfile) {
        let generation = feedGeneration
        feedTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.pollOnce(camera, generation: generation)
                if self.phase == .needsPassword { return }
                try? await Task.sleep(for: .seconds(max(0.25, self.refreshInterval)))
            }
        }
    }

    private func pollOnce(_ camera: CameraProfile, generation: Int) async {
        do {
            let jpeg = try await SnapshotService.capture(from: camera, printerHost: printerHost())
            guard let image = FrameDecoder.image(from: jpeg) else { throw CameraError.invalidFrame }
            receive(image, jpeg: jpeg, generation: generation)
        } catch {
            fail(error, generation: generation)
        }
    }

    private func receive(_ image: NSImage, jpeg: Data, generation: Int) {
        guard generation == feedGeneration else { return }
        self.image = image
        latestJPEG = jpeg
        lastFrameAt = Date()
        if phase != .live { phase = .live }
    }

    private func fail(_ error: Error, generation: Int) {
        guard generation == feedGeneration, !Task.isCancelled else { return }
        if case CameraError.missingPassword = error {
            phase = .needsPassword
        } else {
            phase = .failed(error.localizedDescription)
        }
    }

    private func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: Self.toastDuration)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}
