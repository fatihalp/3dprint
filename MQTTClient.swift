import CryptoKit
import Darwin
import Foundation
import Network

// MARK: - Minimal MQTT 3.1.1 Codec

enum MQTTCodec {
    static func encodeString(_ string: String) -> Data {
        let bytes = Data(string.utf8)
        var out = Data()
        var len = UInt16(bytes.count).bigEndian
        out.append(Data(bytes: &len, count: 2))
        out.append(bytes)
        return out
    }

    static func encodeRemainingLength(_ length: Int) -> Data {
        var x = length
        var out = Data()
        repeat {
            var digit = UInt8(x & 0x7F)
            x >>= 7
            if x > 0 { digit |= 0x80 }
            out.append(digit)
        } while x > 0
        return out
    }

    static func makeConnect(clientId: String, username: String, password: String, keepAlive: UInt16 = 30) -> Data {
        var vh = Data()
        vh.append(encodeString("MQTT"))
        vh.append(0x04) // MQTT 3.1.1
        var flags: UInt8 = 0x02 // clean session
        if !username.isEmpty { flags |= 0x80 }
        if !password.isEmpty { flags |= 0x40 }
        vh.append(flags)
        var ka = keepAlive.bigEndian
        vh.append(Data(bytes: &ka, count: 2))

        var payload = Data()
        payload.append(encodeString(clientId))
        if !username.isEmpty { payload.append(encodeString(username)) }
        if !password.isEmpty { payload.append(encodeString(password)) }

        var pkt = Data([0x10])
        pkt.append(encodeRemainingLength(vh.count + payload.count))
        pkt.append(vh)
        pkt.append(payload)
        return pkt
    }

    static func makeSubscribe(packetId: UInt16, topics: [String]) -> Data {
        var body = Data()
        var pid = packetId.bigEndian
        body.append(Data(bytes: &pid, count: 2))
        for topic in topics {
            body.append(encodeString(topic))
            body.append(0x00) // QoS 0
        }
        var pkt = Data([0x82])
        pkt.append(encodeRemainingLength(body.count))
        pkt.append(body)
        return pkt
    }

    static func makePublish(topic: String, payload: Data) -> Data {
        var body = Data()
        body.append(encodeString(topic))
        body.append(payload)
        var pkt = Data([0x30]) // PUBLISH QoS 0
        pkt.append(encodeRemainingLength(body.count))
        pkt.append(body)
        return pkt
    }

    static func makePingReq() -> Data {
        Data([0xC0, 0x00])
    }

    static func makeDisconnect() -> Data {
        Data([0xE0, 0x00])
    }
}

// MARK: - CC2 LAN MQTT Client

final class CC2MQTTClient: @unchecked Sendable {
    enum ConnectionEvent {
        case connected
        case registered(ok: Bool, code: Int?, message: String?)
        case disconnected(String?)
        case message(topic: String, payload: Data)
        case rawTraffic(direction: String, topic: String, payloadText: String)
    }

    private let queue = DispatchQueue(label: "local.filament.cc2mqtt")
    private let idLock = NSLock()
    private var connection: NWConnection?
    private var pingTimer: DispatchSourceTimer?
    private var appHeartbeatTimer: DispatchSourceTimer?
    private var connectTimer: DispatchSourceTimer?
    private var missedPongs: Int = 0
    private var buffer = Data()
    private var nextPacketId: UInt16 = 1
    private var nextRpcId: Int = 1

    private var host: String = ""
    private var port: UInt16 = 1883
    private var serialNumber: String = ""
    private var username: String = "elegoo"
    private var accessCode: String = ""
    private var clientId: String = "pm_\(UUID().uuidString.prefix(8).lowercased())"
    private var registerRequestId: String = UUID().uuidString

    var onEvent: ((ConnectionEvent) -> Void)?

