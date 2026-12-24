import SwiftUI

struct SettingsCard: View {
    @Binding var settings: PrintSettings
    let filament: FilamentPreset
    let geometry: ModelGeometry?
    @Binding var isEditing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("Recommended settings").font(.headline)
                Spacer()
                Button(isEditing ? "Done" : "Edit settings") { isEditing.toggle() }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
            }
            if isEditing { editor } else { SettingsGrid(items: overview) }
        }
        .card()
    }

    private var overview: [(label: LocalizedStringKey, value: String)] {
        [
            ("Material", filament.name.replacingOccurrences(of: " @ECC2", with: "")),
            ("Plate side", String(localized: "Textured PEI (A)")),
            ("Nozzle", "\(settings.nozzle) °C"),
            ("Bed", "\(settings.bed) °C"),
            ("Layer", millimetres(settings.layerHeight)),
            ("Walls", "\(settings.wallLoops)"),
            ("Infill", "\(Format.percent(settings.infillPercent)) \(settings.infillPattern.title)"),
            ("Support", settings.support ? String(localized: "On") : String(localized: "Off")),
            ("Brim", settings.brimWidth == 0 ? String(localized: "None") : "\(settings.brimWidth) mm"),
            ("Wall speed", "\(settings.wallSpeed) mm/s"),
            ("First layer", "\(settings.firstLayerSpeed) mm/s"),
            ("Bed leveling", String(localized: "Off"))
        ]
    }

    private var editor: some View {
        VStack(spacing: Spacing.xs) {
            decimal("Layer", $settings.layerHeight, PrintSettings.layerRange, step: 0.04)
            whole("Walls", $settings.wallLoops, PrintSettings.wallRange)
            whole("Infill", $settings.infillPercent, PrintSettings.infillRange, step: 5, text: { Format.percent($0) })
            whole("Brim", $settings.brimWidth, 0...Int(geometry?.maximumBrim ?? 0), unit: " mm")
            whole("Wall speed", $settings.wallSpeed, PrintSettings.wallSpeedRange, step: 10, unit: " mm/s")
            whole("Nozzle", $settings.nozzle, filament.nozzleRange, step: 5, unit: " °C")
            whole("Bed", $settings.bed, filament.bedRange, unit: " °C")
            ToggleRow(title: "Support", value: settings.support) { settings.support = $0 }.foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func whole(_ label: LocalizedStringKey, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int = 1, unit: String = "", text: ((Int) -> String)? = nil) -> some View {
        Stepper(value: value, in: range, step: step) { row(label, text?(value.wrappedValue) ?? "\(value.wrappedValue)\(unit)") }
    }

    private func decimal(_ label: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double) -> some View {
        Stepper(
            onIncrement: { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) },
            onDecrement: { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) },
            label: { row(label, millimetres(value.wrappedValue)) }
        )
    }

    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }

    private func millimetres(_ value: Double) -> String { "\(value.formatted(.number.precision(.fractionLength(2)))) mm" }
}
