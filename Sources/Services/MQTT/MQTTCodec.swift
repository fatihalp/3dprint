import Foundation

enum MQTTPacket {
    case connectionAcknowledged(returnCode: UInt8)
    case publish(topic: String, payload: Data)
    case other
}

enum MQTTCodec {
    private enum PacketType {
        static let connect: UInt8 = 0x10
        static let publish: UInt8 = 0x30
        static let subscribe: UInt8 = 0x82
        static let pingRequest: UInt8 = 0xC0
        static let disconnect: UInt8 = 0xE0
    }

    private static let protocolLevel311: UInt8 = 0x04
    private static let cleanSessionFlag: UInt8 = 0x02
    private static let usernameFlag: UInt8 = 0x80
    private static let passwordFlag: UInt8 = 0x40

    static func connect(clientID: String, username: String, password: String, keepAlive: UInt16) -> Data {
        var flags = cleanSessionFlag
        if !username.isEmpty { flags |= usernameFlag }
        if !password.isEmpty { flags |= passwordFlag }

        var body = string("MQTT")
        body.append(protocolLevel311)
        body.append(flags)
        body.append(uint16(keepAlive))
        body.append(string(clientID))
        if !username.isEmpty { body.append(string(username)) }
        if !password.isEmpty { body.append(string(password)) }
        return packet(PacketType.connect, body: body)
    }

    static func subscribe(packetID: UInt16, topics: [String]) -> Data {
        var body = uint16(packetID)
        for topic in topics {
            body.append(string(topic))
            body.append(0x00)
        }
        return packet(PacketType.subscribe, body: body)
    }

    static func publish(topic: String, payload: Data) -> Data {
        packet(PacketType.publish, body: string(topic) + payload)
    }

    static let pingRequest = Data([PacketType.pingRequest, 0x00])
    static let disconnect = Data([PacketType.disconnect, 0x00])

    private static func packet(_ header: UInt8, body: Data) -> Data {
        Data([header]) + remainingLength(body.count) + body
    }

    private static func string(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        return uint16(UInt16(bytes.count)) + bytes
    }

    private static func uint16(_ value: UInt16) -> Data {
        Data([UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    private static func remainingLength(_ length: Int) -> Data {
        var remaining = length
        var encoded = Data()
        repeat {
            var digit = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining > 0 { digit |= 0x80 }
            encoded.append(digit)
        } while remaining > 0
        return encoded
    }
}

struct MQTTPacketParser {
    struct MalformedPacket: Error {}

    private static let maximumRemainingLengthBytes = 4
    private var buffer = Data()

    mutating func append(_ data: Data) {
        buffer.append(data)
    }

    mutating func reset() {
        buffer.removeAll()
    }

    mutating func nextPacket() throws -> MQTTPacket? {
        guard buffer.count >= 2 else { return nil }
        let start = buffer.startIndex
        let header = buffer[start]

        var multiplier = 1
        var remainingLength = 0
        var lengthBytes = 0
        var isLengthComplete = false
        while !isLengthComplete {
            guard start + 1 + lengthBytes < buffer.endIndex else { return nil }
            let byte = buffer[start + 1 + lengthBytes]
            lengthBytes += 1
            remainingLength += Int(byte & 0x7F) * multiplier
            multiplier *= 128
            isLengthComplete = byte & 0x80 == 0
            if !isLengthComplete && lengthBytes == Self.maximumRemainingLengthBytes { throw MalformedPacket() }
        }

        let bodyStart = start + 1 + lengthBytes
        let bodyEnd = bodyStart + remainingLength
        guard buffer.endIndex >= bodyEnd else { return nil }

        let body = Data(buffer[bodyStart..<bodyEnd])
        buffer.removeSubrange(start..<bodyEnd)
        return Self.decode(header: header, body: body)
    }

    private static func decode(header: UInt8, body: Data) -> MQTTPacket {
        switch header >> 4 {
        case 2:
            guard body.count >= 2 else { return .other }
            return .connectionAcknowledged(returnCode: body[1])
        case 3:
            guard body.count >= 2 else { return .other }
            let topicLength = Int(body[0]) << 8 | Int(body[1])
            let qos = (header >> 1) & 0x03
            let payloadStart = 2 + topicLength + (qos > 0 ? 2 : 0)
            guard body.count >= 2 + topicLength, payloadStart <= body.count else { return .other }
            let topic = String(decoding: body[2..<(2 + topicLength)], as: UTF8.self)
            return .publish(topic: topic, payload: Data(body[payloadStart...]))
        default:
            return .other
        }
    }
}
