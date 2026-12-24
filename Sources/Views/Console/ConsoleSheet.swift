import SwiftUI

private enum ConsoleTab: CaseIterable, Identifiable {
    case commands, traffic, status

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .commands: return "Commands"
        case .traffic: return "Traffic"
        case .status: return "Last status"
        }
    }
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

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SheetHeader(title: String(localized: "Console")) {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }

            if let rejection = printer.registration.rejectionMessage {
                Banner(tone: .critical, systemImage: "exclamationmark.triangle.fill", title: String(localized: "The printer rejects commands"), message: rejection)
            }

            Picker("Section", selection: $tab) {
                ForEach(ConsoleTab.allCases) { Text($0.title).tag($0) }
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
                Text("\(console.records.count) commands").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Copy") { Pasteboard.copy(report) }.controlSize(.small)
                Button("Clear") { console.clearRecords() }.controlSize(.small)
            }

            if console.records.isEmpty {
                ContentUnavailableView(
                    "No commands yet",
                    systemImage: "terminal",
                    description: Text("Every command appears here with the printer's answer.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            Text("Raw command").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: Spacing.xs) {
                TextField("Method", text: $customMethod).frame(width: 90)
                TextField(String(#"{"power": 0}"#), text: $customParams)
                Button("Send", action: sendCustomCommand)
                    .buttonStyle(.borderedProminent)
                    .disabled(!printer.isConnected)
            }
            .textFieldStyle(.roundedBorder)
            .font(.system(.callout, design: .monospaced))
            if let customError {
                Text(customError).font(.caption).foregroundStyle(Tone.critical.color)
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
            customError = String(localized: "The method must be a number, for example 1029.")
            return
        }
        guard !RPCMethod.canStartLeveling(method) else {
            customError = String(localized: "This command can start bed leveling, which is off in this app.")
            return
        }
        let raw = customParams.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: JSONObject = [:]
        if !raw.isEmpty {
            guard let object = JSON.object(from: raw) else {
                customError = String(localized: #"Parameters must be valid JSON, for example {"power": 0}."#)
                return
            }
            params = object
        }
        printer.perform(PrinterCommand(method: method, label: String(localized: "Raw command \(String(method))"), params: params, followUps: []))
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
                    Text(verbatim: "\(record.method)").foregroundStyle(.secondary)
                    Text(record.label).font(.callout.weight(.medium))
                    Spacer()
                    if record.outcome == .pending { ProgressView().controlSize(.mini) }
                    StatusPill(text: record.badgeText, tone: record.tone)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
                .font(.system(.caption, design: .monospaced))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded ? "Hide details" : "Show details")

            if case .failed(_, let message, _) = record.outcome {
                Text("Reason: \(message)").font(.caption).foregroundStyle(Tone.critical.color)
            }
            if isExpanded {
                payload("Sent", record.requestJSON)
                payload("Response", record.responseJSON ?? String(localized: "The printer did not answer."), isMissing: record.responseJSON == nil)
            }
        }
        .card(padding: Spacing.sm)
    }

    private func payload(_ title: LocalizedStringKey, _ text: String, isMissing: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            CodeBlock(text: text, tint: isMissing ? Tone.warning.color : .primary.opacity(0.85))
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
                Toggle("Hide status broadcasts", isOn: $hidesStatusUpdates).toggleStyle(.checkbox).font(.caption)
                Spacer()
                Button("Copy") {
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
                        .card(padding: Spacing.sm)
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
                Text("Last status broadcast of the printer").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { printer.perform(.refreshStatus) }
                    .controlSize(.small)
                    .disabled(!printer.isConnected)
                CopyButton(title: "Copy", text: prettyPayload).controlSize(.small).disabled(prettyPayload.isEmpty)
            }
            ScrollView {
                CodeBlock(text: prettyPayload.isEmpty ? String(localized: "No status yet.") : prettyPayload)
            }
        }
    }
}
