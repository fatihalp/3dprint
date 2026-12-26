import Foundation
import os

final class PrinterBridge: @unchecked Sendable {
    struct State {
        var settings = PrinterSettings()
        var status = PrinterStatus()
        var isConnected = false
        var lastFullStatus = "{}"
        var lastStatusAt: Date?
        var disconnectReason: String?
        var connectWaiters: [CheckedContinuation<Void, Never>] = []
        var alertLog: [AlertRecord] = []
        var traffic: [TrafficEntry] = []
        var startedSlot: Int?

        mutating func endSession() {
            isConnected = false
            status = PrinterStatus()
            lastStatusAt = nil
            disconnectReason = disconnectReason ?? "Disconnected"
        }
    }

    struct AlertRecord {
        let code: Int
        let date: Date
    }

    private static let refreshTimeout: TimeInterval = 3
    private static let alertLimit = 20
    private static let trafficLimit = 300
    private static let reconnectAttempts = 40

    let client: CC2Client
    private let printing: PrintService
    let state: OSAllocatedUnfairLock<State>
    let host: AppHost?

    init() {
        client = CC2Client()
        printing = PrintService(client: client)
        host = nil
        let settings = PrinterSettingsStore.load(environment: ProcessInfo.processInfo.environment)
        state = OSAllocatedUnfairLock(initialState: State(settings: settings))
        client.observe { [weak self] event in self?.handle(event) }
    }

    init(sharing client: CC2Client, host: AppHost) {
        self.client = client
        printing = PrintService(client: client)
        self.host = host
        state = OSAllocatedUnfairLock(initialState: State(settings: PrinterSettingsStore.load()))
        client.observe { [weak self] event in self?.handle(event) }
    }

    var isConnected: Bool { state.withLock { $0.isConnected } }

    func release() {
        guard host == nil else { return }
        client.disconnect()
        state.withLock { $0.endSession() }
    }

    var currentSettings: PrinterSettings {
        host == nil ? state.withLock { $0.settings } : PrinterSettingsStore.load()
    }

    func statusReport(refresh: Bool, includeRaw: Bool = false) async -> JSONObject {
        let error = await connectIfNeeded()
        if error == nil && refresh { await refreshStatusAndCanvas() }
        let printerIP = currentSettings.ip
        return state.withLockUnchecked { state in
            var report = PrinterReport.make(
                status: state.status,
                isConnected: state.isConnected,
                printerIP: printerIP,
                lastUpdate: state.lastStatusAt,
                note: error ?? state.disconnectReason
            )
            report["recent_alerts"] = state.alertLog.map { alert -> JSONObject in
                ["code": alert.code, "description": PrinterAlert.describe(alert.code), "at": Format.iso8601(alert.date)]
            }
            if let slot = state.startedSlot, let warning = state.status.feedingWarning(expected: slot) { report["slot_warning"] = warning }
            if includeRaw { report["raw_status"] = JSON.object(from: state.lastFullStatus) }
            return report
        }
    }

    func configure(ip: String?, serialNumber: String?, accessCode: String?) async -> JSONObject {
        let previous = currentSettings
        let settings = state.withLock { state -> PrinterSettings in
            state.settings = previous
            if let ip = ip?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty { state.settings.ip = ip }
            if let serialNumber = serialNumber?.trimmingCharacters(in: .whitespacesAndNewlines), !serialNumber.isEmpty {
                state.settings.serialNumber = serialNumber
            }
            if let accessCode { state.settings.accessCode = accessCode.trimmingCharacters(in: .whitespacesAndNewlines) }
            state.endSession()
            return state.settings
        }
        PrinterSettingsStore.save(settings)
        if let host {
            await host.reconnect(with: settings)
            await waitForHost()
        } else {
            client.disconnect()
        }
        let error = await connectIfNeeded()
        return [
            "printer_ip": currentSettings.ip,
            "printer_sn": settings.serialNumber,
            "access_code_configured": !settings.accessCode.isEmpty,
            "connected": error == nil,
            "message": error ?? "Connected to Elegoo Centauri Carbon 2 over LAN."
        ]
    }

