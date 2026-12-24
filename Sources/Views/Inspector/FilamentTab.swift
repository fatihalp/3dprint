import SwiftUI

struct FilamentTab: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var chosen: Int?
    @State private var isEditing = false

    private var active: Int? { printer.status.activeTrayID.flatMap { PrinterLimits.canvasSlots.contains($0) ? $0 : nil } }
    private var index: Int { chosen ?? active ?? 0 }
    private var slot: FilamentSlot? { printer.status.slotsByID[index] }
    private var isLocked: Bool { printer.status.isPrinting }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SlotPicker(status: printer.status, selection: index) { chosen = $0 }
            detail
            ToggleRow(
                title: "Yedek makaraya geç",
                subtitle: "Makara bitince aynı filamentin olduğu yuvadan sürdürür.",
                value: printer.status.autoRefill
            ) { printer.perform(.setAutoRefill($0)) }
                .card()
        }
    }

    private var detail: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("A\(index + 1) · \(slot?.displayName ?? "Bilinmiyor")").font(.title3.weight(.semibold))
                    Text(description).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Düzenle") { isEditing = true }
                    .buttonStyle(.bordered)
                    .popover(isPresented: $isEditing, arrowEdge: .bottom) {
                        FilamentEditor(printer: printer, slotIndex: index, initial: slot?.editableProfile ?? FilamentProfile(), isPresented: $isEditing)
                    }
            }
            if slot?.isActive == true {
                Button { printer.perform(.unloadFilament(slot: index)) } label: { Text("Filamenti çıkar").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isLocked)
            } else {
                Button { printer.perform(.loadFilament(slot: index)) } label: { Text("Filamenti yükle").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isLocked || slot?.isEmpty != false)
            }
            if isLocked { Text("Baskı sürerken filament değiştirilemez.").font(.caption).foregroundStyle(.secondary) }
        }
        .card()
    }

    private var description: String {
        guard let slot else { return "Yuvanın durumu alınamadı" }
        var parts = [slot.state.label]
        if !slot.isEmpty {
            if !slot.brand.isEmpty { parts.append(slot.brand) }
            if let minimum = slot.minTemperature, let maximum = slot.maxTemperature { parts.append("\(minimum)–\(maximum) °C") }
        }
        return parts.joined(separator: " · ")
    }
}

private struct FilamentEditor: View {
    private static let materials: [(type: String, minimum: Int, maximum: Int)] = [
        ("PLA", 190, 230), ("PLA+", 200, 230), ("PETG", 230, 250), ("ABS", 240, 270),
        ("ASA", 240, 270), ("TPU", 210, 230), ("PA-CF", 270, 300)
    ]
    private static let swatches = ["#16803C", "#1F2937", "#F8FAFC", "#DC2626", "#2563EB", "#EAB308", "#EA580C", "#7C3AED", "#64748B"]
    private static let temperatureRange = 150...320

    @ObservedObject var printer: PrinterViewModel
    let slotIndex: Int
    @State private var profile: FilamentProfile
    @Binding var isPresented: Bool

    init(printer: PrinterViewModel, slotIndex: Int, initial: FilamentProfile, isPresented: Binding<Bool>) {
        self.printer = printer
        self.slotIndex = slotIndex
        _profile = State(initialValue: initial)
        _isPresented = isPresented
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("A\(slotIndex + 1) makarası").font(.headline)
            Form {
                Picker("Malzeme", selection: $profile.type) {
                    ForEach(Self.materials, id: \.type) { Text($0.type).tag($0.type) }
                }
                .onChange(of: profile.type) { previous, type in applyPreset(type, previous: previous) }
                TextField("Marka", text: $profile.brand)
                TextField("Ad", text: $profile.name)
                TextField("Renk", text: $profile.colorHex)
                LabeledContent("") { swatches }
                Stepper("En az \(profile.minTemperature) °C", value: $profile.minTemperature, in: Self.temperatureRange, step: 5).monospacedDigit()
                Stepper("En çok \(profile.maxTemperature) °C", value: $profile.maxTemperature, in: Self.temperatureRange, step: 5).monospacedDigit()
            }
            HStack {
                Button("Vazgeç") { isPresented = false }
                Spacer()
                Button("Kaydet") {
                    printer.perform(.editFilament(slot: slotIndex, profile: profile))
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Spacing.md)
        .frame(width: 340)
    }

    private var swatches: some View {
        HStack(spacing: Spacing.xxs + 2) {
            ForEach(Self.swatches, id: \.self) { hex in
                let isChosen = profile.colorHex.caseInsensitiveCompare(hex) == .orderedSame
                Button { profile.colorHex = hex } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .strokeBorder(isChosen ? Color.accentColor : Color.white.opacity(0.22), lineWidth: isChosen ? 2.5 : 1)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Renk \(hex)")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private func applyPreset(_ type: String, previous: String) {
        guard let preset = Self.materials.first(where: { $0.type == type }) else { return }
        profile.minTemperature = preset.minimum
        profile.maxTemperature = preset.maximum
        if profile.name.isEmpty || profile.name == previous { profile.name = type }
    }
}
