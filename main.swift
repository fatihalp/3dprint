import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Native macOS Vibrancy Wrapper

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

// MARK: - Camera ViewModel

enum CameraSource: String, CaseIterable, Identifiable {
    case external = "External"
    case cc2 = "CC2 Cam"
    var id: String { rawValue }
}

@MainActor
final class CameraViewModel: ObservableObject {
    @Published var cameras: [CameraProfile] = []
    @Published var selectedCameraID: UUID?
    @Published var showCameraManager = false
    @Published var image: NSImage?
    @Published var lastRawJPEG: Data?
    @Published var lastUpdated: Date?
    @Published var latencyMs: Int?
    @Published var errorMessage: String?
    @Published var isPaused = false
    @Published var intervalSeconds: Double = 1.0
    @Published var fillMode = false
    @Published var needsPassword = false
    @Published var manualPassword = ""
    @Published var savedToast: String?
    @Published var printerIP: String = "192.168.99.95"
    @Published var logs: [String] = []
    @Published var cameraReported: Bool?

    private var client: CameraClient?
    private let mjpegClient = CC2MJPEGClient()
    private var loopTask: Task<Void, Never>?

    var activeCamera: CameraProfile? {
        if let id = selectedCameraID, let found = cameras.first(where: { $0.id == id }) {
            return found
        }
        return cameras.first
    }

    var cameraHost: String {
        activeCamera?.ip ?? "192.168.99.46"
    }

    var cameraUser: String {
        activeCamera?.username ?? "admin"
    }

    init() {
        let savedPrinterIP = UserDefaults.standard.string(forKey: "cc2.printerIP") ?? "192.168.99.95"
        self.printerIP = savedPrinterIP
        let loaded = CameraStore.load(defaultPrinterIP: savedPrinterIP)
        self.cameras = loaded
        if let savedID = CameraStore.loadSelectedID(), loaded.contains(where: { $0.id == savedID }) {
            self.selectedCameraID = savedID
        } else {
            self.selectedCameraID = loaded.first?.id
        }
    }

    func start() {
        guard let cam = activeCamera else { return }
        switch cam.brand {
        case .cc2Internal:
            startCC2Stream(camera: cam)
        case .hikvision, .dahua:
            startIPCamera(camera: cam)
        case .customRTSP:
            needsPassword = false
            errorMessage = nil
            startLoop()
        }
    }

    func selectCamera(_ cam: CameraProfile, printerIP: String) {
        self.printerIP = printerIP
        let changed = (selectedCameraID != cam.id)
        selectedCameraID = cam.id
        CameraStore.saveSelectedID(cam.id)
        guard changed || image == nil else { return }
        stop()
        image = nil
        errorMessage = nil
        needsPassword = false
        isPaused = false
        start()
    }

    func saveCamera(_ profile: CameraProfile, activate: Bool, printerIP: String) {
        self.printerIP = printerIP
        if let idx = cameras.firstIndex(where: { $0.id == profile.id }) {
            cameras[idx] = profile
        } else {
            cameras.append(profile)
        }
        CameraStore.save(cameras)
        if activate {
            selectedCameraID = profile.id
            CameraStore.saveSelectedID(profile.id)
            stop()
            image = nil
            errorMessage = nil
            needsPassword = false
            isPaused = false
            start()
        }
    }

    func deleteCamera(id: UUID, printerIP: String) {
        cameras.removeAll { $0.id == id }
        CameraStore.save(cameras)
        if selectedCameraID == id {
            selectedCameraID = cameras.first?.id
            CameraStore.saveSelectedID(selectedCameraID)
            stop()
            image = nil
            errorMessage = nil
            start()
        }
    }

    private func startIPCamera(camera: CameraProfile) {
        let user = camera.username.isEmpty ? "admin" : camera.username
        let pw: String?
        if !camera.password.isEmpty {
            pw = camera.password
        } else {
            pw = KeychainHelper.readPassword(service: "filament-camera", account: user)
        }

        if let pw, !pw.isEmpty {
            needsPassword = false
            configureClient(username: user, password: pw)
            startLoop()
        } else {
            needsPassword = true
            errorMessage = "Enter password for \(camera.name) (\(camera.ip))."
        }
    }

    // MARK: Developer log (CC2 Cam)

    func log(_ text: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        logs.append("[\(f.string(from: Date()))] \(text)")
        if logs.count > 400 { logs.removeFirst(logs.count - 400) }
    }

    func clearLogs() { logs.removeAll() }

