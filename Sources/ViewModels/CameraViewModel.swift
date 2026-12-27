import AppKit
import Foundation

@MainActor
final class CameraViewModel: ObservableObject {
    static let refreshIntervals: [Double] = [0.5, 1, 2, 5, 10]
    private static let toastDuration: Duration = .seconds(2.8)

    @Published private(set) var cameras: [CameraProfile]
    @Published private(set) var selectedID: UUID?
    @Published private(set) var focusedID: UUID?
    @Published private var sharedID: UUID?
    @Published private(set) var isPaused = false
    @Published private(set) var toast: String?
    @Published private var preferences: [UUID: CameraTilePreference]
    @Published var refreshInterval = 2.0
    @Published var fillsFrame = false
    @Published var isManagerPresented = false

    private let repository = CameraRepository()
    private let printerHost: @MainActor () -> String
    private var feeds: [UUID: CameraFeed] = [:]
    private var toastTask: Task<Void, Never>?

    init(printerHost: @escaping @MainActor () -> String) {
        self.printerHost = printerHost
        let profiles = repository.loadProfiles()
        cameras = profiles
        preferences = repository.loadTilePreferences()
        let savedID = repository.loadSelectedID()
        selectedID = profiles.contains { $0.id == savedID } ? savedID : profiles.first?.id
        sharedID = repository.loadSharedID()
        profiles.forEach { feeds[$0.id] = makeFeed($0) }
    }

    /// The only camera whose pictures leave the Mac, for the phone and the AI. The printer's own camera unless another is chosen.
    var sharedCamera: CameraProfile? {
        cameras.first { $0.id == sharedID } ?? cameras.first { $0.brand == .cc2Internal } ?? cameras.first
    }

    func share(_ id: UUID) {
        sharedID = id
        repository.saveSharedID(id)
    }

    /// Works for hidden and paused cameras too: without a recent picture on the wall it takes a new one.
    func sharedPicture(maxAge: TimeInterval) async throws -> Data {
        guard let camera = sharedCamera else { throw OperationError(message: String(localized: "No camera is configured.")) }
        let feed = feed(for: camera.id)
        if let jpeg = feed.latestJPEG, let takenAt = feed.lastFrameAt, Date().timeIntervalSince(takenAt) <= maxAge { return jpeg }
        return try await SnapshotService.capture(from: camera, printerHost: printerHost())
    }

    var activeCamera: CameraProfile? {
        cameras.first { $0.id == selectedID } ?? cameras.first
    }

    var wall: [CameraProfile] {
        cameras.filter { !isHidden($0.id) && feed(for: $0.id).hasPicture }
    }

    var offWall: [CameraProfile] {
        cameras.filter { isHidden($0.id) || !feed(for: $0.id).hasPicture }
    }

    var focusedCamera: CameraProfile? {
        wall.first { $0.id == focusedID }
    }

    var watchedCamera: CameraProfile? {
        focusedCamera ?? wall.first { $0.id == selectedID } ?? wall.first
    }

    func watch() {
        if isPaused { start() }
        if let watchedCamera, wall.count > 1 { focus(watchedCamera.id) }
    }

    var hasMixedSizes: Bool { Set(wall.map { size(of: $0.id) }).count > 1 }

    func feed(for id: UUID) -> CameraFeed {
        if let feed = feeds[id] { return feed }
        let feed = makeFeed(cameras.first { $0.id == id } ?? .cc2Internal())
        feeds[id] = feed
        return feed
    }

    func size(of id: UUID) -> CameraTileSize { preferences[id]?.size ?? .medium }
    func isHidden(_ id: UUID) -> Bool { preferences[id]?.isHidden ?? false }

    func start() {
        isPaused = false
        cameras.filter { !isHidden($0.id) }.forEach { feed(for: $0.id).start() }
    }

    func stop() {
        feeds.values.forEach { $0.stop() }
    }

    func retry(_ id: UUID) {
        feed(for: id).start()
    }

    func printerDidConnect() {
        feeds.values.forEach { $0.printerDidConnect() }
    }

    func togglePause() {
        if isPaused {
            start()
        } else {
            isPaused = true
            cameras.filter { !isHidden($0.id) }.forEach { feed(for: $0.id).pause() }
        }
    }

    func setSize(_ size: CameraTileSize, for id: UUID) {
        updatePreference(id) { $0.size = size }
    }

    func equalizeSizes() {
        cameras.forEach { camera in updatePreference(camera.id) { $0.size = .medium } }
    }

    func setHidden(_ isHidden: Bool, for id: UUID) {
        updatePreference(id) { $0.isHidden = isHidden }
        if isHidden {
            if focusedID == id { focusedID = nil }
            feed(for: id).stop()
        } else {
            resume(id)
        }
    }

    private func resume(_ id: UUID) {
        if isPaused { feed(for: id).pause() } else { feed(for: id).start() }
    }

    func focus(_ id: UUID?) {
        focusedID = id
        guard let id else { return }
        selectedID = id
        repository.saveSelectedID(id)
    }

    func swap(_ first: UUID, _ second: UUID) {
        guard first != second,
              let from = cameras.firstIndex(where: { $0.id == first }),
              let to = cameras.firstIndex(where: { $0.id == second }) else { return }
        cameras.swapAt(from, to)
        repository.save(cameras)
    }

    func save(_ profile: CameraProfile) {
        if let index = cameras.firstIndex(where: { $0.id == profile.id }) {
            cameras[index] = profile
        } else {
            cameras.append(profile)
        }
        repository.save(cameras)
        selectedID = profile.id
        repository.saveSelectedID(profile.id)
        updatePreference(profile.id) { $0.isHidden = false }
        feed(for: profile.id).update(profile)
        resume(profile.id)
    }

    func delete(_ id: UUID) {
        guard cameras.count > 1 else { return }
        feeds.removeValue(forKey: id)?.stop()
        cameras.removeAll { $0.id == id }
        repository.save(cameras)
        preferences[id] = nil
        repository.save(preferences)
        if focusedID == id { focusedID = nil }
        if selectedID == id {
            selectedID = cameras.first?.id
            repository.saveSelectedID(selectedID)
        }
    }

    func signIn(_ id: UUID, password: String) {
        guard !password.isEmpty, var profile = cameras.first(where: { $0.id == id }) else { return }
        profile.password = password
        save(profile)
    }

    func saveSnapshot(of id: UUID) {
        guard let camera = cameras.first(where: { $0.id == id }), let data = feed(for: id).latestJPEG,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let name = camera.name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "_")
        let url = downloads.appendingPathComponent("printer_cam_\(name)_\(Format.fileStamp(Date())).jpg")
        do {
            try data.write(to: url)
            showToast(String(localized: "Picture of \(camera.name) saved to Downloads"))
        } catch {
            showToast(String(localized: "Could not be saved: \(error.localizedDescription)"))
        }
    }

    private func makeFeed(_ profile: CameraProfile) -> CameraFeed {
        CameraFeed(
            profile: profile,
            printerHost: printerHost,
            refreshInterval: { [weak self] in self?.refreshInterval ?? 2 },
            onPhaseChange: { [weak self] in self?.objectWillChange.send() }
        )
    }

    private func updatePreference(_ id: UUID, _ change: (inout CameraTilePreference) -> Void) {
        change(&preferences[id, default: CameraTilePreference()])
        repository.save(preferences)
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
