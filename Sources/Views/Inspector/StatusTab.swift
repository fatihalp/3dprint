import SwiftUI

struct StatusTab: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var test: TestPrintViewModel
    let slot: Int
    @Binding var selectedTab: InspectorTab

    private var status: PrinterStatus { printer.status }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if test.isShown { TestPrintCard(test: test) }
            if printer.hasActiveJob {
                activeJob
            } else if printer.isConnected {
                ready
            }
            TemperatureStrip(status: status).card()
            FanCard(printer: printer)
            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Filament")
                SlotPicker(status: status, selection: status.activeTrayID) { _ in selectedTab = .filament }
            }
            LightToggleRow(printer: printer).card()
        }
    }

    private var activeJob: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                JobThumbnail(image: printer.jobThumbnail, isLoading: status.filename?.isEmpty == false)
                Text(status.filename ?? "Süren baskı")
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(status.filename ?? "")
            }
            JobProgressBlock(status: status, isPaused: printer.phase.isPaused)
            HStack {
                Metric(label: "Katman", value: Format.layers(current: status.currentLayer, total: status.totalLayer))
                Spacer()
                Metric(label: "Geçen süre", value: status.elapsedSeconds.map(Format.turkishDuration) ?? Format.unavailable, alignment: .trailing)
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
                Text(printer.phase == .idle ? "Yazdırmaya hazır" : printer.phase.turkishLabel).font(.title3.weight(.semibold))
                Text("Süren baskı yok").font(.callout).foregroundStyle(.secondary)
            }
            Button { selectedTab = .print } label: { Text("Dosya yazdır").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Button { test.start(slot: slot) } label: { Label("Test baskısı", systemImage: "checkmark.seal").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(test.isBusy || printer.startBlocker != nil)
                Text(printer.startBlocker ?? "Tek dokunuşla küçük bir parça basar, PLA ile yaklaşık 15 dk. Tabla boş ve temiz olmalı.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }
}
