import Foundation
import os

final class CC2Client: @unchecked Sendable {
    typealias Completion = @Sendable (Int, RPCResponse?) -> Void

    private static let heartbeatInterval: TimeInterval = 15
    private static let maximumMissedHeartbeats = 2
    private static let initialRequestDelay: TimeInterval = 0.35
    private static let initialRequests: [PrinterCommand] = [.requestAttributes, .refreshStatus, .refreshCanvas, .requestStorage]
    private static let heartbeatPayload = Data(#"{"type":"PING"}"#.utf8)

    var onEvent: (@Sendable (CC2Event) -> Void)?

    private let queue = DispatchQueue(label: "app.3dprint.cc2client")
    private let requestCounter = OSAllocatedUnfairLock(initialState: 0)
    private var session: Session?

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
                self.onEvent?(.disconnected(reason, isRejection: isRejection))
            }
            session.transport.open()
        }
    }

    func disconnect() {
        queue.async { [self] in tearDownSession() }
    }

    @discardableResult
    func send(_ command: PrinterCommand, timeout: TimeInterval = 5, completion: Completion? = nil) -> SentCommand {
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
                queue.asyncAfter(deadline: .now() + timeout) { [weak session] in
                    session?.pending.removeValue(forKey: id)?(id, nil)
                }
            }
            publish(payload, to: session.requestTopic, in: session)
        }
        return sent
    }

    func request(_ command: PrinterCommand, timeout: TimeInterval = 5) async -> RPCResponse? {
        await withCheckedContinuation { continuation in
            send(command, timeout: timeout) { _, response in continuation.resume(returning: response) }
        }
    }

    private func sessionDidConnect(_ session: Session) {
        session.isReady = true
        session.transport.subscribe([session.statusTopic, session.responseTopic, session.registrationResponseTopic])
        register(session)

        queue.asyncAfter(deadline: .now() + Self.initialRequestDelay) { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            Self.initialRequests.forEach { self.send($0) }
        }

        let heartbeat = DispatchSource.makeTimerSource(queue: queue)
        heartbeat.schedule(deadline: .now() + Self.heartbeatInterval, repeating: Self.heartbeatInterval)
        heartbeat.setEventHandler { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            self.heartbeatTick(session)
        }
        heartbeat.resume()
        session.heartbeat = heartbeat

        onEvent?(.connected)
    }

    private func heartbeatTick(_ session: Session) {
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
    }

    private func publish(_ payload: Data, to topic: String, in session: Session) {
        session.transport.publish(topic: topic, payload: payload)
        onEvent?(.traffic(TrafficEntry(direction: .transmit, topic: topic, payload: String(decoding: payload, as: UTF8.self))))
    }

    private func handle(topic: String, payload: Data, in session: Session) {
        let text = String(data: payload, encoding: .utf8) ?? "<binary \(payload.count)B>"
        onEvent?(.traffic(TrafficEntry(direction: .receive, topic: topic, payload: text)))
        guard let json = JSON.object(from: payload) else { return }

        switch topic {
        case session.responseTopic:
            session.missedHeartbeats = 0
            guard json.string("type") != "PONG" else { return }
            let response = RPCResponse(json: json)
            onEvent?(.response(response))
            if let id = response.id {
                session.pending.removeValue(forKey: id)?(id, response)
            }
        case session.statusTopic:
            onEvent?(.status(json.object("result") ?? json, rawText: text))
        case session.registrationResponseTopic:
            onEvent?(.registration(Self.registration(from: json, rawText: text)))
        default:
            break
        }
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
        if json.int("code") == 3 {
            return .rejected("Registration rejected: max 2 LAN clients reached. Close ElegooSlicer or mobile app to free a slot.")
        }
        return .rejected("Registration failed: \(rawText)")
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
