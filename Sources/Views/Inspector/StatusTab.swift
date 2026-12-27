import SwiftUI

struct StatusTab: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var test: TestPrintViewModel
    let watch: PrintWatchViewModel
    @Binding var selectedTab: InspectorTab

    private var status: PrinterStatus { printer.status }
    private var isReady: Bool { printer.isConnected && !printer.hasActiveJob }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if test.isShown { TestPrintCard(test: test) }
            if printer.hasActiveJob {
                activeJob
            } else if isReady {
                ready
            }
            PrintWatchCard(watch: watch) { printer.sheet = .remote }
            TemperatureStrip(status: status).card()
            FanCard(printer: printer)
            if !isReady {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SectionHeader("Filament")
                    SlotPicker(status: status, selection: status.activeTrayID) { _ in selectedTab = .filament }
                }
            }
            LightToggleRow(printer: printer).card()
        }
    }

    private var activeJob: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                JobThumbnail(image: printer.jobThumbnail, isLoading: status.filename?.isEmpty == false)
                Text(status.filename ?? String(localized: "Current print"))
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(status.filename ?? "")
            }
            JobProgressBlock(status: status, isPaused: printer.phase.isPaused)
            HStack {
                Metric(label: "Layer", value: Format.layers(current: status.currentLayer, total: status.totalLayer))
                Spacer()
                Metric(label: "Elapsed", value: status.elapsedSeconds.map(Format.duration) ?? Format.unavailable, alignment: .trailing)
            }
            PrintControls(printer: printer)
            Divider()
            SpeedPicker(printer: printer)
        }
        .card()
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(printer.phase == .idle ? String(localized: "Ready to print") : printer.phase.title).font(.title3.weight(.semibold))
                Text("No print in progress").font(.callout).foregroundStyle(.secondary)
            }
            Button { selectedTab = .print } label: { Text("Print a file").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Divider()
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Filament for the test print").font(.callout.weight(.medium))
                SlotPicker(status: status, selection: test.selectedSlot, requiresFilament: true) { test.choose(slot: $0) }
                    .disabled(test.isBusy)
                Button { test.start() } label: { Label("Test print", systemImage: "checkmark.seal").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(test.isBusy || printer.startBlocker != nil || test.selectedSlot == nil)
                Text(printer.startBlocker ?? String(localized: "Prints a small part with one click, about 15 min in PLA. The bed must be empty and clean."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}