    func copyLogs() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logs.joined(separator: "\n"), forType: .string)
    }

    private nonisolated static func runTool(_ path: String, _ args: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do { try proc.run() } catch { return "launch failed: \(error.localizedDescription)" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let out = String(data: data, encoding: .utf8) ?? ""
        return "exit=\(proc.terminationStatus)\n" + out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runDiagnostics(ip: String) {
        log("Printer \(ip) responses:")
        Task.detached { [weak self] in
            var open: [Int] = []
            for port in [80, 554, 1883, 8000, 8080, 9001] {
                let r = CameraViewModel.runTool("/usr/bin/nc", ["-z", "-G", "2", ip, String(port)])
                if r.hasPrefix("exit=0") { open.append(port) }
                await self?.log("port \(port): \(r.hasPrefix("exit=0") ? "open" : "no answer / refused")")
            }
            for (port, path) in [(8080, "/mjpeg"), (80, "/")] where open.contains(port) || port == 8080 {
                let r = CameraViewModel.runTool("/usr/bin/curl", ["--noproxy", "*", "-s", "-i", "-m", "4", "-o", "-", "-r", "0-0", "http://\(ip):\(port)\(path)"])
                if r.hasPrefix("exit=7") {
                    await self?.log("http :\(port)\(path): connection refused (no service)")
                } else {
                    let head = r.split(separator: "\n").dropFirst().prefix(8).filter { $0.hasPrefix("HTTP/") || $0.lowercased().hasPrefix("server:") || $0.lowercased().hasPrefix("content-type:") }
                    await self?.log("http :\(port)\(path): " + head.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: " | "))
                }
            }
            let streamPorts = open.filter { [554, 8000, 8080].contains($0) }
            await self?.log(streamPorts.isEmpty ? "Result: printer exposes no camera/stream port." : "Result: stream port(s) open: \(streamPorts)")
        }
    }

    private func startCC2Stream(camera: CameraProfile) {
        let ip = (camera.ip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? printerIP : camera.ip)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let port = camera.port > 0 ? camera.port : 8080
        guard let url = URL(string: "http://\(ip):\(port)/mjpeg") else {
            errorMessage = "Invalid printer IP"
            return
        }
        let camID = camera.id
        errorMessage = nil
        runDiagnostics(ip: ip)
        mjpegClient.start(
            url: url,
            onFrame: { [weak self] jpegData in
                Task { @MainActor in
                    guard let self, self.selectedCameraID == camID, !self.isPaused else { return }
                    if let img = NSImage(data: jpegData) {
                        if self.image == nil { self.log("First frame received (\(jpegData.count) bytes)") }
                        self.image = img
                        self.lastRawJPEG = jpegData
                        self.lastUpdated = Date()
                        self.errorMessage = nil
                    }
                }
            },
            onError: { [weak self] msg in
                Task { @MainActor in
                    guard let self, self.selectedCameraID == camID else { return }
                    self.errorMessage = msg
                }
            }
        )
    }

    func submitManualPassword() {
        guard !manualPassword.isEmpty, var cam = activeCamera else { return }
        cam.password = manualPassword
        saveCamera(cam, activate: true, printerIP: printerIP)
        manualPassword = ""
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        mjpegClient.stop()
        client = nil
    }

    func togglePause() {
        isPaused.toggle()
        if !isPaused {
            if let cam = activeCamera, cam.brand == .cc2Internal {
                startCC2Stream(camera: cam)
            } else {
                Task { await fetchOnce() }
            }
        } else if activeCamera?.brand == .cc2Internal {
            mjpegClient.stop()
        }
    }

    func refreshNow() {
        if let cam = activeCamera, cam.brand == .cc2Internal {
            startCC2Stream(camera: cam)
        } else {
            Task { await fetchOnce() }
        }
    }

    func saveSnapshot() {
        guard let data = lastRawJPEG else { return }
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        let filename = "printer_cam_\(fmt.string(from: Date())).jpg"
        let url = downloads.appendingPathComponent(filename)
        do {
            try data.write(to: url)
            savedToast = "Saved to Downloads"
            Task {
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                if self.savedToast == "Saved to Downloads" {
                    self.savedToast = nil
                }
            }
        } catch {
            errorMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    private func configureClient(username: String, password: String) {
        client = CameraClient(username: username, password: password)
    }

    private func startLoop() {
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isPaused {
                    await self.fetchOnce()
                }
                let delayNs = UInt64(max(0.25, self.intervalSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: delayNs)
            }
        }
    }

    private func fetchOnce() async {
        guard let cam = activeCamera else { return }
        let started = Date()

        if cam.brand == .customRTSP {
            let rtsp = cam.ffmpegRTSPURL(printerIP: printerIP)
            guard !rtsp.isEmpty else {
                errorMessage = "RTSP URL is empty."
                return
            }
            do {
                let data = try await RTSPGrabber.fetchFrame(rtspURL: rtsp)
                applyFrame(data: data, started: started)
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
            return
        }

        guard let client, let url = cam.httpSnapshotURL() else {
            errorMessage = "Invalid camera IP or credentials."
            return
        }
        do {
            let data = try await client.fetchFrame(from: url)
            applyFrame(data: data, started: started)
        } catch {
            // Fallback to RTSP via ffmpeg if available
            if RTSPGrabber.findFFmpeg() != nil {
                do {
                    let data = try await RTSPGrabber.fetchFrame(rtspURL: cam.ffmpegRTSPURL(printerIP: printerIP))
                    applyFrame(data: data, started: started)
                    return
                } catch {}
            }
            if !Task.isCancelled {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func applyFrame(data: Data, started: Date) {
        guard let img = NSImage(data: data) else {
            errorMessage = "Invalid JPEG frame"
            return
        }
        self.image = img
        self.lastRawJPEG = data
        self.lastUpdated = Date()
        self.latencyMs = Int(Date().timeIntervalSince(started) * 1000)
        self.errorMessage = nil
    }
}

// MARK: - Printer Models (Elegoo Centauri Carbon 2 · Live-Only Telemetry)

struct FilamentSlot: Identifiable, Equatable {
    let id: Int
    var brand: String
    var filamentType: String
    var material: String
    var colorHex: String
    var status: Int
    var minTemp: Int?
    var maxTemp: Int?
    var isActive: Bool

    var isEmptySlot: Bool {
        status == 0 && !isActive
    }

    var shortLabel: String {
        if isEmptySlot { return "Empty" }
        let s = !filamentType.isEmpty ? filamentType : material
        return s.isEmpty ? "—" : s
    }

    var displayName: String {
        if isEmptySlot { return "Empty" }
        return !material.isEmpty ? material : (filamentType.isEmpty ? "Unknown" : filamentType)
    }

    var statusLabel: String {
        if isActive || status == 3 || status == 4 { return "Loaded" }
        if status == 999 { return "Error" }
        if status == 1 || status == 2 { return "Preloaded" }
        if isEmptySlot || status == 0 { return "Empty" }
        return "Standby"
    }

    var statusColor: Color {
        if isActive || status == 3 || status == 4 { return .green }
        if status == 999 { return .red }
        if status == 1 || status == 2 { return .blue }
        if isEmptySlot || status == 0 { return .secondary }
        return .blue
    }
}

struct PrinterFileItem: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let sizeBytes: Int64?
}

struct PrinterStatus {
    var printerName: String?
    var modelName: String?
    var firmwareVersion: String?
    var isOnline: Bool = false
    var state: String?
    var machineStatusCode: Int?
    var progress: Int?
    var filename: String?
    var currentLayer: Int?
    var totalLayer: Int?
    var printDurationSec: Int?
    var remainingTimeSec: Int?
    var nozzleTemp: Double?
    var nozzleTarget: Double?
    var bedTemp: Double?
    var bedTarget: Double?
    var chamberTemp: Double?
    var posX: Double?
    var posY: Double?
    var posZ: Double?
    var speedMode: Int?
    var modelFanPct: Int?
    var auxFanPct: Int?
    var caseFanPct: Int?
    var ledOn: Bool?
    var autoRefill: Bool?
    var exceptions: [Int] = []
    var slots: [FilamentSlot] = []
    var activeTrayId: Int?
    var diskTotalBytes: Int64?
    var diskFreeBytes: Int64?
    var lastUpdate: Date?
    var cameraReported: Bool?
    var currentJobUUID: String = ""

    var hasLiveTelemetry: Bool {
        isOnline && lastUpdate != nil
    }

    var speedModeLabel: String {
        guard let mode = speedMode else { return "N/A" }
        switch mode {
        case 0: return "Silent"
        case 1: return "Balanced"
        case 2: return "Sport"
        case 3: return "Ludicrous"
        default: return "Mode \(mode)"
        }
    }

    /// Official Elegoo Centauri Carbon 2 MQTT machine_status.status codes (0–15)
    static func machineStatusName(_ code: Int) -> String? {
        switch code {
        case 0: return "Initializing"
        case 1: return "Idle"
        case 2: return "Printing"
        case 3: return "Loading Filament"
        case 4: return "Unloading Filament"
        case 5: return "Auto Leveling"
        case 6: return "PID Calibrating"
        case 7: return "Resonance Testing"
        case 8: return "Self Checking"
        case 9: return "Updating"
        case 10: return "Homing"
        case 11: return "File Transferring"
        case 12: return "Creating Timelapse"
        case 13: return "Extruder Operating"
        case 14: return "Emergency Stop"
        case 15: return "Power Loss Recovery"
        default: return nil
        }
    }

    var displayState: String {
        if !isOnline { return "Offline" }
        let raw = (state ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == "paused" { return "Paused" }
        if raw == "pausing" { return "Pausing" }
        if raw == "complete" || raw == "completed" { return "Completed" }
        if let code = machineStatusCode, let official = Self.machineStatusName(code) {
            return official
        }
        if raw == "printing" { return "Printing" }
        if !raw.isEmpty { return raw.capitalized }
        return hasLiveTelemetry ? "Idle" : "Connecting..."
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case status = "Status"
    case filament = "Filament"
    case controls = "Controls"
    case upload = "Upload"
    var id: String { rawValue }
}

// MARK: - Printer ViewModel

@MainActor
final class PrinterViewModel: ObservableObject {
    @Published var status = PrinterStatus()
    @Published var now = Date()

    // LAN MQTT settings
    @Published var printerIP: String
    @Published var printerSN: String
    @Published var accessCode: String
    @Published var mqttConnected = false
    @Published var isConnecting = false
    @Published var isRegistered: Bool? = nil
    @Published var registrationMessage: String?
    @Published var mqttMessage: String?
    @Published var showConnectionPopover = false
    @Published var showDeveloperConsole = false

    // Developer console & real RPC tracking
    @Published var commandHistory: [CommandRecord] = []
    @Published var mqttTraffic: [MQTTLogEntry] = []
    @Published var latestRawStatusJSON: String = ""

    // Control inputs (synced from live printer telemetry once connected)
    @Published var desiredNozzle: Int = 0
    @Published var desiredBed: Int = 0
    @Published var desiredModelFan: Double = 0
    @Published var desiredAuxFan: Double = 0
    @Published var desiredCaseFan: Double = 0
    @Published var jogStepMM: Double = 10
    @Published var controlFeedback: (text: String, isError: Bool)?

    // File upload & on-printer files
    @Published var selectedGcodeURL: URL?
    @Published var selectedGcodeSize: String?
    @Published var selectedGcodeThumbnail: NSImage?
    @Published var activeJobThumbnail: NSImage?
    private var requestedThumbnailForFile: String = ""
    @Published var autoBedLeveling: Bool = false
    @Published var selectedSlot: Int = 0
    @Published var startImmediately: Bool = true
    @Published var isUploading: Bool = false
    @Published var uploadStatus: (text: String, isError: Bool)?
    @Published var localFiles: [PrinterFileItem] = []
    @Published var isLoadingFiles: Bool = false

    private let mqtt = CC2MQTTClient()
    private let fileServer = LocalFileServer()
    private var clockTask: Task<Void, Never>?
    private var syncedControlsOnce = false

    init() {
        let defaults = UserDefaults.standard
        self.printerIP = defaults.string(forKey: "cc2.printerIP") ?? "192.168.99.95"
        self.printerSN = defaults.string(forKey: "cc2.printerSN") ?? "F01GKDF6UJJH577"
        self.accessCode = defaults.string(forKey: "cc2.accessCode") ?? ""

        mqtt.onEvent = { [weak self] event in
            Task { @MainActor in
                self?.handleMQTTEvent(event)
            }
        }
    }

    func start() {
        if !accessCode.isEmpty {
            connectLAN()
        }
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.now = Date()
            }
        }
    }

    func stop() {
        clockTask?.cancel()
        clockTask = nil
        mqtt.disconnect()
        fileServer.stop()
    }

    func connectLAN() {
        let defaults = UserDefaults.standard
        defaults.set(printerIP, forKey: "cc2.printerIP")
        defaults.set(printerSN, forKey: "cc2.printerSN")
        defaults.set(accessCode, forKey: "cc2.accessCode")
        isConnecting = true
        mqttMessage = "Connecting to \(printerIP.trimmingCharacters(in: .whitespacesAndNewlines))..."
        mqtt.connect(
            host: printerIP.trimmingCharacters(in: .whitespacesAndNewlines),
            port: 1883,
            serialNumber: printerSN.trimmingCharacters(in: .whitespacesAndNewlines),
            username: "elegoo",
            accessCode: accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    func disconnectLAN() {
        mqtt.disconnect()
        isConnecting = false
        mqttConnected = false
        isRegistered = nil
        registrationMessage = nil
        syncedControlsOnce = false
        status = PrinterStatus()
        localFiles = []
        latestRawStatusJSON = ""
        activeJobThumbnail = nil
        requestedThumbnailForFile = ""
        mqttMessage = "Disconnected"
    }

    func openElegooSlicer() {
        let appURL = URL(fileURLWithPath: "/Applications/ElegooSlicer.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - Tracked RPC Controls (No Optimistic Fake Updates)

    @discardableResult
    func sendTrackedCommand(method: Int, params: [String: Any] = [:], label: String, refreshStatusOnSuccess: Bool = true) -> Int? {
        guard requireMQTT() else { return nil }
        let (id, json) = mqtt.sendCommand(method: method, params: params)
        let record = CommandRecord(
            id: id,
            method: method,
            label: label,
            requestJSON: json,
            sentAt: Date()
        )
        commandHistory.insert(record, at: 0)
        if commandHistory.count > 100 { commandHistory.removeLast(commandHistory.count - 100) }
        controlFeedback = ("Sending: \(label)...", false)

        // 5-second timeout if printer never sends api_response for this id
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard let idx = self.commandHistory.firstIndex(where: { $0.id == id }),
                  case .pending = self.commandHistory[idx].outcome else { return }
            self.commandHistory[idx].outcome = .timedOut
            let hint = (self.isRegistered == false)
                ? " (Control session rejected — max 2 LAN clients)"
                : ""
            self.flashControl("\(label): No response (5s timeout)\(hint)", isError: true)
        }
        return id
    }

    func pausePrint() {
        sendTrackedCommand(method: 1021, label: "Pause Print")
    }

    func resumePrint() {
        sendTrackedCommand(method: 1023, label: "Resume Print")
    }

    func stopPrint() {
        sendTrackedCommand(method: 1022, label: "Stop Print")
    }

    func emergencyStop() {
        sendTrackedCommand(method: 1007, label: "Emergency Stop")
    }

    func homeAxes(_ axes: String = "xyz") {
        sendTrackedCommand(method: 1026, params: ["homed_axes": axes.lowercased()], label: "Home \(axes.uppercased())")
    }

    func moveAxis(_ axis: String, distance: Double) {
        let sign = distance >= 0 ? "+" : ""
        sendTrackedCommand(method: 1027, params: ["axes": axis.lowercased(), "distance": distance], label: "Move \(axis.uppercased()) \(sign)\(Int(distance))mm")
    }

    func runCalibration(_ method: Int, label: String) {
        sendTrackedCommand(method: method, params: [:], label: label)
    }

    func enableInternalWebcam(_ enable: Bool) {
        sendTrackedCommand(method: 1042, params: ["enable": enable], label: enable ? "Enable Webcam" : "Disable Webcam")
        if enable {
            sendTrackedCommand(method: 1054, params: ["Enable": 1], label: "Start Video Stream")
        }
    }

    // MARK: - 4-Slot CANVAS Filament APIs (2001-2005)

    func refreshCanvasStatus() {
        sendTrackedCommand(method: 2005, params: [:], label: "Refresh CANVAS")
        mqtt.sendCommand(method: 1002, params: [:])
    }

    func loadCanvasSlot(_ slot: Int) {
        let clamped = min(3, max(0, slot))
        sendTrackedCommand(method: 2001, params: ["canvas_id": 0, "tray_id": clamped], label: "Load Slot A\(clamped + 1)")
    }

    func unloadCanvasSlot(_ slot: Int) {
        let clamped = min(3, max(0, slot))
        sendTrackedCommand(method: 2002, params: ["canvas_id": 0, "tray_id": clamped], label: "Unload Slot A\(clamped + 1)")
    }

    func setCanvasFilamentInfo(slot: Int, brand: String, type: String, name: String, colorHex: String, minTemp: Int, maxTemp: Int) {
        let clamped = min(3, max(0, slot))
        var cleanColor = colorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanColor.hasPrefix("#") && (cleanColor.count == 6 || cleanColor.count == 3) {
            cleanColor = "#" + cleanColor
        }
        if cleanColor.isEmpty { cleanColor = "#16803C" }
        sendTrackedCommand(method: 2003, params: [
            "canvas_id": 0,
            "tray_id": clamped,
            "brand": brand.isEmpty ? "ELEGOO" : brand,
            "filament_type": type.isEmpty ? "PLA" : type,
            "filament_name": name.isEmpty ? type : name,
            "filament_code": "",
            "filament_color": cleanColor,
            "filament_min_temp": minTemp,
            "filament_max_temp": maxTemp
        ], label: "Edit Slot A\(clamped + 1)")
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            self.mqtt.sendCommand(method: 2005, params: [:])
        }
    }

    func setAutoRefill(_ enabled: Bool) {
        sendTrackedCommand(method: 2004, params: ["auto_refill": enabled], label: "Auto-Refill \(enabled ? "ON" : "OFF")")
    }

    // MARK: - On-Printer Files APIs (1044, 1047, 1048, 1020)

    func refreshLocalFiles() {
        guard requireMQTT() else { return }
        isLoadingFiles = true
        sendTrackedCommand(method: 1044, params: ["storage_media": "local", "offset": 0, "limit": 50], label: "List Local Files")
        mqtt.sendCommand(method: 1048, params: [:])
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.isLoadingFiles = false
        }
    }

    func startLocalFile(_ filename: String) {
        sendTrackedCommand(method: 1020, params: [
            "file_name": filename,
            "filename": filename,
            "storage_media": "local",
            "config": [
                "auto_bed_leveling": autoBedLeveling,
                "bed_level_force": false,
                "delay_video": false,
                "slot_map": [["canvas_id": 0, "t": 0, "tray_id": selectedSlot]]
            ]
        ], label: "Start \(filename)")
    }

    func deleteLocalFile(_ filename: String) {
        sendTrackedCommand(method: 1047, params: [
            "storage_media": "local",
            "file_path": [filename]
        ], label: "Delete \(filename)")
    }

    func setSpeedMode(_ mode: Int) {
        let names = ["Silent", "Balanced", "Sport", "Ludicrous"]
        let label = (0..<names.count).contains(mode) ? names[mode] : "Mode \(mode)"
        sendTrackedCommand(method: 1031, params: ["mode": mode], label: "Speed: \(label)")
    }

    func toggleLight(_ on: Bool) {
        sendTrackedCommand(method: 1029, params: ["power": on ? 1 : 0], label: "Overhead Light \(on ? "ON" : "OFF")")
    }

    func applyTemperatures(nozzle: Int? = nil, bed: Int? = nil) {
        let n = min(320, max(0, nozzle ?? desiredNozzle))
        let b = min(110, max(0, bed ?? desiredBed))
        desiredNozzle = n
        desiredBed = b
        sendTrackedCommand(method: 1028, params: ["extruder": n, "heater_bed": b], label: "Temp \(n)° / \(b)°C")
    }

    func applyFans() {
        sendTrackedCommand(method: 1030, params: [
            "fan": Int(round((desiredModelFan / 100.0) * 255.0)),
            "aux_fan": Int(round((desiredAuxFan / 100.0) * 255.0)),
            "box_fan": Int(round((desiredCaseFan / 100.0) * 255.0))
        ], label: "Set Fans")
    }

    // MARK: - G-code Upload

    func chooseGcodeFile() {
        let panel = NSOpenPanel()
        panel.title = "Select G-code File"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let gcodeType = UTType(filenameExtension: "gcode") {
            panel.allowedContentTypes = [gcodeType]
        }
        if panel.runModal() == .OK, let url = panel.url {
            setSelectedFile(url)
        }
    }

    func setSelectedFile(_ url: URL) {
        selectedGcodeURL = url
        uploadStatus = nil
        selectedGcodeThumbnail = Self.extractGcodeThumbnail(from: url)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? Int64 {
            let fmt = ByteCountFormatter()
            fmt.countStyle = .file
            selectedGcodeSize = fmt.string(fromByteCount: size)
        } else {
            selectedGcodeSize = nil
        }
    }

    func clearSelectedFile() {
        selectedGcodeURL = nil
        selectedGcodeSize = nil
        selectedGcodeThumbnail = nil
        uploadStatus = nil
    }

    /// Parses embedded PNG/JPEG thumbnail from ElegooSlicer/OrcaSlicer .gcode header
    private static func extractGcodeThumbnail(from url: URL) -> NSImage? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        // Read first 512 KB (thumbnails are always in the header)
        let data = fh.readData(ofLength: 512 * 1024)
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else { return nil }
        var bestImage: NSImage?
        var capturing = false
        var b64Lines: [String] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("; thumbnail begin") || line.hasPrefix("; thumbnail_JPG begin") {
                capturing = true
                b64Lines.removeAll(keepingCapacity: true)
            } else if line.hasPrefix("; thumbnail end") || line.hasPrefix("; thumbnail_JPG end") {
                capturing = false
                let joined = b64Lines.joined()
                if let imgData = Data(base64Encoded: joined), let img = NSImage(data: imgData) {
                    if bestImage == nil || img.size.width > (bestImage?.size.width ?? 0) {
                        bestImage = img
                    }
                }
            } else if capturing && line.hasPrefix(";") {
                let cleaned = line.dropFirst().trimmingCharacters(in: .whitespaces)
                b64Lines.append(cleaned)
            }
        }
        return bestImage
    }

    func uploadAndMaybePrint() {
        guard requireMQTT() else { return }
        guard let url = selectedGcodeURL else { return }
        isUploading = true
        uploadStatus = ("Preparing transfer...", false)

        Task {
            do {
                let (fileURLString, md5) = try fileServer.startServing(fileURL: url)
                let filename = url.lastPathComponent
                uploadStatus = ("Sending \(filename)...", false)

                mqtt.sendCommand(method: 1300, params: [
                    "fileName": filename,
                    "fileUrl": fileURLString,
                    "md5": md5
                ])

                if startImmediately {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    uploadStatus = ("Starting print...", false)
                    mqtt.sendCommand(method: 1020, params: [
                        "file_name": filename,
                        "config": [
                            "auto_bed_leveling": autoBedLeveling,
                            "bed_level_force": false,
                            "delay_video": false,
                            "slot_map": [["canvas_id": 0, "t": 0, "tray_id": selectedSlot]]
                        ]
                    ])
                    uploadStatus = ("Started \(filename)", false)
                } else {
                    uploadStatus = ("Uploaded \(filename)", false)
                }
                isUploading = false

                try? await Task.sleep(nanoseconds: 30_000_000_000)
                fileServer.stop()
            } catch {
                isUploading = false
                uploadStatus = (error.localizedDescription, true)
            }
        }
    }

    var isPrinterConnected: Bool {
        mqttConnected && status.isOnline
    }

    var hasActiveJob: Bool {
        guard isPrinterConnected, status.hasLiveTelemetry else { return false }
        let s = (status.state ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s == "printing" || s == "paused" || s == "pausing" || s == "resuming" {
            return true
        }
        if status.machineStatusCode == 2 {
            return true
        }
        if let fn = status.filename, !fn.isEmpty, (status.remainingTimeSec ?? 0) > 0 {
            return true
        }
        return false
    }

    private func requireMQTT() -> Bool {
        if !isPrinterConnected {
            flashControl("Printer is offline. Connect over LAN first.", isError: true)
            showConnectionPopover = true
            return false
        }
        return true
    }

    private func flashControl(_ text: String, isError: Bool = false) {
        controlFeedback = (text, isError)
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if self.controlFeedback?.text == text {
                self.controlFeedback = nil
            }
        }
    }

    // MARK: - MQTT Handling

    private func handleMQTTEvent(_ event: CC2MQTTClient.ConnectionEvent) {
        switch event {
        case .connected:
            isConnecting = false
            mqttConnected = true
            isRegistered = nil
            registrationMessage = nil
            mqttMessage = "Connected"
            status.isOnline = true
            showConnectionPopover = false
            flashControl("Connected to MQTT broker")
        case .registered(let ok, _, let msg):
            isRegistered = ok
            registrationMessage = msg
            if ok {
                flashControl("Control session registered")
            } else if let msg {
                flashControl(msg, isError: true)
            }
        case .disconnected(let reason):
            isConnecting = false
            mqttConnected = false
            isRegistered = nil
            registrationMessage = nil
            syncedControlsOnce = false
            status = PrinterStatus()
            localFiles = []
            latestRawStatusJSON = ""
            activeJobThumbnail = nil
            requestedThumbnailForFile = ""
            mqttMessage = reason ?? "Disconnected"
        case .rawTraffic(let dir, let topic, let payloadText):
            mqttTraffic.insert(MQTTLogEntry(timestamp: Date(), direction: dir, topic: topic, payload: payloadText), at: 0)
            if mqttTraffic.count > 300 { mqttTraffic.removeLast(mqttTraffic.count - 300) }
        case .message(let topic, let payload):
            guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return }
            if topic.hasSuffix("/api_status") {
                if let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                   let str = String(data: pretty, encoding: .utf8) {
                    latestRawStatusJSON = str
                }
                let body = (obj["result"] as? [String: Any]) ?? obj
                applyStatusDict(body, timestamp: Date())
            } else if topic.hasSuffix("/api_response") {
                let rawResp: String
                if let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                   let str = String(data: pretty, encoding: .utf8) {
                    rawResp = str
                } else {
                    rawResp = String(data: payload, encoding: .utf8) ?? "{}"
                }

                let respId = obj["id"] as? Int
                let resultDict = obj["result"] as? [String: Any]
                let errCode = (resultDict?["error_code"] as? Int)
                    ?? (obj["error_code"] as? Int)
                    ?? (obj["code"] as? Int)
                    ?? 0
                let errMsg = (resultDict?["message"] as? String)
                    ?? (obj["message"] as? String)
                    ?? CC2ErrorCodes.describe(errCode)

                if let respId, let idx = commandHistory.firstIndex(where: { $0.id == respId }) {
                    let latencyMs = max(1, Int(Date().timeIntervalSince(commandHistory[idx].sentAt) * 1000))
                    commandHistory[idx].responseJSON = rawResp
                    let label = commandHistory[idx].label
                    if errCode == 0 {
                        commandHistory[idx].outcome = .succeeded(code: 0, latencyMs: latencyMs)
                        flashControl("\(label) · OK (\(latencyMs)ms)")
                        // Trigger fresh live status so UI updates from actual hardware state
                        if commandHistory[idx].method != 1002 && commandHistory[idx].method != 2005 {
                            mqtt.sendCommand(method: 1002, params: [:])
                        }
                    } else {
                        commandHistory[idx].outcome = .failed(code: errCode, message: errMsg, latencyMs: latencyMs)
                        flashControl("\(label) · Error \(errCode): \(errMsg)", isError: true)
                    }
                } else if errCode != 0 {
                    flashControl("Printer error \(errCode): \(errMsg)", isError: true)
                }

                if let resultDict {
                    // Check for base64 thumbnail returned by method 1045 (GET_FILE_THUMBNAIL)
                    if let thumbB64 = (resultDict["thumbnail"] as? String) ?? (resultDict["data"] as? String) ?? (resultDict["image"] as? String),
                       !thumbB64.isEmpty {
                        let cleaned = thumbB64.components(separatedBy: ",").last ?? thumbB64
                        if let imgData = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters),
                           let img = NSImage(data: imgData) {
                            activeJobThumbnail = img
                        }
                    }
                    applyStatusDict(resultDict, timestamp: Date())
                }
            }
        }
    }

    // MARK: - Status Parsing

    private func applyStatusDict(_ obj: [String: Any], timestamp: Date) {
        status.isOnline = true
        status.lastUpdate = timestamp

        // Attributes (method 1001)
        if let name = obj["name"] as? String, !name.isEmpty { status.printerName = name }
        else if let host = obj["hostname"] as? String, !host.isEmpty { status.printerName = host }
        if let model = obj["model"] as? String, !model.isEmpty { status.modelName = model }
        if let fw = obj["firmware_version"] as? String, !fw.isEmpty { status.firmwareVersion = fw }
        else if let fw = obj["version"] as? String, !fw.isEmpty { status.firmwareVersion = fw }

        // Disk capacity (method 1048)
        if let total = int64(obj["total"] ?? obj["total_size"] ?? obj["capacity"]) { status.diskTotalBytes = total }
        if let free = int64(obj["free"] ?? obj["free_size"] ?? obj["available"]) { status.diskFreeBytes = free }

        // Local file list (method 1044)
        if let rawList = (obj["file_list"] ?? obj["files"] ?? obj["list"]) as? [[String: Any]] {
            isLoadingFiles = false
            localFiles = rawList.compactMap { item in
                let name = (item["name"] as? String) ?? (item["filename"] as? String) ?? (item["file_name"] as? String) ?? ""
                guard !name.isEmpty else { return nil }
                let size = int64(item["size"] ?? item["file_size"])
                return PrinterFileItem(name: name, sizeBytes: size)
            }
        } else if let rawNames = (obj["file_list"] ?? obj["files"] ?? obj["list"]) as? [String] {
            isLoadingFiles = false
            localFiles = rawNames.filter { !$0.isEmpty }.map { PrinterFileItem(name: $0, sizeBytes: nil) }
        }

        if let prog = obj["progress"] as? Int { status.progress = prog }
        if let code = obj["status"] as? Int { status.machineStatusCode = code }
        if let exc = obj["exception_status"] as? [Int] { status.exceptions = exc }

        if let ms = obj["machine_status"] as? [String: Any] {
            if let prog = ms["progress"] as? Int { status.progress = prog }
            if let code = ms["status"] as? Int { status.machineStatusCode = code }
            if let exc = ms["exception_status"] as? [Int] { status.exceptions = exc }
        }
        if let ps = obj["print_status"] as? [String: Any] {
            if let uuid = ps["uuid"] as? String {
                if !uuid.isEmpty && uuid != status.currentJobUUID {
                    status.currentJobUUID = uuid
                    status.totalLayer = nil
                } else if uuid.isEmpty {
                    status.currentJobUUID = ""
                }
            }
            if let fn = ps["filename"] as? String {
                status.filename = fn
                if !fn.isEmpty && fn != requestedThumbnailForFile && mqttConnected {
                    requestedThumbnailForFile = fn
                    activeJobThumbnail = nil
                    mqtt.sendCommand(method: 1045, params: ["storage_media": "local", "file_name": fn])
                } else if fn.isEmpty {
                    requestedThumbnailForFile = ""
                    activeJobThumbnail = nil
                }
            }
            if let st = ps["state"] as? String { status.state = st }
            if let cl = ps["current_layer"] as? Int { status.currentLayer = cl }
            if let tl = ps["total_layer"] as? Int { status.totalLayer = tl }
            if let dur = ps["print_duration"] as? Int { status.printDurationSec = dur }
            if let rem = ps["remaining_time_sec"] as? Int { status.remainingTimeSec = rem }
        }
        if let ex = obj["extruder"] as? [String: Any] {
            if let t = number(ex["temperature"]) { status.nozzleTemp = t }
            if let t = number(ex["target"]) { status.nozzleTarget = t }
        }
        if let hb = obj["heater_bed"] as? [String: Any] {
            if let t = number(hb["temperature"]) { status.bedTemp = t }
            if let t = number(hb["target"]) { status.bedTarget = t }
        }
        if let zt = obj["ztemperature_sensor"] as? [String: Any], let t = number(zt["temperature"]) {
            status.chamberTemp = t
        }
        if let gm = obj["gcode_move"] as? [String: Any] {
            if let x = number(gm["x"]) { status.posX = x }
            if let y = number(gm["y"]) { status.posY = y }
            if let z = number(gm["z"]) { status.posZ = z }
            if let sm = gm["speed_mode"] as? Int { status.speedMode = sm }
        }
        if let fans = obj["fans"] as? [String: Any] {
            if let f = fans["fan"] as? [String: Any], let sp = number(f["speed"]) {
                status.modelFanPct = Int(round((sp / 255.0) * 100.0))
            }
            if let f = fans["aux_fan"] as? [String: Any], let sp = number(f["speed"]) {
                status.auxFanPct = Int(round((sp / 255.0) * 100.0))
            }
            if let f = fans["box_fan"] as? [String: Any], let sp = number(f["speed"]) {
                status.caseFanPct = Int(round((sp / 255.0) * 100.0))
            }
        }
        if let ext = obj["external_device"] as? [String: Any], let cam = ext["camera"] as? Bool {
            status.cameraReported = cam
        }
        if let led = obj["led"] as? [String: Any], let st = led["status"] as? Int {
            status.ledOn = (st != 0)
        }

        // CANVAS 4-slot status (from api_status canvas_info OR method 2005 response)
        let canvasContainer = (obj["canvas_info"] as? [String: Any]) ?? (obj["canvas_list"] != nil ? obj : nil)
        if let ci = canvasContainer {
            if let ar = ci["auto_refill"] as? Bool {
                status.autoRefill = ar
            } else if let arInt = ci["auto_refill"] as? Int {
                status.autoRefill = (arInt != 0)
            }
            let activeTray = (ci["active_tray_id"] as? Int) ?? status.activeTrayId
            status.activeTrayId = activeTray
            if let list = ci["canvas_list"] as? [[String: Any]],
               let first = list.first,
               let trays = first["tray_list"] as? [[String: Any]] {
                status.slots = trays.compactMap { tray in
                    guard let id = tray["tray_id"] as? Int else { return nil }
                    let brand = (tray["brand"] as? String) ?? ""
                    let name = (tray["filament_name"] as? String) ?? ""
                    let type = (tray["filament_type"] as? String) ?? ""
                    let material = !name.isEmpty ? name : type
                    let hex = (tray["filament_color"] as? String) ?? ""
                    let st = (tray["status"] as? Int) ?? 0
                    let minT = tray["filament_min_temp"] as? Int
                    let maxT = tray["filament_max_temp"] as? Int
                    return FilamentSlot(
                        id: id,
                        brand: brand,
                        filamentType: type,
                        material: material,
                        colorHex: hex,
                        status: st,
                        minTemp: minT,
                        maxTemp: maxT,
                        isActive: id == (activeTray ?? -1)
                    )
                }.sorted { $0.id < $1.id }
            }
        }

        if !syncedControlsOnce && (status.nozzleTarget != nil || status.bedTarget != nil || status.modelFanPct != nil) {
            syncedControlsOnce = true
            if let nt = status.nozzleTarget { desiredNozzle = Int(round(nt)) }
            if let bt = status.bedTarget { desiredBed = Int(round(bt)) }
            if let mf = status.modelFanPct { desiredModelFan = Double(mf) }
            if let af = status.auxFanPct { desiredAuxFan = Double(af) }
            if let cf = status.caseFanPct { desiredCaseFan = Double(cf) }
            if let active = status.activeTrayId, active >= 0 { selectedSlot = active }
        }
    }

    private func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    private func int64(_ value: Any?) -> Int64? {
        if let i = value as? Int64 { return i }
        if let i = value as? Int { return Int64(i) }
        if let d = value as? Double { return Int64(d) }
        return nil
    }
}

// MARK: - Helpers

func formatDuration(_ seconds: Int) -> String {
    if seconds <= 0 { return "0m" }
    let h = seconds / 3600
    let m = (seconds % 3600) / 60
    if h > 0 { return "\(h)h \(m)m" }
    return "\(m)m"
}

func colorFromHex(_ hex: String) -> Color {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return Color.gray }
    return Color(
        red: Double((value >> 16) & 0xFF) / 255.0,
        green: Double((value >> 8) & 0xFF) / 255.0,
        blue: Double(value & 0xFF) / 255.0
    )
}

