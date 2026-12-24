import Foundation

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
