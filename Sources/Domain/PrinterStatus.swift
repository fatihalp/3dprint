import Foundation

enum MachineStatus: Int {
    case initializing, idle, printing, loadingFilament, unloadingFilament, autoLeveling, pidCalibrating
    case resonanceTesting, selfChecking, updating, homing, fileTransferring, creatingTimelapse
    case extruderOperating, emergencyStop, powerLossRecovery

    var label: String {
        switch self {
        case .initializing: return "Initializing"
        case .idle: return "Idle"
        case .printing: return "Printing"
        case .loadingFilament: return "Loading Filament"
        case .unloadingFilament: return "Unloading Filament"
        case .autoLeveling: return "Auto Leveling"
        case .pidCalibrating: return "PID Calibrating"
        case .resonanceTesting: return "Resonance Testing"
        case .selfChecking: return "Self Checking"
        case .updating: return "Updating"
        case .homing: return "Homing"
        case .fileTransferring: return "File Transferring"
        case .creatingTimelapse: return "Creating Timelapse"
        case .extruderOperating: return "Extruder Operating"
        case .emergencyStop: return "Emergency Stop"
        case .powerLossRecovery: return "Power Loss Recovery"
        }
    }
}

/// `machine_status.sub_status` codes that change what the printer is really doing while `status` stays "printing".
enum PrintingStage {
    static let pausing = 2501
    static let paused: Set<Int> = [2502, 2505]
}

enum PrinterPhase: Equatable {
    case offline
    case connecting
    case unknown
    case idle
    case printing
    case pausing
    case paused
    case completed
    case busy(String)

    var label: String {
        switch self {
        case .offline: return "Offline"
        case .connecting: return "Connecting…"
        case .unknown: return "Unknown"
        case .idle: return "Idle"
        case .printing: return "Printing"
        case .pausing: return "Pausing"
        case .paused: return "Paused"
        case .completed: return "Completed"
        case .busy(let name): return name
        }
    }

    var isPaused: Bool { self == .paused }
}

enum SlotState {
    case loaded, error, preloaded, empty, standby

    var label: String {
        switch self {
        case .loaded: return "Takılı"
        case .error: return "Hata"
        case .preloaded: return "Hazır"
        case .empty: return "Boş"
        case .standby: return "Bekliyor"
        }
    }
}

struct FilamentSlot: Identifiable, Equatable {
    let id: Int
    var brand: String
    var filamentType: String
    var material: String
    var colorHex: String
    var rawStatus: Int
    var minTemperature: Int?
    var maxTemperature: Int?
    var isActive: Bool

    var isEmpty: Bool { rawStatus == 0 && !isActive }

    var state: SlotState {
        if isActive || rawStatus == 3 || rawStatus == 4 { return .loaded }
        if rawStatus == 999 { return .error }
        if rawStatus == 1 || rawStatus == 2 { return .preloaded }
        if rawStatus == 0 { return .empty }
        return .standby
    }

    var shortLabel: String {
        if isEmpty { return "Boş" }
        let label = filamentType.isEmpty ? material : filamentType
        return label.isEmpty ? "—" : label
    }

    var displayName: String {
        if isEmpty { return "Boş" }
        if !material.isEmpty { return material }
        return filamentType.isEmpty ? "Bilinmiyor" : filamentType
    }

    var editableProfile: FilamentProfile {
        guard !isEmpty else { return FilamentProfile() }
        let type = filamentType.isEmpty ? FilamentProfile.defaultType : filamentType
        return FilamentProfile(
            brand: brand.isEmpty ? FilamentProfile.defaultBrand : brand,
            type: type,
            name: material.isEmpty ? type : material,
            colorHex: colorHex.isEmpty ? FilamentProfile.defaultColorHex : colorHex,
            minTemperature: minTemperature ?? FilamentProfile.defaultMinTemperature,
            maxTemperature: maxTemperature ?? FilamentProfile.defaultMaxTemperature
        )
    }

    init(id: Int, tray: JSONObject, activeTrayID: Int?) {
        let name = tray.string("filament_name") ?? ""
        let type = tray.string("filament_type") ?? ""
        self.id = id
        brand = tray.string("brand") ?? ""
        filamentType = type
        material = name.isEmpty ? type : name
        colorHex = tray.string("filament_color") ?? ""
        rawStatus = tray.int("status") ?? 0
        minTemperature = tray.int("filament_min_temp")
        maxTemperature = tray.int("filament_max_temp")
        isActive = id == activeTrayID
    }
}

struct PrinterFile: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let sizeBytes: Int64?

    static func parseList(from payload: JSONObject) -> [PrinterFile]? {
        let list = payload.firstValue(forKeys: ["file_list", "files", "list"])
        if let entries = list as? [JSONObject] {
            return entries.compactMap { entry in
                guard let name = entry.firstValue(forKeys: ["name", "filename", "file_name"]) as? String, !name.isEmpty else { return nil }
                let size = (entry.firstValue(forKeys: ["size", "file_size"]) as? NSNumber)?.int64Value
                return PrinterFile(name: name, sizeBytes: size)
            }
        }
        if let names = list as? [String] {
            return names.filter { !$0.isEmpty }.map { PrinterFile(name: $0, sizeBytes: nil) }
        }
        return nil
    }
}

