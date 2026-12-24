import AppKit
import Foundation

enum CameraAction: String, CaseIterable {
    case list, save, delete, show, hide, focus, wall, resize, swap, settings, pause, resume, reconnect
}

struct CameraRequest: Sendable {
    var name: String?
    var otherName: String?
    var newName: String?
    var brand: CameraBrand?
    var host: String?
    var port: Int?
    var username: String?
    var channel: Int?
    var size: CameraTileSize?
    var refreshSeconds: Double?
    var fillsFrame: Bool?
}

/// What only the open app can do for the MCP server: its window, its cameras and its printer connection.
@MainActor
final class AppHost {
    private let printer: PrinterViewModel
    private let camera: CameraViewModel
    private let job: PrintJobViewModel
    private let navigation: Navigation
    var showWindow: () -> Void = {}

    init(printer: PrinterViewModel, camera: CameraViewModel, job: PrintJobViewModel, navigation: Navigation) {
        self.printer = printer
        self.camera = camera
        self.job = job
        self.navigation = navigation
    }

    func reconnect(with settings: PrinterSettings) { printer.reconnect(with: settings) }
    func disconnect() { printer.disconnect() }

    /// Opens a file or a tab on the user's screen and reports what is shown. Nothing is sent to the printer.
    func show(_ file: URL?, layer: Int?, hidden: Set<PathKind>?, slot: Int?, tab: InspectorTab?) async throws -> String {
        if file != nil || layer != nil || slot != nil {
            guard !job.isBusy else { throw OperationError(message: "Uygulama meşgul: \(job.activity.message ?? "")") }
        }
        if let file { job.open(file) }
        if let slot { job.choose(slot: slot) }
        if let tab { navigation.selectedTab = tab } else if file != nil || layer != nil { navigation.selectedTab = .print }
        showWindow()
        while file != nil && job.isBusy { try await Task.sleep(for: .milliseconds(100)) }
        if let layer, let count = job.sliced?.report.layers.count, count > 0 { job.visibleLayer = layer.clamped(to: 1...count) }

        if let hidden { job.hiddenKinds = hidden }

        let null: Any = NSNull()
        return JSON.string([
            "tab": navigation.selectedTab.rawValue,
            "file": job.fileName ?? null,
            "slot": job.slot,
            "goal": job.goal.rawValue,
            "settings": job.settings?.report ?? null,
            "hidden": job.hiddenKinds.map(\.colorName).sorted(),
            "layer": job.sliced == nil ? null : job.visibleLayer,
            "layers": job.sliced?.report.layers.count ?? null,
            "activity": job.activity.message ?? null,
            "error": job.errorMessage ?? null,
            "print_blocker": job.blocker ?? null
        ] as JSONObject, pretty: true)
    }

    /// Shows the file of a print that was started over MCP.
    func follow(_ name: String, slot: Int) {
        guard !job.isBusy, let file = JobMemory.file(named: name) else { return }
        job.open(file)
        job.choose(slot: slot)
        navigation.selectedTab = .print
    }

    func cameras(_ action: CameraAction, _ request: CameraRequest) throws -> String {
        switch action {
        case .list: break
        case .save: try save(request)
        case .delete:
            guard camera.cameras.count > 1 else { throw OperationError(message: "The last camera cannot be deleted.") }
            camera.delete(try find(request.name).id)
        case .show: camera.setHidden(false, for: try find(request.name).id)
        case .hide: camera.setHidden(true, for: try find(request.name).id)
        case .focus: camera.focus(try find(request.name).id)
        case .wall: camera.focus(nil)
        case .resize:
            guard let size = request.size else { throw OperationError(message: "Specify size: small, medium or large.") }
            if request.name == nil { camera.cameras.forEach { camera.setSize(size, for: $0.id) } } else { camera.setSize(size, for: try find(request.name).id) }
        case .swap: camera.swap(try find(request.name).id, try find(request.otherName).id)
        case .settings:
            if let seconds = request.refreshSeconds {
                guard CameraViewModel.refreshIntervals.contains(seconds) else {
                    throw OperationError(message: "refresh_seconds must be one of \(CameraViewModel.refreshIntervals).")
                }
                camera.refreshInterval = seconds
            }
            if let fills = request.fillsFrame { camera.fillsFrame = fills }
        case .pause: if !camera.isPaused { camera.togglePause() }
        case .resume: if camera.isPaused { camera.togglePause() }
        case .reconnect: if request.name == nil { camera.start() } else { camera.retry(try find(request.name).id) }
        }
        return JSON.string([
            "paused": camera.isPaused,
            "refresh_seconds": camera.refreshInterval,
            "fill_frame": camera.fillsFrame,
            "focused": camera.focusedCamera?.name ?? NSNull(),
            "cameras": camera.cameras.map { profile -> JSONObject in
                var entry = profile.report
                entry["hidden"] = camera.isHidden(profile.id)
                entry["size"] = camera.size(of: profile.id).rawValue
                entry["state"] = camera.feed(for: profile.id).phase.reportLabel
                return entry
            }
        ] as JSONObject, pretty: true)
    }

    private func find(_ name: String?) throws -> CameraProfile {
        guard let name, !name.isEmpty else { throw OperationError(message: "Specify the camera name.") }
        return try camera.cameras.named(name)
    }

    private func save(_ request: CameraRequest) throws {
        guard let name = request.name, !name.isEmpty else { throw OperationError(message: "Specify the camera name.") }
        let existing = try? camera.cameras.named(name)
        guard let brand = request.brand ?? existing?.brand else { throw OperationError(message: "Specify the brand of a new camera.") }
        var profile = existing ?? CameraProfile(name: name, brand: brand, ip: "", port: brand.defaultPort, channel: brand.defaultChannel)
        profile.brand = brand
        if let newName = request.newName, !newName.isEmpty { profile.name = newName }
        if let host = request.host { profile.ip = host.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let port = request.port { profile.port = port }
        if let username = request.username { profile.username = username }
        if let channel = request.channel { profile.channel = channel }
        guard profile.isConfigured else { throw OperationError(message: "Specify the camera's host.") }
        camera.save(profile)
    }
}

extension [CameraProfile] {
    func named(_ name: String) throws -> CameraProfile {
        guard let match = first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            throw OperationError(message: "No camera named '\(name)'. Cameras: \(map(\.name).joined(separator: ", ")).")
        }
        return match
    }
}

extension CameraProfile {
    /// Leaves out the password and the custom URL, which may contain one.
    var report: JSONObject {
        ["name": name, "brand": brand.rawValue, "host": ip, "port": port, "channel": channel, "password_saved": !password.isEmpty]
    }
}

extension CameraFeed.Phase {
    var reportLabel: String {
        switch self {
        case .connecting: return "connecting"
        case .live: return "live"
        case .reconnecting: return "reconnecting"
        case .paused: return "paused"
        case .failed(let reason): return "failed: \(reason)"
        case .needsPassword: return "needs password (enter it in the app)"
        }
    }
}
