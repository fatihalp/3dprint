import AppKit
import Foundation

@MainActor
final class PrinterViewModel: ObservableObject {
    enum LinkState { case disconnected, connecting, connected }

    enum Sheet: String, Identifiable {
        case connection, console, remote
        var id: String { rawValue }
    }

    struct Feedback: Equatable {
        let text: String
        let isError: Bool
    }

    private static let feedbackDuration: Duration = .seconds(3)
    private static let searchInterval: Duration = .seconds(5)
    private static let slotCheckInterval: TimeInterval = 5
    private static let slicerURL = URL(fileURLWithPath: "/Applications/ElegooSlicer.app")
    private static let fallbackName = "Centauri Carbon 2"

    @Published var settings: PrinterSettings
    @Published var sheet: Sheet?
    @Published private(set) var link = LinkState.disconnected
    @Published private(set) var linkMessage: String?
    @Published private(set) var isSearching = false
    @Published private(set) var registration = SessionRegistration.pending
    @Published private(set) var status = PrinterStatus()
    @Published private(set) var jobThumbnail: NSImage?
    @Published private(set) var feedback: Feedback?
    @Published var sparesIgnoreColor = SpareSpools.ignoresColor {
        didSet { SpareSpools.ignoresColor = sparesIgnoreColor }
    }

    let console = CommandConsole()
    var onConnected: (() -> Void)?

    let client: CC2Client
    private var activeSettings: PrinterSettings?
    private var searchTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var thumbnailRequestedFor: String?
    private var runout = RunoutWatch()
    private var slotsCheckedAt = Date.distantPast
    private var isRestoringLabels = false

