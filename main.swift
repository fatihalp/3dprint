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
    @Published var source: CameraSource = .external
    @Published var image: NSImage?
    @Published var lastRawJPEG: Data?
    @Published var lastUpdated: Date?
    @Published var latencyMs: Int?
    @Published var errorMessage: String?
    @Published var isPaused = false
    @Published var intervalSeconds: Double = 1.0
    @Published var fillMode = false
    @Published var channel: Int = 101
    @Published var needsPassword = false
    @Published var manualPassword = ""
    @Published var savedToast: String?
    @Published var printerIP: String = "192.168.99.95"
    @Published var logs: [String] = []
    @Published var cameraReported: Bool?

    let cameraHost: String
    let cameraUser: String

    private var client: CameraClient?
    private let mjpegClient = CC2MJPEGClient()
    private var loopTask: Task<Void, Never>?

    init() {
        let env = ProcessInfo.processInfo.environment
        self.cameraHost = env["CAMERA_HOST"] ?? "http://192.168.99.46"
        self.cameraUser = env["CAMERA_USER"] ?? "admin"
        self.printerIP = UserDefaults.standard.string(forKey: "cc2.printerIP") ?? "192.168.99.95"
    }

    func start() {
        if source == .cc2 {
            startCC2Stream()
        } else {
            startExternal()
        }
    }

    func switchSource(_ newSource: CameraSource, printerIP: String) {
        self.printerIP = printerIP
        guard source != newSource || image == nil else { return }
        stop()
        source = newSource
        image = nil
        errorMessage = nil
        needsPassword = false
        isPaused = false
        start()
    }

    private func startExternal() {
        if let pw = KeychainHelper.readPassword(service: "filament-camera", account: cameraUser) {
            configureClient(password: pw)
            startLoop()
        } else {
            needsPassword = true
            errorMessage = "Camera password not found in Keychain."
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

    private func startCC2Stream() {
        let ip = printerIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: "http://\(ip):8080/mjpeg") else {
            errorMessage = "Invalid printer IP"
            return
        }
        errorMessage = nil
        runDiagnostics(ip: ip)
        mjpegClient.start(
            url: url,
            onFrame: { [weak self] jpegData in
                Task { @MainActor in
                    guard let self, self.source == .cc2, !self.isPaused else { return }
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
                    guard let self, self.source == .cc2 else { return }
                    self.errorMessage = msg
                }
            }
        )
    }

    func submitManualPassword() {
        guard !manualPassword.isEmpty else { return }
        needsPassword = false
        errorMessage = nil
        configureClient(password: manualPassword)
        startLoop()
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
            if source == .cc2 {
                startCC2Stream()
            } else {
                Task { await fetchOnce() }
            }
        } else if source == .cc2 {
            mjpegClient.stop()
        }
    }

    func refreshNow() {
        if source == .cc2 {
            startCC2Stream()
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

    private func configureClient(password: String) {
        client = CameraClient(username: cameraUser, password: password)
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
        guard let client else { return }
        let base = cameraHost.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/ISAPI/Streaming/channels/\(channel)/picture") else {
            errorMessage = "Invalid camera URL"
            return
        }
        let started = Date()
        do {
            let data = try await client.fetchFrame(from: url)
            guard let img = NSImage(data: data) else {
                errorMessage = "Invalid JPEG frame"
                return
            }
            self.image = img
            self.lastRawJPEG = data
            self.lastUpdated = Date()
            self.latencyMs = Int(Date().timeIntervalSince(started) * 1000)
            self.errorMessage = nil
        } catch {
            if !Task.isCancelled {
                self.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - Printer Models

struct FilamentSlot: Identifiable, Equatable {
    let id: Int
    var material: String
    var colorHex: String
    var status: Int
    var isActive: Bool
}

struct PrinterStatus {
    var printerName: String = "3dvisio"
    var isOnline: Bool = false
    var state: String = ""
    var machineStatusCode: Int = 0
    var progress: Int = 0
    var filename: String = ""
    var currentLayer: Int = 0
    var totalLayer: Int = 0
    var printDurationSec: Int = 0
    var remainingTimeSec: Int = 0
    var nozzleTemp: Double = 0
    var nozzleTarget: Double = 0
    var bedTemp: Double = 0
    var bedTarget: Double = 0
    var chamberTemp: Double = 0
    var posX: Double = 0
    var posY: Double = 0
    var posZ: Double = 0
    var speedMode: Int = 1
    var modelFanPct: Int = 0
    var auxFanPct: Int = 0
    var caseFanPct: Int = 0
    var ledOn: Bool = false
    var exceptions: [Int] = []
    var slots: [FilamentSlot] = []
    var activeTrayId: Int = -1
    var lastUpdate: Date?
    var cameraReported: Bool?
    var currentJobUUID: String = ""

    var speedModeLabel: String {
        switch speedMode {
        case 0: return "Silent"
        case 1: return "Balanced"
        case 2: return "Sport"
        case 3: return "Ludicrous"
        default: return "Mode \(speedMode)"
        }
    }

    var displayState: String {
        if !isOnline { return "Offline" }
        switch state.lowercased() {
        case "printing": return "Printing"
        case "paused": return "Paused"
        case "complete", "completed": return "Completed"
        case "":
            return filename.isEmpty ? "Idle" : "Active"
        default:
            return state.capitalized
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case status = "Status"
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
    @Published var mqttMessage: String?
    @Published var showConnectionPopover = false

    // Control inputs
    @Published var desiredNozzle: Int = 215
    @Published var desiredBed: Int = 60
    @Published var desiredModelFan: Double = 0
    @Published var desiredAuxFan: Double = 0
    @Published var desiredCaseFan: Double = 10
    @Published var controlFeedback: (text: String, isError: Bool)?

    // File upload & print
    @Published var selectedGcodeURL: URL?
    @Published var selectedGcodeSize: String?
    @Published var autoBedLeveling: Bool = false
    @Published var selectedSlot: Int = 0
    @Published var startImmediately: Bool = true
    @Published var isUploading: Bool = false
    @Published var uploadStatus: (text: String, isError: Bool)?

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
        mqttMessage = "Connecting..."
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
        mqttConnected = false
        mqttMessage = "Disconnected"
    }

    func openElegooSlicer() {
        let appURL = URL(fileURLWithPath: "/Applications/ElegooSlicer.app")
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - Controls

    func pausePrint() {
        guard requireMQTT() else { return }
        mqtt.sendCommand(method: 1021)
        flashControl("Paused")
    }

    func resumePrint() {
        guard requireMQTT() else { return }
        mqtt.sendCommand(method: 1023)
        flashControl("Resumed")
    }

    func stopPrint() {
        guard requireMQTT() else { return }
        mqtt.sendCommand(method: 1022)
        flashControl("Print stopped")
    }

    func setSpeedMode(_ mode: Int) {
        guard requireMQTT() else { return }
        status.speedMode = mode
        mqtt.sendCommand(method: 1031, params: ["mode": mode])
        flashControl("Speed: \(status.speedModeLabel)")
    }

    func toggleLight(_ on: Bool) {
        guard requireMQTT() else { return }
        status.ledOn = on
        mqtt.sendCommand(method: 1029, params: ["power": on ? 1 : 0])
    }

    func applyTemperatures(nozzle: Int? = nil, bed: Int? = nil) {
        guard requireMQTT() else { return }
        let n = min(320, max(0, nozzle ?? desiredNozzle))
        let b = min(110, max(0, bed ?? desiredBed))
        desiredNozzle = n
        desiredBed = b
        mqtt.sendCommand(method: 1028, params: ["extruder": n, "heater_bed": b])
        flashControl("Target \(n)° / \(b)°C")
    }

    func applyFans() {
        guard requireMQTT() else { return }
        mqtt.sendCommand(method: 1030, params: [
            "fan": Int(round((desiredModelFan / 100.0) * 255.0)),
            "aux_fan": Int(round((desiredAuxFan / 100.0) * 255.0)),
            "box_fan": Int(round((desiredCaseFan / 100.0) * 255.0))
        ])
        flashControl("Fan speeds applied")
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
        uploadStatus = nil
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

    private func requireMQTT() -> Bool {
        if !mqttConnected {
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
            mqttConnected = true
            mqttMessage = "Connected"
            status.isOnline = true
            showConnectionPopover = false
            flashControl("Connected via LAN")
        case .disconnected(let reason):
            mqttConnected = false
            status.isOnline = false
            mqttMessage = reason ?? "Disconnected"
        case .message(let topic, let payload):
            guard let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return }
            if topic.hasSuffix("/api_status") {
                let body = (obj["result"] as? [String: Any]) ?? obj
                applyStatusDict(body, timestamp: Date())
            } else if topic.hasSuffix("/api_response") {
                if let result = obj["result"] as? [String: Any] {
                    if let code = result["error_code"] as? Int, code != 0 {
                        flashControl("Error \(code)", isError: true)
                    }
                    applyStatusDict(result, timestamp: Date())
                }
            }
        }
    }

    // MARK: - Status Parsing

    private func applyStatusDict(_ obj: [String: Any], timestamp: Date) {
        status.isOnline = true
        status.lastUpdate = timestamp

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
                    status.totalLayer = 0
                } else if uuid.isEmpty {
                    status.currentJobUUID = ""
                }
            }
            if let fn = ps["filename"] as? String { status.filename = fn }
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
        if let ci = obj["canvas_info"] as? [String: Any] {
            let activeTray = ci["active_tray_id"] as? Int ?? status.activeTrayId
            status.activeTrayId = activeTray
            if let list = ci["canvas_list"] as? [[String: Any]],
               let first = list.first,
               let trays = first["tray_list"] as? [[String: Any]] {
                status.slots = trays.compactMap { tray in
                    guard let id = tray["tray_id"] as? Int else { return nil }
                    let name = (tray["filament_name"] as? String) ?? ""
                    let type = (tray["filament_type"] as? String) ?? ""
                    let material = !name.isEmpty ? name : type
                    let hex = (tray["filament_color"] as? String) ?? "#666666"
                    let st = (tray["status"] as? Int) ?? 0
                    return FilamentSlot(
                        id: id,
                        material: material.isEmpty ? "—" : material,
                        colorHex: hex,
                        status: st,
                        isActive: id == activeTray
                    )
                }.sorted { $0.id < $1.id }
            }
        }

        if !syncedControlsOnce && (status.nozzleTarget > 0 || status.bedTarget > 0) {
            syncedControlsOnce = true
            desiredNozzle = Int(round(status.nozzleTarget))
            desiredBed = Int(round(status.bedTarget))
            desiredModelFan = Double(status.modelFanPct)
            desiredAuxFan = Double(status.auxFanPct)
            desiredCaseFan = Double(status.caseFanPct)
            if status.activeTrayId >= 0 { selectedSlot = status.activeTrayId }
        }
    }

    private func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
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
    @StateObject private var camera = CameraViewModel()
    @StateObject private var printer = PrinterViewModel()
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
            if let value { camera.log("Printer reports external_device.camera = \(value)") }        }
        .onAppear {
            camera.start()
            printer.start()
        }
        .onDisappear {
            camera.stop()
            printer.stop()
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
            } else if camera.source == .cc2 {
                DeveloperLogView(camera: camera)
            } else if camera.needsPassword {
                VStack(spacing: 14) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 28, weight: .light))
                        .foregroundColor(.secondary)
                    Text("Camera Password")
                        .font(.headline)
                    SecureField("Password", text: $camera.manualPassword)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onSubmit { camera.submitManualPassword() }
                    Button("Connect") { camera.submitManualPassword() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                }
                .padding(28)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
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
                    // Camera source switcher (External / CC2 Internal)
                    ForEach(CameraSource.allCases) { src in
                        let active = camera.source == src
                        Button(action: { camera.switchSource(src, printerIP: printerIP) }) {
                            Text(src.rawValue)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundColor(active ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(active ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Divider().frame(height: 14).padding(.horizontal, 4)

                    if camera.source == .external {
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

    private var stateColor: Color {
        if !printer.status.isOnline { return .red }
        switch printer.status.state.lowercased() {
        case "printing": return .green
        case "paused": return .orange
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
                            Text(printer.status.printerName)
                                .font(.system(size: 17, weight: .semibold))
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(stateColor)
                                    .frame(width: 6, height: 6)
                                Text("\(printer.status.displayState) · Centauri Carbon 2")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }

                        Spacer()

                        Button(action: { printer.showConnectionPopover.toggle() }) {
                            Image(systemName: printer.mqttConnected ? "wifi" : "wifi.slash")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(printer.mqttConnected ? .green : .secondary)
                                .frame(width: 28, height: 28)
                                .background(Color.primary.opacity(0.06), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Printer LAN Connection")
                        .popover(isPresented: $printer.showConnectionPopover, arrowEdge: .bottom) {
                            LANPopover(printer: printer)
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
                        if let fb = printer.controlFeedback {
                            HStack(spacing: 6) {
                                Image(systemName: fb.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                    .foregroundColor(fb.isError ? .orange : .green)
                                Text(fb.text)
                                    .font(.caption)
                            }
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
                            MinimalStatusTab(printer: printer)
                        case .controls:
                            MinimalControlsTab(printer: printer)
                        case .upload:
                            MinimalUploadTab(printer: printer)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 20)
                }

                Divider().opacity(0.35)

                // Quiet Footer
                HStack {
                    Text(footerSync)
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                    Spacer()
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
    @State private var confirmStop = false

    private var etaText: String {
        guard printer.status.remainingTimeSec > 0 else { return "—" }
        let eta = printer.now.addingTimeInterval(TimeInterval(printer.status.remainingTimeSec))
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: eta)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Hero Progress Section
            VStack(alignment: .leading, spacing: 14) {
                Text(printer.status.filename.isEmpty ? "No active job" : printer.status.filename)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(printer.status.filename)

                HStack(alignment: .firstTextBaseline) {
                    Text("\(printer.status.progress)%")
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(printer.status.remainingTimeSec > 0 ? "~\(formatDuration(printer.status.remainingTimeSec)) left" : "—")
                            .font(.system(size: 14, weight: .medium))
                            .monospacedDigit()
                        Text("ETA \(etaText)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                }

                // Clean thin progress bar
                GeometryReader { geo in
                    let pct = min(1.0, max(0.0, Double(printer.status.progress) / 100.0))
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.10))
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(width: max(4, geo.size.width * pct))
                    }
                }
                .frame(height: 5)

                // Key Metrics Row (no inner box)
                HStack {
                    StatColumn(
                        label: "Layer",
                        value: printer.status.totalLayer > 0
                            ? "\(printer.status.currentLayer) / \(printer.status.totalLayer)"
                            : "\(printer.status.currentLayer)"
                    )
                    Spacer()
                    StatColumn(label: "Elapsed", value: formatDuration(printer.status.printDurationSec))
                    Spacer()
                    StatColumn(label: "Speed", value: printer.status.speedModeLabel, alignment: .trailing)
                }
                .padding(.top, 2)

                // Clean Native Action Buttons
                HStack(spacing: 10) {
                    if printer.status.state.lowercased() == "paused" {
                        Button(action: { printer.resumePrint() }) {
                            Label("Resume", systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    } else {
                        Button(action: { printer.pausePrint() }) {
                            Label("Pause", systemImage: "pause.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    Button(role: .destructive, action: { confirmStop = true }) {
                        Label("Stop", systemImage: "stop.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .alert("Stop current print?", isPresented: $confirmStop) {
                        Button("Cancel", role: .cancel) {}
                        Button("Stop Print", role: .destructive) { printer.stopPrint() }
                    } message: {
                        Text("This will cancel the active print job on \(printer.status.printerName).")
                    }
                }
                .padding(.top, 2)
            }

            Divider().opacity(0.28)

            // Temperatures (3 clean typographic columns, no boxes)
            VStack(alignment: .leading, spacing: 10) {
                Text("TEMPERATURES")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                HStack(alignment: .top) {
                    MinimalTemp(label: "Nozzle", current: Int(round(printer.status.nozzleTemp)), target: Int(round(printer.status.nozzleTarget)))
                    Spacer()
                    MinimalTemp(label: "Bed", current: Int(round(printer.status.bedTemp)), target: Int(round(printer.status.bedTarget)))
                    Spacer()
                    MinimalTemp(label: "Chamber", current: Int(round(printer.status.chamberTemp)), target: nil, alignment: .trailing)
                }
            }

            Divider().opacity(0.28)

            // Machine Telemetry (quiet key-value list)
            VStack(alignment: .leading, spacing: 10) {
                Text("MACHINE")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                VStack(spacing: 9) {
                    KeyValueRow(
                        label: "Position",
                        value: String(format: "X %.1f  Y %.1f  Z %.2f", printer.status.posX, printer.status.posY, printer.status.posZ)
                    )
                    KeyValueRow(
                        label: "Fans",
                        value: "Model \(printer.status.modelFanPct)% · Aux \(printer.status.auxFanPct)% · Case \(printer.status.caseFanPct)%"
                    )
                    HStack {
                        Text("Overhead Light")
                            .font(.callout)
                            .foregroundColor(.secondary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { printer.status.ledOn },
                            set: { printer.toggleLight($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    }
                }
            }

            // CANVAS Filaments
            if !printer.status.slots.isEmpty {
                Divider().opacity(0.28)

                VStack(alignment: .leading, spacing: 10) {
                    Text("CANVAS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(.secondary)

                    HStack(spacing: 8) {
                        ForEach(printer.status.slots) { slot in
                            VStack(spacing: 4) {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(colorFromHex(slot.colorHex))
                                        .frame(width: 9, height: 9)
                                    Text("A\(slot.id + 1)")
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                Text(slot.material)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(slot.isActive ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(slot.isActive ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1)
                            )
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Controls Tab

struct MinimalControlsTab: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !printer.mqttConnected {
                MinimalLANNotice(printer: printer)
            }

            // Speed
            VStack(alignment: .leading, spacing: 10) {
                Text("PRINT SPEED")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                Picker("", selection: Binding(
                    get: { printer.status.speedMode },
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

            // Temperatures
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
                    Button("Off") { printer.applyTemperatures(nozzle: 0, bed: 0) }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                MinimalStepperRow(label: "Nozzle", live: Int(round(printer.status.nozzleTemp)), value: $printer.desiredNozzle, range: 0...320, step: 5)
                MinimalStepperRow(label: "Bed", live: Int(round(printer.status.bedTemp)), value: $printer.desiredBed, range: 0...110, step: 5)

                Button("Set Temperatures") { printer.applyTemperatures() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            Divider().opacity(0.28)

            // Fans
            VStack(alignment: .leading, spacing: 12) {
                Text("COOLING FANS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                MinimalFanRow(label: "Model", value: $printer.desiredModelFan, livePct: printer.status.modelFanPct)
                MinimalFanRow(label: "Aux", value: $printer.desiredAuxFan, livePct: printer.status.auxFanPct)
                MinimalFanRow(label: "Case", value: $printer.desiredCaseFan, livePct: printer.status.caseFanPct)

                Button("Apply Fans") { printer.applyFans() }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            Divider().opacity(0.28)

            // Light
            HStack {
                Text("Overhead Light")
                    .font(.callout)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { printer.status.ledOn },
                    set: { printer.toggleLight($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }
        }
    }
}

// MARK: - Upload Tab

struct MinimalUploadTab: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !printer.mqttConnected {
                MinimalLANNotice(printer: printer)
            }

            // Clean Dropzone
            VStack(spacing: 10) {
                if let url = printer.selectedGcodeURL {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 22, weight: .light))
                            .foregroundColor(.accentColor)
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
                    .padding(.vertical, 24)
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
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension.lowercased() == "gcode" else { return }
                    Task { @MainActor in printer.setSelectedFile(url) }
                }
                return true
            }

            Divider().opacity(0.28)

            // Print Options
            VStack(alignment: .leading, spacing: 14) {
                Text("OPTIONS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                HStack {
                    Text("Filament Slot")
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
            .disabled(printer.selectedGcodeURL == nil || printer.isUploading)

            if let st = printer.uploadStatus {
                Text(st.text)
                    .font(.caption)
                    .foregroundColor(st.isError ? .red : .secondary)
            }
        }
    }
}

// MARK: - LAN Connection Popover

struct LANPopover: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("LAN Connection")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("Printer IP").font(.caption).foregroundColor(.secondary)
                TextField("192.168.99.95", text: $printer.printerIP)
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Serial Number").font(.caption).foregroundColor(.secondary)
                TextField("F01GKDF6UJJH577", text: $printer.printerSN)
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Access Code").font(.caption).foregroundColor(.secondary)
                SecureField("From printer Settings → Network", text: $printer.accessCode)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { printer.connectLAN() }
            }

            if let msg = printer.mqttMessage {
                Text(msg)
                    .font(.caption)
                    .foregroundColor(printer.mqttConnected ? .green : .orange)
            }

            HStack {
                if printer.mqttConnected {
                    Button("Disconnect") { printer.disconnectLAN() }
                }
                Spacer()
                Button(printer.mqttConnected ? "Reconnect" : "Connect") {
                    printer.connectLAN()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 280)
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
    let current: Int
    let target: Int?
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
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
    let live: Int
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.callout)
                Text("Now \(live)°C").font(.caption2).monospacedDigit().foregroundColor(.secondary)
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
    let livePct: Int

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).font(.callout).foregroundColor(.secondary)
                Spacer()
                Text("\(Int(round(value)))%")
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
        HStack {
            Text("Connect LAN to control printer.")
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Button("Connect") { printer.showConnectionPopover = true }
                .buttonStyle(.link)
                .font(.caption.weight(.medium))
        }
    }
}

// MARK: - App Entrypoint

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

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
        window.minSize = NSSize(width: 880, height: 540)
        window.contentView = NSHostingView(rootView: ContentView())
        window.center()
        window.setFrameAutosaveName("3DPrintMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
