import Foundation

enum RPCMethod: Int {
    case attributes = 1001
    case status = 1002
    case emergencyStop = 1007
    case startPrint = 1020
    case pausePrint = 1021
    case stopPrint = 1022
    case resumePrint = 1023
    case homeAxes = 1026
    case moveAxis = 1027
    case setTemperatures = 1028
    case setLight = 1029
    case setFans = 1030
    case setSpeedMode = 1031
    case autoLevel = 1032
    case vibrationCalibration = 1033
    case pidCalibration = 1034
    case selfCheck = 1035
    case setWebcam = 1042
    case listFiles = 1044
    case fileThumbnail = 1045
    case deleteFile = 1047
    case storageInfo = 1048
    case startVideoStream = 1054
    case uploadFile = 1300
    case loadFilament = 2001
    case unloadFilament = 2002
    case editFilament = 2003
    case setAutoRefill = 2004
    case canvasStatus = 2005
}

enum PrinterLimits {
    static let nozzleTemperature = 0...320
    static let bedTemperature = 0...110
    static let fanPercent = 0...100
    static let canvasSlots = 0...3
    static let canvasSlotCount = 4
}

enum SpeedMode: Int, CaseIterable, Identifiable {
    case silent, balanced, sport, ludicrous

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .silent: return "Silent"
        case .balanced: return "Balanced"
        case .sport: return "Sport"
        case .ludicrous: return "Ludicrous"
        }
    }

    init?(name: String) {
        guard let match = Self.allCases.first(where: { $0.label.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        self = match
    }

    static func label(forCode code: Int) -> String {
        SpeedMode(rawValue: code)?.label ?? "Mode \(code)"
    }
}

enum Calibration: String, CaseIterable, Identifiable {
    case autoLevel = "auto_level"
    case vibration
    case pid
    case selfCheck = "self_check"

    var id: String { rawValue }

    var method: RPCMethod {
        switch self {
        case .autoLevel: return .autoLevel
        case .vibration: return .vibrationCalibration
        case .pid: return .pidCalibration
        case .selfCheck: return .selfCheck
        }
    }

    var title: String {
        switch self {
        case .autoLevel: return "Auto Level"
        case .vibration: return "Vibration"
        case .pid: return "PID Tuning"
        case .selfCheck: return "Self Check"
        }
    }
}

enum Axis: String, CaseIterable {
    case x, y, z
}

struct PrintOptions: Equatable {
    var slot = 0
    var autoBedLeveling = false
}

struct FilamentProfile: Equatable {
    static let defaultBrand = "ELEGOO"
    static let defaultType = "PLA"
    static let defaultColorHex = "#16803C"
    static let defaultMinTemperature = 190
    static let defaultMaxTemperature = 230

    var brand = defaultBrand
    var type = defaultType
    var name = defaultType
    var colorHex = defaultColorHex
    var minTemperature = defaultMinTemperature
    var maxTemperature = defaultMaxTemperature

    var normalizedColorHex: String {
        let trimmed = colorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return Self.defaultColorHex }
        let isBareHex = !trimmed.hasPrefix("#") && (trimmed.count == 6 || trimmed.count == 3)
        return isBareHex ? "#" + trimmed : trimmed
    }
}

struct PrinterCommand: @unchecked Sendable {
    let method: Int
    let label: String
    let params: JSONObject
    let followUps: [PrinterCommand]

    init(method: Int, label: String, params: JSONObject = [:], followUps: [PrinterCommand] = [.refreshStatus]) {
        self.method = method
        self.label = label
        self.params = params
        self.followUps = followUps
    }

    init(_ method: RPCMethod, label: String, params: JSONObject = [:], followUps: [PrinterCommand] = [.refreshStatus]) {
        self.init(method: method.rawValue, label: label, params: params, followUps: followUps)
    }
}

extension PrinterCommand {
    static let refreshStatus = PrinterCommand(.status, label: "Refresh Status", followUps: [])
    static let refreshCanvas = PrinterCommand(.canvasStatus, label: "Refresh CANVAS", followUps: [])
    static let requestAttributes = PrinterCommand(.attributes, label: "Read Attributes", followUps: [])
    static let requestStorage = PrinterCommand(.storageInfo, label: "Read Storage", followUps: [])
    static let pause = PrinterCommand(.pausePrint, label: "Pause Print")
    static let resume = PrinterCommand(.resumePrint, label: "Resume Print")
    static let stop = PrinterCommand(.stopPrint, label: "Stop Print")
    static let emergencyStop = PrinterCommand(.emergencyStop, label: "Emergency Stop")

    static func listFiles(limit: Int = 50) -> PrinterCommand {
        PrinterCommand(.listFiles, label: "List Files", params: ["storage_media": "local", "offset": 0, "limit": limit], followUps: [])
    }

    static func fileThumbnail(_ filename: String) -> PrinterCommand {
        PrinterCommand(.fileThumbnail, label: "Read Thumbnail", params: ["storage_media": "local", "file_name": filename], followUps: [])
    }

    static func deleteFile(_ filename: String) -> PrinterCommand {
        PrinterCommand(.deleteFile, label: "Delete \(filename)", params: ["storage_media": "local", "file_path": [filename]])
    }

