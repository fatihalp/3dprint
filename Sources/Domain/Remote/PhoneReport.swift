import Foundation

/// The status a phone shows. Kept small and free of serial numbers, addresses and access codes.
enum PhoneReport {
    static func make(status: PrinterStatus, phase: PrinterPhase, watch: JSONObject, cameraName: String?) -> JSONObject {
        var report: JSONObject = [
            "phase": phase.code,
            "phase_title": phase.title,
            "active": phase != .offline && status.hasActiveJob,
            "alerts": status.alerts.map { "\(PrinterAlert.describe($0)) (\($0))" },
            "ai": watch
        ]
        func add(_ key: String, _ value: Any?) { if let value { report[key] = value } }
        func add(_ key: String, _ degrees: Double?) { if let degrees, degrees.isFinite { report[key] = Int(degrees.rounded()) } }
        add("camera", cameraName)
        add("file", status.filename)
        add("progress", status.progress)
        add("layer", status.currentLayer)
        add("layers", status.totalLayer)
        add("elapsed", status.elapsedSeconds)
        add("remaining", status.remainingSeconds)
        add("nozzle", status.nozzleTemperature)
        add("nozzle_target", status.nozzleTarget)
        add("bed", status.bedTemperature)
        add("bed_target", status.bedTarget)
        add("chamber", status.chamberTemperature)
        return report
    }
}

extension PrinterPhase {
    var code: String {
        switch self {
        case .offline: return "offline"
        case .connecting: return "connecting"
        case .unknown: return "unknown"
        case .idle: return "idle"
        case .printing: return "printing"
        case .pausing, .paused: return "paused"
        case .completed: return "completed"
        case .busy: return "busy"
        }
    }
}
