import Combine
import Foundation

@MainActor
final class PrintJobViewModel: ObservableObject {
    enum Activity: Equatable {
        case idle
        case opening, slicing, thinking, starting
        case uploading(Double)

        var uploadProgress: Double? {
            if case .uploading(let part) = self { return part }
            return nil
        }

        var message: String? {
            switch self {
            case .idle: return nil
            case .opening: return String(localized: "Opening the file…")
            case .slicing: return String(localized: "Slicing…")
            case .thinking: return String(localized: "The AI is thinking…")
            case .uploading(let part): return String(localized: "Sending to the printer… \(Format.percent(Int(part * 100)))")
            case .starting: return String(localized: "Starting the print…")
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
    @Published private(set) var placedModel: Model?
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
    @Published var hidesBed = false
    @Published var settings: PrintSettings? {
        didSet {
            if settings != oldValue { sliced = nil }
            if settings?.brimWidth != oldValue?.brimWidth { placeModel() }
        }
    }

    private let printer: PrinterViewModel
    private let service: PrintService
    private var task: Task<Void, Never>?
    private var hasChosenSlot = false
    private var startedSlot: Int?
    private var followedJob = ""
    private var knownTray: FilamentSlot?
    private var statusObserver: AnyCancellable?

    init(printer: PrinterViewModel) {
        self.printer = printer
        service = PrintService(client: printer.client)
        aiProvider = PrintAI.available()
        statusObserver = printer.$status.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.printerChanged() }
        }
    }

    var hasFile: Bool { fileName != nil }
    var isBusy: Bool { activity != .idle }
    var tray: FilamentSlot? { printer.status.slot(slot) }

    var blocker: String? {
        guard let report = sliced?.report else { return nil }
        return report.problems.first ?? printer.startBlocker ?? report.mismatch(with: tray)
    }

    var confirmationMessage: String {
        let slotText = tray.map { String(localized: "Does slot A\($0.id + 1) really hold \($0.displayName)?") } ?? ""
        let report = sliced?.report
        return String(localized: "Is the bed empty and clean? \(slotText)\n\(Format.duration(report?.seconds ?? 0)), \(Int((report?.grams ?? 0).rounded())) g. Bed leveling is off.") + spareNote
    }

    private var spareNote: String {
        let names = SpareSpools.slots(for: slot, in: printer.status).map { "A\($0.id + 1)" }
        return names.isEmpty ? "" : "\n" + String(localized: "If the spool runs out, the print continues from \(names.joined(separator: ", ")), in any color.")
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
                try Task.checkCancellation()
                show(Sliced(url: url, report: report))
            } else {
                let loaded = try await Task.detached(priority: .userInitiated) { try await ModelLoader.load(url) }.value
                try await use(loaded)
            }
        }
    }

    func clear() {
        task?.cancel()
        activity = .idle
        fileName = nil
        model = nil
        placedModel = nil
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
            try await use(await Task.detached { model.rotated(about: axis) }.value)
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

    private func printerChanged() {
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
            try Task.checkCancellation()
            guard self.settings == settings else { return }
            show(Sliced(url: result.url, report: result.report))
        }
    }

    func askAI() {
        guard let aiProvider, let aiQuestion, let settings, let geometry else { return }
        let filament = filament
        run(.thinking) { [self] in
            do {
                let answer = try await PrintAI.answer(to: aiQuestion, from: aiProvider)
                try Task.checkCancellation()
                let suggestion = try PrintAI.suggestion(from: answer, current: settings, filament: filament, geometry: geometry)
                aiNote = Self.note(for: suggestion, replacing: settings)
                self.settings = suggestion.settings
            } catch {
                try Task.checkCancellation()
                aiNote = PrintAI.explain(error) + " " + String(localized: "The rule-based recommendation applies.")
            }
        }
    }

    private static func note(for suggestion: AISuggestion, replacing settings: PrintSettings) -> String {
        var parts = suggestion.settings == settings ? [String(localized: "The AI kept the settings.")] : []
        if !suggestion.reason.isEmpty { parts.append(suggestion.reason) }
        if !suggestion.rejected.isEmpty {
            parts.append(String(localized: "(Suggestions out of range were ignored: \(suggestion.rejected.joined(separator: ", ")))"))
        }
        return parts.joined(separator: " ")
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

    var isPrintingShownFile: Bool {
        guard let fileName, printer.hasActiveJob else { return false }
        return printer.status.filename == PrinterUploader.safeName(fileName)
    }

    func stop() { task?.cancel() }

    private func reportUpload(_ part: Double) {
        if case .uploading = activity { activity = .uploading(part) }
    }

    private func use(_ loaded: Model) async throws {
        let analyzed = await Task.detached { ModelAnalyzer.analyze(loaded) }.value
        try Task.checkCancellation()
        geometry = analyzed
        model = loaded
        recommend()
        placeModel()
        if geometry?.fitsBed == false { errorMessage = SlicerError.doesNotFit.localizedDescription }
    }

    private func placeModel() {
        placedModel = model.map { (try? Slicer.placed($0, brim: settings?.brimWidth ?? 0)) ?? $0 }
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
        guard tray != knownTray else { return }
        knownTray = tray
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
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            if !Task.isCancelled { self.activity = .idle }
        }
    }
}
