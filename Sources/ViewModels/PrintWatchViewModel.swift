import Foundation

/// Lets Gemini look at the camera during a print, as often as `WatchSchedule` asks.
@MainActor
final class PrintWatchViewModel: ObservableObject {
    enum Activity: String { case off, idle, waiting, watching, checking, held }

    private static let enabledKey = "watch.enabled"
    private static let modelKey = "watch.model"
    private static let tick: Duration = .seconds(5)
    private static let pictureAge: TimeInterval = 5
    private static let pictureSide = 1280
    private static let historyLimit = 8
    /// Printers that do not report layers are looked at after this time.
    private static let blindStart = 180

    @Published private(set) var activity = Activity.off
    @Published private(set) var checks: [PrintCheck] = []
    @Published private(set) var nextCheckAt: Date?
    @Published private(set) var isProblemConfirmed = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasKey: Bool
    @Published private(set) var isEnabled: Bool
    @Published var model: String { didSet { UserDefaults.standard.set(model, forKey: Self.modelKey) } }

    private let printer: PrinterViewModel
    private let camera: CameraViewModel
    private let sleepBlocker = SleepBlocker()
    private var apiKey: String?
    private var schedule: WatchSchedule?
    private var jobKey: String?
    private var waitedForFirstLayer = false
    private var printStartedAt = 0
    private var isHeld = false
    private var ticker: Task<Void, Never>?
    private var check: Task<Void, Never>?

    init(printer: PrinterViewModel, camera: CameraViewModel) {
        self.printer = printer
        self.camera = camera
        apiKey = SecretStore.read(.geminiKey).map { String(decoding: $0, as: UTF8.self) }
        hasKey = apiKey != nil
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        model = UserDefaults.standard.string(forKey: Self.modelKey) ?? GeminiInspector.defaultModel
    }

    var latest: PrintCheck? { checks.first }
    var canCheckNow: Bool { activity == .watching }

    func start() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.update()
                try? await Task.sleep(for: Self.tick)
            }
        }
    }

    func stop() {
        ticker?.cancel()
        check?.cancel()
        sleepBlocker.set(false, reason: "")
    }

    func setEnabled(_ isEnabled: Bool) {
        self.isEnabled = isEnabled
        UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
        restart()
    }

    func saveKey(_ key: String?) {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let value = trimmed.isEmpty ? nil : trimmed
        do {
            try SecretStore.save(value.map { Data($0.utf8) }, as: .geminiKey)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        apiKey = value
        hasKey = value != nil
        restart()
    }

    func checkNow() {
        guard canCheckNow else { return }
        look()
    }

    private func restart() {
        check?.cancel()
        check = nil
        schedule = nil
        nextCheckAt = nil
        errorMessage = nil
        update()
    }

    private func update() {
        let status = printer.status
        let isOn = isEnabled && hasKey
        sleepBlocker.set(isOn && printer.hasActiveJob, reason: "Watching a print")
        guard isOn else { return show(.off) }

        switch printer.phase {
        case .offline, .connecting, .unknown:
            return show(schedule == nil ? .idle : .held)
        case .pausing, .paused:
            isHeld = true
            return show(.held)
        case .printing:
            break
        case .busy where status.hasActiveJob:
            // Levelling before the first layer, or a filament change in the middle of the job.
            guard check == nil else { return }
            return show(schedule == nil ? .waiting : .watching)
        case .idle, .completed, .busy:
            endJob()
            return show(.idle)
        }

        follow(status)
        guard hasStartedPrinting(status) else { return show(.waiting) }
        let now = Date()
        if schedule == nil {
            schedule = WatchSchedule(startingAt: now, printedSeconds: printedSeconds)
        } else if isHeld {
            schedule?.resume(at: now)
        }
        isHeld = false
        guard check == nil else { return }
        nextCheckAt = schedule?.nextCheckAt
        show(.watching)
        if let nextCheckAt, nextCheckAt <= now { look() }
    }

    private var printedSeconds: Int { max(0, (printer.status.elapsedSeconds ?? 0) - printStartedAt) }

    private func follow(_ status: PrinterStatus) {
        let key = status.jobID.isEmpty ? status.filename ?? "" : status.jobID
        guard key != jobKey else { return }
        endJob()
        jobKey = key
        checks = []
        isProblemConfirmed = false
        errorMessage = nil
    }

    private func endJob() {
        check?.cancel()
        check = nil
        schedule = nil
        nextCheckAt = nil
        jobKey = nil
        waitedForFirstLayer = false
        printStartedAt = 0
        isHeld = false
    }

    /// Heating and homing show nothing worth checking, and their time does not count as printing.
    private func hasStartedPrinting(_ status: PrinterStatus) -> Bool {
        if schedule != nil { return true }
        let elapsed = status.elapsedSeconds ?? 0
        if let layer = status.currentLayer {
            guard layer < 1 else {
                if waitedForFirstLayer { printStartedAt = elapsed }
                return true
            }
            waitedForFirstLayer = true
            return false
        }
        return elapsed >= Self.blindStart
    }

    private func look() {
        guard check == nil, let apiKey else { return }
        show(.checking)
        let status = printer.status
        let moment = GeminiInspector.Moment(printedSeconds: printedSeconds, layer: status.currentLayer, totalLayers: status.totalLayer, progress: status.progress)
        let inspector = GeminiInspector(apiKey: apiKey, model: model.trimmingCharacters(in: .whitespaces))
        check = Task { [weak self, camera] in
            let result: Result<(verdict: WatchVerdict, note: String), Error>
            do {
                let picture = try await camera.sharedPicture(maxAge: Self.pictureAge)
                guard let jpeg = await PictureScaler.jpeg(picture, longestSide: Self.pictureSide, quality: 0.8) else { throw CameraError.invalidFrame }
                result = .success(try await inspector.inspect(jpeg, at: moment))
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled else { return }
            self?.finish(result, at: moment)
        }
    }

    private func finish(_ result: Result<(verdict: WatchVerdict, note: String), Error>, at moment: GeminiInspector.Moment) {
        check = nil
        let now = Date()
        let outcome: WatchSchedule.Outcome
        switch result {
        case .success(let answer):
            errorMessage = nil
            checks = Array(([PrintCheck(verdict: answer.verdict, note: answer.note, date: now)] + checks).prefix(Self.historyLimit))
            switch answer.verdict {
            case .ok: outcome = .ok
            case .problem: outcome = .problem
            case .unclear: outcome = .unanswered
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
            outcome = .unanswered
        }
        schedule?.record(outcome, at: now, printedSeconds: moment.printedSeconds, layer: moment.layer)
        isProblemConfirmed = schedule?.isProblemConfirmed ?? false
        nextCheckAt = schedule?.nextCheckAt
        show(.watching)
    }

    private func show(_ activity: Activity) {
        if self.activity != activity { self.activity = activity }
    }

    var report: JSONObject {
        var report: JSONObject = [
            "state": activity.rawValue,
            "confirmed": isProblemConfirmed,
            "checks": checks.map { ["at": Int($0.date.timeIntervalSince1970), "verdict": $0.verdict.rawValue, "note": $0.note] as JSONObject }
        ]
        if let nextCheckAt, activity == .watching { report["next"] = Int(nextCheckAt.timeIntervalSince1970) }
        if let errorMessage { report["error"] = errorMessage }
        return report
    }
}
