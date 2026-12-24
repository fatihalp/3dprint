import AppKit
import Foundation

extension PrinterBridge {
    func cameras(_ action: CameraAction, _ request: CameraRequest) async throws -> String {
        if let host { return try await host.cameras(action, request) }
        guard action == .list else { throw OperationError(message: "Open the 3D Print app first.") }
        return JSON.string(["cameras": CameraRepository().loadProfiles().map(\.report)], pretty: true)
    }

    func captureImage(_ request: CaptureRequest) async throws -> (data: Data, caption: String) {
        let camera = try selectCamera(for: request)
        if camera.brand == .cc2Internal, await connectIfNeeded() == nil {
            PrinterCommand.webcam(enabled: true).forEach { client.send($0) }
        }
        let printerIP = currentSettings.ip
        let data = try await SnapshotService.capture(from: camera, printerHost: printerIP)
        return (data, caption(for: data, camera: camera, savePath: request.savePath))
    }

    private func selectCamera(for request: CaptureRequest) throws -> CameraProfile {
        let repository = CameraRepository()
        let profiles = repository.loadProfiles()
        if let name = request.cameraName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return try profiles.named(name)
        }
        switch request.source {
        case .cc2:
            guard let internalCamera = profiles.first(where: { $0.brand == .cc2Internal }) else {
                throw OperationError(message: "No CC2 internal camera is configured.")
            }
            return internalCamera
        case .external:
            let external = profiles.filter { $0.brand != .cc2Internal }
            let selected = external.first { $0.id == repository.loadSelectedID() }
            guard let camera = selected ?? external.first else {
                throw OperationError(message: "No external camera is configured. Add one in the Camera Manager.")
            }
            return camera
        }
    }

    private func caption(for data: Data, camera: CameraProfile, savePath: String?) -> String {
        let dimensions = NSImage(data: data).map { " (\(Int($0.size.width))x\(Int($0.size.height)))" } ?? ""
        return "Captured JPEG snapshot from \(camera.name) [\(camera.brand.rawValue)]\(dimensions), \(data.count) bytes at \(ISO8601DateFormatter().string(from: Date())).\(Self.save(data, to: savePath))"
    }
}
