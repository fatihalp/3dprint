import Foundation

enum ErrorCodeCatalog {
    private static let descriptions: [Int: String] = [
        0: "Success",
        109: "Filament bitti",
        1000: "Yetki geçersiz",
        1001: "Bilinmeyen komut",
        1002: "Klasör açılamadı",
        1003: "Geçersiz değer",
        1004: "Dosya yazılamadı",
        1005: "Yetki yenilenemedi",
        1006: "Güncelleme karta gönderilemedi",
        1007: "Dosya silinemedi",
        1008: "Boş yanıt",
        1009: "Yazıcı meşgul",
        1010: "Süren baskı yok",
        1011: "Dosya kopyalanamadı",
        1012: "Görev bulunamadı",
        1013: "Veritabanı hatası",
        1014: "G-code dosyası geçersiz",
        1015: "Küçük resim yok",
        1016: "Küçük resim okunamadı",
        1017: "USB bellek yok",
        1018: "USB bellek çıkarıldı",
        1019: "Video hazırlanamadı",
        1020: "Video yok",
        1021: "Dosya bulunamadı",
        1026: "Tabla ölçümü verisi yok",
        9999: "Bilinmeyen hata"
    ]

    static func describe(_ code: Int) -> String {
        descriptions[code] ?? "Hata \(code)"
    }
}

struct RPCResponse: @unchecked Sendable {
    let id: Int?
    let method: Int?
    let errorCode: Int
    let message: String
    let result: JSONObject?
    let prettyJSON: String
    let thumbnail: Data?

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