// MARK: - Root Layout

struct ContentView: View {
    @ObservedObject var camera: CameraViewModel
    @ObservedObject var printer: PrinterViewModel
    @State private var selectedTab: InspectorTab = .status

    var body: some View {
        HSplitView {
            CameraCanvas(camera: camera, printerIP: printer.printerIP)
                .frame(minWidth: 520, idealWidth: 780, maxWidth: .infinity, maxHeight: .infinity)

            InspectorView(printer: printer, selectedTab: $selectedTab)
                .frame(minWidth: 360, idealWidth: 380, maxWidth: 440, maxHeight: .infinity)
        }
        .ignoresSafeArea(.all, edges: .top)
        .onReceive(printer.$status.map(\.cameraReported).removeDuplicates()) { value in
            camera.cameraReported = value
            if let value { camera.log("Printer reports external_device.camera = \(value)") }
        }
    }
}

// MARK: - Left: Full-Bleed Camera Canvas

struct CameraCanvas: View {
    @ObservedObject var camera: CameraViewModel
    let printerIP: String
    @State private var isHovering = false

    private var timeFormatter: DateFormatter {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }

    private var dotColor: Color {
        if camera.isPaused { return .orange }
        if camera.errorMessage != nil { return .red }
        return camera.image != nil ? .green : .secondary
    }

