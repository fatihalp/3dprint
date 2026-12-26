import Foundation

private actor SnapshotSizes {
    static let shared = SnapshotSizes()

    private var sizes: [URL: SnapshotSize?] = [:]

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
        guard let password = await camera.resolvedPassword() else { throw CameraError.missingPassword(camera.name) }
        do {
            return try await largestPicture(from: camera.onMainStream, password: password)
        } catch where CameraError.isAuthenticationFailure(error) {
            throw error
        } catch where CameraError.isRefusedRequest(error) && camera.onMainStream != camera {
            return try await curlDigest(url: plainURL, username: camera.effectiveUsername, password: password)
        } catch {
            var authenticated = camera.onMainStream
            authenticated.password = password
            guard FFmpegGrabber.isAvailable, !Task.isCancelled,
                  let fallback = try? await FFmpegGrabber.frame(from: authenticated.streamURL(printerHost: printerHost)) else { throw error }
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
