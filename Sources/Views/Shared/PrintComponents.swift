import SwiftUI

struct JobProgressBlock: View {
    let status: PrinterStatus
    let isPaused: Bool
    var isCompact = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.percent(status.progress)).font(.system(size: isCompact ? 36 : 52, weight: .light, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.remaining(status.remainingSeconds)).font(.callout.weight(.medium))
                    Text("Done at \(Format.estimatedFinish(afterSeconds: status.remainingSeconds))").font(.caption).foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
            ProgressView(value: Double(status.progress ?? 0), total: 100)
                .tint(isPaused ? Tone.warning.color : .accentColor)
                .accessibilityLabel("Print progress")
                .accessibilityValue(Format.percent(status.progress))
        }
    }
}

struct PrintControls: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var isConfirmingStop = false

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Button { printer.perform(printer.phase.isPaused ? .resume : .pause) } label: {
                Label(printer.phase.isPaused ? "Resume" : "Pause", systemImage: printer.phase.isPaused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            Button(role: .destructive) { isConfirmingStop = true } label: {
                Label("Stop", systemImage: "stop.fill").foregroundStyle(Tone.critical.color).frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .confirmationDialog("Stop the print?", isPresented: $isConfirmingStop) {
            Button("Stop the print now", role: .destructive) { printer.perform(.stop) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current print is cancelled and cannot be continued.")
        }
    }
}

struct TemperatureStrip: View {
    let status: PrinterStatus

    var body: some View {
        HStack(alignment: .top) {
            Metric(label: "Nozzle", value: text(status.nozzleTemperature, status.nozzleTarget))
            Spacer()
            Metric(label: "Bed", value: text(status.bedTemperature, status.bedTarget))
            Spacer()
            Metric(label: "Chamber", value: text(status.chamberTemperature, nil))
        }
    }

    private func text(_ current: Double?, _ target: Double?) -> String {
        guard let target, target > 0 else { return Format.degrees(current) }
        return "\(Format.degrees(current)) / \(Format.degrees(target))"
    }
}

struct SpeedPicker: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text("Print speed").font(.callout)
                Spacer()
                Image(systemName: "info.circle").font(.callout).foregroundStyle(.secondary)
            }
            SegmentBar(
                label: "Print speed",
                segments: SpeedMode.allCases.map { .init(value: $0, title: $0.title, detail: "≈ \($0.factor.formatted())x") },
                selection: SpeedMode(rawValue: printer.status.speedModeCode ?? -1) ?? .balanced
            ) { printer.perform(.setSpeed($0)) }
        }
        .help(SpeedMode.explanation)
        .accessibilityHint(SpeedMode.explanation)
    }
}

struct LightToggleRow: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        ToggleRow(title: "Light", value: printer.status.isLightOn) { printer.perform(.setLight(on: $0)) }
    }
}

struct JobThumbnail: View {
    let image: NSImage?
    let isLoading: Bool
    var size: CGFloat = 52

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else if isLoading {
                SkeletonBlock(cornerRadius: Radius.sm)
            } else {
                Image(systemName: "cube").font(.title3).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: size, height: size)
        .background(Surface.control)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityHidden(true)
    }
}
