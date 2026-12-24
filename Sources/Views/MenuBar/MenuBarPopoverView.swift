import AppKit
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var printer: PrinterViewModel
    let openMainWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(printer.displayName).font(.title3.weight(.semibold))
                    StatusPill(text: printer.phase.title, tone: printer.phase.tone)
                }
                Spacer()
                IconButton(systemImage: "macwindow", label: "Open app", action: openMainWindow)
                IconButton(systemImage: "power", label: "Quit 3D Print") { NSApp.terminate(nil) }
            }
            if printer.isConnected {
                content.skeleton(printer.isAwaitingTelemetry)
            } else {
                Text(printer.isSearching ? "Searching for the printer on the network…" : "Open the app to connect.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(Spacing.md)
        .frame(width: 320)
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            if printer.hasActiveJob {
                HStack(spacing: Spacing.sm) {
                    JobThumbnail(image: printer.jobThumbnail, isLoading: false, size: 40)
                    Text(printer.status.filename ?? String(localized: "Current print")).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                }
                JobProgressBlock(status: printer.status, isPaused: printer.phase.isPaused, isCompact: true)
                if let reason = printer.status.pauseReason {
                    Label(reason, systemImage: "pause.circle.fill")
                        .font(.callout)
                        .foregroundStyle(Tone.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PrintControls(printer: printer)
            }
            TemperatureStrip(status: printer.status).card(padding: Spacing.sm)
            LightToggleRow(printer: printer).card(padding: Spacing.sm)
        }
    }
}
