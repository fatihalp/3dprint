import AppKit
import Combine
import SwiftUI

// MARK: - Native macOS Menu Bar Controller

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let printer: PrinterViewModel
    private let onOpenMainWindow: () -> Void
    private var cancellables = Set<AnyCancellable>()

    init(printer: PrinterViewModel, onOpenMainWindow: @escaping () -> Void) {
        self.printer = printer
        self.onOpenMainWindow = onOpenMainWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 340, height: 390)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(
                printer: printer,
                onOpenWindow: { [weak self] in
                    self?.popover.performClose(nil)
                    self?.onOpenMainWindow()
                }
            )
        )

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageLeading
        }

        updateStatusButton()

        // Observe live printer status changes to keep the Menu Bar title updated in real time
        printer.$status
            .combineLatest(printer.$mqttConnected)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.updateStatusButton()
            }
            .store(in: &cancellables)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }

        let symbolName: String
        let titleText: String

        if !printer.isPrinterConnected {
            symbolName = "cube.transparent"
            titleText = ""
            button.toolTip = "3D Print · Offline"
        } else if printer.hasActiveJob {
            let stateLower = (printer.status.state ?? "").lowercased()
            if stateLower == "paused" {
                symbolName = "pause.circle.fill"
                let pct = printer.status.progress.map { "\($0)%" } ?? ""
                titleText = pct.isEmpty ? " Paused" : " Paused \(pct)"
            } else {
                symbolName = "cube.fill"
                var parts: [String] = []
                if let pct = printer.status.progress {
                    parts.append("\(pct)%")
                }
                if let rem = printer.status.remainingTimeSec, rem > 0 {
                    parts.append(formatDuration(rem))
                }
                titleText = parts.isEmpty ? " \(printer.status.displayState)" : " " + parts.joined(separator: " · ")
            }
            button.toolTip = "\(printer.status.printerName ?? "Centauri Carbon 2") · \(printer.status.displayState)"
        } else {
            symbolName = "cube"
            titleText = printer.status.hasLiveTelemetry ? " \(printer.status.displayState)" : ""
            button.toolTip = "\(printer.status.printerName ?? "Centauri Carbon 2") · \(printer.status.displayState)"
        }

        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "3D Print") {
            img.isTemplate = true
            button.image = img
        }
        button.title = titleText
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    }
}

// MARK: - Menu Bar Popover UI

struct MenuBarPopoverView: View {
    @ObservedObject var printer: PrinterViewModel
    let onOpenWindow: () -> Void
    @State private var confirmStop = false

    private var stateColor: Color {
        if !printer.isPrinterConnected { return .red }
        switch printer.status.displayState.lowercased() {
        case "printing": return .green
        case "paused", "pausing": return .orange
        case "error", "emergency stop": return .red
        default: return .secondary
        }
    }