    func connect(host: String, port: UInt16 = 1883, serialNumber: String, username: String = "elegoo", accessCode: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.disconnectLocked(notify: false)
            self.host = host
            self.port = port
            self.serialNumber = serialNumber
            self.username = username
            self.accessCode = accessCode
            self.clientId = "pm_\(UUID().uuidString.prefix(8).lowercased())"
            self.registerRequestId = UUID().uuidString
            self.buffer.removeAll()

            guard let nwPort = NWEndpoint.Port(rawValue: port) else {
                self.onEvent?(.disconnected("Invalid port"))
                return
            }

            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            self.connection = conn

            // Hard 6-second timeout so UI never locks up on "Connecting..."
            let timeout = DispatchSource.makeTimerSource(queue: self.queue)
            timeout.schedule(deadline: .now() + 6.0)
            timeout.setEventHandler { [weak self] in
                guard let self, self.connection === conn else { return }
                self.disconnectLocked(notify: false)
                self.onEvent?(.disconnected("Connection timed out (6s). Check Printer IP, Access Code, and LAN Only Mode."))
            }
            timeout.resume()
            self.connectTimer = timeout

            conn.stateUpdateHandler = { [weak self] state in
                guard let self, self.connection === conn else { return }
                switch state {
                case .ready:
                    let pkt = MQTTCodec.makeConnect(
                        clientId: self.clientId,
                        username: self.username,
                        password: self.accessCode,
                        keepAlive: 30
                    )
                    self.sendRaw(pkt)
                    self.receiveLoop(for: conn)
                case .waiting(let err):
                    self.disconnectLocked(notify: false)
                    self.onEvent?(.disconnected("Printer unreachable: \(err.localizedDescription)"))
                case .failed(let err):
                    self.disconnectLocked(notify: false)
                    self.onEvent?(.disconnected("Connection failed: \(err.localizedDescription)"))
                case .cancelled:
                    break
                default:
                    break
                }
            }
            conn.start(queue: self.queue)
        }
    }

    func disconnect() {
        queue.async { [weak self] in
            self?.disconnectLocked(notify: true)
        }
    }

    @discardableResult
    func sendCommand(method: Int, params: [String: Any] = [:]) -> (id: Int, json: String) {
        idLock.lock()
        let id = nextRpcId
        nextRpcId += 1
        idLock.unlock()

        let body: [String: Any] = [
            "id": id,
            "method": method,
            "params": params
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
        let jsonText = String(data: data, encoding: .utf8) ?? "{}"

        queue.async { [weak self] in
            guard let self, self.connection != nil, !self.serialNumber.isEmpty else { return }
            let topic = "elegoo/\(self.serialNumber)/\(self.clientId)/api_request"
            self.sendRaw(MQTTCodec.makePublish(topic: topic, payload: data))
            self.onEvent?(.rawTraffic(direction: "TX", topic: topic, payloadText: jsonText))
        }
        return (id, jsonText)
    }

    private func disconnectLocked(notify: Bool) {
        connectTimer?.cancel()
        connectTimer = nil
        pingTimer?.cancel()
        pingTimer = nil
        appHeartbeatTimer?.cancel()
        appHeartbeatTimer = nil
        missedPongs = 0
        if let conn = connection {
            conn.stateUpdateHandler = nil
            conn.send(content: MQTTCodec.makeDisconnect(), completion: .contentProcessed { _ in
                conn.cancel()
            })
        }
        connection = nil
        buffer.removeAll()
        if notify {
            onEvent?(.disconnected(nil))
        }
    }

    private func sendRaw(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receiveLoop(for conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, self.connection === conn else { return }
            if let data, !data.isEmpty {
                self.buffer.append(data)
                self.parseBuffer()
            }
            guard self.connection === conn else { return }
            if let error {
                self.disconnectLocked(notify: false)
                self.onEvent?(.disconnected(error.localizedDescription))
                return
            }
            if isComplete {
                self.disconnectLocked(notify: false)
                self.onEvent?(.disconnected("Printer closed connection (check Access Code or max 2 LAN clients limit)."))
                return
            }
            self.receiveLoop(for: conn)
        }
    }

    private func parseBuffer() {
        while buffer.count >= 2 {
            let header = buffer[buffer.startIndex]
            var multiplier = 1
            var remainingLength = 0
            var idx = 1
            var completeLength = false

            while idx < buffer.count {
                let byte = buffer[buffer.startIndex + idx]
                remainingLength += Int(byte & 0x7F) * multiplier
                idx += 1
                if (byte & 0x80) == 0 {
                    completeLength = true
                    break
                }
                multiplier *= 128
                if idx > 5 {
                    disconnectLocked(notify: false)
                    onEvent?(.disconnected("Malformed MQTT packet"))
                    return
                }
            }

            if !completeLength { return }
            let totalLen = idx + remainingLength
            if buffer.count < totalLen { return }

            let bodyStart = buffer.startIndex + idx
            let bodyEnd = buffer.startIndex + totalLen
            let body = Data(buffer[bodyStart..<bodyEnd])
            buffer.removeSubrange(buffer.startIndex..<bodyEnd)

            handlePacket(header: header, body: body)
        }
    }

    private func handlePacket(header: UInt8, body: Data) {
        let packetType = header >> 4
        switch packetType {
        case 2: // CONNACK
            guard body.count >= 2 else { return }
            let code = body[1]
            if code == 0 {
                onConnected()
            } else {
                let reason: String
                switch code {
                case 4: reason = "Bad username or access code"
                case 5: reason = "Not authorized — check LAN Only Mode & Access Code on printer"
                default: reason = "MQTT rejected (code \(code))"
                }
                disconnectLocked(notify: false)
                onEvent?(.disconnected(reason))
            }
        case 3: // PUBLISH
            guard body.count >= 2 else { return }
            let topicLen = Int(body[0]) << 8 | Int(body[1])
            guard body.count >= 2 + topicLen else { return }
            let topicData = body[2..<(2 + topicLen)]
            let topic = String(data: topicData, encoding: .utf8) ?? ""
            let qos = (header >> 1) & 0x03
            let payloadStart = 2 + topicLen + (qos > 0 ? 2 : 0)
            guard payloadStart <= body.count else { return }
            let payload = Data(body[payloadStart..<body.count])
            let payloadText = String(data: payload, encoding: .utf8) ?? "<binary \(payload.count)B>"
            onEvent?(.rawTraffic(direction: "RX", topic: topic, payloadText: payloadText))

            if !serialNumber.isEmpty && topic == "elegoo/\(serialNumber)/\(clientId)/api_response" {
                missedPongs = 0
            }

            if topic.hasSuffix("/register_response") && topic == "elegoo/\(serialNumber)/\(registerRequestId)/register_response" {
                if let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
                    let errStr = (obj["error"] as? String)?.lowercased()
                    let code = obj["code"] as? Int
                    if errStr == "ok" {
                        onEvent?(.registered(ok: true, code: 0, message: "Control session registered"))
                    } else if code == 3 {
                        onEvent?(.registered(ok: false, code: 3, message: "Registration rejected: max 2 LAN clients reached. Close ElegooSlicer or mobile app to free a slot."))
                    } else {
                        onEvent?(.registered(ok: false, code: code, message: "Registration failed: \(payloadText)"))
                    }
                }
            }
            onEvent?(.message(topic: topic, payload: payload))
        default:
            break
        }
    }

    private func onConnected() {
        connectTimer?.cancel()
        connectTimer = nil
        let topics: [String]
        if serialNumber.isEmpty {
            topics = ["elegoo/#"]
        } else {
            topics = [
                "elegoo/\(serialNumber)/api_status",
                "elegoo/\(serialNumber)/\(clientId)/api_response",
                "elegoo/\(serialNumber)/\(registerRequestId)/register_response"
            ]
        }
        let pid = nextPacketId
        nextPacketId &+= 1
        sendRaw(MQTTCodec.makeSubscribe(packetId: pid, topics: topics))

        if !serialNumber.isEmpty {
            let reg: [String: Any] = [
                "client_id": clientId,
                "request_id": registerRequestId
            ]
            if let regData = try? JSONSerialization.data(withJSONObject: reg, options: [.sortedKeys]) {
                let regTopic = "elegoo/\(serialNumber)/api_register"
                sendRaw(MQTTCodec.makePublish(topic: regTopic, payload: regData))
                let regText = String(data: regData, encoding: .utf8) ?? "{}"
                onEvent?(.rawTraffic(direction: "TX", topic: regTopic, payloadText: regText))
            }
            // Request attributes, full status, CANVAS slots, and storage capacity after registration
            queue.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.sendCommand(method: 1001, params: [:])
                self?.sendCommand(method: 1002, params: [:])
                self?.sendCommand(method: 2005, params: [:])
                self?.sendCommand(method: 1048, params: [:])
            }
        }

        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { [weak self] in
            self?.sendRaw(MQTTCodec.makePingReq())
        }
        timer.resume()
        pingTimer = timer

        // Application-level CC2 session heartbeat ({"type":"PING"} -> {"type":"PONG"})
        // Required by Elegoo Centauri Carbon 2 firmware so api_register session never expires!
        appHeartbeatTimer?.cancel()
        missedPongs = 0
        if !serialNumber.isEmpty {
            let hb = DispatchSource.makeTimerSource(queue: queue)
            hb.schedule(deadline: .now() + 15, repeating: 15)
            hb.setEventHandler { [weak self] in
                guard let self, self.connection != nil, !self.serialNumber.isEmpty else { return }
                self.missedPongs += 1
                if self.missedPongs >= 2 {
                    // Re-register session automatically if PONG was missed
                    self.missedPongs = 0
                    self.registerRequestId = UUID().uuidString
                    let pid = self.nextPacketId
                    self.nextPacketId &+= 1
                    self.sendRaw(MQTTCodec.makeSubscribe(packetId: pid, topics: [
                        "elegoo/\(self.serialNumber)/\(self.registerRequestId)/register_response"
                    ]))
                    let reg: [String: Any] = ["client_id": self.clientId, "request_id": self.registerRequestId]
                    if let regData = try? JSONSerialization.data(withJSONObject: reg, options: [.sortedKeys]) {
                        let regTopic = "elegoo/\(self.serialNumber)/api_register"
                        self.sendRaw(MQTTCodec.makePublish(topic: regTopic, payload: regData))
                        self.onEvent?(.rawTraffic(direction: "TX", topic: regTopic, payloadText: String(data: regData, encoding: .utf8) ?? "{}"))
                    }
                    return
                }
                let pingPayload = Data("{\"type\":\"PING\"}".utf8)
                let pingTopic = "elegoo/\(self.serialNumber)/\(self.clientId)/api_request"
                self.sendRaw(MQTTCodec.makePublish(topic: pingTopic, payload: pingPayload))
                self.onEvent?(.rawTraffic(direction: "TX", topic: pingTopic, payloadText: "{\"type\":\"PING\"}"))
            }
            hb.resume()
            appHeartbeatTimer = hb
        }

        onEvent?(.connected)
    }
}

