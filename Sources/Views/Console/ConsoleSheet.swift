import SwiftUI

private enum ConsoleTab: String, CaseIterable, Identifiable {
    case commands = "RPC commands"
    case traffic = "MQTT TX / RX"
    case status = "Live status JSON"

    var id: String { rawValue }
}

extension CommandRecord {
    var tone: Tone {
        switch outcome {
        case .pending: return .info
        case .succeeded: return .positive
        case .failed: return .critical
        case .timedOut: return .warning
        }
    }
}

struct ConsoleSheet: View {
    @ObservedObject var printer: PrinterViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab = ConsoleTab.commands

    private var registrationPill: (text: String, tone: Tone) {
        guard printer.isConnected else { return ("Control: unavailable", .neutral) }
        switch printer.registration {
        case .pending: return ("Control: pending…", .warning)
        case .accepted: return ("Control: registered", .positive)
        case .rejected: return ("Control: rejected", .critical)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SheetHeader(systemImage: "terminal.fill", title: "Developer console", subtitle: "MQTT and RPC inspector") {
                HStack(spacing: Spacing.xs) {
                    StatusPill(text: printer.isConnected ? "Broker: connected" : "Broker: offline", tone: printer.isConnected ? .positive : .critical)
                    StatusPill(text: registrationPill.text, tone: registrationPill.tone)
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }

            if let rejection = printer.registration.rejectionMessage {
                Banner(tone: .critical, systemImage: "exclamationmark.triangle.fill", title: "Control session rejected", message: rejection)
            }

            Picker("Console section", selection: $tab) {
                ForEach(ConsoleTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch tab {
            case .commands: CommandsPane(printer: printer, console: printer.console)
            case .traffic: TrafficPane(console: printer.console)
            case .status: StatusPayloadPane(printer: printer, console: printer.console)
            }
        }
        .padding(Spacing.lg)
        .frame(width: 840, height: 600)
    }
}

private struct CommandsPane: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var console: CommandConsole
    @State private var expandedID: Int?
    @State private var customMethod = "1029"
    @State private var customParams = #"{"power": 0}"#
    @State private var customError: String?

    private var newestFirst: [CommandRecord] { console.records.reversed() }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("\(console.records.count) tracked commands").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Copy report") { Pasteboard.copy(report) }.controlSize(.small)
                Button("Clear") { console.clearRecords() }.controlSize(.small)
            }

            if console.records.isEmpty {
                ContentUnavailableView(
                    "No commands sent yet",
                    systemImage: "terminal",
                    description: Text("Every control action appears here with its exact TX/RX JSON and the printer's confirmation.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: Spacing.xs) {
                        ForEach(newestFirst) { record in
                            CommandRow(record: record, isExpanded: expandedID == record.id) {
                                expandedID = expandedID == record.id ? nil : record.id
                            }
                        }
                    }
                }
            }

            Divider()
            rawTester
        }
    }

    private var rawTester: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SectionHeader("Raw RPC tester")
            HStack(spacing: Spacing.xs) {
                TextField("Method", text: $customMethod).frame(width: 90)
                TextField(#"JSON params, e.g. {"power": 0}"#, text: $customParams)
                Button("Send RPC", action: sendCustomCommand)
                    .buttonStyle(.borderedProminent)
                    .disabled(!printer.isConnected)
            }
            .textFieldStyle(.roundedBorder)
            .font(.system(.callout, design: .monospaced))
            if let customError {
                Text(customError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var report: String {
        console.records.reversed().map { record in
            "[\(Format.clockWithMilliseconds(record.sentAt))] #\(record.id) method=\(record.method) (\(record.label)) -> \(record.badgeText)\n  TX: \(record.requestJSON)\n  RX: \(record.responseJSON ?? "<none>")"
        }
        .joined(separator: "\n\n")
    }

    private func sendCustomCommand() {
        customError = nil
        guard let method = Int(customMethod.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            customError = "Method must be an integer (e.g. 1029)."
            return
        }
        let raw = customParams.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: JSONObject = [:]
        if !raw.isEmpty {
            guard let object = JSON.object(from: raw) else {
                customError = #"Params must be a valid JSON object (e.g. {"power": 0})."#
                return
            }
            params = object
        }
        printer.perform(PrinterCommand(method: method, label: "Raw RPC \(method)", params: params, followUps: []))
    }
}

private struct CommandRow: View {
    let record: CommandRecord
    let isExpanded: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button(action: toggle) {
                HStack(spacing: Spacing.sm) {
                    Text(Format.clockWithMilliseconds(record.sentAt)).foregroundStyle(.secondary)
                    Text("#\(record.id)").fontWeight(.semibold).foregroundStyle(.secondary)
                    Text("m:\(record.method)")
                        .fontWeight(.semibold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    Text(record.label).font(.callout.weight(.medium))
                    Spacer()
                    if record.outcome == .pending { ProgressView().controlSize(.mini) }
                    StatusPill(text: record.badgeText, tone: record.tone, systemImage: nil)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                .font(.system(.caption, design: .monospaced))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Collapse details" : "Expand details")

            if case .failed(_, let message, _) = record.outcome {
                Text("Reason: \(message)").font(.caption).foregroundStyle(.red)
            }
            if isExpanded {
                payload("TX request", record.requestJSON)
                payload("RX response", record.responseJSON ?? "No response received from the printer.", isMissing: record.responseJSON == nil)
            }
        }
        .card(record.tone == .neutral ? .neutral : record.tone, padding: Spacing.sm)
    }

    private func payload(_ title: String, _ text: String, isMissing: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(isMissing ? Color.orange : Color.primary)
                .textSelection(.enabled)
                .padding(Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

private struct TrafficPane: View {
    @ObservedObject var console: CommandConsole
    @State private var hidesStatusUpdates = true

    private var entries: [TrafficEntry] {
        let visible = hidesStatusUpdates ? console.traffic.filter { !$0.topic.hasSuffix("/api_status") } : console.traffic
        return visible.reversed()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Toggle("Hide periodic api_status", isOn: $hidesStatusUpdates).toggleStyle(.checkbox).font(.caption)
                Spacer()
                Button("Copy all") {
                    Pasteboard.copy(entries.map { "[\(Format.clockWithMilliseconds($0.timestamp))] \($0.direction.rawValue) \($0.topic)\n\($0.payload)" }.joined(separator: "\n\n"))
                }
                .controlSize(.small)
                Button("Clear") { console.clearTraffic() }.controlSize(.small)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            HStack(spacing: Spacing.xs) {
                                Text(Format.clockWithMilliseconds(entry.timestamp)).foregroundStyle(.secondary)
                                StatusPill(text: entry.direction.rawValue, tone: entry.direction == .transmit ? .info : .positive)
                                Text(entry.topic).fontWeight(.medium).textSelection(.enabled)
                            }
                            .font(.system(.caption, design: .monospaced))
                            Text(entry.payload)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(Spacing.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }
}

private struct StatusPayloadPane: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var console: CommandConsole

    private var prettyPayload: String {
        JSON.object(from: console.latestStatusPayload).map { JSON.string($0, pretty: true) } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text("Latest api_status payload received from the printer").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Request status") { printer.perform(.refreshStatus) }
                    .controlSize(.small)
                    .disabled(!printer.isConnected)
                CopyButton(title: "Copy JSON", text: prettyPayload).controlSize(.small).disabled(prettyPayload.isEmpty)
            }
            ScrollView {
                Text(prettyPayload.isEmpty ? "No api_status received yet." : prettyPayload)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.sm)
            }
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: Radius.sm))
        }
    }
}
