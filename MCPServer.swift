import AppKit
import Foundation

// MARK: - Live-Only Printer Snapshot for MCP (No Fake Defaults)

struct MCPPrinterSnapshot {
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
    var exceptions: [Int]?
    var slots: [[String: Any]]?
    var activeTrayId: Int?
    var diskTotalBytes: Int64?
    var diskFreeBytes: Int64?
    var localFiles: [[String: Any]]?
    var lastUpdate: Date?

    var hasLiveTelemetry: Bool {
        isOnline && lastUpdate != nil
    }

    var speedModeLabel: String? {
        guard let mode = speedMode else { return nil }
        switch mode {
        case 0: return "silent"
        case 1: return "balanced"
        case 2: return "sport"
        case 3: return "ludicrous"
        default: return "mode_\(mode)"
        }
    }

    var displayState: String {
        if !isOnline { return "offline" }
        guard let raw = state else { return hasLiveTelemetry ? "idle" : "N/A" }
        let s = raw.lowercased()
        switch s {
        case "printing", "paused": return s
        case "complete", "completed": return "completed"
        case "": return (filename?.isEmpty == false) ? "active" : "idle"
        default: return s
        }
    }

    var hasActiveJob: Bool {
        guard hasLiveTelemetry else { return false }
        let s = (state ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let inactiveStates: Set<String> = [
            "idle", "complete", "completed", "cancelled", "canceled", "stopped", "ready", "standby"
        ]
        if inactiveStates.contains(s) {
            return (remainingTimeSec ?? 0) > 0
        }
        if !s.isEmpty { return true }
        if let fn = filename, !fn.isEmpty { return true }
        if let rem = remainingTimeSec, rem > 0 { return true }
        if let prog = progress, prog > 0 && prog < 100 { return true }
        if let code = machineStatusCode, code > 0 { return true }
        return false
    }

    mutating func apply(_ obj: [String: Any], timestamp: Date) {
        isOnline = true
        lastUpdate = timestamp

        if let name = obj["name"] as? String, !name.isEmpty { printerName = name }
        else if let host = obj["hostname"] as? String, !host.isEmpty { printerName = host }
        if let model = obj["model"] as? String, !model.isEmpty { modelName = model }
        if let fw = obj["firmware_version"] as? String, !fw.isEmpty { firmwareVersion = fw }
        else if let fw = obj["version"] as? String, !fw.isEmpty { firmwareVersion = fw }

        if let total = int64(obj["total"] ?? obj["total_size"] ?? obj["capacity"]) { diskTotalBytes = total }
        if let free = int64(obj["free"] ?? obj["free_size"] ?? obj["available"]) { diskFreeBytes = free }

        if let rawList = (obj["file_list"] ?? obj["files"] ?? obj["list"]) as? [[String: Any]] {
            localFiles = rawList.compactMap { item in
                let name = (item["name"] as? String) ?? (item["filename"] as? String) ?? (item["file_name"] as? String) ?? ""
                guard !name.isEmpty else { return nil }
                var entry: [String: Any] = ["name": name]
                if let size = int64(item["size"] ?? item["file_size"]) { entry["size_bytes"] = size }
                return entry
            }
        } else if let rawNames = (obj["file_list"] ?? obj["files"] ?? obj["list"]) as? [String] {
            localFiles = rawNames.filter { !$0.isEmpty }.map { ["name": $0] }
        }

        if let prog = obj["progress"] as? Int { progress = prog }
        if let code = obj["status"] as? Int { machineStatusCode = code }
        if let exc = obj["exception_status"] as? [Int] { exceptions = exc }

        if let ms = obj["machine_status"] as? [String: Any] {
            if let prog = ms["progress"] as? Int { progress = prog }
            if let code = ms["status"] as? Int { machineStatusCode = code }
            if let exc = ms["exception_status"] as? [Int] { exceptions = exc }
        }
        if let ps = obj["print_status"] as? [String: Any] {
            if let fn = ps["filename"] as? String { filename = fn }
            if let st = ps["state"] as? String { state = st }
            if let cl = ps["current_layer"] as? Int { currentLayer = cl }
            if let tl = ps["total_layer"] as? Int { totalLayer = tl }
            if let dur = ps["print_duration"] as? Int { printDurationSec = dur }
            if let rem = ps["remaining_time_sec"] as? Int { remainingTimeSec = rem }
        }
        if let ex = obj["extruder"] as? [String: Any] {
            if let t = num(ex["temperature"]) { nozzleTemp = t }
            if let t = num(ex["target"]) { nozzleTarget = t }
        }
        if let hb = obj["heater_bed"] as? [String: Any] {
            if let t = num(hb["temperature"]) { bedTemp = t }
            if let t = num(hb["target"]) { bedTarget = t }
        }
        if let zt = obj["ztemperature_sensor"] as? [String: Any], let t = num(zt["temperature"]) {
            chamberTemp = t
        }
        if let gm = obj["gcode_move"] as? [String: Any] {
            if let x = num(gm["x"]) { posX = x }
            if let y = num(gm["y"]) { posY = y }
            if let z = num(gm["z"]) { posZ = z }
            if let sm = gm["speed_mode"] as? Int { speedMode = sm }
        }
        if let fans = obj["fans"] as? [String: Any] {
            if let f = fans["fan"] as? [String: Any], let sp = num(f["speed"]) {
                modelFanPct = Int(round((sp / 255.0) * 100.0))
            }
            if let f = fans["aux_fan"] as? [String: Any], let sp = num(f["speed"]) {
                auxFanPct = Int(round((sp / 255.0) * 100.0))
            }
            if let f = fans["box_fan"] as? [String: Any], let sp = num(f["speed"]) {
                caseFanPct = Int(round((sp / 255.0) * 100.0))
            }
        }
        if let led = obj["led"] as? [String: Any], let st = led["status"] as? Int {
            ledOn = (st != 0)
        }

        let canvasContainer = (obj["canvas_info"] as? [String: Any]) ?? (obj["canvas_list"] != nil ? obj : nil)
        if let ci = canvasContainer {
            if let ar = ci["auto_refill"] as? Bool { autoRefill = ar }
            else if let arInt = ci["auto_refill"] as? Int { autoRefill = (arInt != 0) }
            let activeTray = (ci["active_tray_id"] as? Int) ?? activeTrayId
            activeTrayId = activeTray
            if let list = ci["canvas_list"] as? [[String: Any]],
               let first = list.first,
               let trays = first["tray_list"] as? [[String: Any]] {
                slots = trays.compactMap { tray in
                    guard let id = tray["tray_id"] as? Int else { return nil }
                    let brand = (tray["brand"] as? String) ?? ""
                    let name = (tray["filament_name"] as? String) ?? ""
                    let type = (tray["filament_type"] as? String) ?? ""
                    let material = !name.isEmpty ? name : type
                    let hex = (tray["filament_color"] as? String) ?? ""
                    var d: [String: Any] = [
                        "slot_index": id,
                        "slot_number": id + 1,
                        "label": "A\(id + 1)",
                        "brand": brand.isEmpty ? NSNull() : brand,
                        "filament_type": type.isEmpty ? NSNull() : type,
                        "material": material.isEmpty ? NSNull() : material,
                        "color_hex": hex.isEmpty ? NSNull() : hex,
                        "active": id == (activeTray ?? -1)
                    ]
                    if let minT = tray["filament_min_temp"] as? Int { d["min_temp_c"] = minT }
                    if let maxT = tray["filament_max_temp"] as? Int { d["max_temp_c"] = maxT }
                    return d
                }
            }
        }
    }

    func toDictionary(printerIP: String, mqttConnected: Bool, lastError: String?) -> [String: Any] {
        let live = mqttConnected && hasLiveTelemetry
        let na: Any = NSNull()

        var dict: [String: Any] = [
            "printer_name": live ? (printerName ?? na) : na,
            "model": live ? (modelName ?? "Elegoo Centauri Carbon 2") : "Elegoo Centauri Carbon 2",
            "firmware_version": live ? (firmwareVersion ?? na) : na,
            "printer_ip": printerIP,
            "connected": mqttConnected && isOnline,
            "online": isOnline,
            "has_live_telemetry": live,
            "state": displayState,
            "has_active_job": live ? hasActiveJob : false,
            "progress_percent": live ? (progress ?? na) : na,
            "filename": live ? (filename ?? na) : na,
            "current_layer": live ? (currentLayer ?? na) : na,
            "total_layer": live ? (totalLayer ?? na) : na,
            "elapsed_seconds": live ? (printDurationSec ?? na) : na,
            "remaining_seconds": live ? (remainingTimeSec ?? na) : na,
            "temperatures": [
                "nozzle_c": live ? (nozzleTemp.map { round($0 * 10) / 10 } ?? na) : na,
                "nozzle_target_c": live ? (nozzleTarget.map { round($0 * 10) / 10 } ?? na) : na,
                "bed_c": live ? (bedTemp.map { round($0 * 10) / 10 } ?? na) : na,
                "bed_target_c": live ? (bedTarget.map { round($0 * 10) / 10 } ?? na) : na,
                "chamber_c": live ? (chamberTemp.map { round($0 * 10) / 10 } ?? na) : na
            ],
            "position": [
                "x": live ? (posX.map { round($0 * 100) / 100 } ?? na) : na,
                "y": live ? (posY.map { round($0 * 100) / 100 } ?? na) : na,
                "z": live ? (posZ.map { round($0 * 100) / 100 } ?? na) : na
            ],
            "speed_mode": live ? (speedModeLabel ?? na) : na,
            "fans_percent": [
                "model": live ? (modelFanPct ?? na) : na,
                "aux": live ? (auxFanPct ?? na) : na,
                "case": live ? (caseFanPct ?? na) : na
            ],
            "overhead_light_on": live ? (ledOn ?? na) : na,
            "canvas": [
                "active_tray_id": live ? (activeTrayId ?? na) : na,
                "auto_refill": live ? (autoRefill ?? na) : na,
                "slots": live ? (slots ?? na) : na
            ],
            "storage": [
                "total_bytes": live ? (diskTotalBytes ?? na) : na,
                "free_bytes": live ? (diskFreeBytes ?? na) : na
            ],
            "exceptions": live ? (exceptions ?? []) : na
        ]
        if let ts = lastUpdate, live {
            dict["last_update_iso8601"] = ISO8601DateFormatter().string(from: ts)
        } else {
            dict["last_update_iso8601"] = na
        }
        if let err = lastError, !err.isEmpty {
            dict["connection_note"] = err
        }
        return dict
    }

    private func num(_ value: Any?) -> Double? {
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

// MARK: - Printer Bridge for MCP

final class MCPPrinterBridge: @unchecked Sendable {
    private let lock = NSLock()
    private let mqtt = CC2MQTTClient()
    private let fileServer = LocalFileServer()
    private var fileServerStopWork: DispatchWorkItem?

    private var printerIP: String
    private var printerSN: String
    private var accessCode: String
    private let cameraHost: String
    private let cameraUser: String

    private var mqttConnected = false
    private var lastDisconnectReason: String?
    private var snapshot = MCPPrinterSnapshot()
    private var statusReceivedSemaphores: [DispatchSemaphore] = []
    private var connectSemaphores: [DispatchSemaphore] = []

    init() {
        let env = ProcessInfo.processInfo.environment
        let defaults = UserDefaults.standard
        self.printerIP = env["PRINTER_IP"] ?? defaults.string(forKey: "cc2.printerIP") ?? "192.168.99.95"
        self.printerSN = env["PRINTER_SN"] ?? defaults.string(forKey: "cc2.printerSN") ?? "F01GKDF6UJJH577"
        self.accessCode = env["PRINTER_ACCESS_CODE"] ?? defaults.string(forKey: "cc2.accessCode") ?? ""
        self.cameraHost = env["CAMERA_HOST"] ?? "http://192.168.99.46"
        self.cameraUser = env["CAMERA_USER"] ?? "admin"

        mqtt.onEvent = { [weak self] event in
            self?.handleEvent(event)
        }
    }

    private func handleEvent(_ event: CC2MQTTClient.ConnectionEvent) {
        lock.lock()
        switch event {
        case .connected:
            mqttConnected = true
            snapshot.isOnline = true
            lastDisconnectReason = nil
            let sems = connectSemaphores
            connectSemaphores.removeAll()
            lock.unlock()
            sems.forEach { $0.signal() }

        case .registered(let ok, _, let msg):
            if !ok, let msg {
                lastDisconnectReason = msg
            }
            lock.unlock()

        case .rawTraffic:
            lock.unlock()

        case .disconnected(let reason):
            mqttConnected = false
            snapshot = MCPPrinterSnapshot()
            lastDisconnectReason = reason ?? "Disconnected"
            let cSems = connectSemaphores
            connectSemaphores.removeAll()
            let sSems = statusReceivedSemaphores
            statusReceivedSemaphores.removeAll()
            lock.unlock()
            cSems.forEach { $0.signal() }
            sSems.forEach { $0.signal() }

        case .message(let topic, let payload):
            var signalStatus = false
            if let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
                if topic.hasSuffix("/api_status") {
                    let body = (obj["result"] as? [String: Any]) ?? obj
                    snapshot.apply(body, timestamp: Date())
                    signalStatus = true
                } else if topic.hasSuffix("/api_response"), let result = obj["result"] as? [String: Any] {
                    snapshot.apply(result, timestamp: Date())
                    signalStatus = true
                }
            }
            let sems = signalStatus ? statusReceivedSemaphores : []
            if signalStatus { statusReceivedSemaphores.removeAll() }
            lock.unlock()
            sems.forEach { $0.signal() }
        }
    }

    func configure(printerIP: String?, printerSN: String?, accessCode: String?) -> [String: Any] {
        lock.lock()
        let defaults = UserDefaults.standard
        if let ip = printerIP?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
            self.printerIP = ip
            defaults.set(ip, forKey: "cc2.printerIP")
        }
        if let sn = printerSN?.trimmingCharacters(in: .whitespacesAndNewlines), !sn.isEmpty {
            self.printerSN = sn
            defaults.set(sn, forKey: "cc2.printerSN")
        }
        if let code = accessCode?.trimmingCharacters(in: .whitespacesAndNewlines) {
            self.accessCode = code
            defaults.set(code, forKey: "cc2.accessCode")
        }
        let currentIP = self.printerIP
        let currentSN = self.printerSN
        let hasCode = !self.accessCode.isEmpty
        mqttConnected = false
        snapshot = MCPPrinterSnapshot()
        lock.unlock()

        mqtt.disconnect()
        let ok = ensureConnected(timeoutSeconds: 4.0)
        return [
            "printer_ip": currentIP,
            "printer_sn": currentSN,
            "access_code_configured": hasCode,
            "connected": ok.connected,
            "message": ok.error ?? "Connected to Elegoo Centauri Carbon 2 over LAN."
        ]
    }

    func ensureConnected(timeoutSeconds: Double = 4.0) -> (connected: Bool, error: String?) {
        lock.lock()
        if mqttConnected && snapshot.isOnline {
            lock.unlock()
            return (true, nil)
        }
        let ip = printerIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let sn = printerSN.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = accessCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ip.isEmpty else {
            lock.unlock()
            return (false, "Printer IP is not configured. Use configure_printer_connection or set it in the 3D Print app.")
        }
        guard !code.isEmpty else {
            lock.unlock()
            return (false, "Printer LAN Access Code is not configured. Set it in the 3D Print app or call configure_printer_connection.")
        }
        let sem = DispatchSemaphore(value: 0)
        connectSemaphores.append(sem)
        lock.unlock()

        mqtt.connect(host: ip, port: 1883, serialNumber: sn, username: "elegoo", accessCode: code)
        _ = sem.wait(timeout: .now() + timeoutSeconds)

        lock.lock()
        let connected = mqttConnected && snapshot.isOnline
        let reason = lastDisconnectReason
        lock.unlock()

        if connected {
            return (true, nil)
        }
        return (false, reason ?? "Printer at \(ip) did not respond within \(Int(timeoutSeconds))s. Verify the Centauri Carbon 2 is powered on and LAN Only Mode is enabled.")
    }

    func getStatus(refresh: Bool = true) -> [String: Any] {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        if conn.connected && refresh {
            lock.lock()
            let sem = DispatchSemaphore(value: 0)
            statusReceivedSemaphores.append(sem)
            lock.unlock()
            mqtt.sendCommand(method: 1002, params: [:])
            mqtt.sendCommand(method: 2005, params: [:])
            _ = sem.wait(timeout: .now() + 2.0)
        }
        lock.lock()
        let dict = snapshot.toDictionary(
            printerIP: printerIP,
            mqttConnected: mqttConnected,
            lastError: conn.error ?? lastDisconnectReason
        )
        lock.unlock()
        return dict
    }

    func controlPrintJob(action: String) -> (ok: Bool, message: String) {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        if action.lowercased() == "emergency_stop" {
            mqtt.sendCommand(method: 1007, params: [:])
            return (true, "Sent emergency stop (method 1007) to printer.")
        }

        _ = getStatus(refresh: true)
        lock.lock()
        let active = snapshot.hasActiveJob
        let state = snapshot.displayState
        lock.unlock()

        switch action.lowercased() {
        case "pause":
            guard active else {
                return (false, "Cannot pause: there is no active print job (current state: \(state)).")
            }
            mqtt.sendCommand(method: 1021)
            return (true, "Sent pause command to printer.")
        case "resume":
            guard active else {
                return (false, "Cannot resume: there is no active/paused print job (current state: \(state)).")
            }
            mqtt.sendCommand(method: 1023)
            return (true, "Sent resume command to printer.")
        case "stop", "cancel":
            guard active else {
                return (false, "Cannot stop: there is no active print job (current state: \(state)).")
            }
            mqtt.sendCommand(method: 1022)
            return (true, "Sent stop command to cancel the active print job.")
        default:
            return (false, "Unsupported action '\(action)'. Use 'pause', 'resume', 'stop', or 'emergency_stop'.")
        }
    }

    func setControls(
        nozzleTemp: Int?,
        bedTemp: Int?,
        speedMode: Int?,
        lightOn: Bool?,
        modelFanPct: Int?,
        auxFanPct: Int?,
        caseFanPct: Int?
    ) -> (ok: Bool, message: String) {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        var applied: [String] = []

        if nozzleTemp != nil || bedTemp != nil {
            var params: [String: Any] = [:]
            if let n = nozzleTemp {
                let clamped = min(320, max(0, n))
                params["extruder"] = clamped
                applied.append("nozzle=\(clamped)°C")
            }
            if let b = bedTemp {
                let clamped = min(110, max(0, b))
                params["heater_bed"] = clamped
                applied.append("bed=\(clamped)°C")
            }
            mqtt.sendCommand(method: 1028, params: params)
        }

        if let mode = speedMode {
            let clamped = min(3, max(0, mode))
            mqtt.sendCommand(method: 1031, params: ["mode": clamped])
            applied.append("speed_mode=\(clamped)")
        }

        if let light = lightOn {
            mqtt.sendCommand(method: 1029, params: ["power": light ? 1 : 0])
            applied.append("overhead_light=\(light ? "on" : "off")")
        }

        if modelFanPct != nil || auxFanPct != nil || caseFanPct != nil {
            var params: [String: Any] = [:]
            if let m = modelFanPct {
                let c = min(100, max(0, m))
                params["fan"] = Int(round((Double(c) / 100.0) * 255.0))
                applied.append("model_fan=\(c)%")
            }
            if let a = auxFanPct {
                let c = min(100, max(0, a))
                params["aux_fan"] = Int(round((Double(c) / 100.0) * 255.0))
                applied.append("aux_fan=\(c)%")
            }
            if let cf = caseFanPct {
                let c = min(100, max(0, cf))
                params["box_fan"] = Int(round((Double(c) / 100.0) * 255.0))
                applied.append("case_fan=\(c)%")
            }
            mqtt.sendCommand(method: 1030, params: params)
        }

        if applied.isEmpty {
            return (false, "No control parameters provided.")
        }
        return (true, "Applied: \(applied.joined(separator: ", ")).")
    }

    func moveAxes(action: String, axes: String?, distance: Double?) -> (ok: Bool, message: String) {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        switch action.lowercased() {
        case "home":
            let ax = (axes ?? "xyz").lowercased()
            guard ["x", "y", "z", "xy", "xyz"].contains(ax) else {
                return (false, "Invalid axes '\(ax)'. Use x, y, z, xy, or xyz.")
            }
            mqtt.sendCommand(method: 1026, params: ["homed_axes": ax])
            return (true, "Sent home command for axes: \(ax.uppercased()).")
        case "move", "jog":
            let ax = (axes ?? "").lowercased()
            guard ["x", "y", "z"].contains(ax) else {
                return (false, "For move action, specify single axis: 'x', 'y', or 'z'.")
            }
            guard let dist = distance else {
                return (false, "Missing required argument 'distance' (in mm).")
            }
            mqtt.sendCommand(method: 1027, params: ["axes": ax, "distance": dist])
            return (true, "Sent move command: axis \(ax.uppercased()) by \(dist)mm.")
        default:
            return (false, "Unsupported action '\(action)'. Use 'home' or 'move'.")
        }
    }

    func manageCanvas(
        action: String,
        slot: Int?,
        brand: String?,
        filamentType: String?,
        filamentName: String?,
        colorHex: String?,
        minTemp: Int?,
        maxTemp: Int?,
        autoRefill: Bool?
    ) -> (ok: Bool, message: String) {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        switch action.lowercased() {
        case "refresh", "status":
            lock.lock()
            let sem = DispatchSemaphore(value: 0)
            statusReceivedSemaphores.append(sem)
            lock.unlock()
            mqtt.sendCommand(method: 2005, params: [:])
            _ = sem.wait(timeout: .now() + 2.0)
            lock.lock()
            let canvasInfo: [String: Any] = [
                "active_tray_id": snapshot.activeTrayId ?? NSNull(),
                "auto_refill": snapshot.autoRefill ?? NSNull(),
                "slots": snapshot.slots ?? NSNull()
            ]
            lock.unlock()
            if let data = try? JSONSerialization.data(withJSONObject: canvasInfo, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                return (true, str)
            }
            return (true, "Refreshed CANVAS status.")

        case "load":
            guard let s = slot, (0...3).contains(s) else {
                return (false, "Specify slot 0..3 (A1..A4) to load.")
            }
            _ = getStatus(refresh: true)
            lock.lock()
            let curState = snapshot.displayState
            let activeId = snapshot.activeTrayId
            lock.unlock()
            if curState == "printing" {
                return (false, "Cannot load filament while a print is in progress.")
            }
            if activeId == s {
                return (false, "Slot \(s + 1) (A\(s + 1)) is already loaded.")
            }
            mqtt.sendCommand(method: 2001, params: ["canvas_id": 0, "tray_id": s])
            return (true, "Sent CANVAS load filament command for Slot \(s + 1) (A\(s + 1)).")

        case "unload":
            guard let s = slot, (0...3).contains(s) else {
                return (false, "Specify slot 0..3 (A1..A4) to unload.")
            }
            _ = getStatus(refresh: true)
            lock.lock()
            let curState = snapshot.displayState
            let activeId = snapshot.activeTrayId
            lock.unlock()
            if curState == "printing" {
                return (false, "Cannot unload filament while a print is in progress.")
            }
            if let activeId, activeId != s {
                return (false, "Slot \(s + 1) (A\(s + 1)) is not currently loaded (active slot: \(activeId >= 0 ? "A\(activeId + 1)" : "none")).")
            }
            mqtt.sendCommand(method: 2002, params: ["canvas_id": 0, "tray_id": s])
            return (true, "Sent CANVAS unload filament command for Slot \(s + 1) (A\(s + 1)).")

        case "edit":
            guard let s = slot, (0...3).contains(s) else {
                return (false, "Specify slot 0..3 (A1..A4) to edit.")
            }
            let type = (filamentType?.isEmpty == false) ? filamentType! : "PLA"
            let name = (filamentName?.isEmpty == false) ? filamentName! : type
            let br = (brand?.isEmpty == false) ? brand! : "ELEGOO"
            var color = (colorHex ?? "#16803C").trimmingCharacters(in: .whitespacesAndNewlines)
            if !color.hasPrefix("#") && (color.count == 6 || color.count == 3) { color = "#" + color }
            mqtt.sendCommand(method: 2003, params: [
                "canvas_id": 0,
                "tray_id": s,
                "brand": br,
                "filament_type": type,
                "filament_name": name,
                "filament_code": "",
                "filament_color": color,
                "filament_min_temp": minTemp ?? 190,
                "filament_max_temp": maxTemp ?? 230
            ])
            return (true, "Updated CANVAS Slot \(s + 1) (A\(s + 1)): \(br) \(name) (\(color), \(minTemp ?? 190)-\(maxTemp ?? 230)°C).")

        case "auto_refill":
            guard let enabled = autoRefill else {
                return (false, "Specify boolean 'auto_refill' (true or false).")
            }
            mqtt.sendCommand(method: 2004, params: ["auto_refill": enabled])
            return (true, "Set CANVAS auto_refill to \(enabled).")

        default:
            return (false, "Unsupported CANVAS action '\(action)'. Use refresh, load, unload, edit, or auto_refill.")
        }
    }

    func manageFiles(action: String, filename: String?, slot: Int, autoBedLeveling: Bool) -> (ok: Bool, message: String) {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        switch action.lowercased() {
        case "list":
            lock.lock()
            let sem = DispatchSemaphore(value: 0)
            statusReceivedSemaphores.append(sem)
            lock.unlock()
            mqtt.sendCommand(method: 1044, params: ["storage_media": "local", "offset": 0, "limit": 50])
            mqtt.sendCommand(method: 1048, params: [:])
            _ = sem.wait(timeout: .now() + 2.5)
            lock.lock()
            let out: [String: Any] = [
                "files": snapshot.localFiles ?? NSNull(),
                "disk_total_bytes": snapshot.diskTotalBytes ?? NSNull(),
                "disk_free_bytes": snapshot.diskFreeBytes ?? NSNull()
            ]
            lock.unlock()
            if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                return (true, str)
            }
            return (true, "Requested file list.")

        case "start":
            guard let fn = filename, !fn.isEmpty else {
                return (false, "Missing required argument 'filename'.")
            }
            let clampedSlot = min(3, max(0, slot))
            mqtt.sendCommand(method: 1020, params: [
                "file_name": fn,
                "filename": fn,
                "storage_media": "local",
                "config": [
                    "auto_bed_leveling": autoBedLeveling,
                    "bed_level_force": false,
                    "delay_video": false,
                    "slot_map": [["canvas_id": 0, "t": 0, "tray_id": clampedSlot]]
                ]
            ])
            return (true, "Started local file '\(fn)' on Slot A\(clampedSlot + 1) (auto_bed_leveling: \(autoBedLeveling)).")

        case "delete":
            guard let fn = filename, !fn.isEmpty else {
                return (false, "Missing required argument 'filename'.")
            }
            mqtt.sendCommand(method: 1047, params: [
                "storage_media": "local",
                "file_path": [fn]
            ])
            return (true, "Sent delete command for '\(fn)'.")

        default:
            return (false, "Unsupported file action '\(action)'. Use list, start, or delete.")
        }
    }

