import AppKit
import Foundation
import ImageIO

enum CameraError: LocalizedError {
    case notConfigured(String)
    case missingPassword(String)
    case emptyStreamURL
    case invalidURL(String)
    case ffmpegMissing
    case invalidFrame
    case timedOut(String)
    case streamFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let name): return "Camera \"\(name)\" has no IP address configured."
        case .missingPassword(let name): return "Enter the password for \(name)."
        case .emptyStreamURL: return "The RTSP URL is empty."
        case .invalidURL(let url): return "Invalid camera URL: \(url)"
        case .ffmpegMissing: return "RTSP capture requires ffmpeg (brew install ffmpeg). Hikvision and Dahua cameras work without it."
        case .invalidFrame: return "The camera returned an invalid image."
        case .timedOut(let url): return "Timed out waiting for a frame from \(url)."
        case .streamFailed(let message): return message
        }
    }

    /// True when the password is missing or the camera refused it.
    static func isAuthenticationFailure(_ error: Error) -> Bool {
        if case CameraError.missingPassword = error { return true }
        return (error as? ProcessFailure)?.diagnostics.contains("error: 401") ?? false
    }
}

enum SnapshotService {
    private static let curlPath = "/usr/bin/curl"
    private static let snapshotTimeoutSeconds = "6"

    static func capture(from camera: CameraProfile, printerHost: String) async throws -> Data {
        switch camera.brand {
        case .cc2Internal:
            let urlString = camera.streamURL(printerHost: printerHost)
            guard let url = URL(string: urlString) else { throw CameraError.invalidURL(urlString) }
            return try await MJPEGStream.firstFrame(from: url)
        case .customRTSP:
            return try await FFmpegGrabber.frame(from: camera.streamURL(printerHost: printerHost))
        case .hikvision, .dahua:
            return try await fetchHTTPSnapshot(from: camera, printerHost: printerHost)
        }
    }

    private static func fetchHTTPSnapshot(from camera: CameraProfile, printerHost: String) async throws -> Data {
        guard camera.isConfigured, let url = camera.snapshotURL() else { throw CameraError.notConfigured(camera.name) }
        guard let password = camera.resolvedPassword() else { throw CameraError.missingPassword(camera.name) }
        do {
            return try await curlDigest(url: url, username: camera.effectiveUsername, password: password)
        } catch {
            guard FFmpegGrabber.isAvailable, !Task.isCancelled,
                  let fallback = try? await FFmpegGrabber.frame(from: camera.streamURL(printerHost: printerHost)) else { throw error }
            return fallback
        }
    }

    private static func curlDigest(url: URL, username: String, password: String) async throws -> Data {
        let credentials = "\(username):\(password)"
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return try await ProcessRunner.run(
            curlPath,
            arguments: ["--noproxy", "*", "--digest", "--fail", "--silent", "--show-error", "--max-time", snapshotTimeoutSeconds, "--config", "-", url.absoluteString],
            input: Data("user = \"\(credentials)\"\n".utf8)
        )
    }
}

enum FFmpegGrabber {
    private static let candidatePaths = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]

    static var executablePath: String? {
        candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var isAvailable: Bool { executablePath != nil }

    static func frame(from streamURL: String) async throws -> Data {
        guard !streamURL.isEmpty else { throw CameraError.emptyStreamURL }
        guard let executable = executablePath else { throw CameraError.ffmpegMissing }
        return try await ProcessRunner.run(executable, arguments: [
            "-hide_banner", "-loglevel", "error",
            "-rtsp_transport", "tcp",
            "-i", streamURL,
            "-frames:v", "1",
            "-f", "image2pipe", "-vcodec", "mjpeg", "-"
        ])
    }
}

enum FrameDecoder {
    static func image(from jpeg: Data) -> NSImage? {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
