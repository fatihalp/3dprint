import Foundation

@MainActor
final class UploadViewModel: ObservableObject {
    enum Progress: Equatable {
        case idle
        case preparing
        case sending(String)
        case starting(String)
        case finished(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .preparing, .sending, .starting: return true
            case .idle, .finished, .failed: return false
            }
        }

        var message: String? {
            switch self {
            case .idle: return nil
            case .preparing: return "Preparing transfer…"
            case .sending(let name): return "Sending \(name)…"
            case .starting(let name): return "Starting \(name)…"
            case .finished(let message), .failed(let message): return message
            }
        }

        var isError: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    private static let settleDelay: Duration = .seconds(4)

    @Published private(set) var file: GcodeFile?
    @Published private(set) var isInspecting = false
    @Published private(set) var progress = Progress.idle
    @Published var options = PrintOptions()
    @Published var startImmediately = true

    private let printer: PrinterViewModel
    private let server = LocalFileServer()
    private var uploadTask: Task<Void, Never>?

    init(printer: PrinterViewModel) {
        self.printer = printer
    }

    func select(_ url: URL) {
        guard url.pathExtension.lowercased() == "gcode" else {
            progress = .failed("Only .gcode files are supported.")
            return
        }
        progress = .idle
        isInspecting = true
        file = GcodeFile(url: url, sizeDescription: nil, thumbnail: nil)
        Task {
            let inspected = await Task.detached(priority: .userInitiated) { GcodeInspector.inspect(url) }.value
            guard file?.url == url else { return }
            file = inspected
            isInspecting = false
        }
    }

    func clear() {
        file = nil
        isInspecting = false
        progress = .idle
    }

    func upload() {
        guard let file, !progress.isBusy, printer.requireConnection() else { return }
        uploadTask = Task {
            progress = .preparing
            do {
                let hosted = try await server.host(fileAt: file.url)
                progress = .sending(file.name)
                printer.perform(.uploadFile(name: file.name, url: hosted.url, md5: hosted.md5))
                if startImmediately {
                    try await Task.sleep(for: Self.settleDelay)
                    progress = .starting(file.name)
                    printer.perform(.startFile(file.name, options: options))
                    progress = .finished("Started \(file.name)")
                } else {
                    progress = .finished("Uploaded \(file.name)")
                }
            } catch is CancellationError {
                progress = .idle
            } catch {
                progress = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        uploadTask?.cancel()
        server.stop()
    }
}
