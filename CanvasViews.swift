import SwiftUI

// MARK: - 4-Slot CANVAS Filament Tab (Elegoo Centauri Carbon 2)

struct MinimalFilamentTab: View {
    @ObservedObject var printer: PrinterViewModel
    @State private var selectedSlotIndex: Int = 0
    @State private var showEditor = false

    private var slotsByIndex: [Int: FilamentSlot] {
        Dictionary(uniqueKeysWithValues: printer.status.slots.map { ($0.id, $0) })
    }

    private var selectedSlot: FilamentSlot? {
        slotsByIndex[selectedSlotIndex]
    }

    private var isActivelyPrinting: Bool {
        (printer.status.state ?? "").lowercased() == "printing"
    }

    private var canLoadSelected: Bool {
        guard printer.isPrinterConnected, !isActivelyPrinting, let slot = selectedSlot else { return false }
        return !slot.isActive && !slot.isEmptySlot && slot.status != 0
    }

    private var canUnloadSelected: Bool {
        guard printer.isPrinterConnected, !isActivelyPrinting, let slot = selectedSlot else { return false }
        return slot.isActive
    }

    private var actionHintText: String {
        if !printer.isPrinterConnected {
            return "Connect to the printer to manage CANVAS filament slots."
        }
        if isActivelyPrinting {
            return "Load and Unload are unavailable while a print is in progress."
        }
        guard let slot = selectedSlot else {
            return "Slot \(selectedSlotIndex + 1) status is unavailable (N/A)."
        }
        if slot.isActive {
            return "Slot \(selectedSlotIndex + 1) (A\(selectedSlotIndex + 1)) is already loaded. Use Unload to retract it."
        }
        if slot.isEmptySlot || slot.status == 0 {
            return "Slot \(selectedSlotIndex + 1) (A\(selectedSlotIndex + 1)) is empty."
        }
        return "Slot \(selectedSlotIndex + 1) (A\(selectedSlotIndex + 1)) is on standby. Click Load to feed it."
    }

    private func slotColor(_ index: Int) -> Color {
        guard printer.isPrinterConnected, let slot = slotsByIndex[index] else {
            return Color.gray.opacity(0.35)
        }
        if slot.isEmptySlot { return Color.gray.opacity(0.28) }
        return colorFromHex(slot.colorHex)
    }