    private var etaText: String {
        guard printer.status.hasLiveTelemetry, let rem = printer.status.remainingTimeSec, rem > 0 else { return "N/A" }
        let eta = printer.now.addingTimeInterval(TimeInterval(rem))
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: eta)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(spacing: 10) {
                if let thumb = printer.activeJobThumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15), lineWidth: 1))
                } else {
                    Image(systemName: printer.isPrinterConnected ? "cube.fill" : "cube.transparent")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(printer.isPrinterConnected ? .accentColor : .secondary)
                        .frame(width: 40, height: 40)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(printer.status.printerName ?? "Centauri Carbon 2")
                        .font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 6) {
                        Circle().fill(stateColor).frame(width: 7, height: 7)
                        Text(printer.status.displayState)
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Button("Open App") { onOpenWindow() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Divider().opacity(0.3)

            if !printer.isPrinterConnected {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .foregroundColor(.orange)
                    Text("Printer is offline. Open the app to connect over LAN.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            } else {
                if printer.hasActiveJob {
                    // Active Job Layout
                    VStack(alignment: .leading, spacing: 8) {
                        Text((printer.status.filename?.isEmpty == false) ? printer.status.filename! : "Active print")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(alignment: .firstTextBaseline) {
                            Text(printer.status.progress.map { "\($0)%" } ?? "N/A")
                                .font(.system(size: 32, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text((printer.status.remainingTimeSec ?? 0) > 0 ? "~\(formatDuration(printer.status.remainingTimeSec!)) left" : "N/A")
                                    .font(.caption.weight(.medium))
                                    .monospacedDigit()
                                Text("ETA \(etaText)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .monospacedDigit()
                            }
                        }

                        GeometryReader { geo in
                            let pct = min(1.0, max(0.0, Double(printer.status.progress ?? 0) / 100.0))
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.12))
                                if pct > 0 {
                                    Capsule()
                                        .fill(printer.status.displayState.lowercased() == "paused" ? Color.orange : Color.accentColor)
                                        .frame(width: max(4, geo.size.width * pct))
                                }
                            }
                        }
                        .frame(height: 5)

                        HStack {
                            let layerStr: String = {
                                guard let cur = printer.status.currentLayer else { return "N/A" }
                                if let tot = printer.status.totalLayer, tot > 0 { return "\(cur) / \(tot)" }
                                return "\(cur)"
                            }()
                            Text("Layer \(layerStr)")
                            Spacer()
                            Text("Speed \(printer.status.speedModeLabel)")
                        }
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                    }

                    // Quick Print Controls (only shown when a job is active)
                    HStack(spacing: 8) {
                        if printer.status.displayState.lowercased() == "paused" {
                            Button(action: { printer.resumePrint() }) {
                                Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                            .controlSize(.regular)
                        } else {
                            Button(action: { printer.pausePrint() }) {
                                Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.regular)
                        }

                        Button(role: .destructive, action: { confirmStop = true }) {
                            Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.regular)
                        .alert("Stop current print?", isPresented: $confirmStop) {
                            Button("Cancel", role: .cancel) {}
                            Button("Stop Print", role: .destructive) { printer.stopPrint() }
                        } message: {
                            Text("This will cancel the active print job.")
                        }
                    }
                } else {
                    // Idle / Ready Layout (no progress bar, no Pause/Stop)
                    HStack(spacing: 10) {
                        Image(systemName: printer.status.displayState == "Idle" ? "checkmark.circle.fill" : "gearshape.2.fill")
                            .font(.system(size: 18))
                            .foregroundColor(printer.status.displayState == "Idle" ? .green : .accentColor)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(printer.status.displayState == "Idle" ? "Ready to Print" : printer.status.displayState)
                                .font(.callout.weight(.semibold))
                            Text("No active print job")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                }

                // Live Temperatures
                HStack {
                    compactTemp("Nozzle", cur: printer.status.nozzleTemp, target: printer.status.nozzleTarget)
                    Spacer()
                    compactTemp("Bed", cur: printer.status.bedTemp, target: printer.status.bedTarget)
                    Spacer()
                    compactTemp("Chamber", cur: printer.status.chamberTemp, target: nil)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

                // Light Toggle
                HStack {
                    Text("Overhead Light")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    if let ledOn = printer.status.ledOn {
                        Toggle("", isOn: Binding(
                            get: { ledOn },
                            set: { printer.toggleLight($0) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                    } else {
                        Text("N/A").font(.caption2).foregroundColor(.secondary)
                    }
                }
            }

            Divider().opacity(0.3)

            HStack {
                Button("Console") {
                    onOpenWindow()
                    printer.showDeveloperConsole = true
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundColor(.secondary)

                Spacer()

                Button("Quit 3D Print") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundColor(.secondary)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func compactTemp(_ label: String, cur: Double?, target: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundColor(.secondary)
            if let cur {
                if let target {
                    Text("\(Int(round(cur)))° / \(Int(round(target)))°")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                } else {
                    Text("\(Int(round(cur)))°C")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
            } else {
                Text("N/A")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
            }
        }
    }
}
