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
        TemperaturePreset(name: "Off", nozzle: 0, bed: 0)
    ]

    @ObservedObject var printer: PrinterViewModel
    @State private var nozzleTarget = 0
    @State private var bedTarget = 0
    @State private var isConfirmingEmergencyStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SpeedPicker(printer: printer)

            Divider()

            temperatureSection

            Divider()

            VStack(alignment: .leading, spacing: Spacing.sm) {
                LightToggleRow(printer: printer)
                HStack {
                    Text("Internal camera stream").font(.callout)
                    Spacer()
                    Button("Enable stream") { printer.perform(PrinterCommand.webcam(enabled: true)) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Advanced")
                FanOverride(printer: printer)
                MotionControls(printer: printer)
                CalibrationControls(printer: printer)
                DeviceInfo(printer: printer)
            }

            Divider()

            Button(role: .destructive) { isConfirmingEmergencyStop = true } label: {
                Label("Emergency stop", systemImage: "octagon.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .confirmationDialog("Emergency stop?", isPresented: $isConfirmingEmergencyStop) {
                Button("Emergency Stop", role: .destructive) { printer.perform(.emergencyStop) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This immediately aborts all motion and heaters on the printer.")
            }
        }
        .onAppear(perform: seedTargets)
        .onChange(of: printer.status.hasTelemetry) { _, hasTelemetry in
            if hasTelemetry { seedTargets() }
        }
    }

    private var temperatureSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            SectionHeader("Temperatures") {
                HStack(spacing: Spacing.xs) {
                    ForEach(Self.presets) { preset in
                        Button("\(preset.name) \(preset.nozzle)/\(preset.bed)") {
                            nozzleTarget = preset.nozzle
                            bedTarget = preset.bed
                            printer.perform(.setTemperatures(nozzle: preset.nozzle, bed: preset.bed))
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(preset.name == "Off" ? Color.secondary : Color.accentColor)
                    }
                }
            }
            TemperatureStepper(label: "Nozzle", live: printer.status.nozzleTemperature, value: $nozzleTarget, range: PrinterLimits.nozzleTemperature)
            TemperatureStepper(label: "Bed", live: printer.status.bedTemperature, value: $bedTarget, range: PrinterLimits.bedTemperature)
            Button("Set temperatures") {
                printer.perform(.setTemperatures(nozzle: nozzleTarget, bed: bedTarget))
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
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
                Text("Now \(Format.degrees(live))C").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(value)°C").monospacedDigit().frame(width: 52, alignment: .trailing)
            Stepper("\(label) target", value: $value, in: range, step: 5).labelsHidden()
        }
    }
}

private struct AdvancedSection<Content: View>: View {
    let title: String
    let summary: String
    @ViewBuilder var content: Content
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            content.padding(.top, Spacing.xs)
        } label: {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Text(summary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct FanOverride: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var model = 0.0
    @State private var aux = 0.0
    @State private var chassis = 0.0

    var body: some View {
        let fans = printer.status.fans
        AdvancedSection(
            title: "Cooling fans",
            summary: fans.isKnown ? "Auto · \(fans.model ?? 0)% / \(fans.aux ?? 0)% / \(fans.chassis ?? 0)%" : "Auto"
        ) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Fans are managed automatically by G-code and firmware. Override only when needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                FanSlider(label: "Model", value: $model)
                FanSlider(label: "Aux", value: $aux)
                FanSlider(label: "Case", value: $chassis)
                Button("Apply fan override") {
                    printer.perform(.setFans(model: Int(model), aux: Int(aux), case: Int(chassis)))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .onAppear(perform: seed)
        .onChange(of: fans) { seed() }
    }

    private func seed() {
        let fans = printer.status.fans
        model = Double(fans.model ?? 0)
        aux = Double(fans.aux ?? 0)
        chassis = Double(fans.chassis ?? 0)
    }
}

private struct FanSlider: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        VStack(spacing: Spacing.xxs) {
            HStack {
                Text(label).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(value))%").font(.callout.weight(.medium)).monospacedDigit()
            }
            Slider(value: $value, in: 0...100, step: 10) { Text("\(label) fan") }
        }
    }
}

private struct MotionControls: View {
    private static let steps: [Double] = [1, 10, 50]

    @ObservedObject var printer: PrinterViewModel
    @State private var step = 10.0

    private var isLocked: Bool { printer.status.isPrinting }

    var body: some View {
        AdvancedSection(title: "Motion & homing", summary: isLocked ? "Locked while printing" : "Manual") {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                if isLocked {
                    Text("Motion controls are disabled while printing.").font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Text("Step").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Step", selection: $step) {
                        ForEach(Self.steps, id: \.self) { Text("\(Int($0))mm").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                }
                HStack(spacing: Spacing.xs) {
                    Button("Home all") { printer.perform(.home(axes: "xyz")) }.buttonStyle(.borderedProminent)
                    ForEach(Axis.allCases, id: \.self) { axis in
                        Button(axis.rawValue.uppercased()) { printer.perform(.home(axes: axis.rawValue)) }.buttonStyle(.bordered)
                    }
                }
                HStack(alignment: .center) {
                    VStack(spacing: Spacing.xxs) {
                        jogButton("Y+", .y, 1)
                        HStack(spacing: Spacing.xxs) {
                            jogButton("X−", .x, -1)
                            jogButton("X+", .x, 1)
                        }
                        jogButton("Y−", .y, -1)
                    }
                    Spacer()
                    VStack(spacing: Spacing.xs) {
                        jogButton("Z+", .z, 1)
                        jogButton("Z−", .z, -1)
                    }
                }
            }
            .controlSize(.small)
            .requiresConnection(!isLocked)
        }
    }

    private func jogButton(_ title: String, _ axis: Axis, _ direction: Double) -> some View {
        Button(title) { printer.perform(.move(axis, by: direction * step)) }
            .buttonStyle(.bordered)
            .frame(width: 52)
    }
}

private struct CalibrationControls: View {
    @ObservedObject var printer: PrinterViewModel

    private var isLocked: Bool { printer.status.isPrinting }

    var body: some View {
        AdvancedSection(title: "Calibration", summary: isLocked ? "Locked while printing" : "\(Calibration.allCases.count) routines") {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if isLocked {
                    Text("Calibration is disabled while printing.").font(.caption).foregroundStyle(.orange)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Spacing.xs) {
                    ForEach(Calibration.allCases) { calibration in
                        Button(calibration.title) { printer.perform(.calibrate(calibration)) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .requiresConnection(!isLocked)
        }
    }
}

private struct DeviceInfo: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        let storage = Format.storage(free: printer.status.diskFreeBytes, total: printer.status.diskTotalBytes)
        AdvancedSection(title: "Device & storage", summary: storage) {
            VStack(spacing: Spacing.xs) {
                ValueRow(label: "Model", value: printer.status.modelName ?? "Elegoo Centauri Carbon 2")
                ValueRow(label: "Firmware", value: printer.status.firmwareVersion ?? Format.unavailable)
                ValueRow(label: "Storage", value: storage)
                ValueRow(label: "IP", value: printer.settings.ip.isEmpty ? Format.unavailable : printer.settings.ip)
            }
        }
    }
}