struct PrinterStatus: Equatable {
    struct Position: Equatable {
        var x: Double?
        var y: Double?
        var z: Double?

        var isKnown: Bool { x != nil && y != nil && z != nil }
    }

    struct FanSpeeds: Equatable {
        var model: Int?
        var aux: Int?
        var chassis: Int?

        var isKnown: Bool { model != nil && aux != nil && chassis != nil }
    }

    private static let resumedAfterSeconds = 5

    var hasTelemetry = false
    /// True once a full status reply has arrived. The broadcast packets only carry changes, so before that
    /// missing values mean "not received yet", never "idle".
    private(set) var hasSnapshot = false
    var printerName: String?
    var modelName: String?
    var firmwareVersion: String?
    var state: String?
    var machineStatus: MachineStatus?
    var subStatus: Int?
    var progress: Int?
    var filename: String?
    var currentLayer: Int?
    var totalLayer: Int?
    var elapsedSeconds: Int?
    var remainingSeconds: Int?
    var nozzleTemperature: Double?
    var nozzleTarget: Double?
    var bedTemperature: Double?
    var bedTarget: Double?
    var chamberTemperature: Double?
    var position = Position()
    var speedModeCode: Int?
    var fans = FanSpeeds()
    var isLightOn: Bool?
    var autoRefill: Bool?
    var exceptions: [Int] { Set(statusExceptions).union(reportedExceptions).sorted() }
    var slots: [FilamentSlot] = []
    var activeTrayID: Int?
    var diskTotalBytes: Int64?
    var diskFreeBytes: Int64?
    /// The printer sends an error once and soon reports an empty list again, even while the job stays paused by it.
    /// So the last error is kept until the job prints on, ends or is replaced. Only the print time shows that reliably:
    /// it stands still during a pause, while the stage codes also change when filament is loaded or pulled back.
    private(set) var alerts: [Int] = []
    private var elapsedAtAlert: Int?
    private(set) var jobID = ""
    private var statusExceptions: [Int] = []
    private var reportedExceptions: [Int] = []

