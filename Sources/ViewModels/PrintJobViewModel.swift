import Foundation

/// One print from file to start: open, recommend, slice, check, send.
@MainActor
final class PrintJobViewModel: ObservableObject {
    enum Activity: Equatable {
        case idle
        case opening, slicing, thinking, starting
        case uploading(Double)

        var message: String? {
            switch self {
            case .idle: return nil
            case .opening: return "Dosya açılıyor…"
            case .slicing: return "Dilimleniyor…"
            case .thinking: return "Yapay zeka düşünüyor…"
            case .uploading(let part): return "Yazıcıya gönderiliyor… %\(Int(part * 100))"
            case .starting: return "Baskı başlatılıyor…"
            }
        }
    }

    struct Sliced {
        let url: URL
        let report: GcodeReport
        let id = UUID()
    }

    @Published private(set) var fileName: String?
    @Published private(set) var model: Model?
    @Published private(set) var geometry: ModelGeometry?
    @Published private(set) var sliced: Sliced?
    @Published private(set) var activity = Activity.idle
    @Published private(set) var errorMessage: String?
    @Published private(set) var reasons: [String] = []
    @Published private(set) var aiNote: String?
    @Published private(set) var aiProvider: PrintAI.Provider?
    @Published private(set) var slotWarning: String?
    @Published private(set) var goal = PrintGoal.normal
    @Published private(set) var slot = 0
    @Published private(set) var filament = SlicerProfiles.filament(for: nil)
    @Published var visibleLayer = 0
    @Published var hiddenKinds: Set<PathKind> = []
    @Published var settings: PrintSettings? {
        didSet { if settings != oldValue { sliced = nil } }
    }

    private let printer: PrinterViewModel
    private let service: PrintService
    private var task: Task<Void, Never>?
    private var hasChosenSlot = false
    private var startedSlot: Int?
    private var followedJob = ""

    init(printer: PrinterViewModel) {
        self.printer = printer
        service = PrintService(client: printer.client)
        aiProvider = PrintAI.available()
    }

    var hasFile: Bool { fileName != nil }
    var isBusy: Bool { activity != .idle }
    var tray: FilamentSlot? { printer.status.slotsByID[slot] }

    /// Why the print cannot be sent now; nil when it can.
    var blocker: String? {
        guard let report = sliced?.report else { return nil }
        return report.problems.first ?? printer.startBlocker ?? report.mismatch(with: tray)
    }

    var aiQuestion: String? {
        guard let geometry, let settings else { return nil }
        return PrintAI.question(geometry: geometry, filament: filament, goal: goal, settings: settings, report: sliced?.report)
    }

    func open(_ url: URL) {
        clear()
        fileName = url.lastPathComponent
        aiProvider = PrintAI.available()
        followActiveSlot()
        run(.opening) { [self] in
            if url.pathExtension.lowercased() == "gcode" {
                let report = try await Task.detached(priority: .userInitiated) { try GcodeReader.read(url) }.value
                show(Sliced(url: url, report: report))
            } else {
                let loaded = try await Task.detached(priority: .userInitiated) { try await ModelLoader.load(url) }.value
                await use(loaded)
            }
        }
    }

    func clear() {
        task?.cancel()
        activity = .idle
        fileName = nil
        model = nil
        geometry = nil
        settings = nil
        sliced = nil
        errorMessage = nil
        reasons = []
        aiNote = nil
    }

    func rotate(about axis: Axis) {
        guard let model else { return }
        run(.opening) { [self] in
            await use(await Task.detached { model.rotated(about: axis) }.value)
        }
    }

    func choose(goal: PrintGoal) {
        self.goal = goal
        recommend()
    }

    func choose(slot: Int) {
        self.slot = slot
        hasChosenSlot = true
        updateFilament()
    }

    /// Follows the printer: its loaded slot until the user picks one, and the spool's material always.
    func printerChanged() {
        checkFeedingSlot()
        followPrintedFile()
        guard !isBusy else { return }
        followActiveSlot()
        updateFilament()
    }

