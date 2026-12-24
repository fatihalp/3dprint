import Foundation
import os

/// Upload and start, each confirmed by the printer. Shared by the app and the MCP server.
struct PrintService: Sendable {
    private static let listTimeout: TimeInterval = 5
    private static let log = Logger(subsystem: "com.visiosoft.3dprint", category: "print")
    private static let checks = 6

    let client: CC2Client

    /// Returns the file's name on the printer once the printer lists it with the full size.
    func upload(_ file: URL, to settings: PrinterSettings, progress: @Sendable (Double) async -> Void = { _ in }) async throws -> String {
        let safe = try GcodeSanitizer.withoutBedLeveling(file)
        let name = PrinterUploader.safeName(file.lastPathComponent)
        let size = try safe.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init)
        try await PrinterUploader.upload(safe, named: name, to: settings, progress: progress)
        for _ in 0..<Self.checks {
            let files = await client.request(.listFiles(), timeout: Self.listTimeout)?.result.flatMap(PrinterFile.parseList(from:))
            if let match = files?.first(where: { $0.name == name }), match.sizeBytes == nil || match.sizeBytes == size {
                JobMemory.remember(file, as: name)
                return name
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw UploadError.missingOnPrinter(name)
    }

    /// Succeeds only when the printer accepts the command or is seen printing the file.
    func start(_ name: String, options: PrintOptions, status: @Sendable () async -> PrinterStatus) async throws {
        Self.log.notice("start \(name, privacy: .public) from slot A\(options.slot + 1)")
        if let response = await client.request(.startFile(name, options: options)) {
            guard response.isSuccess else {
                throw OperationError(message: "Yazıcı başlatmayı reddetti: \(response.message) (\(response.errorCode))")
            }
            return
        }
        for _ in 0..<Self.checks {
            _ = await client.request(.refreshStatus, timeout: Self.listTimeout)
            let current = await status()
            if current.filename == name && current.hasActiveJob { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw OperationError(message: "Yazıcı başlatma komutuna yanıt vermedi ve \(name) dosyasını basmıyor.")
    }
}