    static func startFile(_ filename: String, options: PrintOptions) -> PrinterCommand {
        PrinterCommand(.startPrint, label: "Start \(filename)", params: [
            "file_name": filename,
            "filename": filename,
            "storage_media": "local",
            "config": [
                "auto_bed_leveling": options.autoBedLeveling,
                "bed_level_force": false,
                "delay_video": false,
                "slot_map": [["canvas_id": 0, "t": 0, "tray_id": clampedSlot(options.slot)]]
            ] as JSONObject
        ])
    }

    static func uploadFile(name: String, url: String, md5: String) -> PrinterCommand {
        PrinterCommand(.uploadFile, label: "Upload \(name)", params: ["fileName": name, "fileUrl": url, "md5": md5], followUps: [])
    }

    static func home(axes: String) -> PrinterCommand {
        let normalized = axes.lowercased()
        return PrinterCommand(.homeAxes, label: "Home \(normalized.uppercased())", params: ["homed_axes": normalized])
    }

    static func move(_ axis: Axis, by distance: Double) -> PrinterCommand {
        let sign = distance >= 0 ? "+" : ""
        return PrinterCommand(
            .moveAxis,
            label: "Move \(axis.rawValue.uppercased()) \(sign)\(Int(distance))mm",
            params: ["axes": axis.rawValue, "distance": distance]
        )
    }

    static func calibrate(_ calibration: Calibration) -> PrinterCommand {
        PrinterCommand(calibration.method, label: calibration.title)
    }

    static func setSpeed(_ mode: SpeedMode) -> PrinterCommand {
        PrinterCommand(.setSpeedMode, label: "Speed: \(mode.label)", params: ["mode": mode.rawValue])
    }

    static func setLight(on: Bool) -> PrinterCommand {
        PrinterCommand(.setLight, label: "Overhead Light \(on ? "ON" : "OFF")", params: ["power": on ? 1 : 0])
    }

    static func setTemperatures(nozzle: Int? = nil, bed: Int? = nil) -> PrinterCommand {
        var params: JSONObject = [:]
        var parts: [String] = []
        if let nozzle {
            let clamped = nozzle.clamped(to: PrinterLimits.nozzleTemperature)
            params["extruder"] = clamped
            parts.append("\(clamped)°")
        }
        if let bed {
            let clamped = bed.clamped(to: PrinterLimits.bedTemperature)
            params["heater_bed"] = clamped
            parts.append("\(clamped)°")
        }
        return PrinterCommand(.setTemperatures, label: "Temp " + parts.joined(separator: " / ") + "C", params: params)
    }

    static func setFans(model: Int? = nil, aux: Int? = nil, case caseFan: Int? = nil) -> PrinterCommand {
        var params: JSONObject = [:]
        if let model { params["fan"] = fanPWM(percent: model) }
        if let aux { params["aux_fan"] = fanPWM(percent: aux) }
        if let caseFan { params["box_fan"] = fanPWM(percent: caseFan) }
        return PrinterCommand(.setFans, label: "Set Fans", params: params)
    }

    static func webcam(enabled: Bool) -> [PrinterCommand] {
        var commands = [PrinterCommand(.setWebcam, label: enabled ? "Enable Webcam" : "Disable Webcam", params: ["enable": enabled], followUps: [])]
        if enabled {
            commands.append(PrinterCommand(.startVideoStream, label: "Start Video Stream", params: ["Enable": 1], followUps: []))
        }
        return commands
    }

    static func loadFilament(slot: Int) -> PrinterCommand {
        let slot = clampedSlot(slot)
        return PrinterCommand(.loadFilament, label: "Load Slot A\(slot + 1)", params: ["canvas_id": 0, "tray_id": slot], followUps: canvasFollowUps)
    }

    static func unloadFilament(slot: Int) -> PrinterCommand {
        let slot = clampedSlot(slot)
        return PrinterCommand(.unloadFilament, label: "Unload Slot A\(slot + 1)", params: ["canvas_id": 0, "tray_id": slot], followUps: canvasFollowUps)
    }

    static func editFilament(slot: Int, profile: FilamentProfile) -> PrinterCommand {
        let slot = clampedSlot(slot)
        let type = profile.type.isEmpty ? FilamentProfile.defaultType : profile.type
        return PrinterCommand(.editFilament, label: "Edit Slot A\(slot + 1)", params: [
            "canvas_id": 0,
            "tray_id": slot,
            "brand": profile.brand.isEmpty ? FilamentProfile.defaultBrand : profile.brand,
            "filament_type": type,
            "filament_name": profile.name.isEmpty ? type : profile.name,
            "filament_code": "",
            "filament_color": profile.normalizedColorHex,
            "filament_min_temp": profile.minTemperature,
            "filament_max_temp": profile.maxTemperature
        ], followUps: canvasFollowUps)
    }

    static func setAutoRefill(_ enabled: Bool) -> PrinterCommand {
        PrinterCommand(.setAutoRefill, label: "Auto-Refill \(enabled ? "ON" : "OFF")", params: ["auto_refill": enabled], followUps: canvasFollowUps)
    }

    private static let canvasFollowUps: [PrinterCommand] = [.refreshStatus, .refreshCanvas]

    private static func clampedSlot(_ slot: Int) -> Int {
        slot.clamped(to: PrinterLimits.canvasSlots)
    }

    private static func fanPWM(percent: Int) -> Int {
        Int((Double(percent.clamped(to: PrinterLimits.fanPercent)) / 100 * 255).rounded())
    }
}

extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
