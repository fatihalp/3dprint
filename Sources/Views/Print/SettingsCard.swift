import SwiftUI

/// The settings that matter, at a glance. "Düzenle" turns the same card into steppers.
struct SettingsCard: View {
    @Binding var settings: PrintSettings
    let filament: FilamentPreset
    let geometry: ModelGeometry?
    @Binding var isEditing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("Önerilen ayarlar").font(.headline)
                Spacer()
                Button(isEditing ? "Bitti" : "Düzenle") { isEditing.toggle() }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Color.accentColor)
            }
            if isEditing { editor } else { SettingsGrid(items: overview) }
        }
        .card()
    }

    private var overview: [(String, String)] {
        [
            ("Malzeme", filament.name.replacingOccurrences(of: " @ECC2", with: "")),
            ("Tabla yüzü", "Dokulu PEI (A)"),
            ("Nozul", "\(settings.nozzle) °C"),
            ("Tabla", "\(settings.bed) °C"),
            ("Katman", millimetres(settings.layerHeight)),
            ("Duvar", "\(settings.wallLoops)"),
            ("Dolgu", "%\(settings.infillPercent) \(settings.infillPattern.title)"),
            ("Destek", settings.support ? "Açık" : "Kapalı"),
            ("Kenarlık", settings.brimWidth == 0 ? "Yok" : "\(settings.brimWidth) mm"),
            ("Duvar hızı", "\(settings.wallSpeed) mm/s"),
            ("İlk katman", "\(settings.firstLayerSpeed) mm/s"),
            ("Tabla ölçümü", "Kapalı")
        ]
    }

    private var editor: some View {
        VStack(spacing: Spacing.xs) {
            decimal("Katman", $settings.layerHeight, PrintSettings.layerRange, step: 0.04)
            whole("Duvar", $settings.wallLoops, PrintSettings.wallRange)
            whole("Dolgu", $settings.infillPercent, PrintSettings.infillRange, step: 5, unit: " %")
            whole("Kenarlık", $settings.brimWidth, 0...Int(geometry?.maximumBrim ?? 0), unit: " mm")
            whole("Duvar hızı", $settings.wallSpeed, PrintSettings.wallSpeedRange, step: 10, unit: " mm/s")
            whole("Nozul", $settings.nozzle, filament.nozzleRange, step: 5, unit: " °C")
            whole("Tabla", $settings.bed, filament.bedRange, unit: " °C")
            ToggleRow(title: "Destek", value: settings.support) { settings.support = $0 }.foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private func whole(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int>, step: Int = 1, unit: String = "") -> some View {
        Stepper(value: value, in: range, step: step) { row(label, "\(value.wrappedValue)\(unit)") }
    }

    private func decimal(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double) -> some View {
        Stepper(
            onIncrement: { value.wrappedValue = min(range.upperBound, value.wrappedValue + step) },
            onDecrement: { value.wrappedValue = max(range.lowerBound, value.wrappedValue - step) },
            label: { row(label, millimetres(value.wrappedValue)) }
        )
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
    }

    private func millimetres(_ value: Double) -> String { String(format: "%.2f mm", value) }
}