    func disconnect() async -> OperationResult {
        if let host { await host.disconnect() }
        release()
        return .success(host == nil ? "Disconnected. The next command connects again." : "The app is disconnected. Use action 'connect' to connect again.")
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
        await whenConnected { await start(name, options: options) }
    }

    private func start(_ name: String, options: PrintOptions) async -> OperationResult {
        await refreshStatusAndCanvas()
        if let blocker = state.withLock({ $0.status.startBlocker }) { return .failure("Cannot start '\(name)': \(blocker)") }
        do {
            try await printing.start(name, options: options) { [state] in state.withLock { $0.status } }
            state.withLock { $0.startedSlot = options.slot }
            await host?.follow(name, slot: options.slot)
            return .success("The printer started '\(name)' on Slot A\(options.slot + 1); heated bed leveling is off.")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    func deleteFile(_ name: String) async -> OperationResult {
        await whenConnected { await execute(.deleteFile(name), success: "Deleted '\(name)'.") }
    }

    func thumbnail(of name: String) async throws -> Data {
        if let error = await connectIfNeeded() { throw OperationError(message: error) }
        guard let data = await client.request(.fileThumbnail(name))?.thumbnail else {
            throw OperationError(message: "The printer has no picture for '\(name)'.")
        }
        return data
    }

    func sendRaw(method: Int, params: JSONObject) async -> OperationResult {
        guard !RPCMethod.canStartLeveling(method) else {
            return .failure("Method \(method) is not available here, because it can start heated bed leveling. Start prints with upload_and_print_gcode or manage_printer_files.")
        }
        return await whenConnected {
            let command = PrinterCommand(method: method, label: "Raw RPC \(method)", params: params, followUps: [])
            guard let response = await client.request(command) else { return .failure("No answer within \(Int(command.timeout))s.") }
            return response.isSuccess ? .success(response.prettyJSON) : .failure(response.prettyJSON)
        }
    }

    func log(limit: Int, containing text: String?) -> String {
        let entries = state.withLockUnchecked { $0.traffic }
            .filter { entry in text.map { entry.payload.localizedCaseInsensitiveContains($0) || entry.topic.localizedCaseInsensitiveContains($0) } ?? true }
        return entries.suffix(limit).map { "[\(Format.clockWithMilliseconds($0.timestamp))] \($0.direction.rawValue) \($0.topic) \($0.payload)" }.joined(separator: "\n")
    }

    func calibrate(_ calibration: Calibration) async -> OperationResult {
        await whenConnected { await execute(.calibrate(calibration), success: "Started \(calibration.title).") }
    }

    func uploadAndPrint(path: String, startImmediately: Bool, allowMismatch: Bool, options: PrintOptions) async -> OperationResult {
        let url = Self.file(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return .failure("File not found: \(url.path)") }
        guard url.pathExtension.lowercased() == "gcode" else {
            return .failure("Only .gcode files are supported (got: \(url.lastPathComponent)). Use prepare_print for a model.")
        }
        return await whenConnected {
            do {
                let report = try GcodeReader.read(url)
                if startImmediately {
                    await refreshStatusAndCanvas()
                    let status = state.withLock { $0.status }
                    if let blocker = status.startBlocker { return .failure("Nothing was uploaded: \(blocker)") }
                    let problems = report.problems + (allowMismatch ? [] : [report.mismatch(with: status.slot(options.slot))].compactMap { $0 })
                    guard problems.isEmpty else { return .failure("Nothing was uploaded: " + problems.joined(separator: " ")) }
                }
                let name = try await printing.upload(url, to: currentSettings)
                guard startImmediately else { return .success("Uploaded \(name); the printer lists it with the right size. The print was not started.") }
                return await start(name, options: options)
            } catch {
                return .failure("Upload failed: \(error.localizedDescription)")
            }
        }
    }

    static func file(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }

    static func save(_ data: Data, to path: String?) -> String {
        guard let path = path?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return "" }
        let url = file(path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            return " Saved to \(url.path)."
        } catch {
            return " Failed to save to \(url.path): \(error.localizedDescription)."
        }
    }

    func showInApp(path: String?, layer: Int?, hidden: Set<PathKind>?, hidesBed: Bool?, slot: Int?, tab: InspectorTab?) async throws -> String {
        guard let host else { throw OperationError(message: "Open the 3D Print app first.") }
        return try await host.show(path.map(Self.file), layer: layer, hidden: hidden, hidesBed: hidesBed, slot: slot, tab: tab)
    }

    private func whenConnected(_ operation: () async -> OperationResult) async -> OperationResult {
        if let error = await connectIfNeeded() { return .failure(error) }
        return await operation()
    }

    private func execute(_ command: PrinterCommand, success message: String) async -> OperationResult {
        guard let response = await client.request(command) else {
            return .failure("No confirmation from the printer within \(Int(command.timeout))s for '\(command.label)'. Verify with get_printer_status.")
        }
        guard response.isSuccess else {
            return .failure("Printer rejected '\(command.label)': error \(response.errorCode) — \(response.message)")
        }
        return .success(message)
    }

    func refreshStatusAndCanvas() async {
        async let status = client.request(.refreshStatus, timeout: Self.refreshTimeout)
        async let canvas = client.request(.refreshCanvas, timeout: Self.refreshTimeout)
        _ = await (status, canvas)
    }

    private func waitForHost() async {
        for _ in 0..<Self.reconnectAttempts where !state.withLock({ $0.isConnected }) {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    func connectIfNeeded() async -> String? {
        let (isConnected, settings, reason) = state.withLock { ($0.isConnected, $0.settings, $0.disconnectReason) }
        if isConnected { return nil }
        if host != nil { return reason ?? "The 3D Print app is not connected to the printer yet." }
        guard settings.isComplete else {
            return "Printer connection is not configured. Use configure_printer_connection or set it in the 3D Print app."
        }
        guard let error = await attemptConnection(settings.trimmed) else { return nil }

        var relocated = settings.trimmed
        guard let ip = await PrinterDiscovery.locate(serialNumber: relocated.serialNumber), ip != relocated.ip else { return error }
        relocated.ip = ip
        state.withLock { $0.settings.ip = ip }
        PrinterSettingsStore.updateIP(ip, forSerialNumber: relocated.serialNumber)
        return await attemptConnection(relocated)
    }

    private func attemptConnection(_ settings: PrinterSettings) async -> String? {
        await withCheckedContinuation { continuation in
            let shouldConnect = state.withLock { state -> Bool in
                let isFirst = state.connectWaiters.isEmpty
                state.connectWaiters.append(continuation)
                return isFirst
            }
            if shouldConnect { client.connect(settings) }
        }
        return state.withLock { state in
            state.isConnected ? nil : state.disconnectReason ?? "Printer at \(settings.ip) did not respond. Verify it is powered on and LAN Only Mode is enabled."
        }
    }

    private func handle(_ event: CC2Event) {
        switch event {
        case .connected:
            break
        case .closed:
            resumeWaiters { $0.endSession() }
        case .disconnected(let reason, _):
            resumeWaiters { state in
                state.endSession()
                state.disconnectReason = reason ?? "Disconnected"
            }
        case .registration(let registration):
            let message = registration.rejectionMessage
            resumeWaiters { state in
                state.isConnected = message == nil
                state.disconnectReason = message
            }
            if message != nil && host == nil { client.disconnect() }
        case .status(let payload, _):
            absorb(payload)
        case .response(let response):
            if let result = response.result { absorb(result, isSnapshot: response.isFullStatus) }
        case .traffic(let entry):
            state.withLockUnchecked { state in
                state.traffic.append(entry)
                if state.traffic.count > Self.trafficLimit { state.traffic.removeFirst(state.traffic.count - Self.trafficLimit) }
            }
        }
    }

    private func absorb(_ payload: JSONObject, isSnapshot: Bool = false) {
        state.withLockUnchecked { state in
            let known = state.status.alerts
            state.status.apply(payload, isSnapshot: isSnapshot)
            JobMemory.sync(&state.status)
            state.alertLog += state.status.alerts.filter { !known.contains($0) }.map { AlertRecord(code: $0, date: Date()) }
            state.alertLog = state.alertLog.suffix(Self.alertLimit)
            if state.status.hasSnapshot && state.status.phase == .idle { state.startedSlot = nil }
            if isSnapshot { state.lastFullStatus = JSON.string(payload) }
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
