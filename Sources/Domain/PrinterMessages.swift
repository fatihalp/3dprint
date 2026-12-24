import Foundation

enum ErrorCodeCatalog {
    private static let descriptions: [Int: LocalizedStringResource] = [
        0: "Success",
        109: "Out of filament",
        1000: "Invalid authorization",
        1001: "Unknown command",
        1002: "Folder could not be opened",
        1003: "Invalid value",
        1004: "File could not be written",
        1005: "Authorization could not be renewed",
        1006: "Update could not be sent to the board",
        1007: "File could not be deleted",
        1008: "Empty response",
        1009: "Printer is busy",
        1010: "No print in progress",
        1011: "File could not be copied",
        1012: "Task not found",
        1013: "Database error",
        1014: "Invalid G-code file",
        1015: "No thumbnail",
        1016: "Thumbnail could not be read",
        1017: "No USB drive",
        1018: "USB drive was removed",
        1019: "Video could not be created",
        1020: "No video",
        1021: "File not found",
        1026: "No bed leveling data",
        9999: "Unknown error"
    ]

    static func describe(_ code: Int) -> String {
        String(localized: descriptions[code] ?? "Error \(String(code))")
    }
}

struct RPCResponse: @unchecked Sendable {
    let id: Int?
    let method: Int?
    let errorCode: Int
    let message: String
    let result: JSONObject?
    private let json: JSONObject
    let thumbnail: Data?

    var prettyJSON: String { JSON.string(json, pretty: true) }
    var isSuccess: Bool { errorCode == 0 }
    var isFullStatus: Bool { isSuccess && method == RPCMethod.status.rawValue }

    init(json: JSONObject) {
        let result = json.object("result")
        let code = result?.int("error_code") ?? json.int("error_code") ?? json.int("code") ?? 0
        id = json.int("id")
        method = json.int("method")
        errorCode = code
        message = result?.string("message") ?? json.string("message") ?? ErrorCodeCatalog.describe(code)
        self.result = result
        self.json = json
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
    case closed
    case disconnected(String?, isRejection: Bool)
    case status(JSONObject, rawText: String)
    case response(RPCResponse)
    case traffic(TrafficEntry)
}
