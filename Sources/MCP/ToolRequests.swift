import Foundation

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
    case list, thumbnail, start, delete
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
