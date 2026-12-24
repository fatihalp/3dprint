import SwiftUI

/// Follows the test print: what to look at in every step, with the camera picture taken when the step ended.
struct TestPrintCard: View {
    @ObservedObject var test: TestPrintViewModel
    @State private var openPhoto: TestPrintViewModel.Photo?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            header
            if let message = test.activity.message {
                HStack(spacing: Spacing.xs) {
                    ProgressView().controlSize(.small)
                    Text(message).font(.callout).monospacedDigit()
                    Spacer()
                    if test.canCancel { Button("Vazgeç") { test.cancel() }.controlSize(.small) }
                }
                Text("A\(test.slot + 1) yuvasından basılacak. Kameradan bakın: tabla boş ve temiz olmalı.").font(.caption).foregroundStyle(.secondary)
            } else if let error = test.errorMessage {
                notice(error, tone: .critical)
            } else {
                if let warning = test.slotWarning { notice(warning, tone: .warning) }
                ForEach(TestPart.Step.allCases) { row($0) }
            }
        }
        .card()
        .sheet(item: $openPhoto) { PhotoSheet(photo: $0) }
    }

    private var header: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            if !test.isBusy { IconButton(systemImage: "xmark", label: "Test sonucunu kapat") { test.dismiss() } }
        }
    }

    private var title: String {
        switch test.activity {
        case .finished: return "Test baskısı bitti"
        case .stopped: return "Test baskısı durduruldu"
        case .idle where test.errorMessage != nil: return "Test baskısı başlamadı"
        default: return "Test baskısı"
        }
    }

    private func notice(_ text: String, tone: Tone) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(tone.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ step: TestPart.Step) -> some View {
        let isDone = test.completedSteps.contains(step), isCurrent = test.currentStep == step
        return HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: isDone ? "circle.fill" : isCurrent ? "circle.dotted.circle" : "circle")
                .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                .accessibilityLabel(isDone ? "Basıldı" : isCurrent ? "Basılıyor" : "Bekliyor")
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).font(.callout.weight(.medium))
                if isDone || isCurrent {
                    Text(step.advice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if let photo = test.photos[step] {
                Button { openPhoto = photo } label: {
                    Image(nsImage: photo.image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 96, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm - 2, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Büyüt")
                .accessibilityLabel("\(step.title) fotoğrafını büyüt")
            }
        }
        .opacity(isDone || isCurrent ? 1 : 0.5)
    }
}

private struct PhotoSheet: View {
    let photo: TestPrintViewModel.Photo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            SheetHeader(title: photo.step.title, subtitle: "\(photo.cameraName) · \(Format.clockWithSeconds(photo.takenAt))") {
                Button("Bitti") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(photo.step.advice).font(.callout).foregroundStyle(.secondary)
            ZoomableImage(image: photo.image)
                .frame(width: 960, height: 540)
                .background(Surface.canvas)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .padding(Spacing.lg)
    }
}
