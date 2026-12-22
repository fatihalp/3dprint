import SwiftUI

struct FilamentTab: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var selectedIndex = 0
    @State private var isEditing = false

    private var slot: FilamentSlot? { printer.status.slotsByID[selectedIndex] }
    private var slotName: String { "Slot \(selectedIndex + 1) (A\(selectedIndex + 1))" }

    private var canLoad: Bool {
        guard printer.isConnected, !printer.status.isPrinting, let slot else { return false }
        return !slot.isActive && !slot.isEmpty
    }

    private var canUnload: Bool {
        printer.isConnected && !printer.status.isPrinting && slot?.isActive == true
    }

    private var hint: String {
        if !printer.isConnected { return "Connect to the printer to manage CANVAS filament slots." }
        if printer.status.isPrinting { return "Load and unload are unavailable while a print is in progress." }
        guard let slot else { return "\(slotName) status is unavailable." }
        if slot.isActive { return "\(slotName) is loaded. Use Unload to retract it." }
        if slot.isEmpty { return "\(slotName) is empty." }
        return "\(slotName) is on standby. Choose Load to feed it."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SectionHeader("CANVAS · 4-slot filament") {
                Button { printer.perform([.refreshCanvas, .refreshStatus]) } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Refresh CANVAS status")
                .accessibilityLabel("Refresh CANVAS status")
            }

            CanvasDiagram(status: printer.status, isConnected: printer.isConnected, selectedIndex: $selectedIndex)

            slotDetail

            HStack(spacing: Spacing.xs) {
                Button { printer.perform(.loadFilament(slot: selectedIndex)) } label: {
                    Text("Load").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canLoad)

                Button { printer.perform(.unloadFilament(slot: selectedIndex)) } label: {
                    Text("Unload").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!canUnload)

                Button { isEditing = true } label: {
                    Text("Edit").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .popover(isPresented: $isEditing, arrowEdge: .bottom) {
                    FilamentEditor(printer: printer, slotIndex: selectedIndex, initial: slot?.editableProfile ?? FilamentProfile(), isPresented: $isEditing)
                }
            }

            Text(hint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            Divider()

            ToggleRow(
                title: "Auto-refill",
                subtitle: "Switch to an identical backup spool when one runs out",
                value: printer.status.autoRefill
            ) { printer.perform(.setAutoRefill($0)) }
        }
    }

    private var slotDetail: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(slotName).font(.callout.weight(.semibold))
                Spacer()
                if let slot {
                    HStack(spacing: Spacing.xs) {
                        Circle().fill(slot.isEmpty ? Color.gray.opacity(0.4) : Color(hex: slot.colorHex)).frame(width: 10, height: 10)
                        Text(slot.displayName).font(.caption.weight(.medium))
                    }
                }
            }
            HStack(spacing: Spacing.xs) {
                if let slot {
                    StatusPill(text: slot.state.label, tone: slot.state.tone)
                    if !slot.brand.isEmpty { Text(slot.brand).font(.caption).foregroundStyle(.secondary) }
                    if let minimum = slot.minTemperature, let maximum = slot.maxTemperature {
                        Text("\(minimum)–\(maximum)°C").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Status unavailable").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Spacing.sm)
    }
}

private struct CanvasDiagram: View {
    private static let columns: [[Int]] = [[0, 1], [3, 2]]

    let status: PrinterStatus
    let isConnected: Bool
    @Binding var selectedIndex: Int

    private var loadedColor: Color {
        guard isConnected, let active = status.activeTrayID, let slot = status.slotsByID[active], !slot.isEmpty else {
            return Color.secondary.opacity(0.35)
        }
        return Color(hex: slot.colorHex)
    }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            feedPath
            HStack(alignment: .top, spacing: Spacing.lg) {
                ForEach(Self.columns.indices, id: \.self) { column in
                    VStack(spacing: Spacing.md) {
                        ForEach(Self.columns[column], id: \.self) { index in
                            SpoolButton(
                                index: index,
                                slot: isConnected ? status.slotsByID[index] : nil,
                                isSelected: selectedIndex == index
                            ) { selectedIndex = index }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Radius.md).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
    }

    private var feedPath: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 5)
                .fill(Color.primary.opacity(0.14))
                .overlay(Text("CANVAS").font(.system(size: 8, weight: .bold)).tracking(0.6).foregroundStyle(.secondary))
                .frame(width: 72, height: 20)
            Rectangle().fill(loadedColor).frame(height: 3)
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(0.14))
                    .overlay(Circle().fill(loadedColor).frame(width: 11, height: 11))
                    .frame(width: 28, height: 32)
                Text(status.activeTrayID.map { $0 >= 0 ? "A\($0 + 1)" : Format.unavailable } ?? Format.unavailable)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Filament path")
        .accessibilityValue(status.activeTrayID.map { $0 >= 0 ? "Slot A\($0 + 1) loaded" : "No slot loaded" } ?? "Unavailable")
    }
}

