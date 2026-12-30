import Foundation
import os

struct PrintService: Sendable {
    private static let listTimeout: TimeInterval = 5
    private static let log = Logger(subsystem: "com.visiosoft.3dprint", category: "print")
    private static let checks = 6

    let client: CC2Client

    func upload(_ file: URL, to settings: PrinterSettings, progress: @Sendable (Double) async -> Void = { _ in }) async throws -> String {
        let gcode = try GcodeSanitizer.withoutBedLeveling(file)
        let name = PrinterUploader.safeName(file.lastPathComponent)
        try await PrinterUploader.upload(gcode, named: name, to: settings, progress: progress)
        for _ in 0..<Self.checks {
            let files = await client.request(.listFiles(), timeout: Self.listTimeout)?.result.flatMap(PrinterFile.parseList(from:))
            if let match = files?.first(where: { $0.name == name }), match.sizeBytes == nil || match.sizeBytes == Int64(gcode.count) {
                JobMemory.remember(file, as: name)
                return name
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw UploadError.missingOnPrinter(name)
    }

    func start(_ name: String, options: PrintOptions, status: @Sendable () async -> PrinterStatus) async throws {
        Self.log.notice("start \(name, privacy: .public) from slot A\(options.slot + 1)")
        await prepareSpares(for: options.slot, in: await status())
        if let response = await client.request(.startFile(name, options: options)) {
            guard response.isSuccess else {
                throw OperationError(message: String(localized: "The printer refused to start: \(response.message) (\(String(response.errorCode)))"))
            }
            return
        }
        for _ in 0..<Self.checks {
            _ = await client.request(.refreshStatus, timeout: Self.listTimeout)
            let current = await status()
            if current.filename == name && current.hasActiveJob { return }
            try await Task.sleep(for: .seconds(1))
        }
        throw OperationError(message: String(localized: "The printer did not answer the start command and is not printing \(name)."))
    }

    private func prepareSpares(for slot: Int, in status: PrinterStatus) async {
        for relabel in SpareSpools.relabels(for: slot, in: status) {
            SpareSpools.remember(relabel)
            guard await client.request(.editFilament(slot: relabel.slot, profile: relabel.label))?.isSuccess != true else { continue }
            Self.log.error("spare spool A\(relabel.slot + 1) could not be prepared")
        }
        _ = await client.request(.refreshCanvas, timeout: Self.listTimeout)
    }
}
