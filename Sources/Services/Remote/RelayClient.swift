import Foundation

struct RelayFailure: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { message }
    var isRejection: Bool { status == 401 }
}

/// The Mac's side of the relay server in `relay/`. Every answer to a status or a picture tells whether a phone is watching.
struct RelayClient: Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    let server: URL
    var token: String?

    static func register(at server: URL, setupKey: String, name: String) async throws -> RelayPairing {
        let answer = try await RelayClient(server: server).send("POST", "printers", json: ["name": name], headers: ["X-Setup-Key": setupKey])
        guard let agent = answer.string("agent_token"), let viewer = answer.string("viewer_token") else { throw Self.unexpected }
        return RelayPairing(server: server, agentToken: agent, viewerToken: viewer)
    }

    static func statusBody(name: String, status: JSONObject) -> Data {
        JSON.data(["name": name, "status": status]) ?? Data()
    }

    func publish(status body: Data) async throws -> Bool {
        try await send("POST", "agent/status", body: body).bool("watching") ?? false
    }

    func publish(frame: Data) async throws -> Bool {
        try await send("POST", "agent/frame", body: frame, contentType: "image/jpeg").bool("watching") ?? false
    }

    func renewViewerToken() async throws -> String {
        guard let token = try await send("POST", "agent/pairing").string("viewer_token") else { throw Self.unexpected }
        return token
    }

    func remove() async throws {
        _ = try await send("DELETE", "agent")
    }

    private static var unexpected: RelayFailure {
        RelayFailure(status: 0, message: String(localized: "This address is not a 3D Print relay server."))
    }

    private func send(_ method: String, _ path: String, json: JSONObject? = nil, body: Data? = nil, contentType: String = "application/json", headers: [String: String] = [:]) async throws -> JSONObject {
        var request = URLRequest(url: server.appending(path: "api/" + path))
        request.httpMethod = method
        request.httpBody = json.flatMap { JSON.data($0) } ?? body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if request.httpBody != nil { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw RelayFailure(status: status, message: Self.explain(status)) }
        guard status != 204 else { return [:] }
        guard let answer = JSON.object(from: data) else { throw Self.unexpected }
        return answer
    }

    private static func explain(_ status: Int) -> String {
        switch status {
        case 401: return String(localized: "The relay server no longer knows this Mac. Connect again.")
        case 403: return String(localized: "Wrong setup key.")
        case 404: return unexpected.message
        case 503: return String(localized: "The relay server is not set up or is under maintenance.")
        default: return String(localized: "The relay server reported an error (\(status)).")
        }
    }
}
