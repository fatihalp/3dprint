import AppKit
import Foundation
import os

struct OperationResult {
    let isSuccess: Bool
    let message: String

    static func success(_ message: String) -> OperationResult { OperationResult(isSuccess: true, message: message) }
    static func failure(_ message: String) -> OperationResult { OperationResult(isSuccess: false, message: message) }
}

struct OperationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum JobAction: String, CaseIterable {
    case pause, resume, stop
    case emergencyStop = "emergency_stop"
}

enum AxisAction: String, CaseIterable {
    case home, move
}

enum CanvasAction: String, CaseIterable {
    case refresh, load, unload, edit
    case autoRefill = "auto_refill"
}

enum FileAction: String, CaseIterable {
    case list, start, delete
}

enum CameraSource: String, CaseIterable {
    case external, cc2
}

struct ControlChanges {
    var nozzle: Int?
    var bed: Int?
    var speed: SpeedMode?
    var light: Bool?
    var modelFan: Int?
    var auxFan: Int?
    var caseFan: Int?
}

struct CaptureRequest {
    var source = CameraSource.external
    var cameraName: String?
    var savePath: String?
}

final class PrinterBridge: @unchecked Sendable {
    private struct State {
        var settings = PrinterSettings()
        var status = PrinterStatus()
        var isConnected = false
        var lastStatusAt: Date?
        var disconnectReason: String?
        var connectWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private static let settleDelay: Duration = .seconds(4)
    private static let refreshTimeout: TimeInterval = 3

    private let client = CC2Client()
    private let fileServer = LocalFileServer()
    private let state: OSAllocatedUnfairLock<State>

    init() {
        let settings = PrinterSettingsStore.load(environment: ProcessInfo.processInfo.environment)
        state = OSAllocatedUnfairLock(initialState: State(settings: settings))
        client.onEvent = { [weak self] event in self?.handle(event) }
    }

    func shutdown() {
        fileServer.stop()
        client.disconnect()
    }

    func statusReport(refresh: Bool) async -> JSONObject {
        let error = await connectIfNeeded()
        if error == nil && refresh { await refreshStatusAndCanvas() }
        return state.withLockUnchecked { state in
            PrinterReport.make(
                status: state.status,
                isConnected: state.isConnected,
                printerIP: state.settings.ip,
                lastUpdate: state.lastStatusAt,
                note: error ?? state.disconnectReason
            )
        }
    }

    func configure(ip: String?, serialNumber: String?, accessCode: String?) async -> JSONObject {
        let settings = state.withLock { state -> PrinterSettings in
            if let ip = ip?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty { state.settings.ip = ip }
            if let serialNumber = serialNumber?.trimmingCharacters(in: .whitespacesAndNewlines), !serialNumber.isEmpty {
                state.settings.serialNumber = serialNumber
            }
            if let accessCode { state.settings.accessCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines) }
            state.isConnected = false
            state.status = PrinterStatus()
            return state.settings
        }
        PrinterSettingsStore.save(settings)
        client.disconnect()
        let error = await connectIfNeeded()
        return [
            "printer_ip": state.withLock { $0.settings.ip },
            "printer_sn": settings.serialNumber,
            "access_code_configured": !settings.accessCode.isEmpty,
            "connected": error == nil,
            "message": error ?? "Connected to Elegoo Centauri Carbon 2 over LAN."
        ]
    }

    func controlJob(_ action: JobAction) async -> OperationResult {
        await whenConnected {
            if action == .emergencyStop {
                return await execute(.emergencyStop, success: "Emergency stop accepted by the printer.")
            }
            await refreshStatusAndCanvas()
            let (hasJob, phase) = state.withLock { ($0.status.hasActiveJob, $0.status.phase.label) }
            guard hasJob else {
                return .failure("Cannot \(action.rawValue): there is no active print job (current state: \(phase)).")
            }
            switch action {
            case .pause: return await execute(.pause, success: "Pause accepted by the printer.")
            case .resume: return await execute(.resume, success: "Resume accepted by the printer.")
            case .stop, .emergencyStop: return await execute(.stop, success: "Stop accepted; the active print job is cancelled.")
            }
        }
    }

    func applyControls(_ changes: ControlChanges) async -> OperationResult {
        var steps: [(PrinterCommand, String)] = []
        if changes.nozzle != nil || changes.bed != nil {
            var parts: [String] = []
            if let nozzle = changes.nozzle { parts.append("nozzle=\(nozzle.clamped(to: PrinterLimits.nozzleTemperature))°C") }
            if let bed = changes.bed { parts.append("bed=\(bed.clamped(to: PrinterLimits.bedTemperature))°C") }
            steps.append((.setTemperatures(nozzle: changes.nozzle, bed: changes.bed), parts.joined(separator: ", ")))
        }
        if let speed = changes.speed { steps.append((.setSpeed(speed), "speed_mode=\(speed.label.lowercased())")) }
        if let light = changes.light { steps.append((.setLight(on: light), "overhead_light=\(light ? "on" : "off")")) }
        if changes.modelFan != nil || changes.auxFan != nil || changes.caseFan != nil {
            let fans = [("model_fan", changes.modelFan), ("aux_fan", changes.auxFan), ("case_fan", changes.caseFan)]
                .compactMap { name, percent in percent.map { "\(name)=\($0.clamped(to: PrinterLimits.fanPercent))%" } }
            steps.append((.setFans(model: changes.modelFan, aux: changes.auxFan, case: changes.caseFan), fans.joined(separator: ", ")))
        }
        guard !steps.isEmpty else { return .failure("No control parameters provided.") }

        return await whenConnected {
            var applied: [String] = []
            for (command, summary) in steps {
                let result = await execute(command, success: summary)
                guard result.isSuccess else { return result }
                applied.append(summary)
            }
            return .success("Applied: \(applied.joined(separator: ", ")).")
        }
    }

