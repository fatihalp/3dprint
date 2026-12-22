import SwiftUI

struct JobProgressBlock: View {
    let status: PrinterStatus
    let isPaused: Bool
    var percentFont: Font = .system(size: 44, weight: .semibold, design: .rounded)

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.percent(status.progress))
                    .font(percentFont)
                    .monospacedDigit()
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.remaining(status.remainingSeconds))
                        .font(.callout.weight(.medium))
                    Text("ETA \(Format.estimatedFinish(afterSeconds: status.remainingSeconds))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
            ProgressView(value: Double(status.progress ?? 0), total: 100)
                .tint(isPaused ? .orange : .accentColor)
                .accessibilityLabel("Print progress")
                .accessibilityValue(Format.percent(status.progress))
        }
    }
}

struct PrintControls: View {
    @ObservedObject var printer: PrinterViewModel
    var controlSize: ControlSize = .large
    @State private var isConfirmingStop = false

    var body: some View {
        HStack(spacing: Spacing.sm) {
            if printer.phase.isPaused {
                Button { printer.perform(.resume) } label: {
                    Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .tint(.green)
            } else {
                Button { printer.perform(.pause) } label: {
                    Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity)
                }
                .tint(.orange)
            }
            Button(role: .destructive) { isConfirmingStop = true } label: {
                Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
            }
            .tint(.red)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(controlSize)
        .confirmationDialog("Stop the current print?", isPresented: $isConfirmingStop) {
            Button("Stop Print", role: .destructive) { printer.perform(.stop) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cancels the active print job on \(printer.displayName).")
        }
    }
}

struct TemperatureReadout: View {
    let label: String
    let current: Double?
    var target: Double?
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(Format.degrees(current))
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .foregroundStyle(current == nil ? .secondary : .primary)
                if current != nil, let target {
                    Text("/ \(Format.degrees(target))").font(.caption).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) temperature")
    }
}

struct TemperatureStrip: View {
    let status: PrinterStatus

    var body: some View {
        HStack(alignment: .top) {
            TemperatureReadout(label: "Nozzle", current: status.nozzleTemperature, target: status.nozzleTarget)
            Spacer()
            TemperatureReadout(label: "Bed", current: status.bedTemperature, target: status.bedTarget)
            Spacer()
            TemperatureReadout(label: "Chamber", current: status.chamberTemperature, alignment: .trailing)
        }
    }
}

struct SpeedPicker: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SectionHeader("Print speed") {
                Text(printer.status.speedLabel ?? Format.unavailable).font(.caption).foregroundStyle(.secondary)
            }
            Picker("Print speed", selection: Binding(
                get: { printer.status.speedModeCode ?? SpeedMode.balanced.rawValue },
                set: { code in
                    if let mode = SpeedMode(rawValue: code) { printer.perform(.setSpeed(mode)) }
                }
            )) {
                ForEach(SpeedMode.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}

struct LightToggleRow: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        ToggleRow(title: "Overhead light", value: printer.status.isLightOn) { printer.perform(.setLight(on: $0)) }
    }
}

struct JobThumbnail: View {
    let image: NSImage?
    let isLoading: Bool
    var size: CGFloat = 48

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else if isLoading {
                SkeletonBlock(cornerRadius: Radius.sm)
            } else {
                Image(systemName: "cube").font(.title3).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.07))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
        .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
        .accessibilityHidden(true)
    }
}
