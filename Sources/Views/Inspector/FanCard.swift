import SwiftUI

struct FanCard: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        let fans = printer.status.fans
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Fans").font(.headline)
            FanSlider(label: "Part", purpose: "Cools the printed part", speed: fans.model) { printer.perform(.setFans(model: $0)) }
            FanSlider(label: "Side", purpose: "Extra cooling from the side", speed: fans.aux) { printer.perform(.setFans(aux: $0)) }
            FanSlider(label: "Case", purpose: "Blows hot air out of the chamber", speed: fans.chassis) { printer.perform(.setFans(case: $0)) }
            if printer.hasActiveJob {
                Text("The file may change these speeds again while printing.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

private struct FanSlider: View {
    private static let step = 5.0
    private static let answerTime = Duration.seconds(4)

    let label: LocalizedStringKey
    let purpose: LocalizedStringKey
    let speed: Int?
    let onSet: (Int) -> Void

    @State private var chosen: Double?
    @State private var isDragging = false

    private var shown: Double { chosen ?? Double(speed ?? 0) }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Text(label).frame(width: 44, alignment: .leading)
            Slider(value: Binding(get: { shown }, set: { chosen = ($0 / Self.step).rounded() * Self.step }), in: 0...100) {
                Text("\(Text(label)) fan")
            } onEditingChanged: { isEditing in
                isDragging = isEditing
                if !isEditing, let chosen { onSet(Int(chosen)) }
            }
            .labelsHidden()
            Text(speed == nil ? Format.unavailable : shown == 0 ? String(localized: "Off") : Format.percent(Int(shown)))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
        }
        .font(.callout)
        .disabled(speed == nil)
        .help(purpose)
        .onChange(of: speed) { if !isDragging { chosen = nil } }
        .task(id: isDragging) {
            guard !isDragging, chosen != nil, (try? await Task.sleep(for: Self.answerTime)) != nil else { return }
            chosen = nil
        }
    }
}
