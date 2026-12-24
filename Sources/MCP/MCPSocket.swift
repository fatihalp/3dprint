import Darwin
import Foundation

/// Lets `--mcp` processes talk to the running app instead of opening their own printer connection,
/// because the printer accepts only a few clients.
enum MCPSocket {
    private static var path: String {
        let name = Bundle.main.infoDictionary?["CFBundleName"] as? String ?? "3D Print"
        let folder = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return folder.appending(path: "mcp.sock").path
    }

    /// Serves MCP sessions inside the app.
    static func serve(with bridge: PrinterBridge) {
        guard !isAppRunning else { return }
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listener >= 0 else { return }
        unlink(path)
        guard withAddress({ bind(listener, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(listener, 8) == 0 else {
            close(listener)
            return
        }
        Thread.detachNewThread {
            while true {
                let client = accept(listener, nil, nil)
                guard client >= 0 else { return }
                ignoreBrokenPipe(client)
                let handle = FileHandle(fileDescriptor: client, closeOnDealloc: true)
                Task.detached { await MCPServer(bridge: bridge, input: handle, output: handle).run() }
            }
        }
    }

    enum Reply {
        case appClosed
        case answered(Data)
        case interrupted
    }

    static var isAppRunning: Bool {
        guard let connection = open() else { return false }
        close(connection)
        return true
    }

    /// Lets the running app handle one request.
    static func forward(_ line: Data) async -> Reply {
        await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                guard let connection = open() else { return continuation.resume(returning: .appClosed) }
                let handle = FileHandle(fileDescriptor: connection, closeOnDealloc: true)
                do {
                    try handle.write(contentsOf: line + [UInt8(ascii: "\n")])
                    shutdown(connection, SHUT_WR)
                    let answer = try handle.readToEnd() ?? Data()
                    continuation.resume(returning: answer.isEmpty ? .interrupted : .answered(answer))
                } catch {
                    continuation.resume(returning: .interrupted)
                }
            }
        }
    }

    private static func open() -> Int32? {
        let connection = socket(AF_UNIX, SOCK_STREAM, 0)
        guard connection >= 0 else { return nil }
        guard withAddress({ connect(connection, $0, $1) }) == 0 else {
            close(connection)
            return nil
        }
        ignoreBrokenPipe(connection)
        return connection
    }

    private static func ignoreBrokenPipe(_ descriptor: Int32) {
        var enabled: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
    }

    private static func withAddress(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