    func runCalibration(kind: String) -> (ok: Bool, message: String) {
        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        switch kind.lowercased() {
        case "auto_level":
            mqtt.sendCommand(method: 1032, params: [:])
            return (true, "Started Auto Bed Leveling (method 1032).")
        case "vibration":
            mqtt.sendCommand(method: 1033, params: [:])
            return (true, "Started Vibration / Input-Shaper Calibration (method 1033).")
        case "pid":
            mqtt.sendCommand(method: 1034, params: [:])
            return (true, "Started Heater PID Calibration (method 1034).")
        case "self_check":
            mqtt.sendCommand(method: 1035, params: [:])
            return (true, "Started Printer Self-Check (method 1035).")
        default:
            return (false, "Unsupported calibration '\(kind)'. Use auto_level, vibration, pid, or self_check.")
        }
    }

    func uploadAndPrint(filePath: String, startImmediately: Bool, slot: Int, autoBedLeveling: Bool) -> (ok: Bool, message: String) {
        let expanded = (filePath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (false, "File not found: \(url.path)")
        }
        guard url.pathExtension.lowercased() == "gcode" else {
            return (false, "Only .gcode files are supported (got: \(url.lastPathComponent)).")
        }

        let conn = ensureConnected(timeoutSeconds: 4.0)
        guard conn.connected else {
            return (false, conn.error ?? "Printer is offline.")
        }

        do {
            fileServerStopWork?.cancel()
            let (fileURLString, md5) = try fileServer.startServing(fileURL: url)
            let filename = url.lastPathComponent

            mqtt.sendCommand(method: 1300, params: [
                "fileName": filename,
                "fileUrl": fileURLString,
                "md5": md5
            ])

            if startImmediately {
                Thread.sleep(forTimeInterval: 4.0)
                let clampedSlot = min(3, max(0, slot))
                mqtt.sendCommand(method: 1020, params: [
                    "file_name": filename,
                    "config": [
                        "auto_bed_leveling": autoBedLeveling,
                        "bed_level_force": false,
                        "delay_video": false,
                        "slot_map": [["canvas_id": 0, "t": 0, "tray_id": clampedSlot]]
                    ]
                ])
            }

            let stopWork = DispatchWorkItem { [weak self] in
                self?.fileServer.stop()
            }
            fileServerStopWork = stopWork
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 45.0, execute: stopWork)

            if startImmediately {
                return (true, "Uploaded \(filename) (md5: \(md5)) and started print on Slot A\(min(3, max(0, slot)) + 1) (auto_bed_leveling: \(autoBedLeveling)).")
            } else {
                return (true, "Uploaded \(filename) (md5: \(md5)) to printer without starting print.")
            }
        } catch {
            return (false, "Upload failed: \(error.localizedDescription)")
        }
    }

    func captureCameraImage(source: String, cameraName: String?, channel: Int, savePath: String?) -> (data: Data?, meta: String, error: String?) {
        lock.lock()
        let curPrinterIP = printerIP.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.unlock()

        let savedCameras = CameraStore.load(defaultPrinterIP: curPrinterIP)
        var chosen: CameraProfile?
        if let name = cameraName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            chosen = savedCameras.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame })
        } else if source.lowercased() == "cc2" || source.lowercased() == "internal" {
            chosen = savedCameras.first(where: { $0.brand == .cc2Internal })
        } else if let selectedID = CameraStore.loadSelectedID(),
                  let active = savedCameras.first(where: { $0.id == selectedID && $0.brand != .cc2Internal }) {
            chosen = active
        } else {
            chosen = savedCameras.first(where: { $0.brand != .cc2Internal })
        }

        let src = source.lowercased()
        if chosen?.brand == .cc2Internal || (chosen == nil && (src == "cc2" || src == "internal")) {
            let conn = ensureConnected(timeoutSeconds: 2.0)
            if conn.connected {
                mqtt.sendCommand(method: 1042, params: ["enable": true])
                mqtt.sendCommand(method: 1054, params: ["Enable": 1])
            }
            let ip = (chosen?.ip.isEmpty == false ? chosen!.ip : curPrinterIP)
            let port = (chosen?.port ?? 8080) > 0 ? (chosen?.port ?? 8080) : 8080
            guard let url = URL(string: "http://\(ip):\(port)/mjpeg") else {
                return (nil, "", "Invalid printer IP for CC2 camera: \(ip)")
            }

            let mjpeg = CC2MJPEGClient()
            let sem = DispatchSemaphore(value: 0)
            let resultLock = NSLock()
            var captured: Data?
            var captureErr: String?
            var done = false

            mjpeg.start(
                url: url,
                onFrame: { frame in
                    resultLock.lock()
                    if !done {
                        done = true
                        captured = frame
                        resultLock.unlock()
                        mjpeg.stop()
                        sem.signal()
                    } else {
                        resultLock.unlock()
                    }
                },
                onError: { err in
                    resultLock.lock()
                    if !done {
                        done = true
                        captureErr = err
                        resultLock.unlock()
                        sem.signal()
                    } else {
                        resultLock.unlock()
                    }
                }
            )

            let waited = sem.wait(timeout: .now() + 6.0)
            mjpeg.stop()
            if waited == .timedOut && captured == nil {
                return (nil, "", captureErr ?? "Timed out waiting for a frame from CC2 internal camera at \(url.absoluteString).")
            }
            guard let data = captured else {
                return (nil, "", captureErr ?? "Failed to capture frame from CC2 camera.")
            }
            return finalizeImage(data: data, sourceLabel: "cc2 (\(url.absoluteString))", savePath: savePath)
        } else if let cam = chosen, cam.brand == .customRTSP {
            let rtsp = cam.ffmpegRTSPURL(printerIP: curPrinterIP)
            let sem = DispatchSemaphore(value: 0)
            var captured: Data?
            var captureErr: String?
            Task {
                do { captured = try await RTSPGrabber.fetchFrame(rtspURL: rtsp) }
                catch { captureErr = error.localizedDescription }
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 8.0)
            guard let data = captured else {
                return (nil, "", captureErr ?? "Failed to capture frame from RTSP camera \(cam.name).")
            }
            return finalizeImage(data: data, sourceLabel: "\(cam.name) (RTSP)", savePath: savePath)
        } else {
            let user = (chosen?.username.isEmpty == false) ? chosen!.username : cameraUser
            let pw: String?
            if let camPW = chosen?.password, !camPW.isEmpty {
                pw = camPW
            } else {
                pw = KeychainHelper.readPassword(service: "filament-camera", account: user)
            }
            guard let pw, !pw.isEmpty else {
                return (nil, "", "Camera password not found. Configure it in Camera Manager or macOS Keychain.")
            }
            let url: URL?
            if let cam = chosen, let snap = cam.httpSnapshotURL() {
                url = snap
            } else {
                let base = cameraHost.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                url = URL(string: "\(base)/ISAPI/Streaming/channels/\(channel)/picture")
            }
            guard let snapshotURL = url else {
                return (nil, "", "Invalid camera snapshot URL.")
            }

            let client = CameraClient(username: user, password: pw)
            let sem = DispatchSemaphore(value: 0)
            var captured: Data?
            var captureErr: String?

            Task {
                do {
                    captured = try await client.fetchFrame(from: snapshotURL)
                } catch {
                    captureErr = error.localizedDescription
                }
                sem.signal()
            }

            _ = sem.wait(timeout: .now() + 8.0)
            guard let data = captured else {
                return (nil, "", captureErr ?? "Failed to fetch snapshot from \(snapshotURL.absoluteString).")
            }
            let label = chosen.map { "\($0.name) [\($0.brand.rawValue)] (\(snapshotURL.absoluteString))" } ?? "external (\(snapshotURL.absoluteString))"
            return finalizeImage(data: data, sourceLabel: label, savePath: savePath)
        }
    }

    private func finalizeImage(data: Data, sourceLabel: String, savePath: String?) -> (data: Data?, meta: String, error: String?) {
        var dims = ""
        if let img = NSImage(data: data) {
            dims = " (\(Int(img.size.width))x\(Int(img.size.height)))"
        }
        var savedNote = ""
        if let path = savePath, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (path as NSString).expandingTildeInPath
            let fileURL = URL(fileURLWithPath: expanded)
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: fileURL)
                savedNote = " Saved to \(fileURL.path)."
            } catch {
                savedNote = " Failed to save to \(fileURL.path): \(error.localizedDescription)."
            }
        }
        let ts = ISO8601DateFormatter().string(from: Date())
        let meta = "Captured JPEG snapshot from \(sourceLabel)\(dims), \(data.count) bytes at \(ts).\(savedNote)"
        return (data, meta, nil)
    }

    func shutdown() {
        fileServerStopWork?.cancel()
        fileServer.stop()
        mqtt.disconnect()
    }
}

