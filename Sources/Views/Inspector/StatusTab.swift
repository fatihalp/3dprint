import SwiftUI

struct StatusTab: View {
    @ObservedObject var printer: PrinterViewModel
    @Binding var selectedTab: InspectorTab

    private var status: PrinterStatus { printer.status }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if printer.hasActiveJob {
                ActiveJobCard(printer: printer)
            } else if printer.isConnected {
                ReadyCard(printer: printer, selectedTab: $selectedTab)
            }

            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Temperatures")
                TemperatureStrip(status: status)
            }

            Divider()

            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Machine")
                ValueRow(label: "Position", value: positionText)
                ValueRow(label: "Fans", value: fansText)
                LightToggleRow(printer: printer)
            }

            Divider()

            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("CANVAS") {
                    Button("Manage") { selectedTab = .filament }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
                HStack(spacing: Spacing.xs) {
                    ForEach(0..<PrinterLimits.canvasSlotCount, id: \.self) { index in
                        SlotChip(index: index, slot: status.slotsByID[index]) { selectedTab = .filament }
                    }
                }
            }
        }
    }

    private var positionText: String {
        guard let x = status.position.x, let y = status.position.y, let z = status.position.z else { return Format.unavailable }
        return String(format: "X %.1f  Y %.1f  Z %.2f", x, y, z)
    }

    private var fansText: String {
        guard status.fans.isKnown, let model = status.fans.model, let aux = status.fans.aux, let chassis = status.fans.chassis else {
            return Format.unavailable
        }
        return "Model \(model)% · Aux \(aux)% · Case \(chassis)%"
    }
}

private struct ActiveJobCard: View {
    @ObservedObject var printer: PrinterViewModel

    private var tone: Tone { printer.phase.isPaused ? .warning : .info }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                JobThumbnail(image: printer.jobThumbnail, isLoading: printer.status.filename?.isEmpty == false)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    StatusPill(text: printer.phase.label, tone: printer.phase.tone)
                    Text(printer.status.filename ?? "Active print")
                        .font(.callout.weight(.medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(printer.status.filename ?? "")
                }
            }

            JobProgressBlock(status: printer.status, isPaused: printer.phase.isPaused)

            HStack {
                metric("Layer", Format.layers(current: printer.status.currentLayer, total: printer.status.totalLayer), .leading)
                Spacer()
                metric("Elapsed", printer.status.elapsedSeconds.map(Format.duration) ?? Format.unavailable, .center)
                Spacer()
                metric("Speed", printer.status.speedLabel ?? Format.unavailable, .trailing)
            }

            PrintControls(printer: printer)
            SpeedPicker(printer: printer)
        }
        .card(tone)
    }

    private func metric(_ label: String, _ value: String, _ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ReadyCard: View {
    @ObservedObject var printer: PrinterViewModel
    @Binding var selectedTab: InspectorTab

    private var isIdle: Bool { printer.phase == .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: isIdle ? "checkmark.circle.fill" : "gearshape.2.fill")
                    .font(.title2)
                    .foregroundStyle(isIdle ? Color.green : Color.accentColor)
                    .frame(width: 40, height: 40)
                    .background((isIdle ? Color.green : Color.accentColor).opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.md))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isIdle ? "Ready to print" : printer.phase.label).font(.headline)
                    Text("No active print job on \(printer.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: Spacing.xs) {
                Button { selectedTab = .upload } label: {
                    Label("Upload .gcode", systemImage: "arrow.up.doc.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { selectedTab = .filament } label: {
                    Label("Filament", systemImage: "circle.grid.2x2.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .card()
    }
}

private struct SlotChip: View {
    let index: Int
    let slot: FilamentSlot?
    let action: () -> Void

    private var swatch: Color {
        guard let slot, !slot.isEmpty else { return Color.gray.opacity(0.35) }
        return Color(hex: slot.colorHex)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.xxs) {
                HStack(spacing: 5) {
                    Circle().fill(swatch).frame(width: 10, height: 10)
                    Text("A\(index + 1)").font(.callout.weight(.semibold))
                }
                Text(slot?.shortLabel ?? Format.unavailable).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xs)
            .background(slot?.isActive == true ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(slot?.isActive == true ? Color.accentColor.opacity(0.75) : .clear, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: Radius.sm))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Slot A\(index + 1), \(slot?.displayName ?? "unavailable")")
        .accessibilityValue(slot?.isActive == true ? "Loaded" : "")
    }
}
