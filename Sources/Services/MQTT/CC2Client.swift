import Foundation
import os

final class CC2Client: @unchecked Sendable {
    typealias Completion = @Sendable (Int, RPCResponse?) -> Void

    private static let heartbeatInterval: TimeInterval = 15
    private static let maximumMissedHeartbeats = 2
    private static let initialRequests: [PrinterCommand] = [.requestAttributes, .refreshStatus, .refreshCanvas, .requestStorage]
    private static let heartbeatPayload = Data(#"{"type":"PING"}"#.utf8)

    private static let registrationTimeout: TimeInterval = 5
    private static let resyncInterval: TimeInterval = 3

    private let queue = DispatchQueue(label: "app.3dprint.cc2client")
    private let requestCounter = OSAllocatedUnfairLock(initialState: 0)
    private let observers = OSAllocatedUnfairLock<[@Sendable (CC2Event) -> Void]>(initialState: [])
    private var session: Session?

    /// The app and the MCP server it hosts watch the same connection, so together they use one printer slot.
    func observe(_ observer: @escaping @Sendable (CC2Event) -> Void) {
        observers.withLock { $0.append(observer) }
    }

    private func emit(_ event: CC2Event) {
        observers.withLock { $0 }.forEach { $0(event) }
    }

    func connect(_ settings: PrinterSettings) {
        queue.async { [self] in
            tearDownSession()
            let session = Session(settings: settings, queue: queue)
            self.session = session
            session.transport.onConnected = { [weak self, weak session] in
                guard let self, let session, self.session === session else { return }
                self.sessionDidConnect(session)
            }
            session.transport.onMessage = { [weak self, weak session] topic, payload in
                guard let self, let session, self.session === session else { return }
                self.handle(topic: topic, payload: payload, in: session)
            }
            session.transport.onClosed = { [weak self, weak session] reason, isRejection in
                guard let self, let session, self.session === session else { return }
                self.tearDownSession()
                self.emit(.disconnected(reason, isRejection: isRejection))
            }
            session.transport.open()
        }
    }

    func disconnect() {
        queue.async { [self] in tearDownSession() }
    }

    @discardableResult
    func send(_ command: PrinterCommand, timeout: TimeInterval? = nil, completion: Completion? = nil) -> SentCommand {
        let id = requestCounter.withLock { value -> Int in
            value += 1
            return value
        }
        let body: JSONObject = ["id": id, "method": command.method, "params": command.params]
        let payload = JSON.data(body) ?? Data()
        let sent = SentCommand(id: id, json: String(decoding: payload, as: UTF8.self))

        queue.async { [self] in
            guard let session, session.isReady else {
                completion?(id, nil)
                return
            }
            if let completion {
                session.pending[id] = completion
                queue.asyncAfter(deadline: .now() + (timeout ?? command.timeout)) { [weak session] in
                    session?.pending.removeValue(forKey: id)?(id, nil)
                }
            }
            publish(payload, to: session.requestTopic, in: session)
        }
        return sent
    }

    func request(_ command: PrinterCommand, timeout: TimeInterval? = nil) async -> RPCResponse? {
        await withCheckedContinuation { continuation in
            send(command, timeout: timeout) { _, response in continuation.resume(returning: response) }
        }
    }

    private func sessionDidConnect(_ session: Session) {
        session.isReady = true
        session.transport.subscribe([session.statusTopic, session.responseTopic, session.registrationResponseTopic])
        register(session)

        let heartbeat = DispatchSource.makeTimerSource(queue: queue)
        heartbeat.schedule(deadline: .now() + Self.heartbeatInterval, repeating: Self.heartbeatInterval)
        heartbeat.setEventHandler { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            self.heartbeatTick(session)
        }
        heartbeat.resume()
        session.heartbeat = heartbeat

        emit(.connected)
    }

    private func heartbeatTick(_ session: Session) {
        guard session.isRegistered else {
            session.registrationID = UUID().uuidString
            session.transport.subscribe([session.registrationResponseTopic])
            register(session)
            return
        }
        session.missedHeartbeats += 1
        if session.missedHeartbeats >= Self.maximumMissedHeartbeats {
            session.missedHeartbeats = 0
            session.registrationID = UUID().uuidString
            session.transport.subscribe([session.registrationResponseTopic])
            register(session)
        } else {
            publish(Self.heartbeatPayload, to: session.requestTopic, in: session)
        }
    }

    private func register(_ session: Session) {
        let body: JSONObject = ["client_id": session.clientID, "request_id": session.registrationID]
        publish(JSON.data(body) ?? Data(), to: session.registrationTopic, in: session)
        let attempt = session.registrationID
        queue.asyncAfter(deadline: .now() + Self.registrationTimeout) { [weak self, weak session] in
            guard let self, let session, self.session === session, !session.isRegistered, session.registrationID == attempt,
                  !session.hasRegistrationAnswer else { return }
            self.emit(.registration(.rejected("Yazıcı kayıt isteğine yanıt vermedi.")))
        }
    }

    private func publish(_ payload: Data, to topic: String, in session: Session) {
        session.transport.publish(topic: topic, payload: payload)
        emit(.traffic(TrafficEntry(direction: .transmit, topic: topic, payload: String(decoding: payload, as: UTF8.self))))
    }

    private func handle(topic: String, payload: Data, in session: Session) {
        let text = String(data: payload, encoding: .utf8) ?? "<binary \(payload.count)B>"
        emit(.traffic(TrafficEntry(direction: .receive, topic: topic, payload: text)))
        guard let json = JSON.object(from: payload) else { return }

        switch topic {
        case session.responseTopic:
            session.missedHeartbeats = 0
            guard json.string("type") != "PONG" else { return }
            let response = RPCResponse(json: json)
            emit(.response(response))
            if let id = response.id {
                session.pending.removeValue(forKey: id)?(id, response)
            }
        case session.statusTopic:
            resyncIfPacketsWereLost(json, in: session)
            emit(.status(json.object("result") ?? json, rawText: text))
        case session.registrationResponseTopic:
            let registration = Self.registration(from: json, rawText: text)
            session.hasRegistrationAnswer = true
            let isFirst = !session.isRegistered
            session.isRegistered = registration == .accepted
            emit(.registration(registration))
            if session.isRegistered && isFirst { Self.initialRequests.forEach { send($0) } }
        default:
            break
        }
    }

    /// Broadcast packets carry only changes and are numbered, so a gap means a change was missed.
    private func resyncIfPacketsWereLost(_ json: JSONObject, in session: Session) {
        guard let id = json.int("id") else { return }
        defer { session.lastStatusID = id }
        guard let last = session.lastStatusID, id != last + 1, id != 0, session.isRegistered,
              Date().timeIntervalSince(session.lastResyncAt) > Self.resyncInterval else { return }
        session.lastResyncAt = Date()
        send(.refreshStatus)
    }

    private func tearDownSession() {
        guard let session else { return }
        self.session = nil
        session.heartbeat?.cancel()
        session.transport.close()
        let pending = session.pending
        session.pending.removeAll()
        pending.forEach { id, completion in completion(id, nil) }
    }

    private static func registration(from json: JSONObject, rawText: String) -> SessionRegistration {
        if json.string("error")?.lowercased() == "ok" { return .accepted }
        if json.int("code") == 3 || json.string("error")?.lowercased().contains("too many clients") == true {
            return .rejected("Yazıcıya çok fazla program bağlı. ElegooSlicer'ı veya telefon uygulamasını kapatın; kendiliğinden yeniden denenir.")
        }
        return .rejected("Yazıcı kaydı reddetti: \(rawText)")
    }
}

private final class Session: @unchecked Sendable {
    private static let brokerPort: UInt16 = 1883
    private static let brokerUsername = "elegoo"

