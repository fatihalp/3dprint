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
                Button("Copy") { Pasteboard.copy(console.commandsReport) }.controlSize(.small)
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
                Button("Send") { customError = printer.sendRawCommand(methodText: customMethod, paramsText: customParams) }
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

    private var entries: [TrafficEntry] { console.trafficEntries(hidingStatus: hidesStatusUpdates) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Toggle("Hide status broadcasts", isOn: $hidesStatusUpdates).toggleStyle(.checkbox).font(.caption)
                Spacer()
                Button("Copy") { Pasteboard.copy(console.trafficReport(hidingStatus: hidesStatusUpdates)) }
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

    private var prettyPayload: String { console.formattedStatusPayload }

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
