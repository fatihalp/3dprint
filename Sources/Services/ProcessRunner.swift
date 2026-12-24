import Foundation

struct ProcessFailure: LocalizedError {
    let toolName: String
    let status: Int32
    let diagnostics: String

    var errorDescription: String? {
        diagnostics.isEmpty ? "\(toolName) failed (exit \(status))" : diagnostics
    }
}

private final class ProcessHandle: @unchecked Sendable {
    let process = Process()

    func terminate() {
        if process.isRunning { process.terminate() }
    }
}

enum ProcessRunner {
    static func run(_ executable: String, arguments: [String], input: Data? = nil, directory: URL? = nil, allowsEmptyOutput: Bool = false) async throws -> Data {
        let handle = ProcessHandle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try execute(handle.process, executable: executable, arguments: arguments, input: input, directory: directory, allowsEmptyOutput: allowsEmptyOutput) })
                }
            }
        } onCancel: {
            handle.terminate()
        }
    }

    private static func execute(_ process: Process, executable: String, arguments: [String], input: Data?, directory: URL?, allowsEmptyOutput: Bool) throws -> Data {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        let stdin = Pipe()
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        try process.run()
        if let input { stdin.fileHandleForWriting.write(input) }
        try? stdin.fileHandleForWriting.close()

        let diagnostics = DiagnosticsReader(stderr.fileHandleForReading)
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        let errorText = diagnostics.finish()
        process.waitUntilExit()

        guard process.terminationStatus == 0, allowsEmptyOutput || !output.isEmpty else {
            let name = URL(fileURLWithPath: executable).lastPathComponent
            throw ProcessFailure(toolName: name, status: process.terminationStatus, diagnostics: errorText.isEmpty ? String(decoding: output.prefix(500), as: UTF8.self) : errorText)
        }
        return output
    }
}

private final class DiagnosticsReader: @unchecked Sendable {
    private let group = DispatchGroup()
    private var data = Data()

    init(_ handle: FileHandle) {
        group.enter()
        DispatchQueue.global(qos: .utility).async { [self] in
            data = handle.readDataToEndOfFile()
            group.leave()
        }
    }

    func finish() -> String {
        group.wait()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
