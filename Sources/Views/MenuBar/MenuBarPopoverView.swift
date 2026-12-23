import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var printer: PrinterViewModel
    let openMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            header
            Divider()
            if printer.isConnected {
                content.skeleton(printer.isAwaitingTelemetry)
            } else {
                Banner(
                    tone: .warning,
                    systemImage: "wifi.slash",
                    title: "Printer offline",
                    message: printer.isSearching ? "Searching the network for the printer…" : "Open the app to connect over LAN."
                )
            }
            Divider()
            HStack {
                Button("Console") {
                    openMainWindow()
                    printer.sheet = .console
                }
                Spacer()
                Button("Quit 3D Print") { NSApp.terminate(nil) }
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(Spacing.md)
        .frame(width: 340)
    }

    private var header: some View {
        HStack(spacing: Spacing.sm) {
            JobThumbnail(image: printer.jobThumbnail, isLoading: false, size: 44)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(printer.displayName).font(.headline)
                StatusPill(text: printer.phase.label, tone: printer.phase.tone)
            }
            Spacer()
            Button("Open app", action: openMainWindow).buttonStyle(.bordered).controlSize(.small)
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if printer.hasActiveJob {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text(printer.status.filename ?? "Active print")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    JobProgressBlock(
                        status: printer.status,
                        isPaused: printer.phase.isPaused,
                        percentFont: .system(size: 32, weight: .semibold, design: .rounded)
                    )
                    HStack {
                        Text("Layer \(Format.layers(current: printer.status.currentLayer, total: printer.status.totalLayer))")
                        Spacer()
                        Text("Speed \(printer.status.speedLabel ?? Format.unavailable)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                PrintControls(printer: printer, controlSize: .regular)
            } else {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: printer.phase == .idle ? "checkmark.circle.fill" : "gearshape.2.fill")
                        .font(.title2)
                        .foregroundStyle(printer.phase == .idle ? Color.green : Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(printer.phase == .idle ? "Ready to print" : printer.phase.label).font(.callout.weight(.semibold))
                        Text("No active print job").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .card(padding: Spacing.sm)
            }

            TemperatureStrip(status: printer.status).card(padding: Spacing.sm)
            LightToggleRow(printer: printer)
        }
    }
}
