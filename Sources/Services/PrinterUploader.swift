import CryptoKit
import Foundation

enum UploadError: LocalizedError {
    case unreadable
    case tokenRejected
    case busy
    case refused(String)
    case missingOnPrinter(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Dosya okunamadı."
        case .tokenRejected: return "Yazıcı erişim kodunu kabul etmedi."
        case .busy: return "Yazıcı meşgul, dosyayı almadı."
        case .refused(let reason): return "Yazıcı dosyayı almadı: \(reason)"
        case .missingOnPrinter(let name): return "Gönderim bitti ama \(name) yazıcının dosya listesinde görünmüyor."
        }
    }
}

/// Sends a file the way ElegooSlicer does: `PUT http://<printer>/upload` in 1 MiB pieces.
enum PrinterUploader {
    private static let chunkSize = 1024 * 1024
    private static let requestTimeout: TimeInterval = 60

    static func upload(
        _ file: URL,
        named name: String,
        to settings: PrinterSettings,
        progress: @Sendable (Double) async -> Void = { _ in }
    ) async throws {
        guard let endpoint = URL(string: "http://\(settings.ip)/upload"),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe), !data.isEmpty else { throw UploadError.unreadable }
        let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        var offset = 0
        while offset < data.count {
            try Task.checkCancellation()
            let end = min(offset + chunkSize, data.count)
            var request = URLRequest(url: endpoint, timeoutInterval: requestTimeout)
            request.httpMethod = "PUT"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("bytes \(offset)-\(end - 1)/\(data.count)", forHTTPHeaderField: "Content-Range")
            request.setValue(name, forHTTPHeaderField: "X-File-Name")
            request.setValue(md5, forHTTPHeaderField: "X-File-MD5")
            request.setValue(settings.accessCode, forHTTPHeaderField: "X-Token")
            let (body, response) = try await session.upload(for: request, from: data.subdata(in: offset..<end))
            try check(body, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            offset = end
            await progress(Double(offset) / Double(data.count))
        }
    }

    /// The name travels in an HTTP header, so it is reduced to plain ASCII.
    static func safeName(_ name: String) -> String {
        let plain = name
            .replacingOccurrences(of: "ı", with: "i")
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.+")
        return String(plain.map { allowed.contains($0) ? $0 : "_" })
    }

    private static func check(_ body: Data, status: Int) throws {
        switch status {
        case 200: break
        case 401, 403: throw UploadError.tokenRejected
        case 429: throw UploadError.busy
        default: throw UploadError.refused("HTTP \(status)")
        }
        guard let code = JSON.object(from: body)?.int("error_code") else { throw UploadError.refused("anlaşılmayan yanıt") }
        switch code {
        case 0: return
        case 1000: throw UploadError.tokenRejected
        case 1009: throw UploadError.busy
        default: throw UploadError.refused("\(ErrorCodeCatalog.describe(code)) (\(code))")
        }
    }
}
