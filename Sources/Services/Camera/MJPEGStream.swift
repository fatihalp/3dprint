import Foundation

struct JPEGFrameExtractor {
    private static let startMarker = Data([0xFF, 0xD8])
    private static let endMarker = Data([0xFF, 0xD9])
    private static let maximumBufferBytes = 4 * 1024 * 1024

    private var buffer = Data()

    mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var frames: [Data] = []
        while let start = buffer.range(of: Self.startMarker) {
            guard let end = buffer.range(of: Self.endMarker, in: start.upperBound..<buffer.endIndex) else {
                buffer.removeSubrange(buffer.startIndex..<start.lowerBound)
                break
            }
            frames.append(Data(buffer[start.lowerBound..<end.upperBound]))
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        }
        if buffer.count > Self.maximumBufferBytes { buffer.removeAll() }
        return frames
    }
}

final class MJPEGStream: @unchecked Sendable {
    private static let curlPath = "/usr/bin/curl"
    private static let connectTimeoutSeconds = "4"
    private static let firstFrameTimeout: TimeInterval = 6

    private let lock = NSLock()
    private var currentProcess: Process?

    func start(url: URL, onFrame: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        stop()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.curlPath)
        process.arguments = ["--noproxy", "*", "--no-buffer", "--fail", "--silent", "--show-error", "--connect-timeout", Self.connectTimeoutSeconds, url.absoluteString]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        lock.lock()
        currentProcess = process
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do {
                try process.run()
            } catch {
                finish(process, failure: error.localizedDescription, onFailure: onFailure)
                return
            }
            var extractor = JPEGFrameExtractor()
            while isCurrent(process) {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                extractor.append(chunk).forEach { if isCurrent(process) { onFrame($0) } }
            }
            process.waitUntilExit()
            let diagnostics = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let message = diagnostics.isEmpty ? "Camera unreachable at \(url.absoluteString) (enable LAN Only Mode on the printer)." : diagnostics
            finish(process, failure: message, onFailure: onFailure)
        }
    }

    func stop() {
        lock.lock()
        let process = currentProcess
        currentProcess = nil
        lock.unlock()
        if let process, process.isRunning { process.terminate() }
    }

    static func firstFrame(from url: URL) async throws -> Data {
        let stream = MJPEGStream()
        let (frames, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        stream.start(
            url: url,
            onFrame: { continuation.yield($0); continuation.finish() },
            onFailure: { continuation.finish(throwing: CameraError.streamFailed($0)) }
        )
        let timeout = Task {
            try await Task.sleep(nanoseconds: UInt64(firstFrameTimeout * 1_000_000_000))
            continuation.finish(throwing: CameraError.timedOut(url.absoluteString))
        }
        defer {
            timeout.cancel()
            stream.stop()
        }
        for try await frame in frames { return frame }
        throw CameraError.timedOut(url.absoluteString)
    }

    private func isCurrent(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return currentProcess === process
    }

    private func finish(_ process: Process, failure: String, onFailure: @Sendable (String) -> Void) {
        guard isCurrent(process) else { return }
        lock.lock()
        currentProcess = nil
        lock.unlock()
        onFailure(failure)
    }
}