    var normalizedState: String {
        (state ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var phase: PrinterPhase {
        guard hasTelemetry else { return .connecting }
        switch normalizedState {
        case "paused": return .paused
        case "pausing": return .pausing
        case "complete", "completed": return .completed
        default: break
        }
        if let machineStatus {
            switch machineStatus {
            case .idle: return hasSnapshot ? .idle : .unknown
            case .printing:
                if let subStatus, PrintingStage.paused.contains(subStatus) { return .paused }
                return subStatus == PrintingStage.pausing ? .pausing : .printing
            default: return .busy(machineStatus.label)
            }
        }
        if normalizedState == "printing" { return .printing }
        if !normalizedState.isEmpty { return .busy(normalizedState.capitalized) }
        return .unknown
    }

    /// Auto-refill may switch to another spool, which matters when that spool is a different material or colour.
    func feedingWarning(expected slot: Int) -> String? {
        guard hasActiveJob, currentLayer ?? 0 > 0, let activeTrayID, activeTrayID >= 0, activeTrayID != slot else { return nil }
        return "A\(slot + 1) seçildi, yazıcı A\(activeTrayID + 1) yuvasından besliyor."
    }

    var hasActiveJob: Bool {
        guard hasTelemetry else { return false }
        if ["printing", "paused", "pausing", "resuming"].contains(normalizedState) { return true }
        if machineStatus == .printing { return true }
        return !(filename ?? "").isEmpty && (remainingSeconds ?? 0) > 0
    }

    var isPrinting: Bool { phase == .printing }

    /// Why the job stands still; nil when it does not.
    var pauseReason: String? {
        guard phase == .paused || phase == .pausing else { return nil }
        return alerts.isEmpty ? "Yazıcı bir neden bildirmedi." : alertText
    }

    var alertText: String { alerts.map { "\(PrinterAlert.describe($0)) (\($0))." }.joined(separator: "\n") }

    static func hasPrintedOn(from before: Int, to now: Int) -> Bool { now > before + resumedAfterSeconds }

    mutating func restoreAlerts(_ codes: [Int]) {
        alerts = codes
        elapsedAtAlert = elapsedSeconds
    }

    /// A new job may start only when the full status is known and nothing is running, paused or in error.
    var startBlocker: String? {
        if let code = exceptions.first(where: PrinterAlert.isBlocking) { return "Yazıcı hata veriyor: \(PrinterAlert.describe(code)) (\(code))" }
        guard hasSnapshot else { return "Yazıcının tam durumu henüz alınamadı." }
        switch phase {
        case .idle, .completed: return hasActiveJob ? "Yazıcıda süren bir iş var." : nil
        default: return "Yazıcı hazır değil (\(phase.turkishLabel))."
        }
    }

    var speedLabel: String? { speedModeCode.map(SpeedMode.label(forCode:)) }

    var slotsByID: [Int: FilamentSlot] {
        Dictionary(slots.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    mutating func apply(_ payload: JSONObject, isSnapshot: Bool = false) {
        let previousJob = jobID
        hasTelemetry = true
        defer {
            if !exceptions.isEmpty {
                restoreAlerts(exceptions)
            } else if phase == .idle || !previousJob.isEmpty && jobID != previousJob
                || phase == .printing && Self.hasPrintedOn(from: elapsedAtAlert ?? 0, to: elapsedSeconds ?? 0) {
                alerts = []
            }
        }
        if isSnapshot { hasSnapshot = true }
        applyAttributes(payload)
        applyStorage(payload)
        applyMachine(payload)
        if let machine = payload.object("machine_status") { applyMachine(machine) }
        if let job = payload.object("print_status") { applyJob(job) }
        applySensors(payload)
        applyCanvas(payload)
        if let report = payload.object("exception") {
            reportedExceptions = (report.object("exception_code") ?? [:]).keys.compactMap(Int.init)
        }
    }

    private mutating func applyAttributes(_ payload: JSONObject) {
        if let name = payload.nonEmptyString("name") ?? payload.nonEmptyString("hostname") { printerName = name }
        if let model = payload.nonEmptyString("model") { modelName = model }
        if let firmware = payload.nonEmptyString("firmware_version") ?? payload.nonEmptyString("version") { firmwareVersion = firmware }
    }

    private mutating func applyStorage(_ payload: JSONObject) {
        // File listings also carry a "total", but there it counts files.
        guard payload["file_list"] == nil else { return }
        if let total = (payload.firstValue(forKeys: ["total", "total_size", "capacity"]) as? NSNumber)?.int64Value {
            diskTotalBytes = total
        }
        if let free = (payload.firstValue(forKeys: ["free", "free_size", "available"]) as? NSNumber)?.int64Value {
            diskFreeBytes = free
        }
    }

    private mutating func applyMachine(_ payload: JSONObject) {
        if let progress = payload.int("progress") { self.progress = progress }
        if let code = payload.int("status") { machineStatus = MachineStatus(rawValue: code) }
        if let code = payload.int("sub_status") { subStatus = code }
        if let codes = payload["exception_status"] as? [Int] { statusExceptions = codes }
    }

    private mutating func applyJob(_ job: JSONObject) {
        if let uuid = job.string("uuid") {
            if !uuid.isEmpty && uuid != jobID { totalLayer = nil }
            jobID = uuid
        }
        if let filename = job.string("filename") { self.filename = filename }
        if let state = job.string("state") { self.state = state }
        if let layer = job.int("current_layer") { currentLayer = layer }
        if let layers = job.int("total_layer") { totalLayer = layers }
        if let elapsed = job.int("print_duration") { elapsedSeconds = elapsed }
        if let remaining = job.int("remaining_time_sec") { remainingSeconds = remaining }
    }

    private mutating func applySensors(_ payload: JSONObject) {
        if let extruder = payload.object("extruder") {
            if let value = extruder.double("temperature") { nozzleTemperature = value }
            if let value = extruder.double("target") { nozzleTarget = value }
        }
        if let bed = payload.object("heater_bed") {
            if let value = bed.double("temperature") { bedTemperature = value }
            if let value = bed.double("target") { bedTarget = value }
        }
        if let value = payload.object("ztemperature_sensor")?.double("temperature") { chamberTemperature = value }
        if let motion = payload.object("gcode_move") {
            if let value = motion.double("x") { position.x = value }
            if let value = motion.double("y") { position.y = value }
            if let value = motion.double("z") { position.z = value }
            if let mode = motion.int("speed_mode") { speedModeCode = mode }
        }
        if let fanGroup = payload.object("fans") {
            if let percent = Self.fanPercent(fanGroup, "fan") { fans.model = percent }
            if let percent = Self.fanPercent(fanGroup, "aux_fan") { fans.aux = percent }
            if let percent = Self.fanPercent(fanGroup, "box_fan") { fans.chassis = percent }
        }
        if let led = payload.object("led")?.int("status") { isLightOn = led != 0 }
    }

    private mutating func applyCanvas(_ payload: JSONObject) {
        guard let canvas = payload.object("canvas_info") ?? (payload["canvas_list"] != nil ? payload : nil) else { return }
        if let refill = canvas.bool("auto_refill") { autoRefill = refill }
        if let active = canvas.int("active_tray_id") { activeTrayID = active }
        guard let trays = canvas.objects("canvas_list")?.first?.objects("tray_list") else { return }
        slots = trays
            .compactMap { tray in tray.int("tray_id").map { FilamentSlot(id: $0, tray: tray, activeTrayID: activeTrayID) } }
            .sorted { $0.id < $1.id }
    }

    private static func fanPercent(_ fans: JSONObject, _ key: String) -> Int? {
        fans.object(key)?.double("speed").map { Int(($0 / 255 * 100).rounded()) }
    }
}