    func slice() {
        guard let model, let settings else { return }
        let filament = filament, goal = goal
        run(.slicing) { [self] in
            let result = try await Slicer.slice(model, settings: settings, filament: filament, goal: goal)
            show(Sliced(url: result.url, report: result.report))
        }
    }

    func askAI() {
        guard let aiProvider, let aiQuestion, let settings, let geometry else { return }
        let filament = filament
        run(.thinking) { [self] in
            do {
                let answer = try await PrintAI.answer(to: aiQuestion, from: aiProvider)
                let suggestion = try PrintAI.suggestion(from: answer, current: settings, filament: filament, geometry: geometry)
                let isSame = suggestion.settings == settings
                self.settings = suggestion.settings
                var note = isSame ? "Yapay zeka ayarları değiştirmedi. " : ""
                note += suggestion.reason
                if !suggestion.rejected.isEmpty { note += " (Sınır dışı öneri alınmadı: \(suggestion.rejected.joined(separator: ", ")))" }
                aiNote = note
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                aiNote = PrintAI.explain(error) + " Kural tabanlı öneri geçerli."
            }
        }
    }

    func print(onStarted: @escaping @MainActor () -> Void) {
        guard let sliced, blocker == nil else { return }
        let options = PrintOptions(slot: slot), target = printer.settings
        run(.uploading(0)) { [self] in
            let name = try await service.upload(sliced.url, to: target) { [weak self] part in await self?.reportUpload(part) }
            activity = .starting
            slotWarning = nil
            if let blocker { throw OperationError(message: blocker) }
            try await service.start(name, options: options) { [weak self] in await self?.printer.status ?? PrinterStatus() }
            startedSlot = options.slot
            onStarted()
        }
    }

    /// True while the printer works on the file shown here.
    var isPrintingShownFile: Bool {
        guard let fileName, printer.hasActiveJob else { return false }
        return printer.status.filename == PrinterUploader.safeName(fileName)
    }

    func stop() { task?.cancel() }

    private func reportUpload(_ part: Double) {
        if case .uploading = activity { activity = .uploading(part) }
    }

    private func use(_ loaded: Model) async {
        geometry = await Task.detached { ModelAnalyzer.analyze(loaded) }.value
        model = loaded
        recommend()
        if geometry?.fitsBed == false { errorMessage = SlicerError.doesNotFit.localizedDescription }
    }

    private func recommend() {
        guard let geometry else { return }
        let advice = PrintAdvisor.recommend(for: geometry, filament: filament, goal: goal)
        settings = advice.settings
        reasons = advice.reasons
        aiNote = nil
        errorMessage = nil
    }

    private func show(_ result: Sliced) {
        sliced = result
        visibleLayer = result.report.layers.count
        hiddenKinds = []
    }

    private func checkFeedingSlot() {
        guard let startedSlot else { return }
        let status = printer.status
        if status.hasSnapshot && status.phase == .idle { self.startedSlot = nil }
        slotWarning = status.feedingWarning(expected: startedSlot)
    }

    /// Opens the file of the running job once, unless the user has another file open.
    private func followPrintedFile() {
        let status = printer.status
        guard status.hasActiveJob, !status.jobID.isEmpty, status.jobID != followedJob, let name = status.filename else { return }
        followedJob = status.jobID
        if !hasFile, let file = JobMemory.file(named: name) { open(file) }
    }

    private func followActiveSlot() {
        guard !hasChosenSlot, let active = printer.status.activeTrayID, PrinterLimits.canvasSlots.contains(active) else { return }
        slot = active
    }

    private func updateFilament() {
        let updated = SlicerProfiles.filament(for: tray)
        guard updated != filament else { return }
        filament = updated
        recommend()
    }

    private func run(_ activity: Activity, _ work: @escaping @MainActor () async throws -> Void) {
        task?.cancel()
        errorMessage = nil
        self.activity = activity
        task = Task {
            do {
                try await work()
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
            if !Task.isCancelled { self.activity = .idle }
        }
    }
}
