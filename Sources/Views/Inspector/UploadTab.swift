import SwiftUI
import UniformTypeIdentifiers

struct UploadTab: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var upload: UploadViewModel
    @State private var isDropTargeted = false
    @State private var isChoosingFile = false

    private static let gcodeTypes: [UTType] = [UTType(filenameExtension: "gcode")].compactMap { $0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            fileArea
                .dropDestination(for: URL.self, action: { urls, _ in
                    guard printer.isConnected, let url = urls.first else { return false }
                    upload.select(url)
                    return true
                }, isTargeted: { isDropTargeted = $0 })

            VStack(alignment: .leading, spacing: Spacing.sm) {
                SectionHeader("Print options")
                HStack {
                    Text("CANVAS slot").font(.callout)
                    Spacer()
                    Picker("CANVAS slot", selection: $upload.options.slot) {
                        ForEach(PrinterLimits.canvasSlots, id: \.self) { Text("A\($0 + 1)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
                ToggleRow(title: "Auto bed leveling", subtitle: "Recommended off", value: upload.options.autoBedLeveling) {
                    upload.options.autoBedLeveling = $0
                }
                ToggleRow(title: "Start immediately", value: upload.startImmediately) { upload.startImmediately = $0 }
            }

            Button { upload.upload() } label: {
                HStack(spacing: Spacing.xs) {
                    if upload.progress.isBusy { ProgressView().controlSize(.small) }
                    Text(upload.startImmediately ? "Upload & Print" : "Upload to Printer")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(upload.file == nil || upload.progress.isBusy || upload.isInspecting)

            if let message = upload.progress.message {
                Label(message, systemImage: upload.progress.isError ? "exclamationmark.triangle.fill" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(upload.progress.isError ? Color.red : Color.secondary)
            }
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: Self.gcodeTypes) { result in
            if case .success(let url) = result { upload.select(url) }
        }
    }

    @ViewBuilder
    private var fileArea: some View {
        if let file = upload.file {
            HStack(spacing: Spacing.sm) {
                JobThumbnail(image: file.thumbnail, isLoading: upload.isInspecting)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name).font(.callout.weight(.medium)).lineLimit(2).truncationMode(.middle)
                    if let size = file.sizeDescription {
                        Text(size).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { upload.clear() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Remove file")
                .accessibilityLabel("Remove selected file")
            }
            .card(padding: Spacing.sm)
        } else {
            VStack(spacing: Spacing.xs) {
                Image(systemName: "arrow.up.doc")
                    .font(.title)
                    .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
                Text("Drop a .gcode file").font(.callout.weight(.medium))
                Button("Choose file…") { isChoosingFile = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.lg)
            .background(
                RoundedRectangle(cornerRadius: Radius.md)
                    .strokeBorder(isDropTargeted ? Color.accentColor : Color.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
            .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
        }
    }
}
