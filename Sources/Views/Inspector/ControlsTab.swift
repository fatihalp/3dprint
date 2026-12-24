import SwiftUI

private struct TemperaturePreset: Identifiable {
    let name: String
    let nozzle: Int
    let bed: Int
    var id: String { name }
}

struct ControlsTab: View {
    private static let presets = [
        TemperaturePreset(name: "PLA", nozzle: 215, bed: 60),
        TemperaturePreset(name: "PETG", nozzle: 240, bed: 75),
        TemperaturePreset(name: "Soğut", nozzle: 0, bed: 0)
    ]

    @ObservedObject var printer: PrinterViewModel
    @State private var nozzleTarget = 0
    @State private var bedTarget = 0
    @State private var isConfirmingEmergencyStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SpeedPicker(printer: printer).card()
            temperatures
            VStack(alignment: .leading, spacing: Spacing.md) {
                LightToggleRow(printer: printer)
                Divider()
                HStack {
                    Text("Yazıcının kamerası").font(.callout)
                    Spacer()
                    Button("Aç") { printer.perform(PrinterCommand.webcam(enabled: true)) }.buttonStyle(.bordered)
                }
            }
            .card()
            VStack(spacing: Spacing.md) {
                MotionControls(printer: printer)
                Divider()
                CalibrationControls(printer: printer)
                Divider()
                DeviceInfo(printer: printer)
            }
            .card()
            Button(role: .destructive) { isConfirmingEmergencyStop = true } label: {
                Text("Acil durdur").foregroundStyle(Tone.critical.color).frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .confirmationDialog("Yazıcı hemen durdurulsun mu?", isPresented: $isConfirmingEmergencyStop) {
                Button("Acil durdur", role: .destructive) { printer.perform(.emergencyStop) }
                Button("Vazgeç", role: .cancel) {}
            } message: {
                Text("Bütün hareketler ve ısıtıcılar hemen kapanır. Süren baskı kaybolur.")
            }
        }
        .onAppear(perform: seedTargets)
        .onChange(of: printer.status.hasTelemetry) { _, hasTelemetry in
            if hasTelemetry { seedTargets() }
        }
    }

    private var temperatures: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            TemperatureStepper(label: "Nozul", live: printer.status.nozzleTemperature, value: $nozzleTarget, range: PrinterLimits.nozzleTemperature)
            TemperatureStepper(label: "Tabla", live: printer.status.bedTemperature, value: $bedTarget, range: PrinterLimits.bedTemperature)
            HStack {
                Menu("Hazır ayar") {
                    ForEach(Self.presets) { preset in
                        Button(preset.nozzle == 0 ? preset.name : "\(preset.name) · \(preset.nozzle) / \(preset.bed) °C") {
                            nozzleTarget = preset.nozzle
                            bedTarget = preset.bed
                        }
                    }
                }
                .fixedSize()
                Spacer()
                Button("Uygula") { printer.perform(.setTemperatures(nozzle: nozzleTarget, bed: bedTarget)) }.buttonStyle(.borderedProminent)
            }
        }
        .card()
    }

    private func seedTargets() {
        if let target = printer.status.nozzleTarget { nozzleTarget = Int(target.rounded()) }
        if let target = printer.status.bedTarget { bedTarget = Int(target.rounded()) }
    }
}

private struct TemperatureStepper: View {
    let label: String
    let live: Double?
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.callout)
                Text("Şu an \(Format.degrees(live))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            Text(value == 0 ? "Kapalı" : "\(value) °C").font(.callout).monospacedDigit()
            Stepper("\(label) hedefi", value: $value, in: range, step: 5).labelsHidden()
        }
    }
}

private struct AdvancedSection<Content: View>: View {
    let title: String
    var summary = ""
    @ViewBuilder var content: Content
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Button { withAnimation(.smooth(duration: 0.2)) { isExpanded.toggle() } } label: {
                HStack {
                    Text(title)
                    Spacer()
                    Text(summary).foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.tertiary).rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .font(.callout)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Açık" : "Kapalı")
            if isExpanded { content }
        }
    }
}

private struct MotionControls: View {
    private static let steps: [Double] = [1, 10, 50]

    @ObservedObject var printer: PrinterViewModel
    @State private var step = 10.0

    private var isLocked: Bool { printer.status.hasActiveJob }

    var body: some View {
        AdvancedSection(title: "Hareket", summary: isLocked ? "Baskıda kapalı" : "") {
            VStack(spacing: Spacing.sm) {
                Picker("Adım", selection: $step) {
                    ForEach(Self.steps, id: \.self) { Text("\(Int($0)) mm").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                ForEach(Axis.allCases, id: \.self) { axis in
                    HStack {
                        Text(axis.rawValue.uppercased()).font(.callout).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
                        Button { printer.perform(.move(axis, by: -step)) } label: { Image(systemName: "minus").frame(maxWidth: .infinity) }
                            .accessibilityLabel("\(axis.rawValue.uppercased()) eksi")
                        Button { printer.perform(.move(axis, by: step)) } label: { Image(systemName: "plus").frame(maxWidth: .infinity) }
                            .accessibilityLabel("\(axis.rawValue.uppercased()) artı")
                        Button("Sıfırla") { printer.perform(.home(axes: axis.rawValue)) }
                    }
                }
                Button { printer.perform(.home(axes: "xyz")) } label: { Text("Hepsini sıfır noktasına götür").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
            .requiresConnection(!isLocked)
        }
    }
}

private struct CalibrationControls: View {
    @ObservedObject var printer: PrinterViewModel

    private var isLocked: Bool { printer.status.hasActiveJob }

    var body: some View {
        AdvancedSection(title: "Kalibrasyon", summary: isLocked ? "Baskıda kapalı" : "") {
            HStack(spacing: Spacing.xs) {
                ForEach(Calibration.allCases) { calibration in
                    Button { printer.perform(.calibrate(calibration)) } label: { Text(calibration.title).frame(maxWidth: .infinity) }
                }
            }
            .buttonStyle(.bordered)
            .requiresConnection(!isLocked)
        }
    }
}

private struct DeviceInfo: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        AdvancedSection(title: "Yazıcı bilgisi") {
            VStack(spacing: Spacing.xs) {
                ValueRow(label: "Model", value: printer.status.modelName ?? "Elegoo Centauri Carbon 2")
                ValueRow(label: "Yazılım", value: printer.status.firmwareVersion ?? Format.unavailable)
                ValueRow(label: "Boş alan", value: Format.storage(free: printer.status.diskFreeBytes, total: printer.status.diskTotalBytes))
                ValueRow(label: "IP adresi", value: printer.settings.ip.isEmpty ? Format.unavailable : printer.settings.ip)
            }
        }
    }
}