// MARK: - Stdio JSON-RPC 2.0 MCP Server

final class MCPServer {
    private let bridge = MCPPrinterBridge()

    func run() -> Never {
        defer { bridge.shutdown() }

        let stdin = FileHandle.standardInput
        var buffer = Data()
        let newline = UInt8(ascii: "\n")

        while true {
            let chunk = stdin.availableData
            if chunk.isEmpty {
                break
            }
            buffer.append(chunk)

            while let nlIndex = buffer.firstIndex(of: newline) {
                let lineData = Data(buffer[buffer.startIndex..<nlIndex])
                buffer.removeSubrange(buffer.startIndex...nlIndex)

                let trimmed = lineData.filter { $0 != UInt8(ascii: "\r") }
                if trimmed.isEmpty { continue }
                handleLine(trimmed)
            }
        }

        bridge.shutdown()
        exit(0)
    }

    private func handleLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            writeResponse(error(id: NSNull(), code: -32700, message: "Parse error"))
            return
        }

        let id = obj["id"]
        guard let method = obj["method"] as? String else {
            if let id {
                writeResponse(error(id: id, code: -32600, message: "Invalid Request: missing method"))
            }
            return
        }

        let isNotification = (id == nil)
        let params = (obj["params"] as? [String: Any]) ?? [:]

        switch method {
        case "initialize":
            let clientVersion = (params["protocolVersion"] as? String) ?? "2024-11-05"
            let result: [String: Any] = [
                "protocolVersion": clientVersion,
                "capabilities": [
                    "tools": [
                        "listChanged": false
                    ]
                ],
                "serverInfo": [
                    "name": "3dprint-cc2",
                    "version": "1.4"
                ],
                "instructions": "Dedicated MCP server for the Elegoo Centauri Carbon 2 with 4-slot CANVAS filament management, live-only telemetry (null when offline/unknown), full hardware/motion/calibration/file APIs, G-code upload & print, and live camera capture."
            ]
            if let id { writeResponse(success(id: id, result: result)) }

        case "notifications/initialized", "notifications/cancelled":
            return

        case "ping":
            if let id { writeResponse(success(id: id, result: [:])) }

        case "tools/list":
            if let id { writeResponse(success(id: id, result: ["tools": toolDefinitions()])) }

        case "tools/call":
            guard let id else { return }
            let name = (params["name"] as? String) ?? ""
            let arguments = (params["arguments"] as? [String: Any]) ?? [:]
            let result = callTool(name: name, arguments: arguments)
            writeResponse(success(id: id, result: result))

        default:
            if !isNotification, let id {
                writeResponse(error(id: id, code: -32601, message: "Method not found: \(method)"))
            }
        }
    }

    // MARK: - Tool Definitions (All Elegoo Centauri Carbon 2 APIs)

    private func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "get_printer_status",
                "description": "Get live status of the Elegoo Centauri Carbon 2 over LAN. Returns null for any metric not received live from the printer (never fake defaults).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "refresh": [
                            "type": "boolean",
                            "description": "Request a fresh status & CANVAS packet before returning (default: true)."
                        ]
                    ]
                ]
            ],
            [
                "name": "capture_camera_image",
                "description": "Capture a live JPEG image from the external IP camera or CC2 internal camera, returned directly as an MCP image content block.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "source": [
                            "type": "string",
                            "enum": ["external", "cc2"],
                            "description": "Camera source: 'external' (default, uses active configured Hikvision/Dahua/RTSP camera) or 'cc2' internal webcam."
                        ],
                        "camera_name": [
                            "type": "string",
                            "description": "Optional name of a specific camera configured in Camera Manager."
                        ],
                        "channel": [
                            "type": "integer",
                            "description": "Fallback external camera channel (default: 101)."
                        ],
                        "save_path": [
                            "type": "string",
                            "description": "Optional absolute file path to also save the JPEG on disk."
                        ]
                    ]
                ]
            ],
            [
                "name": "upload_and_print_gcode",
                "description": "Upload a local .gcode file to the Elegoo Centauri Carbon 2 over LAN and optionally start printing on a chosen 4-slot CANVAS tray.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "file_path": [
                            "type": "string",
                            "description": "Absolute path to the .gcode file on this Mac."
                        ],
                        "start_immediately": [
                            "type": "boolean",
                            "description": "Start printing right after uploading (default: true)."
                        ],
                        "slot": [
                            "type": "integer",
                            "minimum": 0,
                            "maximum": 3,
                            "description": "CANVAS filament slot index: 0=A1, 1=A2, 2=A3, 3=A4 (default: 0)."
                        ],
                        "auto_bed_leveling": [
                            "type": "boolean",
                            "description": "Run auto bed leveling before starting the print (default: false)."
                        ]
                    ],
                    "required": ["file_path"]
                ]
            ],
            [
                "name": "control_print_job",
                "description": "Pause, resume, stop, or emergency-stop the Elegoo Centauri Carbon 2.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": [
                            "type": "string",
                            "enum": ["pause", "resume", "stop", "emergency_stop"],
                            "description": "Action to perform."
                        ]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "set_printer_controls",
                "description": "Adjust nozzle/bed temperatures, print speed mode, overhead light, and cooling fan speeds.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "nozzle_temp": ["type": "integer", "minimum": 0, "maximum": 320],
                        "bed_temp": ["type": "integer", "minimum": 0, "maximum": 110],
                        "speed_mode": ["type": "string", "enum": ["silent", "balanced", "sport", "ludicrous"]],
                        "light_on": ["type": "boolean"],
                        "model_fan_pct": ["type": "integer", "minimum": 0, "maximum": 100],
                        "aux_fan_pct": ["type": "integer", "minimum": 0, "maximum": 100],
                        "case_fan_pct": ["type": "integer", "minimum": 0, "maximum": 100]
                    ]
                ]
            ],
            [
                "name": "move_printer_axes",
                "description": "Home axes (method 1026) or jog X/Y/Z axes by a distance in mm (method 1027).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["home", "move"]],
                        "axes": ["type": "string", "description": "For home: 'x','y','z','xy','xyz'. For move: 'x','y','z'."],
                        "distance": ["type": "number", "description": "Distance in mm for 'move' (positive or negative)."]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "manage_canvas_filament",
                "description": "Control the 4-slot Elegoo CANVAS filament system: refresh status (2005), load slot (2001), unload slot (2002), edit slot filament metadata (2003), or toggle auto-refill (2004).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["refresh", "load", "unload", "edit", "auto_refill"]],
                        "slot": ["type": "integer", "minimum": 0, "maximum": 3, "description": "Slot index: 0=A1, 1=A2, 2=A3, 3=A4."],
                        "brand": ["type": "string", "description": "Brand for 'edit' (e.g. ELEGOO)."],
                        "filament_type": ["type": "string", "description": "Material type for 'edit' (e.g. PLA, PETG, ABS, TPU)."],
                        "filament_name": ["type": "string", "description": "Display name for 'edit'."],
                        "color_hex": ["type": "string", "description": "Hex color for 'edit' (e.g. #16803C)."],
                        "min_temp": ["type": "integer", "description": "Minimum nozzle temp °C for 'edit'."],
                        "max_temp": ["type": "integer", "description": "Maximum nozzle temp °C for 'edit'."],
                        "auto_refill": ["type": "boolean", "description": "Enable/disable auto-refill for 'auto_refill'."]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "manage_printer_files",
                "description": "List local files & storage capacity (1044/1048), start printing an existing local file (1020), or delete a local file (1047).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["list", "start", "delete"]],
                        "filename": ["type": "string", "description": "File name on printer storage for 'start' or 'delete'."],
                        "slot": ["type": "integer", "minimum": 0, "maximum": 3, "description": "CANVAS slot (0..3) for 'start' (default: 0)."],
                        "auto_bed_leveling": ["type": "boolean", "description": "Auto bed leveling for 'start' (default: false)."]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "run_printer_calibration",
                "description": "Run built-in Centauri Carbon 2 calibration routines: auto_level (1032), vibration (1033), pid (1034), or self_check (1035).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "kind": ["type": "string", "enum": ["auto_level", "vibration", "pid", "self_check"]]
                    ],
                    "required": ["kind"]
                ]
            ],
            [
                "name": "configure_printer_connection",
                "description": "Update and save the Centauri Carbon 2 LAN IP, serial number, or LAN Access Code (shared with the desktop app) and reconnect.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "printer_ip": ["type": "string"],
                        "printer_sn": ["type": "string"],
                        "access_code": ["type": "string"]
                    ]
                ]
            ]
        ]
    }

    // MARK: - Tool Dispatch

    private func callTool(name: String, arguments: [String: Any]) -> [String: Any] {
        switch name {
        case "get_printer_status":
            let refresh = (arguments["refresh"] as? Bool) ?? true
            return textToolResult(jsonString(bridge.getStatus(refresh: refresh)), isError: false)

        case "capture_camera_image":
            let source = (arguments["source"] as? String) ?? "external"
            let cameraName = arguments["camera_name"] as? String
            let channel = (arguments["channel"] as? Int) ?? 101
            let savePath = arguments["save_path"] as? String
            let res = bridge.captureCameraImage(source: source, cameraName: cameraName, channel: channel, savePath: savePath)
            if let err = res.error { return textToolResult(err, isError: true) }
            guard let data = res.data else { return textToolResult("No image data received.", isError: true) }
            return [
                "content": [
                    ["type": "image", "data": data.base64EncodedString(), "mimeType": "image/jpeg"],
                    ["type": "text", "text": res.meta]
                ],
                "isError": false
            ]

        case "upload_and_print_gcode":
            guard let filePath = arguments["file_path"] as? String, !filePath.isEmpty else {
                return textToolResult("Missing required argument: file_path", isError: true)
            }
            let startImmediately = (arguments["start_immediately"] as? Bool) ?? true
            let slot = (arguments["slot"] as? Int) ?? 0
            let autoBedLeveling = (arguments["auto_bed_leveling"] as? Bool) ?? false
            let res = bridge.uploadAndPrint(filePath: filePath, startImmediately: startImmediately, slot: slot, autoBedLeveling: autoBedLeveling)
            return textToolResult(res.message, isError: !res.ok)

        case "control_print_job":
            guard let action = arguments["action"] as? String, !action.isEmpty else {
                return textToolResult("Missing required argument: action", isError: true)
            }
            let res = bridge.controlPrintJob(action: action)
            return textToolResult(res.message, isError: !res.ok)

        case "set_printer_controls":
            var speedMode: Int?
            if let modeStr = (arguments["speed_mode"] as? String)?.lowercased() {
                switch modeStr {
                case "silent": speedMode = 0
                case "balanced": speedMode = 1
                case "sport": speedMode = 2
                case "ludicrous": speedMode = 3
                default:
                    return textToolResult("Invalid speed_mode '\(modeStr)'.", isError: true)
                }
            }
            let res = bridge.setControls(
                nozzleTemp: arguments["nozzle_temp"] as? Int,
                bedTemp: arguments["bed_temp"] as? Int,
                speedMode: speedMode,
                lightOn: arguments["light_on"] as? Bool,
                modelFanPct: arguments["model_fan_pct"] as? Int,
                auxFanPct: arguments["aux_fan_pct"] as? Int,
                caseFanPct: arguments["case_fan_pct"] as? Int
            )
            return textToolResult(res.message, isError: !res.ok)

        case "move_printer_axes":
            guard let action = arguments["action"] as? String, !action.isEmpty else {
                return textToolResult("Missing required argument: action", isError: true)
            }
            let dist: Double? = (arguments["distance"] as? Double) ?? (arguments["distance"] as? Int).map(Double.init)
            let res = bridge.moveAxes(action: action, axes: arguments["axes"] as? String, distance: dist)
            return textToolResult(res.message, isError: !res.ok)

        case "manage_canvas_filament":
            guard let action = arguments["action"] as? String, !action.isEmpty else {
                return textToolResult("Missing required argument: action", isError: true)
            }
            let res = bridge.manageCanvas(
                action: action,
                slot: arguments["slot"] as? Int,
                brand: arguments["brand"] as? String,
                filamentType: arguments["filament_type"] as? String,
                filamentName: arguments["filament_name"] as? String,
                colorHex: arguments["color_hex"] as? String,
                minTemp: arguments["min_temp"] as? Int,
                maxTemp: arguments["max_temp"] as? Int,
                autoRefill: arguments["auto_refill"] as? Bool
            )
            return textToolResult(res.message, isError: !res.ok)

        case "manage_printer_files":
            guard let action = arguments["action"] as? String, !action.isEmpty else {
                return textToolResult("Missing required argument: action", isError: true)
            }
            let res = bridge.manageFiles(
                action: action,
                filename: arguments["filename"] as? String,
                slot: (arguments["slot"] as? Int) ?? 0,
                autoBedLeveling: (arguments["auto_bed_leveling"] as? Bool) ?? false
            )
            return textToolResult(res.message, isError: !res.ok)

        case "run_printer_calibration":
            guard let kind = arguments["kind"] as? String, !kind.isEmpty else {
                return textToolResult("Missing required argument: kind", isError: true)
            }
            let res = bridge.runCalibration(kind: kind)
            return textToolResult(res.message, isError: !res.ok)

        case "configure_printer_connection":
            let dict = bridge.configure(
                printerIP: arguments["printer_ip"] as? String,
                printerSN: arguments["printer_sn"] as? String,
                accessCode: arguments["access_code"] as? String
            )
            return textToolResult(jsonString(dict), isError: false)

        default:
            return textToolResult("Unknown tool: \(name)", isError: true)
        }
    }

    // MARK: - JSON-RPC Helpers

    private func textToolResult(_ text: String, isError: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }

    private func success(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func jsonString(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    private func writeResponse(_ obj: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: obj, options: []) else { return }
        data.append(UInt8(ascii: "\n"))
        FileHandle.standardOutput.write(data)
    }
}