    func home(axes: String) async -> OperationResult {
        await whenConnected { await execute(.home(axes: axes), success: "Homing axes: \(axes.uppercased()).") }
    }

    func move(_ axis: Axis, by distance: Double) async -> OperationResult {
        await whenConnected { await execute(.move(axis, by: distance), success: "Moved axis \(axis.rawValue.uppercased()) by \(distance)mm.") }
    }

    func refreshCanvas() async -> OperationResult {
        await whenConnected {
            _ = await client.request(.refreshCanvas, timeout: Self.refreshTimeout)
            let status = state.withLock { $0.status }
            return .success(JSON.string(PrinterReport.canvas(status), pretty: true))
        }
    }

    func loadFilament(slot: Int) async -> OperationResult {
        await whenConnected {
            await refreshStatusAndCanvas()
            let (isPrinting, activeTray) = state.withLock { ($0.status.isPrinting, $0.status.activeTrayID) }
            if isPrinting { return .failure("Cannot load filament while a print is in progress.") }
            if activeTray == slot { return .failure("Slot \(slot + 1) (A\(slot + 1)) is already loaded.") }
            return await execute(.loadFilament(slot: slot), success: "Loading Slot \(slot + 1) (A\(slot + 1)).")
        }
    }

    func unloadFilament(slot: Int) async -> OperationResult {
        await whenConnected {
            await refreshStatusAndCanvas()
            let (isPrinting, activeTray) = state.withLock { ($0.status.isPrinting, $0.status.activeTrayID) }
            if isPrinting { return .failure("Cannot unload filament while a print is in progress.") }
            if let activeTray, activeTray != slot {
                let active = activeTray >= 0 ? "A\(activeTray + 1)" : "none"
                return .failure("Slot \(slot + 1) (A\(slot + 1)) is not currently loaded (active slot: \(active)).")
            }
            return await execute(.unloadFilament(slot: slot), success: "Unloading Slot \(slot + 1) (A\(slot + 1)).")
        }
    }

    func editFilament(slot: Int, profile: FilamentProfile) async -> OperationResult {
        await whenConnected {
            await execute(
                .editFilament(slot: slot, profile: profile),
                success: "Updated Slot \(slot + 1) (A\(slot + 1)): \(profile.brand) \(profile.name) (\(profile.normalizedColorHex), \(profile.minTemperature)-\(profile.maxTemperature)°C)."
            )
        }
    }

    func setAutoRefill(_ enabled: Bool) async -> OperationResult {
        await whenConnected { await execute(.setAutoRefill(enabled), success: "CANVAS auto_refill set to \(enabled).") }
    }

    func listFiles() async -> OperationResult {
        await whenConnected {
            async let files = client.request(.listFiles(), timeout: Self.refreshTimeout)
            async let storage = client.request(.requestStorage, timeout: Self.refreshTimeout)
            let listing = await files.flatMap { $0.result.flatMap(PrinterFile.parseList(from:)) }
            _ = await storage
            let status = state.withLock { $0.status }
            return .success(JSON.string(PrinterReport.files(listing, status: status), pretty: true))
        }
    }

    func startFile(_ name: String, options: PrintOptions) async -> OperationResult {
        await whenConnected {
            await execute(.startFile(name, options: options), success: "Started local file '\(name)' on Slot A\(options.slot + 1) (auto_bed_leveling: \(options.autoBedLeveling)).")
        }
    }

    func deleteFile(_ name: String) async -> OperationResult {
        await whenConnected { await execute(.deleteFile(name), success: "Deleted '\(name)'.") }
    }

    func calibrate(_ calibration: Calibration) async -> OperationResult {
        await whenConnected { await execute(.calibrate(calibration), success: "Started \(calibration.title).") }
    }

