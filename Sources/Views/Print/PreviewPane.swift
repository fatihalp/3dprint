import SwiftUI

struct PreviewPane: View {
    @ObservedObject var job: PrintJobViewModel
    let slotColor: String
    @StateObject private var camera = PreviewCamera()

    private var layers: [PathLayer] { job.sliced?.report.layers ?? [] }

    private var partColor: NSColor { slotColor.isEmpty ? .systemOrange : NSColor(Color(hex: slotColor)) }

    var body: some View {
        BedSceneView(
            model: job.placedModel, color: partColor, layers: layers, layersID: job.sliced?.id, visibleLayer: job.visibleLayer,
            hiddenKinds: job.hiddenKinds, camera: camera
        )
        .accessibilityLabel("Bed preview")
        .ignoresSafeArea()
        .overlay(alignment: .topTrailing) { legend.padding(.top, 40).padding(.trailing, Spacing.sm) }
        .overlay(alignment: .bottom) {
            VStack(alignment: .trailing, spacing: Spacing.xs) {
                zoomButtons
                controls.frame(maxWidth: .infinity)
            }
            .padding(Spacing.md)
        }
        .overlay { if let message = job.activity.message, layers.isEmpty { ProgressView(message).padding().glassEffect(in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous)) } }
    }

    private var zoomButtons: some View {
        VStack(spacing: 0) {
            IconButton(systemImage: "plus", label: "Zoom in") { camera.zoomIn() }
            IconButton(systemImage: "minus", label: "Zoom out") { camera.zoomOut() }
            IconButton(systemImage: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", label: "Fit") { camera.fit() }
        }
        .padding(2)
        .glassEffect(in: Capsule())
    }

    @ViewBuilder
    private var legend: some View {
        if !layers.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ForEach(PathKind.allCases.filter { $0 != .other }, id: \.self) { kind in
                    let isHidden = job.hiddenKinds.contains(kind)
                    Button { job.hiddenKinds.formSymmetricDifference([kind]) } label: {
                        HStack(spacing: Spacing.xs) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: kind.swatch)).frame(width: 12, height: 12)
                            Text(kind.title)
                            Spacer(minLength: Spacing.xs)
                            Image(systemName: isHidden ? "eye.slash" : "eye").foregroundStyle(.secondary)
                        }
                        .font(.caption)
                        .opacity(isHidden ? 0.45 : 1)
                        .frame(height: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(kind.title)
                    .accessibilityValue(isHidden ? "Hidden" : "Visible")
                }
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
            .frame(width: 148)
            .glassEffect(in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }

    @ViewBuilder
    private var controls: some View {
        if layers.count > 1 {
            HStack(spacing: Spacing.sm) {
                Text("Layer").font(.callout)
                Slider(value: Binding(get: { Double(job.visibleLayer) }, set: { job.visibleLayer = Int($0) }), in: 1...Double(layers.count)) { Text("Layer") }.labelsHidden()
                    .accessibilityLabel("Layer")
                Text("\(job.visibleLayer) / \(layers.count)").font(.callout).monospacedDigit().frame(width: 84, alignment: .trailing)
            }
            .padding(Spacing.sm)
            .glassEffect(in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        } else if job.model != nil {
            HStack(spacing: Spacing.sm) {
                if let size = job.geometry?.size {
                    Text(String(format: "%.0f × %.0f × %.0f mm", size.x, size.y, size.z)).font(.callout).monospacedDigit()
                }
                Menu("Turn") {
                    Button("Tip forward") { job.rotate(about: .x) }
                    Button("Tip sideways") { job.rotate(about: .y) }
                    Button("Turn on the bed") { job.rotate(about: .z) }
                }
                .fixedSize()
                .disabled(job.isBusy)
            }
            .padding(Spacing.sm)
            .glassEffect(in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }
}
