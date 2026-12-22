import SwiftUI

struct SectionHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

struct StatusPill: View {
    let text: String
    var tone: Tone = .neutral
    var systemImage: String?

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            if let systemImage {
                Image(systemName: systemImage).imageScale(.small)
            } else {
                Circle().fill(tone.color).frame(width: 6, height: 6)
            }
            Text(text).font(.caption.weight(.semibold))
        }
        .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
        .padding(.horizontal, Spacing.xs)
        .padding(.vertical, Spacing.xxs)
        .background(tone.color.opacity(0.14), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

struct Banner: View {
    let tone: Tone
    let systemImage: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Spacing.xs)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(tone, padding: Spacing.sm)
        .accessibilityElement(children: .contain)
    }
}

struct ValueRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String?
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
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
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
    let label: String
    var isDisabled = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.callout.weight(.medium))
                .frame(width: 28, height: 28)
                .background(isHovering && !isDisabled ? Color.white.opacity(0.14) : .clear, in: Circle())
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
    let title: String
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
    let systemImage: String
    let title: String
    let subtitle: String
    var tone: Tone = .info
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .font(.title2.weight(.semibold))
                .foregroundStyle(tone.color)
                .frame(width: 44, height: 44)
                .background(tone.color.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.md))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            accessory
        }
    }
}