    func uploadAndPrint(path: String, startImmediately: Bool, options: PrintOptions) async -> OperationResult {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return .failure("File not found: \(url.path)") }
        guard url.pathExtension.lowercased() == "gcode" else {
            return .failure("Only .gcode files are supported (got: \(url.lastPathComponent)).")
        }
        return await whenConnected {
            do {
                let hosted = try await fileServer.host(fileAt: url)
                let name = url.lastPathComponent
                client.send(.uploadFile(name: name, url: hosted.url, md5: hosted.md5))
                guard startImmediately else { return .success("Uploaded \(name) (md5: \(hosted.md5)) without starting the print.") }

                try await Task.sleep(for: Self.settleDelay)
                let started = await execute(.startFile(name, options: options), success: "")
                guard started.isSuccess else { return started }
                return .success("Uploaded \(name) (md5: \(hosted.md5)) and started the print on Slot A\(options.slot + 1) (auto_bed_leveling: \(options.autoBedLeveling)).")
            } catch {
                return .failure("Upload failed: \(error.localizedDescription)")
            }
        }
    }

    func captureImage(_ request: CaptureRequest) async throws -> (data: Data, caption: String) {
        let camera = try selectCamera(for: request)
        if camera.brand == .cc2Internal, await connectIfNeeded() == nil {
            PrinterCommand.webcam(enabled: true).forEach { client.send($0) }
        }
        let printerIP = state.withLock { $0.settings.ip }
        let data = try await SnapshotService.capture(from: camera, printerHost: printerIP)
        return (data, caption(for: data, camera: camera, savePath: request.savePath))
    }

    private func selectCamera(for request: CaptureRequest) throws -> CameraProfile {
        let repository = CameraRepository()
        let profiles = repository.loadProfiles()
        if let name = request.cameraName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            guard let match = profiles.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                throw OperationError(message: "No camera named '\(name)'. Configure it in the Camera Manager.")
            }
            return match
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
        var saved = ""
        if let savePath, !savePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let url = URL(fileURLWithPath: (savePath as NSString).expandingTildeInPath)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
                saved = " Saved to \(url.path)."
            } catch {
                saved = " Failed to save to \(url.path): \(error.localizedDescription)."
            }
        }
        return "Captured JPEG snapshot from \(camera.name) [\(camera.brand.rawValue)]\(dimensions), \(data.count) bytes at \(ISO8601DateFormatter().string(from: Date())).\(saved)"
    }

    private func whenConnected(_ operation: () async -> OperationResult) async -> OperationResult {
        if let error = await connectIfNeeded() { return .failure(error) }
        return await operation()
    }

    private func execute(_ command: PrinterCommand, success message: String) async -> OperationResult {
        guard let response = await client.request(command) else {
            return .failure("No confirmation from the printer within 5s for '\(command.label)'. Verify with get_printer_status.")
        }
        guard response.isSuccess else {
            return .failure("Printer rejected '\(command.label)': error \(response.errorCode) — \(response.message)")
        }
        return .success(message)
    }

    private func refreshStatusAndCanvas() async {
        async let status = client.request(.refreshStatus, timeout: Self.refreshTimeout)
        async let canvas = client.request(.refreshCanvas, timeout: Self.refreshTimeout)
        _ = await (status, canvas)
    }

    private func connectIfNeeded() async -> String? {
        let (isConnected, settings) = state.withLock { ($0.isConnected, $0.settings) }
        if isConnected { return nil }
        guard settings.isComplete else {
            return "Printer connection is not configured. Use configure_printer_connection or set it in the 3D Print app."
        }
        guard let error = await attemptConnection(settings.trimmed) else { return nil }

        // The printer may have been given a new address, so look it up by serial number and retry once.
        var relocated = settings.trimmed
        guard let ip = await PrinterDiscovery.locate(serialNumber: relocated.serialNumber), ip != relocated.ip else { return error }
        relocated.ip = ip
        state.withLock { $0.settings.ip = ip }
        PrinterSettingsStore.updateIP(ip, forSerialNumber: relocated.serialNumber)
        return await attemptConnection(relocated)
    }

    private func attemptConnection(_ settings: PrinterSettings) async -> String? {
        await withCheckedContinuation { continuation in
            state.withLock { $0.connectWaiters.append(continuation) }
            client.connect(settings)
        }
        return state.withLock { state in
            state.isConnected ? nil : state.disconnectReason ?? "Printer at \(settings.ip) did not respond. Verify it is powered on and LAN Only Mode is enabled."
        }
    }

    private func handle(_ event: CC2Event) {
        switch event {
        case .connected:
            resumeWaiters { state in
                state.isConnected = true
                state.disconnectReason = nil
            }
        case .disconnected(let reason, _):
            resumeWaiters { state in
                state.isConnected = false
                state.status = PrinterStatus()
                state.lastStatusAt = nil
                state.disconnectReason = reason ?? "Disconnected"
            }
        case .registration(let registration):
            if let message = registration.rejectionMessage {
                state.withLock { $0.disconnectReason = message }
            }
        case .status(let payload, _):
            absorb(payload)
        case .response(let response):
            if let result = response.result { absorb(result) }
        case .traffic:
            break
        }
    }

    private func absorb(_ payload: JSONObject) {
        state.withLockUnchecked { state in
            state.status.apply(payload)
            state.lastStatusAt = Date()
        }
    }

    private func resumeWaiters(applying update: (inout State) -> Void) {
        let waiters = state.withLockUnchecked { state -> [CheckedContinuation<Void, Never>] in
            update(&state)
            defer { state.connectWaiters = [] }
            return state.connectWaiters
        }
        waiters.forEach { $0.resume() }
    }
}
