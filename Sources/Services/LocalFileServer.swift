import CryptoKit
import Darwin
import Foundation
import Network
import os

struct HostedFile {
    let url: String
    let md5: String
}

enum FileServerError: LocalizedError {
    case noLANAddress
    case startFailed

    var errorDescription: String? {
        switch self {
        case .noLANAddress: return "Could not detect this Mac's LAN IP address."
        case .startFailed: return "Failed to start the local file server."
        }
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let hasResolved = OSAllocatedUnfairLock(initialState: false)

    func resolve(_ body: () -> Void) {
        let alreadyResolved = hasResolved.withLock { flag -> Bool in
            defer { flag = true }
            return flag
        }
        if !alreadyResolved { body() }
    }
}

final class LocalFileServer: @unchecked Sendable {
    private static let chunkSize = 256 * 1024
    private static let idleTimeout: TimeInterval = 120

    private let queue = DispatchQueue(label: "app.3dprint.fileserver")
    private var listener: NWListener?
    private var activeConnections = 0
    private var idleShutdown: DispatchWorkItem?

    func host(fileAt url: URL) async throws -> HostedFile {
        stop()
        let md5 = try await Task.detached(priority: .userInitiated) { try Self.md5Hex(ofFileAt: url) }.value
        guard let address = Self.localIPv4Address() else { throw FileServerError.noLANAddress }
        let port = try await startListener(serving: url)
        let encodedName = url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "print.gcode"
        return HostedFile(url: "http://\(address):\(port)/\(encodedName)", md5: md5)
    }

    func stop() {
        queue.async { [self] in
            idleShutdown?.cancel()
            idleShutdown = nil
            listener?.cancel()
            listener = nil
            activeConnections = 0
        }
    }

    private func startListener(serving fileURL: URL) async throws -> UInt16 {
        let listener = try NWListener(using: .tcp, on: .any)
        return try await withCheckedThrowingContinuation { continuation in
            let gate = ResumeGate()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    gate.resolve {
                        if let port = listener.port?.rawValue {
                            continuation.resume(returning: port)
                            self?.scheduleIdleShutdown()
                        } else {
                            continuation.resume(throwing: FileServerError.startFailed)
                        }
                    }
                case .failed(let error):
                    gate.resolve { continuation.resume(throwing: error) }
                case .cancelled:
                    gate.resolve { continuation.resume(throwing: FileServerError.startFailed) }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.serve(fileURL, to: connection)
            }
            queue.async { [self] in
                self.listener = listener
                listener.start(queue: queue)
            }
        }
    }

    private func serve(_ fileURL: URL, to connection: NWConnection) {
        activeConnections += 1
        idleShutdown?.cancel()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                connection.stateUpdateHandler = nil
                self?.connectionDidFinish()
            default:
                break
            }
        }
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] _, _, _, error in
            guard error == nil else {
                connection.cancel()
                return
            }
            self?.stream(fileURL, over: connection)
        }
    }

    private func connectionDidFinish() {
        activeConnections = max(0, activeConnections - 1)
        if activeConnections == 0 { scheduleIdleShutdown() }
    }

    private func scheduleIdleShutdown() {
        queue.async { [self] in
            idleShutdown?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.activeConnections == 0 else { return }
                self.listener?.cancel()
                self.listener = nil
            }
            idleShutdown = work
            queue.asyncAfter(deadline: .now() + Self.idleTimeout, execute: work)
        }
    }

    private func stream(_ fileURL: URL, over connection: NWConnection) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL),
              let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            connection.send(
                content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                completion: .contentProcessed { _ in connection.cancel() }
            )
            return
        }
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Length: \(size)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                try? handle.close()
                connection.cancel()
                return
            }
            self?.sendNextChunk(from: handle, over: connection)
        })
    }

    private func sendNextChunk(from handle: FileHandle, over connection: NWConnection) {
        let chunk = (try? handle.read(upToCount: Self.chunkSize)) ?? Data()
        guard !chunk.isEmpty else {
            try? handle.close()
            connection.cancel()
            return
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            if error == nil {
                self?.sendNextChunk(from: handle, over: connection)
            } else {
                try? handle.close()
                connection.cancel()
            }
        })
    }

    private static func md5Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.MD5()
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func localIPv4Address() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }

        var fallback: String?
        for interface in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(interface.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
                  let address = interface.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            let name = String(cString: interface.pointee.ifa_name)
            if name == "en0" || name == "en1" { return ip }
            fallback = ip
        }
        return fallback
    }
}
