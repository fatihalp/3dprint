import SwiftUI

struct JobProgressBlock: View {
    let status: PrinterStatus
    let isPaused: Bool
    var percentFont: Font = .system(size: 52, weight: .light, design: .rounded)

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text(Format.percent(status.progress)).font(percentFont).monospacedDigit().contentTransition(.numericText())
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.remaining(status.remainingSeconds)).font(.callout.weight(.medium))
                    Text("Bitiş \(Format.estimatedFinish(afterSeconds: status.remainingSeconds))").font(.caption).foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
            ProgressView(value: Double(status.progress ?? 0), total: 100)
                .tint(isPaused ? Tone.warning.color : .accentColor)
                .accessibilityLabel("Baskı ilerlemesi")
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
                Label(printer.phase.isPaused ? "Sürdür" : "Duraklat", systemImage: printer.phase.isPaused ? "play.fill" : "pause.fill")
                    .frame(maxWidth: .infinity)
            }
            Button(role: .destructive) { isConfirmingStop = true } label: {
                Label("Durdur", systemImage: "stop.fill").foregroundStyle(Tone.critical.color).frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .confirmationDialog("Baskı durdurulsun mu?", isPresented: $isConfirmingStop) {
            Button("Baskıyı durdur", role: .destructive) { printer.perform(.stop) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Süren baskı iptal olur, kaldığı yerden sürdürülemez.")
        }
    }
}

struct TemperatureStrip: View {
    let status: PrinterStatus

    var body: some View {
        HStack(alignment: .top) {
            Metric(label: "Nozul", value: text(status.nozzleTemperature, status.nozzleTarget))
            Spacer()
            Metric(label: "Tabla", value: text(status.bedTemperature, status.bedTarget))
            Spacer()
            Metric(label: "Kabin", value: text(status.chamberTemperature, nil))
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
                Text("Baskı hızı").font(.callout)
                Spacer()
                Image(systemName: "info.circle").font(.callout).foregroundStyle(.secondary)
            }
            SegmentBar(
                label: "Baskı hızı",
                segments: SpeedMode.allCases.map { .init(value: $0, title: $0.turkishLabel, detail: "≈ \($0.factor.formatted(.number.locale(Locale(identifier: "tr_TR"))))x") },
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
        ToggleRow(title: "Işık", value: printer.status.isLightOn) { printer.perform(.setLight(on: $0)) }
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
