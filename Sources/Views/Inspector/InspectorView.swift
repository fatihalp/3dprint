import AppKit
import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case status = "Status"
    case filament = "Filament"
    case controls = "Controls"
    case upload = "Upload"

    var id: String { rawValue }
}

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct InspectorView: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var upload: UploadViewModel
    @State private var selectedTab = InspectorTab.status

    var body: some View {
        ZStack {
            VisualEffectBackground()
            VStack(spacing: 0) {
                header
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        banners
                        tabContent.skeleton(printer.isAwaitingTelemetry)
                    }
                    .padding(Spacing.md)
                }
                .scrollIndicators(.hidden)
                Divider()
                InspectorFooter(printer: printer)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(printer.displayName).font(.title3.weight(.semibold))
                    HStack(spacing: Spacing.xs) {
                        StatusPill(text: printer.phase.label, tone: printer.phase.tone)
                        Text(printer.status.modelName ?? "Elegoo Centauri Carbon 2")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { printer.sheet = .connection } label: {
                    Image(systemName: printer.isConnected ? "wifi" : "wifi.slash")
                        .foregroundStyle(printer.isConnected ? Color.green : Color.secondary)
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Printer LAN connection")
                .accessibilityLabel("Printer LAN connection")
            }
            Picker("Section", selection: $selectedTab) {
                ForEach(InspectorTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.sm)
    }

    @ViewBuilder
    private var banners: some View {
        if printer.link == .disconnected {
            Banner(
                tone: .warning,
                systemImage: "wifi.slash",
                title: "Printer offline",
                message: printer.linkMessage ?? "Connect over LAN to monitor and control the printer.",
                actionTitle: "Connect"
            ) { printer.sheet = .connection }
        }
        if let rejection = printer.registration.rejectionMessage {
            Banner(
                tone: .critical,
                systemImage: "exclamationmark.octagon.fill",
                title: "Control session rejected",
                message: rejection,
                actionTitle: "Console"
            ) { printer.sheet = .console }
        }
        if !printer.status.exceptions.isEmpty {
            Banner(
                tone: .critical,
                systemImage: "exclamationmark.triangle.fill",
                title: "Printer alert",
                message: "Codes: " + printer.status.exceptions.map(String.init).joined(separator: ", ")
            )
        }
        if let feedback = printer.feedback {
            Banner(
                tone: feedback.isError ? .warning : .positive,
                systemImage: feedback.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                title: feedback.text,
                actionTitle: "Details"
            ) { printer.sheet = .console }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .status: StatusTab(printer: printer, selectedTab: $selectedTab)
        case .filament: FilamentTab(printer: printer).requiresConnection(printer.isConnected)
        case .controls: ControlsTab(printer: printer).requiresConnection(printer.isConnected)
        case .upload: UploadTab(printer: printer, upload: upload).requiresConnection(printer.isConnected)
        }
    }
}

private struct InspectorFooter: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var isShowingMCP = false

    var body: some View {
        HStack(spacing: Spacing.sm) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(syncLabel(at: context.date))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            footerButton("Console", help: "Open the RPC and MQTT inspector") { printer.sheet = .console }
            footerButton("MCP", help: "MCP server configuration for AI assistants") { isShowingMCP.toggle() }
                .popover(isPresented: $isShowingMCP, arrowEdge: .top) { MCPConfigPopover() }
            footerButton("ElegooSlicer", help: "Open ElegooSlicer") { printer.openSlicer() }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.xs)
    }

    private func footerButton(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.plain)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .help(help)
    }

    private func syncLabel(at date: Date) -> String {
        guard printer.isConnected else { return "LAN disconnected" }
        guard let lastUpdate = printer.lastStatusAt else { return "LAN connected" }
        let seconds = max(0, Int(date.timeIntervalSince(lastUpdate)))
        return seconds < 60 ? "LAN · \(seconds)s ago" : "LAN · \(seconds / 60)m ago"
    }
}