    let clientID = "pm_\(UUID().uuidString.prefix(8).lowercased())"
    let transport: MQTTTransport
    let serialNumber: String
    var registrationID = UUID().uuidString
    var isReady = false
    var isRegistered = false
    var hasRegistrationAnswer = false
    var lastStatusID: Int?
    var lastResyncAt = Date.distantPast
    var missedHeartbeats = 0
    var heartbeat: DispatchSourceTimer?
    var pending: [Int: CC2Client.Completion] = [:]

    init(settings: PrinterSettings, queue: DispatchQueue) {
        let clientID = clientID
        serialNumber = settings.serialNumber
        transport = MQTTTransport(
            configuration: .init(
                host: settings.ip,
                port: Self.brokerPort,
                clientID: clientID,
                username: Self.brokerUsername,
                password: settings.accessCode
            ),
            queue: queue
        )
    }

    var statusTopic: String { "elegoo/\(serialNumber)/api_status" }
    var requestTopic: String { "elegoo/\(serialNumber)/\(clientID)/api_request" }
    var responseTopic: String { "elegoo/\(serialNumber)/\(clientID)/api_response" }
    var registrationTopic: String { "elegoo/\(serialNumber)/api_register" }
    var registrationResponseTopic: String { "elegoo/\(serialNumber)/\(registrationID)/register_response" }
}