    var body: some View {
        ZStack {
            Color.black

            if let nsImage = camera.image {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: camera.fillMode ? .fill : .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else if camera.activeCamera?.brand == .cc2Internal {
                DeveloperLogView(camera: camera)
            } else if camera.needsPassword {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "video.badge.checkmark")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundColor(.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("External Camera Sign In")
                                .font(.system(size: 20, weight: .semibold))
                            Text("\(camera.cameraHost) · user: \(camera.cameraUser)")
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Camera Password")
                            .font(.system(size: 14, weight: .medium))
                        TextField("Enter camera password", text: $camera.manualPassword)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 16, design: .monospaced))
                            .controlSize(.large)
                            .onSubmit { camera.submitManualPassword() }
                    }

                    if let err = camera.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        Spacer()
                        Button("Connect Camera") { camera.submitManualPassword() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(camera.manualPassword.isEmpty)
                    }
                }
                .padding(28)
                .frame(width: 440)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )
            } else {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(camera.errorMessage ?? "Connecting...")
                        .font(.callout)
                        .foregroundColor(.secondary)
                }
            }

            // Floating HUD (top-right live badge + bottom-center controls)
            VStack {
                HStack {
                    Spacer()
                    HStack(spacing: 7) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                        Text(camera.isPaused ? "Paused" : "Live")
                            .font(.system(size: 11, weight: .medium))
                        if let updated = camera.lastUpdated {
                            Text(timeFormatter.string(from: updated))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                .padding(.top, 14)
                .padding(.trailing, 16)

                Spacer()

                if let toast = camera.savedToast {
                    Text(toast)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 8)
                }

                // Quiet glass control pill
                HStack(spacing: 4) {
                    // Dynamic Camera Switcher (Hikvision / Dahua / CC2 / Custom)
                    ForEach(camera.cameras) { cam in
                        let active = camera.selectedCameraID == cam.id
                        Button(action: { camera.selectCamera(cam, printerIP: printerIP) }) {
                            Text(cam.name)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundColor(active ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(active ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    QuietIconButton(icon: "plus.circle", help: "Manage Cameras (Hikvision / Dahua / RTSP)") {
                        camera.showCameraManager = true
                    }

                    Divider().frame(height: 14).padding(.horizontal, 4)

                    if camera.activeCamera?.brand != .cc2Internal {
                        ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { sec in
                            let active = camera.intervalSeconds == sec
                            Button(action: { camera.intervalSeconds = sec }) {
                                Text(sec == 0.5 ? "0.5s" : "\(Int(sec))s")
                                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? .primary : .secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(active ? Color.white.opacity(0.16) : Color.clear, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Divider().frame(height: 14).padding(.horizontal, 4)
                    }

                    QuietIconButton(icon: camera.isPaused ? "play.fill" : "pause.fill", help: camera.isPaused ? "Resume" : "Pause") {
                        camera.togglePause()
                    }
                    QuietIconButton(icon: "arrow.clockwise", help: "Refresh") {
                        camera.refreshNow()
                    }
                    QuietIconButton(
                        icon: camera.fillMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        help: camera.fillMode ? "Fit" : "Fill"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) { camera.fillMode.toggle() }
                    }
                    QuietIconButton(icon: "camera", help: "Save Snapshot", disabled: camera.lastRawJPEG == nil) {
                        camera.saveSnapshot()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .opacity(isHovering || camera.isPaused || camera.image == nil ? 1.0 : 0.45)
                .padding(.bottom, 16)
            }
        }
        .sheet(isPresented: $camera.showCameraManager) {
            CameraManagerSheet(camera: camera, printerIP: printerIP, isPresented: $camera.showCameraManager)
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.2)) { isHovering = hovering }
        }
    }
}

struct DeveloperLogView: View {
    @ObservedObject var camera: CameraViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("CC2 Camera · Developer Log")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Retry") { camera.refreshNow() }
                Button("Copy") { camera.copyLogs() }
                Button("Clear") { camera.clearLogs() }
            }
            .controlSize(.small)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(camera.logs.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(line.contains("ERROR") || line.contains("closed") ? .orange : .primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(idx)
                        }
                    }
                }
                .onChange(of: camera.logs.count) { _ in
                    proxy.scrollTo(camera.logs.count - 1, anchor: .bottom)
                }
            }
        }
        .padding(16)
        .padding(.top, 24)
        .padding(.bottom, 56)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.92))
    }
}

