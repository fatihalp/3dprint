import SwiftUI

struct SectionHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title) { EmptyView() }
    }
}

struct StatusPill: View {
    let text: String
    var tone: Tone = .neutral

    var body: some View {
        HStack(spacing: Spacing.xxs + 2) {
            Circle().fill(tone.color).frame(width: 7, height: 7)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct Banner: View {
    let tone: Tone
    let systemImage: String
    let title: String
    var message: String?
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title).font(.callout.weight(.semibold))
                if let message {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Spacing.xs)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.bordered).controlSize(.small)
            }
        }
        .card(padding: Spacing.sm)
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(tone.color.opacity(0.28), lineWidth: 0.75)
        }
        .accessibilityElement(children: .contain)
    }
}

struct Metric: View {
    let label: LocalizedStringKey
    let value: String
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(value).font(.system(.title3, design: .rounded).weight(.medium)).monospacedDigit().lineLimit(1)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct SlotPicker: View {
    let status: PrinterStatus
    let selection: Int?
    var requiresFilament = false
    let onSelect: (Int) -> Void
    @State private var hoveredSlot: Int?

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(PrinterLimits.canvasSlots, id: \.self) { index in
                let slot = status.slot(index)
                let isDisabled = requiresFilament && slot?.isEmpty != false
                let isSelected = selection == index
                let isHovered = hoveredSlot == index && !isDisabled
                let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                Button { onSelect(index) } label: {
                    VStack(spacing: Spacing.xs) {
                        Circle()
                            .fill(slot.map { $0.isEmpty ? .clear : Color(hex: $0.colorHex) } ?? .clear)
                            .strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: slot?.isEmpty == false ? [] : [3, 3]))
                            .frame(width: 22, height: 22)
                        VStack(spacing: 1) {
                            Text("A\(index + 1)").font(.callout.weight(.medium))
                            Text(slot?.shortLabel ?? Format.unavailable).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.sm)
                    .background(isSelected ? Surface.selection : isHovered ? Surface.hover : Surface.card, in: shape)
                    .overlay(shape.strokeBorder(isSelected ? Color.accentColor.opacity(0.55) : Surface.border, lineWidth: isSelected ? 1 : 0.5))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.5 : 1)
                .onHover { hoveredSlot = $0 ? index : (hoveredSlot == index ? nil : hoveredSlot) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Slot A\(index + 1), \(slot?.displayName ?? String(localized: "Unknown material"))")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

struct ValueRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().textSelection(.enabled)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

struct ToggleRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    let value: Bool?
    let onChange: @MainActor @Sendable (Bool) -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if let value {
                Toggle(title, isOn: Binding(get: { value }, set: onChange))
                    .toggleStyle(.switch)
                    .labelsHidden()
            } else {
                Text(Format.unavailable).foregroundStyle(.secondary)
            }
        }
    }
}

struct LabeledField<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            content
        }
    }
}

struct IconButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    var isDisabled = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout.weight(.medium))
                .frame(width: 28, height: 28)
                .background(isHovering && !isDisabled ? Surface.control : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.35 : 1)
        .help(label)
        .accessibilityLabel(label)
        .onHover { isHovering = $0 }
    }
}

struct CopyButton: View {
    let title: LocalizedStringKey
    let text: String
    @State private var didCopy = false

    var body: some View {
        Button {
            Pasteboard.copy(text)
            didCopy = true
            Task {
                try? await Task.sleep(for: .seconds(1.8))
                didCopy = false
            }
        } label: {
            Label(didCopy ? "Copied" : title, systemImage: didCopy ? "checkmark" : "doc.on.doc")
        }
        .contentTransition(.symbolEffect(.replace))
    }
}

struct SheetHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title2.weight(.semibold))
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
            accessory
        }
    }
}

struct CodeBlock: View {
    let text: String
    var tint = Color.primary.opacity(0.85)

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(tint)
            .textSelection(.enabled)
            .padding(Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Surface.canvas, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }
}

struct SegmentBar<Value: Hashable>: View {
    struct Segment: Identifiable {
        let value: Value
        let title: String
        var detail: String?
        var id: Value { value }
    }

    let label: LocalizedStringKey
    let segments: [Segment]
    let selection: Value
    let onSelect: (Value) -> Void
    @State private var hovered: Value?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(segments) { segment in
                let isSelected = segment.value == selection
                let isHovered = hovered == segment.value && !isSelected
                Button { if !isSelected { onSelect(segment.value) } } label: {
                    VStack(spacing: 1) {
                        Text(segment.title).font(.callout.weight(isSelected ? .semibold : .regular))
                        if let detail = segment.detail { Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(isSelected ? Color.white.opacity(0.14) : isHovered ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: Radius.sm - 2, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? segment.value : (hovered == segment.value ? nil : hovered) }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Surface.border, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
