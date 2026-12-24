import Foundation

struct JPEGFrameExtractor {
    private static let startMarker = Data([0xFF, 0xD8])
    private static let endMarker = Data([0xFF, 0xD9])
    private static let maximumBufferBytes = 4 * 1024 * 1024

    private var buffer = Data()
    private var searchedBytes = 0

    mutating func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var frames: [Data] = []
        while let start = buffer.range(of: Self.startMarker) {
            let searchStart = max(start.upperBound, buffer.startIndex + searchedBytes)
            guard let end = buffer.range(of: Self.endMarker, in: searchStart..<buffer.endIndex) else {
                buffer.removeSubrange(buffer.startIndex..<start.lowerBound)
                searchedBytes = max(0, buffer.count - 1)
                break
            }
            frames.append(Data(buffer[start.lowerBound..<end.upperBound]))
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
            searchedBytes = 0
        }
        if buffer.count > Self.maximumBufferBytes {
            buffer.removeAll()
            searchedBytes = 0
        }
        return frames
    }
}

final class MJPEGStream: @unchecked Sendable {
    private static let curlPath = "/usr/bin/curl"
    private static let connectTimeoutSeconds = "4"
    private static let firstFrameTimeout: Duration = .seconds(6)

    private let lock = NSLock()
    private var currentProcess: Process?

    func start(url: URL, onFrame: @escaping @Sendable (Data) -> Void, onFailure: @escaping @Sendable (String) -> Void) {
        stop()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.curlPath)
        process.arguments = ["--noproxy", "*", "--no-buffer", "--fail", "--silent", "--show-error", "--connect-timeout", Self.connectTimeoutSeconds, url.absoluteString]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        lock.withLock { currentProcess = process }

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
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            finish(process, failure: String(localized: "The camera cannot be reached. The printer must be on with LAN Only Mode enabled."), onFailure: onFailure)
        }
    }

    func stop() {
        let process = lock.withLock {
            defer { currentProcess = nil }
            return currentProcess
        }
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
            try await Task.sleep(for: firstFrameTimeout)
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
        lock.withLock { currentProcess === process }
    }

    private func finish(_ process: Process, failure: String, onFailure: @Sendable (String) -> Void) {
        let wasCurrent = lock.withLock {
            guard currentProcess === process else { return false }
            currentProcess = nil
            return true
        }
        if wasCurrent { onFailure(failure) }
    }
}