struct QuietIconButton: View {
    let icon: String
    let help: String
    var disabled: Bool = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(disabled ? .secondary.opacity(0.35) : .primary)
                .frame(width: 26, height: 26)
                .background(hovering && !disabled ? Color.white.opacity(0.14) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
        .onHover { hovering = $0 }
    }
}

// MARK: - Right: Apple HIG Minimalist Inspector

struct InspectorView: View {
    @ObservedObject var printer: PrinterViewModel
    @Binding var selectedTab: InspectorTab
    @State private var showMCPPopover = false

    private var stateColor: Color {
        if !printer.status.isOnline { return .red }
        switch printer.status.displayState.lowercased() {
        case "printing": return .green
        case "paused", "pausing": return .orange
        case "error", "emergency stop": return .red
        default: return .secondary
        }
    }

    private var footerSync: String {
        guard printer.mqttConnected else { return "LAN disconnected" }
        guard let ts = printer.status.lastUpdate else { return "LAN connected" }
        let sec = max(0, Int(printer.now.timeIntervalSince(ts)))
        if sec < 60 { return "LAN · \(sec)s ago" }
        return "LAN · \(sec / 60)m ago"
    }

    var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow)

            VStack(spacing: 0) {
                // Header
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(printer.status.printerName ?? "Centauri Carbon 2")
                                .font(.system(size: 17, weight: .semibold))
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(stateColor)
                                    .frame(width: 6, height: 6)
                                Text("\(printer.status.displayState) · \(printer.status.modelName ?? "Elegoo Centauri Carbon 2")")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Spacer()

                        Button(action: { printer.showConnectionPopover = true }) {
                            Image(systemName: printer.mqttConnected ? "wifi" : "wifi.slash")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(printer.mqttConnected ? .green : .secondary)
                                .frame(width: 28, height: 28)
                                .background(Color.primary.opacity(0.06), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Printer LAN Connection")
                        .sheet(isPresented: $printer.showConnectionPopover) {
                            LANConnectionSheet(printer: printer)
                        }
                    }

                    // Native macOS Segmented Control
                    Picker("", selection: $selectedTab) {
                        ForEach(InspectorTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 14)

                Divider().opacity(0.35)

                // Content
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        if !printer.isPrinterConnected {
                            MinimalLANNotice(printer: printer)
                        }

                        if printer.isRegistered == false, let regMsg = printer.registrationMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.octagon.fill")
                                    .foregroundColor(.red)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Control Session Rejected")
                                        .font(.caption.weight(.semibold))
                                    Text(regMsg)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Button("Console") { printer.showDeveloperConsole = true }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if let fb = printer.controlFeedback {
                            HStack(spacing: 8) {
                                Image(systemName: fb.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                    .foregroundColor(fb.isError ? .orange : .green)
                                Text(fb.text)
                                    .font(.caption.weight(.medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                                Button("Details") { printer.showDeveloperConsole = true }
                                    .buttonStyle(.plain)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.accentColor)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background((fb.isError ? Color.orange : Color.green).opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundColor(.primary)
                        }

                        if !printer.status.exceptions.isEmpty {
                            let codes = printer.status.exceptions.map(String.init).joined(separator: ", ")
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.red)
                                Text("Printer alert \(codes)")
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        }

                        switch selectedTab {
                        case .status:
                            MinimalStatusTab(printer: printer, selectedTab: $selectedTab)
                        case .filament:
                            MinimalFilamentTab(printer: printer)
                        case .controls:
                            MinimalControlsTab(printer: printer)
                        case .upload:
                            MinimalFilesTab(printer: printer)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 20)
                }

                Divider().opacity(0.35)

                // Quiet Footer
                HStack(spacing: 12) {
                    Text(footerSync)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Console") {
                        printer.showDeveloperConsole = true
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
                    .help("Open Developer Console (RPC & MQTT Inspector)")
                    .sheet(isPresented: $printer.showDeveloperConsole) {
                        DeveloperConsoleSheet(printer: printer, isPresented: $printer.showDeveloperConsole)
                    }
                    Button("MCP") {
                        showMCPPopover.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
                    .help("MCP Server Configuration for AI Assistants")
                    .popover(isPresented: $showMCPPopover, arrowEdge: .top) {
                        MCPConfigPopover()
                    }
                    Button("ElegooSlicer") {
                        printer.openElegooSlicer()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
        }
    }
}

// MARK: - Status Tab (Borderless Apple HIG Hierarchy)

struct MinimalStatusTab: View {
    @ObservedObject var printer: PrinterViewModel
    @Binding var selectedTab: InspectorTab
    @State private var confirmStop = false

    private var etaText: String {
        guard printer.status.hasLiveTelemetry, let rem = printer.status.remainingTimeSec, rem > 0 else { return "N/A" }
        let eta = printer.now.addingTimeInterval(TimeInterval(rem))
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: eta)
    }

    private var jobTitleText: String {
        guard printer.status.hasLiveTelemetry else { return "N/A" }
        if let fn = printer.status.filename, !fn.isEmpty { return fn }
        return "No active job"
    }

    private var progressText: String {
        guard printer.status.hasLiveTelemetry, let p = printer.status.progress else { return "N/A" }
        return "\(p)%"
    }

    private var remainingText: String {
        guard printer.status.hasLiveTelemetry, let rem = printer.status.remainingTimeSec, rem > 0 else { return "N/A" }
        return "~\(formatDuration(rem)) left"
    }

    private var layerText: String {
        guard printer.status.hasLiveTelemetry, let cur = printer.status.currentLayer else { return "N/A" }
        if let tot = printer.status.totalLayer, tot > 0 {
            return "\(cur) / \(tot)"
        }
        return "\(cur)"
    }

    private var elapsedText: String {
        guard printer.status.hasLiveTelemetry, let dur = printer.status.printDurationSec else { return "N/A" }
        return formatDuration(dur)
    }

    private var positionText: String {
        guard printer.status.hasLiveTelemetry,
              let x = printer.status.posX,
              let y = printer.status.posY,
              let z = printer.status.posZ else { return "N/A" }
        return String(format: "X %.1f  Y %.1f  Z %.2f", x, y, z)
    }

    private var fansText: String {
        guard printer.status.hasLiveTelemetry,
              let m = printer.status.modelFanPct,
              let a = printer.status.auxFanPct,
              let c = printer.status.caseFanPct else { return "N/A" }
        return "Model \(m)% · Aux \(a)% · Case \(c)%"
    }

    private var storageText: String {
        guard printer.status.hasLiveTelemetry,
              let free = printer.status.diskFreeBytes,
              let total = printer.status.diskTotalBytes, total > 0 else { return "N/A" }
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        return "\(fmt.string(fromByteCount: free)) free / \(fmt.string(fromByteCount: total))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if printer.hasActiveJob {
                // ACTIVE PRINT JOB DESIGN
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 10) {
                        if let thumb = printer.activeJobThumbnail, printer.status.hasLiveTelemetry {
                            Image(nsImage: thumb)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(printer.status.displayState.lowercased() == "paused" ? Color.orange : Color.green)
                                    .frame(width: 7, height: 7)
                                Text(printer.status.displayState.uppercased())
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.7)
                                    .foregroundColor(printer.status.displayState.lowercased() == "paused" ? .orange : .green)
                            }
                            Text(jobTitleText)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.primary)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .help(printer.status.filename ?? "")
                        }
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text(progressText)
                            .font(.system(size: 44, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(remainingText)
                                .font(.system(size: 14, weight: .medium))
                                .monospacedDigit()
                            Text("ETA \(etaText)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                    }

                    // Active progress bar
                    GeometryReader { geo in
                        let pct = min(1.0, max(0.0, Double(printer.status.progress ?? 0) / 100.0))
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.12))
                            Capsule()
                                .fill(printer.status.displayState.lowercased() == "paused" ? Color.orange : Color.accentColor)
                                .frame(width: max(4, geo.size.width * pct))
                        }
                    }
                    .frame(height: 6)

                    // Key Metrics Row
                    HStack {
                        StatColumn(label: "Layer", value: layerText)
                        Spacer()
                        StatColumn(label: "Elapsed", value: elapsedText)
                        Spacer()
                        StatColumn(label: "Speed", value: printer.status.speedModeLabel, alignment: .trailing)
                    }
                    .padding(.top, 2)

                    // Active Print Action Buttons
                    HStack(spacing: 10) {
                        if printer.status.displayState.lowercased() == "paused" {
                            Button(action: { printer.resumePrint() }) {
                                Label("Resume", systemImage: "play.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .controlSize(.large)
                        } else {
                            Button(action: { printer.pausePrint() }) {
                                Label("Pause", systemImage: "pause.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.large)
                        }

                        Button(role: .destructive, action: { confirmStop = true }) {
                            Label("Stop", systemImage: "stop.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.large)
                        .alert("Stop current print?", isPresented: $confirmStop) {
                            Button("Cancel", role: .cancel) {}
                            Button("Stop Print", role: .destructive) { printer.stopPrint() }
                        } message: {
                            Text("This will cancel the active print job on \(printer.status.printerName ?? "Centauri Carbon 2").")
                        }
                    }
                    .padding(.top, 2)

                    // Quick Print Speed Control (only shown during active print)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("PRINT SPEED")
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.8)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(printer.status.speedModeLabel)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Picker("", selection: Binding(
                            get: { printer.status.speedMode ?? 1 },
                            set: { printer.setSpeedMode($0) }
                        )) {
                            Text("Silent").tag(0)
                            Text("Balanced").tag(1)
                            Text("Sport").tag(2)
                            Text("Ludicrous").tag(3)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill((printer.status.displayState.lowercased() == "paused" ? Color.orange : Color.accentColor).opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke((printer.status.displayState.lowercased() == "paused" ? Color.orange : Color.accentColor).opacity(0.28), lineWidth: 1)
                )
            } else if printer.isPrinterConnected {
                // IDLE / READY TO PRINT DESIGN (No 0%, no Pause/Stop!)
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: printer.status.displayState == "Idle" ? "checkmark.circle.fill" : "gearshape.2.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(printer.status.displayState == "Idle" ? .green : .accentColor)
                            .frame(width: 40, height: 40)
                            .background((printer.status.displayState == "Idle" ? Color.green : Color.accentColor).opacity(0.14), in: RoundedRectangle(cornerRadius: 10))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(printer.status.displayState == "Idle" ? "Ready to Print" : printer.status.displayState)
                                .font(.system(size: 16, weight: .semibold))
                            Text("No active print job on \(printer.status.printerName ?? "Centauri Carbon 2")")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        Button(action: { selectedTab = .upload }) {
                            Label("Upload .gcode", systemImage: "arrow.up.doc.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)

                        Button(action: { selectedTab = .filament }) {
                            Label("Filament", systemImage: "circle.grid.2x2.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }
                }
                .padding(14)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                )
            }

            Divider().opacity(0.28)

            // Temperatures (live-only, N/A when offline)
            VStack(alignment: .leading, spacing: 10) {
                Text("TEMPERATURES")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                HStack(alignment: .top) {
                    MinimalTemp(
                        label: "Nozzle",
                        current: printer.status.hasLiveTelemetry ? printer.status.nozzleTemp.map { Int(round($0)) } : nil,
                        target: printer.status.hasLiveTelemetry ? printer.status.nozzleTarget.map { Int(round($0)) } : nil
                    )
                    Spacer()
                    MinimalTemp(
                        label: "Bed",
                        current: printer.status.hasLiveTelemetry ? printer.status.bedTemp.map { Int(round($0)) } : nil,
                        target: printer.status.hasLiveTelemetry ? printer.status.bedTarget.map { Int(round($0)) } : nil
                    )
                    Spacer()
                    MinimalTemp(
                        label: "Chamber",
                        current: printer.status.hasLiveTelemetry ? printer.status.chamberTemp.map { Int(round($0)) } : nil,
                        target: nil,
                        alignment: .trailing
                    )
                }
            }

            Divider().opacity(0.28)

            // Machine Telemetry (live-only, N/A when unavailable)
            VStack(alignment: .leading, spacing: 10) {
                Text("MACHINE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                VStack(spacing: 9) {
                    KeyValueRow(label: "Position", value: positionText)
                    KeyValueRow(label: "Fans", value: fansText)
                    HStack {
                        Text("Overhead Light")
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Spacer()
                        if printer.status.hasLiveTelemetry, let ledOn = printer.status.ledOn {
                            Toggle("", isOn: Binding(
                                get: { ledOn },
                                set: { printer.toggleLight($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                        } else {
                            Text("N/A")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                    HStack {
                        Text("CANVAS Auto-Refill")
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Spacer()
                        if printer.status.hasLiveTelemetry, let ar = printer.status.autoRefill {
                            Toggle("", isOn: Binding(
                                get: { ar },
                                set: { printer.setAutoRefill($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                        } else {
                            Text("N/A")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }

            Divider().opacity(0.28)

            // CANVAS 4-Slot Summary Strip
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("CANVAS (4 SLOTS)")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Manage") { selectedTab = .filament }
                        .buttonStyle(.plain)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.accentColor)
                }

                let byId = Dictionary(uniqueKeysWithValues: printer.status.slots.map { ($0.id, $0) })
                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { idx in
                        let slot = printer.status.hasLiveTelemetry ? byId[idx] : nil
                        VStack(spacing: 4) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(slot.map { $0.isEmptySlot ? Color.gray.opacity(0.35) : colorFromHex($0.colorHex) } ?? Color.gray.opacity(0.28))
                                    .frame(width: 9, height: 9)
                                Text("A\(idx + 1)")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(slot?.shortLabel ?? "N/A")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill((slot?.isActive == true) ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke((slot?.isActive == true) ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
                        )
                        .onTapGesture { selectedTab = .filament }
                    }
                }
            }
        }
    }
}

// MARK: - Controls Tab (All Elegoo Centauri Carbon 2 Hardware APIs)

struct MinimalControlsTab: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var confirmEmergencyStop = false
    @State private var showMotion = false
    @State private var showFans = false
    @State private var showCalibration = false
    @State private var showDeviceInfo = false

    private var storageSummary: String {
        guard printer.status.hasLiveTelemetry,
              let free = printer.status.diskFreeBytes,
              let total = printer.status.diskTotalBytes, total > 0 else { return "N/A" }
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        return "\(fmt.string(fromByteCount: free)) free / \(fmt.string(fromByteCount: total))"
    }

    private var isActivelyPrinting: Bool {
        (printer.status.state ?? "").lowercased() == "printing"
    }

    private var fanSummary: String {
        guard printer.status.hasLiveTelemetry,
              let m = printer.status.modelFanPct,
              let a = printer.status.auxFanPct,
              let c = printer.status.caseFanPct else { return "Auto" }
        return "Auto · \(m)% / \(a)% / \(c)%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Speed (method 1031)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("PRINT SPEED")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(printer.status.hasLiveTelemetry ? printer.status.speedModeLabel : "N/A")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Picker("", selection: Binding(
                    get: { printer.status.speedMode ?? 1 },
                    set: { printer.setSpeedMode($0) }
                )) {
                    Text("Silent").tag(0)
                    Text("Balanced").tag(1)
                    Text("Sport").tag(2)
                    Text("Ludicrous").tag(3)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            Divider().opacity(0.28)

            // Temperatures (method 1028)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("TEMPERATURES")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("PLA 215/60") { printer.applyTemperatures(nozzle: 215, bed: 60) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundColor(.accentColor)
                    Text("·").foregroundColor(.secondary)
                    Button("PETG 240/75") { printer.applyTemperatures(nozzle: 240, bed: 75) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundColor(.accentColor)
                    Text("·").foregroundColor(.secondary)
                    Button("Off") { printer.applyTemperatures(nozzle: 0, bed: 0) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                MinimalStepperRow(
                    label: "Nozzle",
                    live: printer.status.hasLiveTelemetry ? printer.status.nozzleTemp.map { Int(round($0)) } : nil,
                    value: $printer.desiredNozzle,
                    range: 0...320,
                    step: 5
                )
                MinimalStepperRow(
                    label: "Bed",
                    live: printer.status.hasLiveTelemetry ? printer.status.bedTemp.map { Int(round($0)) } : nil,
                    value: $printer.desiredBed,
                    range: 0...110,
                    step: 5
                )

                Button("Set Temperatures") { printer.applyTemperatures() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            Divider().opacity(0.28)

            // Light & Webcam (methods 1029, 1042, 1054)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Overhead Light")
                        .font(.callout)
                    Spacer()
                    if printer.status.hasLiveTelemetry, let ledOn = printer.status.ledOn {
                        Toggle("", isOn: Binding(
                            get: { ledOn },
                            set: { printer.toggleLight($0) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                    } else {
                        Text("N/A")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                HStack {
                    Text("Internal Camera Stream")
                        .font(.callout)
                    Spacer()
                    Button("Enable Stream") { printer.enableInternalWebcam(true) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            Divider().opacity(0.28)

            // Advanced Collapsible Sections (Hidden by default)
            VStack(alignment: .leading, spacing: 12) {
                Text("ADVANCED")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                // Collapsible Cooling Fans Override (hidden by default — printer manages fans automatically)
                DisclosureGroup(isExpanded: $showFans) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Fans are normally managed automatically by G-code and firmware. Use manual override only when needed.")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)

                        MinimalFanRow(label: "Model", value: $printer.desiredModelFan, livePct: printer.status.hasLiveTelemetry ? printer.status.modelFanPct : nil)
                        MinimalFanRow(label: "Aux", value: $printer.desiredAuxFan, livePct: printer.status.hasLiveTelemetry ? printer.status.auxFanPct : nil)
                        MinimalFanRow(label: "Case", value: $printer.desiredCaseFan, livePct: printer.status.hasLiveTelemetry ? printer.status.caseFanPct : nil)

                        Button("Apply Fan Override") { printer.applyFans() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.top, 4)
                } label: {
                    HStack {
                        Text("Cooling Fans")
                            .font(.callout)
                        Spacer()
                        Text(fanSummary)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                // Collapsible Motion & Homing (hidden by default, disabled while printing)
                DisclosureGroup(isExpanded: $showMotion) {
                    VStack(alignment: .leading, spacing: 10) {
                        if isActivelyPrinting {
                            Text("Motion controls are disabled while printing.")
                                .font(.caption2)
                                .foregroundColor(.orange)
                                .padding(.top, 4)
                        }

                        HStack {
                            Text("Step")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Spacer()
                            Picker("", selection: $printer.jogStepMM) {
                                Text("1mm").tag(1.0)
                                Text("10mm").tag(10.0)
                                Text("50mm").tag(50.0)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 155)
                        }
                        .padding(.top, 4)

                        HStack(spacing: 6) {
                            Button("Home All") { printer.homeAxes("xyz") }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            Button("X") { printer.homeAxes("x") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Y") { printer.homeAxes("y") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button("Z") { printer.homeAxes("z") }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }

                        HStack(spacing: 8) {
                            VStack(spacing: 4) {
                                Button("Y+") { printer.moveAxis("y", distance: printer.jogStepMM) }
                                    .buttonStyle(.bordered).controlSize(.small).frame(width: 48)
                                HStack(spacing: 4) {
                                    Button("X-") { printer.moveAxis("x", distance: -printer.jogStepMM) }
                                        .buttonStyle(.bordered).controlSize(.small).frame(width: 48)
                                    Button("X+") { printer.moveAxis("x", distance: printer.jogStepMM) }
                                        .buttonStyle(.bordered).controlSize(.small).frame(width: 48)
                                }
                                Button("Y-") { printer.moveAxis("y", distance: -printer.jogStepMM) }
                                    .buttonStyle(.bordered).controlSize(.small).frame(width: 48)
                            }

                            Spacer()

                            VStack(spacing: 6) {
                                Button("Z+") { printer.moveAxis("z", distance: printer.jogStepMM) }
                                    .buttonStyle(.bordered).controlSize(.small).frame(width: 56)
                                Button("Z-") { printer.moveAxis("z", distance: -printer.jogStepMM) }
                                    .buttonStyle(.bordered).controlSize(.small).frame(width: 56)
                            }
                        }
                    }
                    .disabled(isActivelyPrinting)
                    .opacity(isActivelyPrinting ? 0.45 : 1.0)
                } label: {
                    HStack {
                        Text("Motion & Homing")
                            .font(.callout)
                        Spacer()
                        Text(isActivelyPrinting ? "Locked while printing" : "Manual")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                // Collapsible Calibration (hidden by default, disabled while printing)
                DisclosureGroup(isExpanded: $showCalibration) {
                    VStack(alignment: .leading, spacing: 8) {
                        if isActivelyPrinting {
                            Text("Calibration is disabled while printing.")
                                .font(.caption2)
                                .foregroundColor(.orange)
                                .padding(.top, 4)
                        }

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            Button("Auto Level") { printer.runCalibration(1032, label: "Auto Bed Leveling") }
                                .buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                            Button("Vibration Cal") { printer.runCalibration(1033, label: "Vibration Calibration") }
                                .buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                            Button("PID Tuning") { printer.runCalibration(1034, label: "PID Calibration") }
                                .buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                            Button("Self Check") { printer.runCalibration(1035, label: "Self Check") }
                                .buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity)
                        }
                        .padding(.top, 4)
                    }
                    .disabled(isActivelyPrinting)
                    .opacity(isActivelyPrinting ? 0.45 : 1.0)
                } label: {
                    HStack {
                        Text("Calibration")
                            .font(.callout)
                        Spacer()
                        Text(isActivelyPrinting ? "Locked while printing" : "4 routines")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                // Collapsible Device & Storage Info (hidden by default)
                DisclosureGroup(isExpanded: $showDeviceInfo) {
                    VStack(spacing: 8) {
                        KeyValueRow(label: "Model", value: printer.status.modelName ?? "Elegoo Centauri Carbon 2")
                        KeyValueRow(label: "Firmware", value: (printer.status.hasLiveTelemetry ? printer.status.firmwareVersion : nil) ?? "N/A")
                        KeyValueRow(label: "Storage", value: storageSummary)
                        KeyValueRow(label: "IP", value: printer.printerIP)
                    }
                    .padding(.top, 4)
                } label: {
                    HStack {
                        Text("Device & Storage")
                            .font(.callout)
                        Spacer()
                        Text(storageSummary)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Divider().opacity(0.28)

            // Safety
            Button(role: .destructive, action: { confirmEmergencyStop = true }) {
                Label("Emergency Stop", systemImage: "octagon.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .alert("Emergency Stop?", isPresented: $confirmEmergencyStop) {
                Button("Cancel", role: .cancel) {}
                Button("Emergency Stop", role: .destructive) { printer.emergencyStop() }
            } message: {
                Text("This immediately aborts all motion and heaters on the Centauri Carbon 2.")
            }
        }
        .disabled(!printer.isPrinterConnected)
        .opacity(printer.isPrinterConnected ? 1.0 : 0.45)
    }
}

// MARK: - Files & Upload Tab (methods 1300, 1020, 1044, 1047, 1048)

struct MinimalFilesTab: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Clean Dropzone
            VStack(spacing: 10) {
                if let url = printer.selectedGcodeURL {
                    HStack(spacing: 12) {
                        if let thumb = printer.selectedGcodeThumbnail {
                            Image(nsImage: thumb)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 48, height: 48)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        } else {
                            Image(systemName: "doc.text")
                                .font(.system(size: 22, weight: .light))
                                .foregroundColor(.accentColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent)
                                .font(.callout.weight(.medium))
                                .lineLimit(2)
                                .truncationMode(.middle)
                            if let size = printer.selectedGcodeSize {
                                Text(size)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        Button(action: { printer.clearSelectedFile() }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "arrow.up.doc")
                            .font(.system(size: 24, weight: .light))
                            .foregroundColor(isDropTargeted ? .accentColor : .secondary)
                        Text("Drop a .gcode file")
                            .font(.callout.weight(.medium))
                        Button("Choose File...") { printer.chooseGcodeFile() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(
                                isDropTargeted ? Color.accentColor : Color.primary.opacity(0.14),
                                style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                            )
                    )
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                guard printer.isPrinterConnected, let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension.lowercased() == "gcode" else { return }
                    Task { @MainActor in printer.setSelectedFile(url) }
                }
                return true
            }

            // Print Options
            VStack(alignment: .leading, spacing: 14) {
                Text("PRINT OPTIONS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                HStack {
                    Text("CANVAS Slot")
                        .font(.callout)
                    Spacer()
                    Picker("", selection: $printer.selectedSlot) {
                        Text("A1").tag(0)
                        Text("A2").tag(1)
                        Text("A3").tag(2)
                        Text("A4").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto Bed Leveling")
                            .font(.callout)
                        Text("Recommended off")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $printer.autoBedLeveling)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                HStack {
                    Text("Start Immediately")
                        .font(.callout)
                    Spacer()
                    Toggle("", isOn: $printer.startImmediately)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }

            Button(action: { printer.uploadAndMaybePrint() }) {
                HStack(spacing: 6) {
                    if printer.isUploading { ProgressView().controlSize(.small) }
                    Text(printer.startImmediately ? "Upload & Print" : "Upload to Printer")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!printer.isPrinterConnected || printer.selectedGcodeURL == nil || printer.isUploading)
            .help(printer.isPrinterConnected ? "Upload selected G-code file to printer" : "Printer is offline")

            if let st = printer.uploadStatus {
                Text(st.text)
                    .font(.caption)
                    .foregroundColor(st.isError ? .red : .secondary)
            }
        }
        .disabled(!printer.isPrinterConnected)
        .opacity(printer.isPrinterConnected ? 1.0 : 0.45)
    }
}

// MARK: - LAN Connection Sheet (Spacious, High-Readability)

struct LANConnectionSheet: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: printer.mqttConnected ? "wifi" : "wifi.slash")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(printer.mqttConnected ? .green : .orange)
                    .frame(width: 44, height: 44)
                    .background((printer.mqttConnected ? Color.green : Color.orange).opacity(0.14), in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Printer LAN Connection")
                        .font(.system(size: 21, weight: .semibold))
                    Text("Elegoo Centauri Carbon 2 · Local MQTT (Port 1883)")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Circle()
                        .fill(printer.mqttConnected ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(printer.mqttConnected ? "Connected" : "Offline")
                        .font(.system(size: 13, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.07), in: Capsule())
            }

            // Helpful guidance banner
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(.accentColor)
                    .padding(.top, 1)
                Text("On your Centauri Carbon 2 touchscreen, open **Settings → Network → LAN Only Mode** to view the IP address, Serial Number, and Access Code.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))

            // Fields
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Printer IP Address")
                        .font(.system(size: 14, weight: .medium))
                    TextField("192.168.99.95", text: $printer.printerIP)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 16, design: .monospaced))
                        .controlSize(.large)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Serial Number")
                        .font(.system(size: 14, weight: .medium))
                    TextField("F01GKDF6UJJH577", text: $printer.printerSN)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 16, design: .monospaced))
                        .controlSize(.large)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("LAN Access Code")
                            .font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text("Visible while typing")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    TextField("Enter Access Code from printer screen", text: $printer.accessCode)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 18, weight: .medium, design: .monospaced))
                        .controlSize(.large)
                        .onSubmit { printer.connectLAN() }
                }
            }

            if let msg = printer.mqttMessage, !msg.isEmpty {
                HStack(spacing: 8) {
                    if printer.isConnecting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: printer.mqttConnected ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 15))
                            .foregroundColor(printer.mqttConnected ? .green : .orange)
                    }
                    Text(msg)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(printer.mqttConnected ? .green : .orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((printer.mqttConnected ? Color.green : Color.orange).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }

            Divider().opacity(0.35)

            // Action Buttons
            HStack(spacing: 12) {
                Button("Close") {
                    printer.showConnectionPopover = false
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)

                if printer.mqttConnected || printer.isConnecting {
                    Button(printer.isConnecting ? "Cancel" : "Disconnect", role: .destructive) {
                        printer.disconnectLAN()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }

                Spacer()

                Button(action: { printer.connectLAN() }) {
                    Label(printer.mqttConnected ? "Reconnect" : "Connect to Printer", systemImage: "arrow.right.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(printer.printerIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(26)
        .frame(width: 520)
    }
}

// MARK: - Minimal Subviews

struct StatColumn: View {
    let label: String
    let value: String
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.callout.weight(.medium))
                .monospacedDigit()
        }
    }
}

struct MinimalTemp: View {
    let label: String
    let current: Int?
    let target: Int?
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            if let current {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(current)°")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if let target {
                        Text("/ \(target)°")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    } else {
                        Text("C")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            } else {
                Text("N/A")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundColor(.secondary)
            }
        }
    }
}

struct KeyValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.callout)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .monospacedDigit()
        }
    }
}

struct MinimalStepperRow: View {
    let label: String
    let live: Int?
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.callout)
                Text(live.map { "Now \($0)°C" } ?? "Now N/A").font(.caption2).monospacedDigit().foregroundColor(.secondary)
            }
            Spacer()
            Stepper("\(value)°C", value: $value, in: range, step: step)
                .monospacedDigit()
                .frame(width: 110, alignment: .trailing)
        }
    }
}

struct MinimalFanRow: View {
    let label: String
    @Binding var value: Double
    let livePct: Int?

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).font(.callout).foregroundColor(.secondary)
                Spacer()
                Text(livePct != nil ? "\(Int(round(value)))%" : "N/A")
                    .font(.callout.weight(.medium))
                    .monospacedDigit()
            }
            Slider(value: $value, in: 0...100, step: 10)
        }
    }
}

struct MinimalLANNotice: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Printer Offline")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.primary)
                Text("Connect over LAN to control the printer or manage prints.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Button("Connect") { printer.showConnectionPopover = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.28), lineWidth: 1)
        )
    }
}

struct MCPConfigPopover: View {
    @State private var copied = false

    private var executablePath: String {
        Bundle.main.executablePath ?? "/Applications/3D Print.app/Contents/MacOS/3D Print"
    }

    private var configJSON: String {
        """
        {
          "mcpServers": {
            "3dprint": {
              "command": "\(executablePath)",
              "args": ["--mcp"]
            }
          }
        }
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MCP Server")
                    .font(.headline)
                Spacer()
                Text("stdio")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                    .foregroundColor(.accentColor)
            }

            Text("Add this configuration to Claude Desktop, Cursor, Antigravity, or any MCP-compatible AI client to monitor prints, capture camera snapshots, and print .gcode files.")
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text(configJSON)
                .font(.system(size: 10.5, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                if copied {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                Spacer()
                Button("Copy Config") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(configJSON, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        copied = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 340)
    }
}

// MARK: - App Entrypoint

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var menuBar: MenuBarController?
    private let camera = CameraViewModel()
    private let printer = PrinterViewModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "3D Print"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 880, height: 540)
        window.contentView = NSHostingView(rootView: ContentView(camera: camera, printer: printer))
        window.center()
        window.setFrameAutosaveName("3DPrintMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window

        // Start shared camera & printer services once
        camera.start()
        printer.start()

        // Native macOS Menu Bar Status Widget (top-right)
        self.menuBar = MenuBarController(printer: printer) { [weak self] in
            self?.showMainWindow()
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        camera.stop()
        printer.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the macOS Menu Bar so live print monitoring continues
        false
    }
}

if CommandLine.arguments.contains("--mcp") {
    MCPServer().run()
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