private struct SpoolButton: View {
    let index: Int
    let slot: FilamentSlot?
    let isSelected: Bool
    let action: () -> Void

    private var isEmpty: Bool { slot?.isEmpty ?? true }
    private var spoolColor: Color { isEmpty ? Color.gray.opacity(0.32) : Color(hex: slot?.colorHex ?? "") }

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.xxs) {
                ZStack {
                    Circle()
                        .fill(isEmpty ? Color.primary.opacity(0.05) : spoolColor)
                        .overlay(
                            Circle().strokeBorder(
                                isSelected ? Color.accentColor : Color.secondary.opacity(0.35),
                                style: StrokeStyle(lineWidth: isSelected ? 3 : 1.2, dash: isEmpty && !isSelected ? [4, 3] : [])
                            )
                        )
                    Circle()
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.88))
                        .frame(width: 22, height: 22)
                    Text(slot?.shortLabel ?? Format.unavailable)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isEmpty ? Color.secondary : Color.white)
                        .shadow(color: isEmpty ? .clear : .black.opacity(0.7), radius: 1.5, y: 1)
                        .offset(y: 21)
                    if slot?.isActive == true {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1))
                            .offset(x: 23, y: -23)
                    }
                }
                .frame(width: 66, height: 66)

                HStack(spacing: Spacing.xs) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                        .frame(width: 20, height: 20)
                        .background(isSelected ? Color.accentColor : Color.primary.opacity(0.10), in: Circle())
                    StatusPill(text: slot?.state.label ?? Format.unavailable, tone: slot?.state.tone ?? .neutral)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slot A\(index + 1), \(slot?.displayName ?? "unavailable")")
        .accessibilityValue(slot?.state.label ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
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
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Edit slot \(slotIndex + 1) (A\(slotIndex + 1))").font(.headline)

            LabeledField("Material") {
                Picker("Material", selection: $profile.type) {
                    ForEach(Self.materials, id: \.type) { Text($0.type).tag($0.type) }
                }
                .labelsHidden()
                .onChange(of: profile.type) { previous, type in applyPreset(type, previous: previous) }
            }

            HStack(spacing: Spacing.sm) {
                LabeledField("Brand") { TextField("ELEGOO", text: $profile.brand).textFieldStyle(.roundedBorder) }
                LabeledField("Name") { TextField("PLA", text: $profile.name).textFieldStyle(.roundedBorder) }
            }

            LabeledField("Color") {
                HStack(spacing: Spacing.xs) {
                    ForEach(Self.swatches, id: \.self) { hex in
                        let isChosen = profile.colorHex.caseInsensitiveCompare(hex) == .orderedSame
                        Button { profile.colorHex = hex } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().strokeBorder(isChosen ? Color.accentColor : Color.white.opacity(0.3), lineWidth: isChosen ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Color \(hex)")
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                    }
                }
                TextField("#16803C", text: $profile.colorHex)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.callout, design: .monospaced))
            }

            HStack(spacing: Spacing.sm) {
                LabeledField("Min temp") {
                    Stepper("\(profile.minTemperature)°C", value: $profile.minTemperature, in: Self.temperatureRange, step: 5).monospacedDigit()
                }
                LabeledField("Max temp") {
                    Stepper("\(profile.maxTemperature)°C", value: $profile.maxTemperature, in: Self.temperatureRange, step: 5).monospacedDigit()
                }
            }

            HStack {
                Button("Cancel") { isPresented = false }
                Spacer()
                Button("Save to Printer") {
                    printer.perform(.editFilament(slot: slotIndex, profile: profile))
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Spacing.md)
        .frame(width: 320)
    }

    private func applyPreset(_ type: String, previous: String) {
        guard let preset = Self.materials.first(where: { $0.type == type }) else { return }
        profile.minTemperature = preset.minimum
        profile.maxTemperature = preset.maximum
        if profile.name.isEmpty || profile.name == previous { profile.name = type }
    }
}
