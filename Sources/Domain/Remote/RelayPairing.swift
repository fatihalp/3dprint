import Foundation

/// The Mac's place on the relay server. The viewer token is the only secret a phone gets.
struct RelayPairing: Codable, Equatable, Sendable {
    let server: URL
    let agentToken: String
    var viewerToken: String

    /// Content of the QR code.
    var phoneCode: String {
        var components = URLComponents()
        components.scheme = "printerwatch"
        components.host = "pair"
        components.queryItems = [URLQueryItem(name: "url", value: server.absoluteString), URLQueryItem(name: "token", value: viewerToken)]
        return components.string ?? ""
    }

    /// Tokens and pictures must not cross the internet in clear text; plain HTTP is accepted on the local network only.
    static func serverURL(from text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }
        guard let url = URL(string: trimmed), let host = url.host(), !host.isEmpty, url.query() == nil else { return nil }
        switch url.scheme {
        case "https": return url
        case "http": return isLocal(host) ? url : nil
        default: return nil
        }
    }

    private static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".test") { return true }
        let parts = host.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 127 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
    }
}