    private func slotMaterialLabel(_ index: Int) -> String {
        guard printer.isPrinterConnected, let slot = slotsByIndex[index] else {
            return "N/A"
        }
        return slot.shortLabel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header row
            HStack {
                Text("CANVAS · 4-SLOT FILAMENT")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)
                Spacer()
                Button(action: { printer.refreshCanvasStatus() }) {
                    Image(systemName: "viewfinder.circle")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Refresh / scan CANVAS 4-slot status")
            }

            // Visual 4-Spool CANVAS Graphic (matching Elegoo Centauri Carbon 2 layout)
            CanvasDiagramView(
                isConnected: printer.isPrinterConnected,
                slotsByIndex: slotsByIndex,
                activeTrayId: printer.status.activeTrayId,
                selectedSlotIndex: $selectedSlotIndex
            )

            // Selected Slot Detail Bar
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Slot \(selectedSlotIndex + 1) (A\(selectedSlotIndex + 1))")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if printer.isPrinterConnected, let slot = selectedSlot {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(slot.isEmptySlot ? Color.gray.opacity(0.4) : colorFromHex(slot.colorHex))
                                .frame(width: 9, height: 9)
                            Text(slot.displayName)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.primary)
                        }
                    } else {
                        Text("N/A")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    if printer.isPrinterConnected, let slot = selectedSlot {
                        Text(slot.statusLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(slot.statusColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(slot.statusColor.opacity(0.16), in: Capsule())

                        if !slot.brand.isEmpty {
                            Text(slot.brand)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        if let minT = slot.minTemp, let maxT = slot.maxTemp {
                            Text("\(minT)–\(maxT)°C")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text("Status: N/A")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))

            // Load / Unload / Edit Action Row (strict state guards)
            HStack(spacing: 8) {
                Button(action: { printer.loadCanvasSlot(selectedSlotIndex) }) {
                    Text("Load")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!canLoadSelected)
                .help(canLoadSelected ? "Load Slot \(selectedSlotIndex + 1) into toolhead" : actionHintText)

                Button(action: { printer.unloadCanvasSlot(selectedSlotIndex) }) {
                    Text("Unload")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(!canUnloadSelected)
                .help(canUnloadSelected ? "Unload Slot \(selectedSlotIndex + 1) from toolhead" : actionHintText)

                Button(action: { showEditor = true }) {
                    Text("Edit")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .popover(isPresented: $showEditor, arrowEdge: .bottom) {
                    FilamentEditorPopover(
                        printer: printer,
                        slotIndex: selectedSlotIndex,
                        existing: selectedSlot,
                        isPresented: $showEditor
                    )
                }
            }

            Text(actionHintText)
                .font(.caption2)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider().opacity(0.28)

            // All 4 Slots Status Overview
            VStack(alignment: .leading, spacing: 8) {
                Text("ALL SLOTS STATUS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(.secondary)

                VStack(spacing: 6) {
                    ForEach(0..<4, id: \.self) { idx in
                        let slot = printer.isPrinterConnected ? slotsByIndex[idx] : nil
                        let isSelected = selectedSlotIndex == idx
                        Button(action: { selectedSlotIndex = idx }) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(slot.map { $0.isEmptySlot ? Color.gray.opacity(0.35) : colorFromHex($0.colorHex) } ?? Color.gray.opacity(0.3))
                                    .frame(width: 10, height: 10)
                                Text("A\(idx + 1)")
                                    .font(.caption.weight(.semibold))
                                    .frame(width: 22, alignment: .leading)
                                Text(slot?.displayName ?? "N/A")
                                    .font(.caption)
                                    .foregroundColor(.primary)
                                if let br = slot?.brand, !br.isEmpty {
                                    Text("· \(br)")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(slot?.statusLabel ?? "N/A")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(slot?.statusColor ?? .secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background((slot?.statusColor ?? .secondary).opacity(0.14), in: Capsule())
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(isSelected ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.28)

            // Auto-Refill Toggle (method 2004)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-Refill")
                        .font(.callout)
                    Text("Automatically switch to an identical backup spool when empty")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if let autoRefill = printer.status.autoRefill, printer.isPrinterConnected {
                    Toggle("", isOn: Binding(
                        get: { autoRefill },
                        set: { printer.setAutoRefill($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                } else {
                    Text("N/A")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .disabled(!printer.isPrinterConnected)
        .opacity(printer.isPrinterConnected ? 1.0 : 0.45)
    }
}

// MARK: - Visual 4-Spool CANVAS Diagram

struct CanvasDiagramView: View {
    let isConnected: Bool
    let slotsByIndex: [Int: FilamentSlot]
    let activeTrayId: Int?
    @Binding var selectedSlotIndex: Int

    private func spoolColor(_ idx: Int) -> Color {
        guard isConnected, let s = slotsByIndex[idx], !s.isEmptySlot else {
            return Color.gray.opacity(0.32)
        }
        return colorFromHex(s.colorHex)
    }

    private func spoolLabel(_ idx: Int) -> String {
        guard isConnected, let s = slotsByIndex[idx] else {
            return "N/A"
        }
        return s.shortLabel
    }

    private var activeTubeColor: Color {
        if let active = activeTrayId, active >= 0 && active < 4 {
            return spoolColor(active)
        }
        return Color.secondary.opacity(0.35)
    }

    var body: some View {
        VStack(spacing: 10) {
            // Top PTFE tube + Hub + Toolhead indicator
            HStack(alignment: .center, spacing: 0) {
                Spacer().frame(width: 48)

                // 4-port CANVAS hub
                VStack(spacing: 3) {
                    HStack(spacing: 8) {
                        ForEach(0..<4, id: \.self) { i in
                            let isLoaded = isConnected && activeTrayId == i
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(isLoaded ? spoolColor(i) : Color.secondary.opacity(0.35))
                                .frame(width: 3, height: 10)
                        }
                    }
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.primary.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(Color.primary.opacity(0.22), lineWidth: 1)
                        )
                        .frame(width: 68, height: 18)
                        .overlay(
                            Text("CANVAS")
                                .font(.system(size: 7.5, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(.secondary)
                        )
                }

                // Tube from hub to toolhead
                Rectangle()
                    .fill(activeTubeColor)
                    .frame(height: 3)
                    .frame(maxWidth: .infinity)
                    .offset(y: -8)

                // Toolhead icon
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.primary.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(Color.primary.opacity(0.25), lineWidth: 1)
                        )
                        .frame(width: 28, height: 34)
                        .overlay(
                            Circle()
                                .fill(activeTubeColor)
                                .frame(width: 11, height: 11)
                        )
                    Text(activeTrayId != nil && activeTrayId! >= 0 && isConnected ? "A\(activeTrayId! + 1)" : "N/A")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.trailing, 12)
            }

            // 2x2 Spool Grid matching ElegooSlicer: Left column [1, 2], Right column [4, 3]
            HStack(spacing: 18) {
                VStack(spacing: 14) {
                    SpoolButton(
                        slotNumber: 1,
                        label: spoolLabel(0),
                        color: spoolColor(0),
                        isSelected: selectedSlotIndex == 0,
                        isLoaded: isConnected && activeTrayId == 0,
                        badgeOnLeft: true
                    ) { selectedSlotIndex = 0 }

                    SpoolButton(
                        slotNumber: 2,
                        label: spoolLabel(1),
                        color: spoolColor(1),
                        isSelected: selectedSlotIndex == 1,
                        isLoaded: isConnected && activeTrayId == 1,
                        badgeOnLeft: true
                    ) { selectedSlotIndex = 1 }
                }

                VStack(spacing: 14) {
                    SpoolButton(
                        slotNumber: 4,
                        label: spoolLabel(3),
                        color: spoolColor(3),
                        isSelected: selectedSlotIndex == 3,
                        isLoaded: isConnected && activeTrayId == 3,
                        badgeOnLeft: false
                    ) { selectedSlotIndex = 3 }

                    SpoolButton(
                        slotNumber: 3,
                        label: spoolLabel(2),
                        color: spoolColor(2),
                        isSelected: selectedSlotIndex == 2,
                        isLoaded: isConnected && activeTrayId == 2,
                        badgeOnLeft: false
                    ) { selectedSlotIndex = 2 }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }
}

struct SpoolButton: View {
    let slotNumber: Int
    let label: String
    let color: Color
    let isSelected: Bool
    let isLoaded: Bool
    let badgeOnLeft: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if badgeOnLeft {
                    slotBadge
                }

                ZStack {
                    // Outer spool ring
                    Circle()
                        .fill(color)
                        .frame(width: 64, height: 64)
                        .overlay(
                            Circle()
                                .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.35), lineWidth: isSelected ? 2.5 : 1)
                        )
                        .shadow(color: isSelected ? Color.accentColor.opacity(0.45) : .clear, radius: 4)

                    // Center hub hole
                    Circle()
                        .fill(Color(NSColor.windowBackgroundColor).opacity(0.85))
                        .frame(width: 22, height: 22)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.25), lineWidth: 1)
                        )

                    // Material text at bottom of spool
                    Text(label)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.7), radius: 1.5, x: 0, y: 1)
                        .offset(y: 20)

                    // Loaded dot indicator
                    if isLoaded {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                            .offset(x: 22, y: -22)
                    }
                }

                if !badgeOnLeft {
                    slotBadge
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var slotBadge: some View {
        Text("\(slotNumber)")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(isSelected ? .white : .secondary)
            .frame(width: 22, height: 22)
            .background(isSelected ? Color.accentColor : Color.primary.opacity(0.10), in: Circle())
    }
}

// MARK: - Filament Slot Editor Popover (method 2003)

struct FilamentEditorPopover: View {
    @ObservedObject var printer: PrinterViewModel
    let slotIndex: Int
    let existing: FilamentSlot?
    @Binding var isPresented: Bool

    @State private var brand: String = "ELEGOO"
    @State private var filamentType: String = "PLA"
    @State private var filamentName: String = "PLA"
    @State private var colorHex: String = "#16803C"
    @State private var minTemp: Int = 190
    @State private var maxTemp: Int = 230

    private let materialPresets: [(type: String, min: Int, max: Int)] = [
        ("PLA", 190, 230),
        ("PLA+", 200, 230),
        ("PETG", 230, 250),
        ("ABS", 240, 270),
        ("ASA", 240, 270),
        ("TPU", 210, 230),
        ("PA-CF", 270, 300)
    ]

    private let colorSwatches: [String] = [
        "#16803C", "#1F2937", "#F8FAFC", "#DC2626",
        "#2563EB", "#EAB308", "#EA580C", "#7C3AED", "#64748B"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit Slot \(slotIndex + 1) (A\(slotIndex + 1))")
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text("Material Type").font(.caption).foregroundColor(.secondary)
                Picker("", selection: $filamentType) {
                    ForEach(materialPresets, id: \.type) { preset in
                        Text(preset.type).tag(preset.type)
                    }
                }
                .labelsHidden()
                .onChange(of: filamentType) { newType in
                    if let p = materialPresets.first(where: { $0.type == newType }) {
                        minTemp = p.min
                        maxTemp = p.max
                        if filamentName.isEmpty || materialPresets.contains(where: { $0.type == filamentName }) {
                            filamentName = newType
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Brand").font(.caption).foregroundColor(.secondary)
                    TextField("ELEGOO", text: $brand)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name").font(.caption).foregroundColor(.secondary)
                    TextField("PLA", text: $filamentName)
                        .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Color").font(.caption).foregroundColor(.secondary)
                HStack(spacing: 6) {
                    ForEach(colorSwatches, id: \.self) { hex in
                        Button(action: { colorHex = hex }) {
                            Circle()
                                .fill(colorFromHex(hex))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(colorHex.uppercased() == hex.uppercased() ? Color.accentColor : Color.white.opacity(0.3), lineWidth: colorHex.uppercased() == hex.uppercased() ? 2.5 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                TextField("#16803C", text: $colorHex)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Min Temp").font(.caption).foregroundColor(.secondary)
                    Stepper("\(minTemp)°C", value: $minTemp, in: 150...320, step: 5)
                        .monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Max Temp").font(.caption).foregroundColor(.secondary)
                    Stepper("\(maxTemp)°C", value: $maxTemp, in: 150...320, step: 5)
                        .monospacedDigit()
                }
            }

            HStack {
                Button("Cancel") { isPresented = false }
                Spacer()
                Button("Save to Printer") {
                    printer.setCanvasFilamentInfo(
                        slot: slotIndex,
                        brand: brand,
                        type: filamentType,
                        name: filamentName,
                        colorHex: colorHex,
                        minTemp: minTemp,
                        maxTemp: maxTemp
                    )
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear {
            if let existing, !existing.isEmptySlot {
                brand = existing.brand.isEmpty ? "ELEGOO" : existing.brand
                filamentType = existing.filamentType.isEmpty ? "PLA" : existing.filamentType
                filamentName = existing.material.isEmpty ? filamentType : existing.material
                colorHex = existing.colorHex.isEmpty ? "#16803C" : existing.colorHex
                minTemp = existing.minTemp ?? 190
                maxTemp = existing.maxTemp ?? 230
            }
        }
    }
}
