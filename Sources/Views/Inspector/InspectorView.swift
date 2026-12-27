import AppKit
import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case status, print, filament, controls

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: return String(localized: "Status")
        case .print: return String(localized: "Print")
        case .filament: return String(localized: "Filament")
        case .controls: return String(localized: "Controls")
        }
    }
}

struct InspectorView: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var job: PrintJobViewModel
    let test: TestPrintViewModel
    let watch: PrintWatchViewModel
    @Binding var selectedTab: InspectorTab
    @State private var isShowingMCP = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    banners
                    tabContent.skeleton(printer.isAwaitingTelemetry && selectedTab != .print)
                }
                .padding(Spacing.md)
            }
            .scrollIndicators(.never)
        }
        .background(Surface.panel)
        .overlay(alignment: .bottom) { feedback }
        .animation(.smooth(duration: 0.25), value: printer.feedback)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(printer.displayName).font(.title2.weight(.semibold))
                    StatusPill(text: printer.phase.title, tone: printer.phase.tone)
                }
                Spacer()
                IconButton(systemImage: printer.isConnected ? "wifi" : "wifi.slash", label: "Printer connection") { printer.sheet = .connection }
                moreMenu
            }
            SegmentBar(label: "Section", segments: InspectorTab.allCases.map { .init(value: $0, title: $0.title) }, selection: selectedTab) { selectedTab = $0 }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.xs)
    }

    private var moreMenu: some View {
        Menu {
            Button("Phone and AI watch", systemImage: "iphone") { printer.sheet = .remote }
            Button("Console", systemImage: "terminal") { printer.sheet = .console }
            Button("MCP configuration", systemImage: "point.3.connected.trianglepath.dotted") { isShowingMCP = true }
            Button("Open ElegooSlicer", systemImage: "square.stack.3d.up") { printer.openSlicer() }
        } label: {
            Image(systemName: "ellipsis").font(.callout.weight(.medium)).frame(width: 28, height: 28).contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Other")
        .accessibilityLabel("Other")
        .popover(isPresented: $isShowingMCP, arrowEdge: .bottom) { MCPConfigPopover() }
    }

    @ViewBuilder
    private var banners: some View {
        if printer.link == .disconnected {
            Banner(
                tone: .warning,
                systemImage: "wifi.slash",
                title: String(localized: "Printer not connected"),
                message: printer.linkMessage ?? String(localized: "Connect to the printer to watch and print."),
                actionTitle: "Connect"
            ) { printer.sheet = .connection }
        }
        if let rejection = printer.registration.rejectionMessage {
            Banner(tone: .critical, systemImage: "exclamationmark.circle.fill", title: String(localized: "The printer rejects commands"), message: rejection)
        }
        if let reason = printer.status.pauseReason {
            Banner(tone: printer.status.alerts.isEmpty ? .warning : .critical, systemImage: "pause.circle.fill", title: String(localized: "Print paused"), message: reason)
        } else if !printer.status.alerts.isEmpty {
            Banner(tone: .critical, systemImage: "exclamationmark.triangle.fill", title: String(localized: "Printer alert"), message: printer.status.alertText)
        }
        if let warning = job.slotWarning {
            Banner(tone: .warning, systemImage: "exclamationmark.triangle.fill", title: String(localized: "Different slot"), message: warning)
        }
    }

    @ViewBuilder
    private var feedback: some View {
        if let feedback = printer.feedback {
            Button { printer.sheet = .console } label: {
                Label(feedback.text, systemImage: feedback.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(feedback.isError ? Tone.warning.color : .primary)
                    .font(.callout)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, Spacing.sm)
            }
            .buttonStyle(.plain)
            .glassEffect(in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .padding(Spacing.md)
            .help("Show details in the console")
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .status: StatusTab(printer: printer, test: test, watch: watch, selectedTab: $selectedTab)
        case .filament: FilamentTab(printer: printer).requiresConnection(printer.isConnected)
        case .controls: ControlsTab(printer: printer).requiresConnection(printer.isConnected)
        case .print: PrintTab(printer: printer, job: job) { selectedTab = .status }
        }
    }
}
