import Foundation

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
        case .notConfigured(let name): return String(localized: "\(name) has no IP address.")
        case .missingPassword(let name): return String(localized: "Enter the password for \(name).")
        case .emptyStreamURL: return String(localized: "The RTSP address is empty.")
        case .invalidURL(let url): return String(localized: "Invalid camera address: \(url)")
        case .ffmpegMissing: return String(localized: "This camera needs ffmpeg (brew install ffmpeg).")
        case .invalidFrame: return String(localized: "The camera sent a broken picture.")
        case .timedOut(let url): return String(localized: "The camera did not respond: \(url)")
        case .streamFailed(let message): return message
        }
    }

    static func isAuthenticationFailure(_ error: Error) -> Bool {
        if case CameraError.missingPassword = error { return true }
        return (error as? ProcessFailure)?.diagnostics.contains("error: 401") ?? false
    }

    static func isRefusedRequest(_ error: Error) -> Bool {
        guard !isAuthenticationFailure(error) else { return false }
        return (error as? ProcessFailure)?.diagnostics.contains("returned error: ") ?? false
    }
}
