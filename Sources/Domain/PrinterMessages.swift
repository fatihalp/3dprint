import Foundation

enum ErrorCodeCatalog {
    private static let descriptions: [Int: String] = [
        0: "Success",
        109: "Filament runout",
        1000: "Auth token invalid",
        1001: "Unknown method",
        1002: "Cannot open folder",
        1003: "Invalid parameter",
        1004: "File write failed",
        1005: "Token update failed",
        1006: "Failed to send update to MCU",
        1007: "Cannot delete file",
        1008: "Empty response",
        1009: "Printer busy",
        1010: "Not currently printing",
        1011: "File copy failed",
        1012: "Task not found",
        1013: "Database operation failed",
        1014: "Invalid gcode file",
        1015: "No thumbnail available",
        1016: "Thumbnail parse failed",
        1017: "USB drive not detected",
        1018: "USB drive removed",
        1019: "Timelapse generation failed",
        1020: "Timelapse video does not exist",
        1021: "File not found",
        1026: "No bed mesh data — run auto-leveling first",
        9999: "Unknown error"
    ]

    static func describe(_ code: Int) -> String {
        descriptions[code] ?? "Error \(code)"
    }
}

struct RPCResponse: @unchecked Sendable {
    let id: Int?
    let errorCode: Int
    let message: String
    let result: JSONObject?
    let prettyJSON: String
    let thumbnail: Data?

    var isSuccess: Bool { errorCode == 0 }

    init(json: JSONObject) {
        let result = json.object("result")
        let code = result?.int("error_code") ?? json.int("error_code") ?? json.int("code") ?? 0
        id = json.int("id")
        errorCode = code
        message = result?.string("message") ?? json.string("message") ?? ErrorCodeCatalog.describe(code)
        self.result = result
        prettyJSON = JSON.string(json, pretty: true)
        thumbnail = Self.thumbnailData(in: result)
    }

    private static func thumbnailData(in result: JSONObject?) -> Data? {
        guard let encoded = result?.firstValue(forKeys: ["thumbnail", "data", "image"]) as? String, !encoded.isEmpty else { return nil }
        let base64 = encoded.components(separatedBy: ",").last ?? encoded
        return Data(base64Encoded: base64, options: .ignoreUnknownCharacters)
    }
}

enum SessionRegistration: Equatable {
    case pending
    case accepted
    case rejected(String)

    var rejectionMessage: String? {
        if case .rejected(let message) = self { return message }
        return nil
    }
}

struct TrafficEntry: Identifiable, Equatable {
    enum Direction: String {
        case transmit = "TX"
        case receive = "RX"
    }

    let id = UUID()
    let timestamp = Date()
    let direction: Direction
    let topic: String
    let payload: String
}

struct SentCommand {
    let id: Int
    let json: String
}

enum CC2Event: @unchecked Sendable {
    case connected
    case registration(SessionRegistration)
    /// `isRejection` means the printer refused the credentials or session, so retrying the same address is pointless.
    case disconnected(String?, isRejection: Bool)
    case status(JSONObject, rawText: String)
    case response(RPCResponse)
    case traffic(TrafficEntry)
}