// MARK: - Local HTTP Server for G-code Upload

final class LocalFileServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local.filament.fileserver")
    private var fileURL: URL?
    private var expectedName: String = ""

    func startServing(fileURL: URL) throws -> (urlString: String, md5: String) {
        stop()
        let data = try Data(contentsOf: fileURL)
        let digest = Insecure.MD5.hash(data: data)
        let md5 = digest.map { String(format: "%02x", $0) }.joined()

        guard let lanIP = LocalFileServer.localIPv4Address() else {
            throw NSError(domain: "LocalFileServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not detect Mac LAN IP address"])
        }

        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        self.fileURL = fileURL
        self.expectedName = fileURL.lastPathComponent

        let readySem = DispatchSemaphore(value: 0)
        var boundPort: UInt16 = 0
        var startError: Error?

        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                boundPort = listener.port?.rawValue ?? 0
                readySem.signal()
            case .failed(let err):
                startError = err
                readySem.signal()
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] conn in
            self?.handle(connection: conn, fileData: data)
        }
        listener.start(queue: queue)

        _ = readySem.wait(timeout: .now() + 3)
        if let err = startError { throw err }
        guard boundPort > 0 else {
            throw NSError(domain: "LocalFileServer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to bind local HTTP port"])
        }

        let encoded = fileURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "print.gcode"
        return ("http://\(lanIP):\(boundPort)/\(encoded)", md5)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection, fileData: Data) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
            let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(fileData.count)\r\nConnection: close\r\n\r\n"
            var response = Data(header.utf8)
            response.append(fileData)
            connection.send(content: response, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }

    static func localIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: hostname)
                    let name = String(cString: current.pointee.ifa_name)
                    if name == "en0" || name == "en1" {
                        return ip
                    }
                    fallback = ip
                }
            }
            ptr = current.pointee.ifa_next
        }
        return fallback
    }
}
