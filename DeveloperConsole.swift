import AppKit
import Foundation
import SwiftUI

// MARK: - Elegoo CC2 Error Code Dictionary

enum CC2ErrorCodes {
    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "Success"
        case 109: return "Filament runout"
        case 1000: return "Auth token invalid"
        case 1001: return "Unknown method"
        case 1002: return "Cannot open folder"
        case 1003: return "Invalid parameter"
        case 1004: return "File write failed"
        case 1005: return "Token update failed"
        case 1006: return "Failed to send update to MCU"
        case 1007: return "Cannot delete file"
        case 1008: return "Empty response"
        case 1009: return "Printer busy"
        case 1010: return "Not currently printing"
        case 1011: return "File copy failed"
        case 1012: return "Task not found"
        case 1013: return "Database operation failed"
        case 1014: return "Invalid gcode file"
        case 1015: return "No thumbnail available"
        case 1016: return "Thumbnail parse failed"
        case 1017: return "USB drive not detected"
        case 1018: return "USB drive removed"
        case 1019: return "Timelapse generation failed"
        case 1020: return "Timelapse video does not exist"
        case 1021: return "File not found"
        case 1026: return "No bed mesh data — run auto-leveling first"
        case 9999: return "Unknown error"
        default: return "Error \(code)"
        }
    }
}

// MARK: - Command & Traffic Models

enum CommandOutcome: Equatable {
    case pending
    case succeeded(code: Int, latencyMs: Int)
    case failed(code: Int, message: String, latencyMs: Int)
    case timedOut
}

struct CommandRecord: Identifiable, Equatable {
    let id: Int
    let method: Int
    let label: String
    let requestJSON: String
    let sentAt: Date
    var outcome: CommandOutcome = .pending
    var responseJSON: String?

    var statusBadgeText: String {
        switch outcome {
        case .pending: return "PENDING"
        case .succeeded(_, let ms): return "OK · \(ms)ms"
        case .failed(let code, _, let ms): return "ERR \(code) · \(ms)ms"
        case .timedOut: return "TIMEOUT"
        }
    }

    var statusColor: Color {
        switch outcome {
        case .pending: return .blue
        case .succeeded: return .green
        case .failed: return .red
        case .timedOut: return .orange
        }
    }
}

struct MQTTLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let direction: String // "TX" or "RX"
    let topic: String
    let payload: String
}

enum ConsoleTab: String, CaseIterable, Identifiable {
    case commands = "RPC Commands"
    case traffic = "MQTT TX / RX"
    case rawStatus = "Live Status JSON"
    var id: String { rawValue }
}

// MARK: - Developer Console Sheet

struct DeveloperConsoleSheet: View {
    @ObservedObject var printer: PrinterViewModel
    @Binding var isPresented: Bool

