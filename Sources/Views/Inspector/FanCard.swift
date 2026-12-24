import SwiftUI

struct FanCard: View {
    @ObservedObject var printer: PrinterViewModel

    var body: some View {
        let fans = printer.status.fans
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Fanlar").font(.headline)
            FanSlider(label: "Parça", purpose: "Basılan parçayı soğutur", speed: fans.model) { printer.perform(.setFans(model: $0)) }
            FanSlider(label: "Yan", purpose: "Yandan ek soğutma", speed: fans.aux) { printer.perform(.setFans(aux: $0)) }
            FanSlider(label: "Kasa", purpose: "Kabindeki sıcak havayı dışarı atar", speed: fans.chassis) { printer.perform(.setFans(case: $0)) }
            if printer.hasActiveJob {
                Text("Baskı sürerken dosya bu hızları yeniden değiştirebilir.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

/// Shows the real speed. The command is sent once, when the slider is released.
private struct FanSlider: View {
    private static let step = 5.0
    private static let answerTime = Duration.seconds(4)

    let label: String
    let purpose: String
    let speed: Int?
    let onSet: (Int) -> Void

    @State private var chosen: Double?
    @State private var isDragging = false

    private var shown: Double { chosen ?? Double(speed ?? 0) }

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Text(label).frame(width: 44, alignment: .leading)
            Slider(value: Binding(get: { shown }, set: { chosen = ($0 / Self.step).rounded() * Self.step }), in: 0...100) {
                Text("\(label) fanı")
            } onEditingChanged: { isEditing in
                isDragging = isEditing
                if !isEditing, let chosen { onSet(Int(chosen)) }
            }
            .labelsHidden()
            Text(speed == nil ? Format.unavailable : shown == 0 ? "Kapalı" : "%\(Int(shown))")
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