    init(client: CC2Client) {
        self.client = client
        settings = PrinterSettingsStore.load()
        client.observe { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(event) } }
        }
    }

    var isConnected: Bool { link == .connected }
    var hasActiveJob: Bool { isConnected && status.hasActiveJob }
    var startBlocker: String? {
        guard isConnected else { return String(localized: "The printer is not connected.") }
        return registration.rejectionMessage ?? status.startBlocker
    }
    var displayName: String { status.printerName ?? Self.fallbackName }

    var phase: PrinterPhase {
        switch link {
        case .disconnected: return .offline
        case .connecting: return .connecting
        case .connected: return status.phase
        }
    }

    var isAwaitingTelemetry: Bool {
        link == .connecting || (link == .connected && !status.hasSnapshot && registration.rejectionMessage == nil)
    }

    func start() {
        if settings.isComplete { connect() }
    }

    func stop() {
        cancelSearch()
        client.disconnect()
    }

    func connect() {
        guard settings.isComplete else {
            linkMessage = String(localized: "Enter the IP address, serial number and access code.")
            return
        }
        settings = settings.trimmed
        open(settings)
    }

    private func open(_ target: PrinterSettings) {
        cancelSearch()
        activeSettings = target
        PrinterSettingsStore.save(target)
        link = .connecting
        linkMessage = String(localized: "Connecting to \(target.ip)…")
        client.connect(target)
    }

    private func recover(_ target: PrinterSettings, reason: String, isRejection: Bool) {
        cancelSearch()
        isSearching = true
        linkMessage = String(localized: "\(reason) Searching for the printer on the network…")
        searchTask = Task { [weak self] in
            while !Task.isCancelled {
                let ip = await PrinterDiscovery.locate(serialNumber: target.serialNumber)
                guard !Task.isCancelled else { return }
                if let ip, ip != target.ip {
                    self?.reopen(target, at: ip)
                    return
                }
                if ip != nil, isRejection {
                    self?.isSearching = false
                    self?.linkMessage = reason
                    return
                }
                try? await Task.sleep(for: Self.searchInterval)
                guard !Task.isCancelled else { return }
                if ip != nil {
                    self?.open(target)
                    return
                }
            }
        }
    }

    private func reopen(_ target: PrinterSettings, at ip: String) {
        if settings.ip == target.ip { settings.ip = ip }
        var updated = target
        updated.ip = ip
        open(updated)
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
    }

    func disconnect() {
        cancelSearch()
        client.disconnect()
        resetSession(message: String(localized: "Disconnected"))
    }

    func reconnect(with settings: PrinterSettings) {
        self.settings = settings
        connect()
    }

    func openSlicer() {
        NSWorkspace.shared.openApplication(at: Self.slicerURL, configuration: NSWorkspace.OpenConfiguration())
    }

    @discardableResult
    func perform(_ command: PrinterCommand) -> Bool {
        guard requireConnection() else { return false }
        let sent = client.send(command) { [weak self] id, response in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.complete(command, id: id, response: response) } }
        }
        console.begin(CommandRecord(id: sent.id, method: command.method, label: command.label, requestJSON: sent.json, sentAt: Date()))
        return true
    }

    func perform(_ commands: [PrinterCommand]) {
        commands.forEach { perform($0) }
    }

    func sendRawCommand(methodText: String, paramsText: String) -> String? {
        guard let method = Int(methodText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return String(localized: "The method must be a number, for example 1029.")
        }
        guard !RPCMethod.canStartLeveling(method) else {
            return String(localized: "This command can start bed leveling, which is off in this app.")
        }
        let raw = paramsText.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: JSONObject = [:]
        if !raw.isEmpty {
            guard let object = JSON.object(from: raw) else {
                return String(localized: #"Parameters must be valid JSON, for example {"power": 0}."#)
            }
            params = object
        }
        perform(PrinterCommand(method: method, label: String(localized: "Raw command \(String(method))"), params: params, followUps: []))
        return nil
    }

    func requireConnection() -> Bool {
        guard isConnected else {
            announce(String(localized: "The printer is not connected."), isError: true)
            sheet = .connection
            return false
        }
        return true
    }

    private func complete(_ command: PrinterCommand, id: Int, response: RPCResponse?) {
        guard let response else {
            console.markTimedOut(id)
            announce(String(localized: "\(command.label): the printer did not answer within \(Int(command.timeout)) seconds"), isError: true)
            return
        }
        console.finish(id, with: response)
        guard response.isSuccess else {
            announce("\(command.label): \(response.message) (\(String(response.errorCode)))", isError: true)
            return
        }
        announce(command.label)
        command.followUps.forEach { client.send($0) }
    }

    private func handle(_ event: CC2Event) {
        switch event {
        case .connected:
            link = .connected
            registration = .pending
            linkMessage = String(localized: "Connected")
            if sheet == .connection { sheet = nil }
            onConnected?()
        case .closed:
            break
        case .registration(let result):
            registration = result
            if let message = result.rejectionMessage {
                announce(message, isError: true)
            }
        case .disconnected(let reason, let isRejection):
            guard link != .disconnected else { return }
            let message = reason ?? String(localized: "Disconnected")
            resetSession(message: message)
            if let activeSettings { recover(activeSettings, reason: message, isRejection: isRejection) }
        case .status(let payload, let rawText):
            console.updateStatusPayload(rawText)
            absorb(payload)
        case .response(let response):
            if let result = response.result { absorb(result, isSnapshot: response.isFullStatus) }
        case .traffic(let entry):
            console.record(entry)
        }
    }

    private func absorb(_ payload: JSONObject, isSnapshot: Bool = false) {
        var updated = status
        updated.apply(payload, isSnapshot: isSnapshot)
        JobMemory.sync(&updated)
        if updated != status { status = updated }
        requestThumbnailIfNeeded(for: updated.filename)
        continueAfterRunout()
        restoreSpoolLabels()
    }

    private func continueAfterRunout() {
        guard registration == .accepted else { return }
        if runout.shouldResume(status) {
            perform(.resume)
        } else if RunoutWatch.isWaiting(status), Date().timeIntervalSince(slotsCheckedAt) >= Self.slotCheckInterval {
            slotsCheckedAt = Date()
            client.send(.refreshCanvas)
        }
    }

    private func restoreSpoolLabels() {
        guard registration == .accepted, !isRestoringLabels, let relabel = SpareSpools.finished(in: status).first else { return }
        guard SpareSpools.isUnchanged(relabel, in: status) else {
            SpareSpools.forget(relabel)
            return
        }
        isRestoringLabels = true
        Task {
            if await client.request(.editFilament(slot: relabel.slot, profile: relabel.original))?.isSuccess == true {
                SpareSpools.forget(relabel)
                _ = await client.request(.refreshCanvas)
            } else {
                try? await Task.sleep(for: Self.searchInterval)
            }
            isRestoringLabels = false
        }
    }

    private func requestThumbnailIfNeeded(for filename: String?) {
        guard let filename else { return }
        guard !filename.isEmpty else {
            thumbnailRequestedFor = nil
            if jobThumbnail != nil { jobThumbnail = nil }
            return
        }
        guard filename != thumbnailRequestedFor else { return }
        thumbnailRequestedFor = filename
        jobThumbnail = nil
        client.send(.fileThumbnail(filename)) { [weak self] _, response in
            guard let data = response?.thumbnail else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.showThumbnail(data, for: filename) } }
        }
    }

    private func showThumbnail(_ data: Data, for filename: String) {
        guard filename == thumbnailRequestedFor else { return }
        jobThumbnail = NSImage(data: data)
    }

    private func resetSession(message: String) {
        link = .disconnected
        linkMessage = message
        registration = .pending
        status = PrinterStatus()
        jobThumbnail = nil
        thumbnailRequestedFor = nil
        console.updateStatusPayload("")
    }

    private func announce(_ text: String, isError: Bool = false) {
        feedback = Feedback(text: text, isError: isError)
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: Self.feedbackDuration)
            guard !Task.isCancelled else { return }
            self?.feedback = nil
        }
    }
}
