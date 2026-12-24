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
        case .notConfigured(let name): return "\(name) için IP adresi girilmemiş."
        case .missingPassword(let name): return "\(name) için parola girin."
        case .emptyStreamURL: return "RTSP adresi boş."
        case .invalidURL(let url): return "Kamera adresi geçersiz: \(url)"
        case .ffmpegMissing: return "Bu kamera için ffmpeg gerekli (brew install ffmpeg)."
        case .invalidFrame: return "Kameradan bozuk görüntü geldi."
        case .timedOut(let url): return "Kamera yanıt vermedi: \(url)"
        case .streamFailed(let message): return message
        }
    }

    /// True when the password is missing or the camera refused it.
    static func isAuthenticationFailure(_ error: Error) -> Bool {
        if case CameraError.missingPassword = error { return true }
        return (error as? ProcessFailure)?.diagnostics.contains("error: 401") ?? false
    }

    /// True when the camera answered but refused this particular request.
    static func isRefusedRequest(_ error: Error) -> Bool {
        guard !isAuthenticationFailure(error) else { return false }
        return (error as? ProcessFailure)?.diagnostics.contains("returned error: ") ?? false
    }
}

/// Remembers the largest picture each camera offers, so it is asked for only once.
private actor SnapshotSizes {
    static let shared = SnapshotSizes()

    private var sizes: [URL: SnapshotSize?] = [:]

    /// The outer optional is nil while the camera has not been asked yet.
    func known(for url: URL) -> SnapshotSize?? { sizes[url] }
    func remember(_ size: SnapshotSize?, for url: URL) { sizes[url] = .some(size) }
}

enum SnapshotService {
    private static let curlPath = "/usr/bin/curl"
    private static let connectTimeoutSeconds = "4"
    private static let snapshotTimeoutSeconds = "15"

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
        guard camera.isConfigured, let plainURL = camera.snapshotURL() else { throw CameraError.notConfigured(camera.name) }
        guard let password = camera.resolvedPassword() else { throw CameraError.missingPassword(camera.name) }
        do {
            return try await largestPicture(from: camera.onMainStream, password: password)
        } catch where CameraError.isRefusedRequest(error) && camera.onMainStream != camera {
            return try await curlDigest(url: plainURL, username: camera.effectiveUsername, password: password)
        } catch {
            guard FFmpegGrabber.isAvailable, !Task.isCancelled,
                  let fallback = try? await FFmpegGrabber.frame(from: camera.onMainStream.streamURL(printerHost: printerHost)) else { throw error }
            return fallback
        }
    }

    private static func largestPicture(from camera: CameraProfile, password: String) async throws -> Data {
        guard let plainURL = camera.snapshotURL() else { throw CameraError.notConfigured(camera.name) }
        func fetch(_ url: URL) async throws -> Data { try await curlDigest(url: url, username: camera.effectiveUsername, password: password) }

        guard let capabilitiesURL = camera.capabilitiesURL else { return try await fetch(plainURL) }
        var size: SnapshotSize?
        if let known = await SnapshotSizes.shared.known(for: capabilitiesURL) {
            size = known
        } else {
            do {
                size = SnapshotSize.largest(inHikvisionCapabilities: String(decoding: try await fetch(capabilitiesURL), as: UTF8.self))
            } catch where CameraError.isRefusedRequest(error) {
                size = nil
            }
            await SnapshotSizes.shared.remember(size, for: capabilitiesURL)
        }
        guard let size, let sizedURL = camera.snapshotURL(size: size) else { return try await fetch(plainURL) }
        do {
            return try await fetch(sizedURL)
        } catch where CameraError.isRefusedRequest(error) {
            await SnapshotSizes.shared.remember(nil, for: capabilitiesURL)
            return try await fetch(plainURL)
        }
    }

    private static func curlDigest(url: URL, username: String, password: String) async throws -> Data {
        let credentials = "\(username):\(password)"
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return try await ProcessRunner.run(
            curlPath,
            arguments: ["--noproxy", "*", "--digest", "--fail", "--silent", "--show-error", "--connect-timeout", connectTimeoutSeconds, "--max-time", snapshotTimeoutSeconds, "--config", "-", url.absoluteString],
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
            "-f", "image2pipe", "-vcodec", "mjpeg", "-qmin", "1", "-q:v", "1", "-"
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
