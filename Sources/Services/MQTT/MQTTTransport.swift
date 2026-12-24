import Foundation
import Network

final class MQTTTransport: @unchecked Sendable {
    struct Configuration {
        let host: String
        let port: UInt16
        let clientID: String
        let username: String
        let password: String
    }

    private static let connectTimeout: TimeInterval = 6
    private static let keepAliveSeconds: UInt16 = 30
    private static let pingInterval: TimeInterval = 10
    private static let maximumSilence: TimeInterval = 25
    private static let maximumReadLength = 65_536

    var onConnected: (() -> Void)?
    var onMessage: ((String, Data) -> Void)?
    var onClosed: ((String?, _ isRejection: Bool) -> Void)?

    private let configuration: Configuration
    private let queue: DispatchQueue
    private var connection: NWConnection?
    private var parser = MQTTPacketParser()
    private var connectTimer: DispatchSourceTimer?
    private var pingTimer: DispatchSourceTimer?
    private var nextPacketID: UInt16 = 1
    private var isClosed = false
    private var isAcknowledged = false
    private var lastReceivedAt = DispatchTime.now()

    init(configuration: Configuration, queue: DispatchQueue) {
        self.configuration = configuration
        self.queue = queue
    }

    func open() {
        guard let port = NWEndpoint.Port(rawValue: configuration.port) else {
            fail(String(localized: "Invalid port."))
            return
        }
        let connection = NWConnection(host: NWEndpoint.Host(configuration.host), port: port, using: .tcp)
        self.connection = connection

        connectTimer = makeTimer(after: Self.connectTimeout) { [weak self] in
            self?.fail(String(localized: "The printer did not respond. Check the IP address, the access code and LAN Only Mode."))
        }

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready:
                self.send(MQTTCodec.connect(
                    clientID: self.configuration.clientID,
                    username: self.configuration.username,
                    password: self.configuration.password,
                    keepAlive: Self.keepAliveSeconds
                ))
                self.receive(on: connection)
            case .waiting:
                self.fail(String(localized: "The printer cannot be reached. Make sure it is on and on the same network."))
            case .failed(let error):
                self.fail(String(localized: "Connection failed: \(error.localizedDescription)"))
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        connectTimer?.cancel()
        pingTimer?.cancel()
        connectTimer = nil
        pingTimer = nil
        if let connection {
            connection.stateUpdateHandler = nil
            connection.send(content: MQTTCodec.disconnect, completion: .contentProcessed { _ in connection.cancel() })
        }
        connection = nil
        parser.reset()
    }

    func subscribe(_ topics: [String]) {
        send(MQTTCodec.subscribe(packetID: nextPacketID, topics: topics))
        nextPacketID &+= 1
    }

    func publish(topic: String, payload: Data) {
        send(MQTTCodec.publish(topic: topic, payload: payload))
    }

    private func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func fail(_ reason: String, isRejection: Bool = false) {
        guard !isClosed else { return }
        close()
        onClosed?(reason, isRejection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maximumReadLength) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed, self.connection === connection else { return }
            if let data, !data.isEmpty {
                self.lastReceivedAt = .now()
                self.parser.append(data)
                self.drainPackets()
            }
            guard !self.isClosed else { return }
            if let error {
                self.fail(error.localizedDescription)
            } else if isComplete {
                self.fail(String(localized: "The printer closed the connection. Check the access code or close other connected programs."), isRejection: !self.isAcknowledged)
            } else {
                self.receive(on: connection)
            }
        }
    }

    private func drainPackets() {
        while !isClosed {
            do {
                guard let packet = try parser.nextPacket() else { return }
                handle(packet)
            } catch {
                fail(String(localized: "The printer sent broken data."))
            }
        }
    }

    private func handle(_ packet: MQTTPacket) {
        switch packet {
        case .connectionAcknowledged(let code) where code == 0:
            connectTimer?.cancel()
            connectTimer = nil
            isAcknowledged = true
            pingTimer = makeTimer(after: Self.pingInterval, repeating: .seconds(Int(Self.pingInterval))) { [weak self] in
                self?.keepAlive()
            }
            onConnected?()
        case .connectionAcknowledged(let code):
            fail(Self.rejectionReason(for: code), isRejection: true)
        case .publish(let topic, let payload):
            onMessage?(topic, payload)
        case .other:
            break
        }
    }

    private func keepAlive() {
        guard DispatchTime.now() < lastReceivedAt + Self.maximumSilence else {
            fail(String(localized: "The printer stopped responding."))
            return
        }
        send(MQTTCodec.pingRequest)
    }

    private func makeTimer(after delay: TimeInterval, repeating interval: DispatchTimeInterval = .never, handler: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + delay, repeating: interval)
        timer.setEventHandler(handler: handler)
        timer.resume()
        return timer
    }

    private static func rejectionReason(for code: UInt8) -> String {
        switch code {
        case 4: return String(localized: "Wrong access code.")
        case 5: return String(localized: "The printer denied access. Check the access code and LAN Only Mode.")
        default: return String(localized: "The printer refused the connection (\(Int(code))).")
        }
    }
}
