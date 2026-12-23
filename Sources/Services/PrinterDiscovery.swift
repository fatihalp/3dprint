import Darwin
import Foundation

/// Finds a printer's current LAN address by its serial number, using the CC2 UDP discovery broadcast.
enum PrinterDiscovery {
    private static let port: UInt16 = 52700
    private static let probe = Data(#"{"id":0,"method":7000}"#.utf8)
    private static let probeCount = 3
    private static let replyWindow: TimeInterval = 0.8
    private static let maximumReplyLength = 8192

    static func locate(serialNumber: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: search(for: serialNumber))
            }
        }
    }

    private static func search(for serialNumber: String) -> String? {
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }

        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        // UDP is lossy, so the probe is repeated before giving up.
        for _ in 0..<probeCount {
            broadcastAddresses().forEach { sendProbe(to: $0, from: descriptor) }
            let deadline = Date().addingTimeInterval(replyWindow)
            while Date() < deadline {
                guard let (payload, address) = receiveReply(on: descriptor) else { continue }
                if matches(payload, serialNumber: serialNumber) { return address }
            }
        }
        return nil
    }

    private static func matches(_ payload: Data, serialNumber: String) -> Bool {
        guard let found = JSON.object(from: payload)?.object("result")?.nonEmptyString("sn") else { return false }
        return found.caseInsensitiveCompare(serialNumber) == .orderedSame
    }

    private static func sendProbe(to address: in_addr, from descriptor: Int32) {
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        target.sin_addr = address
        probe.withUnsafeBytes { bytes in
            withUnsafePointer(to: &target) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(descriptor, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }

    private static func receiveReply(on descriptor: Int32) -> (payload: Data, address: String)? {
        var buffer = [UInt8](repeating: 0, count: maximumReplyLength)
        var sender = sockaddr_in()
        var senderLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &sender) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                recvfrom(descriptor, &buffer, maximumReplyLength, 0, $0, &senderLength)
            }
        }
        guard count > 0 else { return nil }
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &sender.sin_addr, &text, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        let address = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return (Data(buffer.prefix(count)), address)
    }

    /// One directed broadcast address per active interface, so Wi-Fi and Ethernet are both searched.
    private static func broadcastAddresses() -> [in_addr] {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return [] }
        defer { freeifaddrs(interfaces) }
        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { entry in
            let interface = entry.pointee
            let flags = Int32(bitPattern: interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_BROADCAST != 0,
                  interface.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET),
                  let broadcast = interface.ifa_dstaddr else { return nil }
            return broadcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
        }
    }
}
