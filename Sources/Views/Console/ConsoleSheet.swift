import SwiftUI

private enum ConsoleTab: String, CaseIterable, Identifiable {
    case commands = "Komutlar"
    case traffic = "Trafik"
    case status = "Son durum"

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

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SheetHeader(title: "Konsol") {
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
            }

            if let rejection = printer.registration.rejectionMessage {
                Banner(tone: .critical, systemImage: "exclamationmark.triangle.fill", title: "Yazıcı komut kabul etmiyor", message: rejection)
            }

            Picker("Bölüm", selection: $tab) {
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
                Text("\(console.records.count) komut").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Kopyala") { Pasteboard.copy(report) }.controlSize(.small)
                Button("Temizle") { console.clearRecords() }.controlSize(.small)
            }

            if console.records.isEmpty {
                ContentUnavailableView(
                    "Henüz komut yok",
                    systemImage: "terminal",
                    description: Text("Gönderilen her komut yazıcının yanıtıyla burada görünür.")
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
            Text("Ham komut").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: Spacing.xs) {
                TextField("Yöntem", text: $customMethod).frame(width: 90)
                TextField(#"{"power": 0}"#, text: $customParams)
                Button("Gönder", action: sendCustomCommand)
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
            customError = "Yöntem bir sayı olmalı, örneğin 1029."
            return
        }
        guard method != RPCMethod.autoLevel.rawValue else {
            customError = "Tabla ölçümü bu uygulamada kapalıdır."
            return
        }
        let raw = customParams.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: JSONObject = [:]
        if !raw.isEmpty {
            guard let object = JSON.object(from: raw) else {
                customError = #"Değerler geçerli JSON olmalı, örneğin {"power": 0}."#
                return
            }
            params = object
        }
        printer.perform(PrinterCommand(method: method, label: "Ham komut \(method)", params: params, followUps: []))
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
            .accessibilityHint(isExpanded ? "Ayrıntıyı kapat" : "Ayrıntıyı aç")

            if case .failed(_, let message, _) = record.outcome {
                Text("Neden: \(message)").font(.caption).foregroundStyle(Tone.critical.color)
            }
            if isExpanded {
                payload("Gönderilen", record.requestJSON)
                payload("Yanıt", record.responseJSON ?? "Yazıcı yanıt vermedi.", isMissing: record.responseJSON == nil)
            }
        }
        .card(padding: Spacing.sm)
    }

    private func payload(_ title: String, _ text: String, isMissing: Bool = false) -> some View {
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
                Toggle("Durum yayınlarını gizle", isOn: $hidesStatusUpdates).toggleStyle(.checkbox).font(.caption)
                Spacer()
                Button("Kopyala") {
                    Pasteboard.copy(entries.map { "[\(Format.clockWithMilliseconds($0.timestamp))] \($0.direction.rawValue) \($0.topic)\n\($0.payload)" }.joined(separator: "\n\n"))
                }
                .controlSize(.small)
                Button("Temizle") { console.clearTraffic() }.controlSize(.small)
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
                Text("Yazıcının son durum yayını").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Yenile") { printer.perform(.refreshStatus) }
                    .controlSize(.small)
                    .disabled(!printer.isConnected)
                CopyButton(title: "Kopyala", text: prettyPayload).controlSize(.small).disabled(prettyPayload.isEmpty)
            }
            ScrollView {
                CodeBlock(text: prettyPayload.isEmpty ? "Henüz durum gelmedi." : prettyPayload)
            }
        }
    }
}
