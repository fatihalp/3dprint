import AppKit
import Combine
import Foundation

@MainActor
final class TestPrintViewModel: ObservableObject {
    enum Activity: Equatable {
        case idle
        case slicing, starting
        case uploading(Double)
        case printing
        case finished, stopped

        var uploadProgress: Double? {
            if case .uploading(let part) = self { return part }
            return nil
        }

        var message: String? {
            switch self {
            case .slicing: return String(localized: "Preparing the test part…")
            case .uploading(let part): return String(localized: "Sending to the printer… \(Format.percent(Int(part * 100)))")
            case .starting: return String(localized: "Starting the print…")
            case .idle, .printing, .finished, .stopped: return nil
            }
        }
    }

    struct Photo: Identifiable {
        let step: TestPart.Step
        let cameraName: String
        let image: NSImage
        let takenAt: Date
        var id: TestPart.Step { step }
    }

    private static let finishedLayerShare = 0.98
    private static let parkingTime: Duration = .seconds(8)

    @Published private(set) var activity = Activity.idle
    @Published private(set) var errorMessage: String?
    @Published private(set) var photos: [TestPart.Step: Photo] = [:]
    @Published private(set) var completedSteps: Set<TestPart.Step> = []
    @Published private(set) var slotWarning: String?

    private let printer: PrinterViewModel
    private let camera: CameraViewModel
    private let service: PrintService
    private var task: Task<Void, Never>?
    private var statusObserver: AnyCancellable?
    private var layers: [PathLayer] = []
    private var fileName = ""
    private(set) var slot = 0
    @Published private var chosenSlot: Int?
    private var wasSeenPrinting = false
    @Published private var highestLayer = 0
    private var staleLayer: Int?

    init(printer: PrinterViewModel, camera: CameraViewModel) {
        self.printer = printer
        self.camera = camera
        service = PrintService(client: printer.client)
        statusObserver = printer.$status.sink { [weak self] status in
            MainActor.assumeIsolated { self?.follow(status) }
        }
    }

    var isPreparing: Bool { activity.message != nil }
    var isBusy: Bool { isPreparing || activity == .printing }
    var isShown: Bool { activity != .idle || errorMessage != nil }
    var canCancel: Bool { isPreparing && activity != .starting }

    var currentStep: TestPart.Step? {
        activity == .printing && highestLayer > 0 ? TestPart.Step.allCases.first { !completedSteps.contains($0) } : nil
    }

    var selectedSlot: Int? {
        let status = printer.status
        let preferred = [chosenSlot, status.activeTrayID].compactMap { $0 } + PrinterLimits.canvasSlots
        return preferred.first { status.slot($0)?.isEmpty == false }
    }

    func choose(slot: Int) {
        chosenSlot = slot
    }

    func start() {
        guard !isBusy, let selectedSlot else { return }
        reset()
        slot = selectedSlot
        let slot = slot, target = printer.settings
        activity = .slicing
        camera.watch()
        if printer.isConnected, printer.status.isLightOn == false { printer.perform(.setLight(on: true)) }

        task = Task {
            do {
                try checkPrinter()
                let filament = SlicerProfiles.filament(for: printer.status.slot(slot))
                let sliced = try await Slicer.slice(TestPart.model, settings: TestPart.settings(for: filament), filament: filament, goal: .normal)
                try Task.checkCancellation()
                try checkPrinter(report: sliced.report)
                layers = sliced.report.layers

                activity = .uploading(0)
                let name = try await service.upload(sliced.url, to: target) { [weak self] part in await self?.reportUpload(part) }
                try Task.checkCancellation()
                try checkPrinter(report: sliced.report)

                fileName = name
                staleLayer = printer.status.currentLayer
                activity = .starting
                try await service.start(name, options: PrintOptions(slot: slot)) { [weak self] in await self?.printer.status ?? PrinterStatus() }
                activity = .printing
                follow(printer.status)
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                activity = .idle
            }
        }
    }

    func cancel() {
        guard canCancel else { return }
        task?.cancel()
        activity = .idle
    }

    func dismiss() {
        guard !isBusy else { return }
        reset()
    }

    private func reset() {
        task?.cancel()
        activity = .idle
        errorMessage = nil
        photos = [:]
        completedSteps = []
        slotWarning = nil
        layers = []
        fileName = ""
        wasSeenPrinting = false
        highestLayer = 0
        staleLayer = nil
    }

    private func checkPrinter(report: GcodeReport? = nil) throws {
        let mismatch = report.flatMap { $0.problems.first ?? $0.mismatch(with: printer.status.slot(slot)) }
        if let blocker = printer.startBlocker ?? mismatch { throw OperationError(message: blocker) }
    }

    private func reportUpload(_ part: Double) {
        if case .uploading = activity { activity = .uploading(part) }
    }

    private func follow(_ status: PrinterStatus) {
        guard activity == .printing, status.hasSnapshot else { return }
        guard status.hasActiveJob, status.filename == fileName else {
            if wasSeenPrinting { end(status) }
            return
        }
        wasSeenPrinting = true
        let warning = status.feedingWarning(expected: slot)
        if warning != slotWarning { slotWarning = warning }
        guard let layer = status.currentLayer, layer != staleLayer else { return }
        staleLayer = nil
        guard layer > highestLayer else { return }
        highestLayer = layer
        for step in TestPart.Step.allCases where step != .finish && !completedSteps.contains(step) && layer > step.lastLayer(in: layers) {
            complete(step)
        }
    }

    private func end(_ status: PrinterStatus) {
        let isComplete = status.phase == .completed || Double(highestLayer) >= Double(layers.count) * Self.finishedLayerShare
        activity = isComplete ? .finished : .stopped
        guard isComplete else { return }
        completedSteps.formUnion(TestPart.Step.allCases)
        task = Task { [weak self] in
            try? await Task.sleep(for: Self.parkingTime)
            guard !Task.isCancelled else { return }
            self?.takePhoto(of: .finish)
        }
    }

    private func complete(_ step: TestPart.Step) {
        completedSteps.insert(step)
        takePhoto(of: step)
    }

    private func takePhoto(of step: TestPart.Step) {
        guard let profile = camera.watchedCamera else { return }
        let feed = camera.feed(for: profile.id)
        guard feed.phase == .live, let image = feed.image else { return }
        photos[step] = Photo(step: step, cameraName: profile.name, image: image, takenAt: feed.lastFrameAt ?? Date())
    }
}