    @State private var tab: ConsoleTab = .commands
    @State private var hideStatusHeartbeats = true
    @State private var expandedCommandID: Int?
    @State private var customMethod: String = "1029"
    @State private var customParams: String = "{\"power\": 0}"
    @State private var customError: String?

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private var filteredTraffic: [MQTTLogEntry] {
        if hideStatusHeartbeats {
            return printer.mqttTraffic.filter { !$0.topic.hasSuffix("/api_status") }
        }
        return printer.mqttTraffic
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.accentColor)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Developer Console · MQTT & RPC Inspector")
                        .font(.system(size: 17, weight: .semibold))
                    HStack(spacing: 10) {
                        statusPill(
                            label: printer.mqttConnected ? "Broker: Connected" : "Broker: Offline",
                            color: printer.mqttConnected ? .green : .red
                        )
                        statusPill(
                            label: registrationLabel,
                            color: registrationColor
                        )
                    }
                }

                Spacer()

                Button("Close") { isPresented = false }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .keyboardShortcut(.cancelAction)
            }

            if let regMsg = printer.registrationMessage, printer.isRegistered == false {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                    Text(regMsg)
                        .font(.caption.weight(.medium))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
            }

            Picker("", selection: $tab) {
                ForEach(ConsoleTab.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            // Body
            switch tab {
            case .commands:
                commandsTab
            case .traffic:
                trafficTab
            case .rawStatus:
                rawStatusTab
            }
        }
        .padding(20)
        .frame(width: 820, height: 580)
    }

    private var registrationLabel: String {
        if !printer.mqttConnected { return "Control: N/A" }
        if let ok = printer.isRegistered {
            return ok ? "Control: Registered" : "Control: Rejected"
        }
        return "Control: Pending..."
    }

    private var registrationColor: Color {
        if !printer.mqttConnected { return .secondary }
        if let ok = printer.isRegistered {
            return ok ? .green : .red
        }
        return .orange
    }

    private func statusPill(label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.14), in: Capsule())
    }

    // MARK: Tab 1: RPC Commands

    private var commandsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(printer.commandHistory.count) tracked commands")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Copy Report") {
                    let report = printer.commandHistory.map { rec in
                        "[\(Self.timeFmt.string(from: rec.sentAt))] #\(rec.id) method=\(rec.method) (\(rec.label)) -> \(rec.statusBadgeText)\n  TX: \(rec.requestJSON)\n  RX: \(rec.responseJSON ?? "<none>")"
                    }.joined(separator: "\n\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                }
                .controlSize(.small)
                Button("Clear") { printer.commandHistory.removeAll() }
                    .controlSize(.small)
            }

            if printer.commandHistory.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text("No commands sent yet.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                    Text("Every toggle or button press will appear here with exact TX/RX JSON and printer confirmation.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(printer.commandHistory) { rec in
                            let expanded = (expandedCommandID == rec.id)
                            VStack(alignment: .leading, spacing: 8) {
                                Button(action: {
                                    expandedCommandID = expanded ? nil : rec.id
                                }) {
                                    HStack(spacing: 10) {
                                        Text(Self.timeFmt.string(from: rec.sentAt))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(.secondary)
                                        Text("#\(rec.id)")
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundColor(.secondary)
                                        Text("m:\(rec.method)")
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                        Text(rec.label)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundColor(.primary)
                                        Spacer()
                                        if case .pending = rec.outcome {
                                            ProgressView().controlSize(.mini)
                                        }
                                        Text(rec.statusBadgeText)
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            .foregroundColor(rec.statusColor)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(rec.statusColor.opacity(0.15), in: Capsule())
                                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)

                                if case .failed(_, let msg, _) = rec.outcome {
                                    Text("Reason: \(msg)")
                                        .font(.caption)
                                        .foregroundColor(.red)
                                }

                                if expanded {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("TX Request:")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        Text(rec.requestJSON)
                                            .font(.system(size: 11, design: .monospaced))
                                            .textSelection(.enabled)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 6))

                                        Text("RX Response:")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        Text(rec.responseJSON ?? "(No response received from printer)")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(rec.responseJSON == nil ? .orange : .primary)
                                            .textSelection(.enabled)
                                            .padding(8)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(rec.statusColor.opacity(0.25), lineWidth: 1)
                            )
                        }
                    }
                }
            }

            Divider().opacity(0.3)

            // Manual Raw RPC Tester
            VStack(alignment: .leading, spacing: 6) {
                Text("RAW RPC TESTER")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)
                HStack(spacing: 8) {
                    TextField("Method", text: $customMethod)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 80)
                    TextField("JSON params e.g. {\"power\": 0}", text: $customParams)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                    Button("Send RPC") {
                        sendCustomRPC()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(!printer.isPrinterConnected)
                }
                if let err = customError {
                    Text(err).font(.caption2).foregroundColor(.red)
                }
            }
        }
    }

    private func sendCustomRPC() {
        customError = nil
        guard let method = Int(customMethod.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            customError = "Method must be an integer (e.g. 1029)."
            return
        }
        let raw = customParams.trimmingCharacters(in: .whitespacesAndNewlines)
        let params: [String: Any]
        if raw.isEmpty {
            params = [:]
        } else {
            guard let data = raw.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                customError = "Params must be a valid JSON object (e.g. {\"power\": 0})."
                return
            }
            params = obj
        }
        printer.sendTrackedCommand(method: method, params: params, label: "Raw RPC \(method)")
    }

    // MARK: Tab 2: Live MQTT Stream

    private var trafficTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Hide periodic api_status", isOn: $hideStatusHeartbeats)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Button("Copy All") {
                    let text = filteredTraffic.map {
                        "[\(Self.timeFmt.string(from: $0.timestamp))] \($0.direction) \($0.topic)\n\($0.payload)"
                    }.joined(separator: "\n\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .controlSize(.small)
                Button("Clear") { printer.mqttTraffic.removeAll() }
                    .controlSize(.small)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(filteredTraffic) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(Self.timeFmt.string(from: entry.timestamp))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                                Text(entry.direction)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(entry.direction == "TX" ? .cyan : .green)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background((entry.direction == "TX" ? Color.cyan : Color.green).opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                                Text(entry.topic)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(.primary)
                                    .textSelection(.enabled)
                            }
                            Text(entry.payload)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    // MARK: Tab 3: Latest Raw Status JSON

    private var rawStatusTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Latest raw api_status payload received from printer")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Request 1002") {
                    printer.sendTrackedCommand(method: 1002, params: [:], label: "Refresh Status (1002)")
                }
                .controlSize(.small)
                .disabled(!printer.isPrinterConnected)
                Button("Copy JSON") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(printer.latestRawStatusJSON, forType: .string)
                }
                .controlSize(.small)
            }

            ScrollView {
                Text(printer.latestRawStatusJSON.isEmpty ? "No api_status received yet." : printer.latestRawStatusJSON)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
