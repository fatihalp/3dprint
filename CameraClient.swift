import AppKit
import Foundation
import Security

enum KeychainHelper {
    static func readPassword(service: String, account: String) -> String? {
        if let env = ProcessInfo.processInfo.environment["CAMERA_PASSWORD"], !env.isEmpty {
            return env
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        proc.arguments = ["find-generic-password", "-s", service, "-a", account, "-w"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        if (try? proc.run()) != nil {
            proc.waitUntilExit()
            if proc.terminationStatus == 0 {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if let pw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines), !pw.isEmpty {
                    return pw
                }
            }
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
    }
}

/// Fetches camera snapshots via /usr/bin/curl --noproxy '*' --digest.
/// Using curl avoids macOS Local Network privacy blocks on unsigned .app bundles
/// and matches monitor_print.py behavior exactly.
final class CameraClient: @unchecked Sendable {
    private let curlConfigData: Data

    init(username: String, password: String) {
        let escaped = "\(username):\(password)"
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        self.curlConfigData = "user = \"\(escaped)\"\n".data(using: .utf8) ?? Data()
    }

    func fetchFrame(from url: URL) async throws -> Data {
        let config = self.curlConfigData
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
                proc.arguments = [
                    "--noproxy", "*",
                    "--digest",
                    "--fail",
                    "--silent",
                    "--show-error",
                    "--max-time", "6",
                    "--config", "-",
                    url.absoluteString
                ]

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                proc.standardInput = stdinPipe
                proc.standardOutput = stdoutPipe
                proc.standardError = stderrPipe

                do {
                    try proc.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                stdinPipe.fileHandleForWriting.write(config)
                try? stdinPipe.fileHandleForWriting.close()

                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()

                if proc.terminationStatus == 0 && !outData.isEmpty {
                    continuation.resume(returning: outData)
                } else {
                    let msg = String(data: errData, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let desc = (msg?.isEmpty == false) ? msg! : "Camera curl failed (exit \(proc.terminationStatus))"
                    continuation.resume(throwing: NSError(
                        domain: "CameraClient",
                        code: Int(proc.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: desc]
                    ))
                }
            }
        }
    }
}

/// Streams MJPEG frames from the Elegoo Centauri Carbon 2 internal camera
/// (http://<printer-ip>:8080/mjpeg) via /usr/bin/curl to bypass macOS URLSession
/// local-network blocks.
final class CC2MJPEGClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.filament.cc2mjpeg")
    private var process: Process?
    private var isStopped = false

    func start(url: URL, onFrame: @escaping (Data) -> Void, onError: @escaping (String) -> Void) {
        stop()
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = false
            self.runStream(url: url, onFrame: onFrame, onError: onError)
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            self.process?.terminate()
            self.process = nil
        }
    }

    private func runStream(url: URL, onFrame: @escaping (Data) -> Void, onError: @escaping (String) -> Void) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        proc.arguments = [
            "--noproxy", "*",
            "--no-buffer",
            "--fail",
            "--silent",
            "--show-error",
            "--connect-timeout", "4",
            url.absoluteString
        ]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe
        self.process = proc

        do {
            try proc.run()
        } catch {
            onError(error.localizedDescription)
            return
        }

        let handle = stdoutPipe.fileHandleForReading
        var buffer = Data()
        let soi = Data([0xFF, 0xD8])
        let eoi = Data([0xFF, 0xD9])

        while !isStopped {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)

            while let startRange = buffer.range(of: soi) {
                let searchFrom = startRange.upperBound
                guard let endRange = buffer.range(of: eoi, in: searchFrom..<buffer.endIndex) else {
                    if startRange.lowerBound > buffer.startIndex {
                        buffer.removeSubrange(buffer.startIndex..<startRange.lowerBound)
                    }
                    break
                }
                let frame = Data(buffer[startRange.lowerBound..<endRange.upperBound])
                buffer.removeSubrange(buffer.startIndex..<endRange.upperBound)
                onFrame(frame)
            }

            if buffer.count > 4 * 1024 * 1024 {
                buffer.removeAll()
            }
        }

        proc.waitUntilExit()
        if !isStopped {
            let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let msg = (errText?.isEmpty == false)
                ? errText!
                : "CC2 camera unreachable at \(url.absoluteString) (enable LAN Only Mode on printer)"
            onError(msg)
        }
    }
}
