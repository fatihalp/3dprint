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
        TemperaturePreset(name: String(localized: "Cool down"), nozzle: 0, bed: 0)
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
                    Text("Printer camera").font(.callout)
                    Spacer()
                    Button("Turn on") { printer.perform(PrinterCommand.webcam(enabled: true)) }.buttonStyle(.bordered)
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
                Text("Emergency stop").foregroundStyle(Tone.critical.color).frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .confirmationDialog("Stop the printer immediately?", isPresented: $isConfirmingEmergencyStop) {
                Button("Emergency stop", role: .destructive) { printer.perform(.emergencyStop) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("All motion and heaters switch off at once. The current print is lost.")
            }
        }
        .onAppear(perform: seedTargets)
        .onChange(of: printer.status.hasTelemetry) { _, hasTelemetry in
            if hasTelemetry { seedTargets() }
        }
    }

    private var temperatures: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            TemperatureStepper(label: "Nozzle", live: printer.status.nozzleTemperature, value: $nozzleTarget, range: PrinterLimits.nozzleTemperature)
            TemperatureStepper(label: "Bed", live: printer.status.bedTemperature, value: $bedTarget, range: PrinterLimits.bedTemperature)
            HStack {
                Menu("Presets") {
                    ForEach(Self.presets) { preset in
                        Button(preset.nozzle == 0 ? preset.name : "\(preset.name) · \(preset.nozzle) / \(preset.bed) °C") {
                            nozzleTarget = preset.nozzle
                            bedTarget = preset.bed
                        }
                    }
                }
                .fixedSize()
                Spacer()
                Button("Apply") { printer.perform(.setTemperatures(nozzle: nozzleTarget, bed: bedTarget)) }.buttonStyle(.borderedProminent)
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
    let label: LocalizedStringKey
    let live: Double?
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.callout)
                Text("Now \(Format.degrees(live))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            Text(value == 0 ? "Off" : "\(value) °C").font(.callout).monospacedDigit()
            Stepper("\(Text(label)) target", value: $value, in: range, step: 5).labelsHidden()
        }
    }
}

private struct AdvancedSection<Content: View>: View {
    let title: LocalizedStringKey
    var summary: LocalizedStringKey = ""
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
            .accessibilityValue(isExpanded ? "On" : "Off")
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
        AdvancedSection(title: "Motion", summary: isLocked ? "Locked while printing" : "") {
            VStack(spacing: Spacing.sm) {
                Picker("Step", selection: $step) {
                    ForEach(Self.steps, id: \.self) { Text("\(Int($0)) mm").tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                ForEach(Axis.allCases, id: \.self) { axis in
                    HStack {
                        Text(axis.rawValue.uppercased()).font(.callout).foregroundStyle(.secondary).frame(width: 20, alignment: .leading)
                        Button { printer.perform(.move(axis, by: -step)) } label: { Image(systemName: "minus").frame(maxWidth: .infinity) }
                            .accessibilityLabel("\(axis.rawValue.uppercased()) minus")
                        Button { printer.perform(.move(axis, by: step)) } label: { Image(systemName: "plus").frame(maxWidth: .infinity) }
                            .accessibilityLabel("\(axis.rawValue.uppercased()) plus")
                        Button("Home") { printer.perform(.home(axes: axis.rawValue)) }
                    }
                }
                Button { printer.perform(.home(axes: "xyz")) } label: { Text("Home all axes").frame(maxWidth: .infinity) }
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
        AdvancedSection(title: "Calibration", summary: isLocked ? "Locked while printing" : "") {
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
        AdvancedSection(title: "Printer information") {
            VStack(spacing: Spacing.xs) {
                ValueRow(label: "Model", value: printer.status.modelName ?? "Elegoo Centauri Carbon 2")
                ValueRow(label: "Firmware", value: printer.status.firmwareVersion ?? Format.unavailable)
                ValueRow(label: "Free space", value: Format.storage(free: printer.status.diskFreeBytes, total: printer.status.diskTotalBytes))
                ValueRow(label: "IP address", value: printer.settings.ip.isEmpty ? Format.unavailable : printer.settings.ip)
            }
        }
    }
}
