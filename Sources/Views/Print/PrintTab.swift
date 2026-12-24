import SwiftUI
import UniformTypeIdentifiers

struct PrintTab: View {
    @ObservedObject var printer: PrinterViewModel
    @ObservedObject var job: PrintJobViewModel
    let onStarted: @MainActor @Sendable () -> Void

    @State private var isDropTargeted = false
    @State private var isChoosingFile = false
    @State private var isEditing = false
    @State private var isConfirmingPrint = false
    @State private var isConfirmingAI = false

    private static let fileTypes = (ModelLoader.extensions + ["gcode"]).compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            if job.hasFile {
                fileRow
                if job.isPrintingShownFile { progress }
                if job.model != nil { goalPicker }
                SlotPicker(status: printer.status, selection: job.slot) { job.choose(slot: $0) }.disabled(job.isBusy)
                summary
                if let settings = Binding($job.settings) {
                    SettingsCard(settings: settings, filament: job.filament, geometry: job.geometry, isEditing: $isEditing).disabled(job.isBusy)
                    advice
                } else if let report = job.sliced?.report {
                    GcodeSettings(report: report)
                }
                if !job.isPrintingShownFile {
                    notice
                    primaryButton
                }
            } else {
                if printer.hasActiveJob { runningJob }
                dropArea
            }
        }
        .dropDestination(for: URL.self, action: { urls, _ in
            guard let url = urls.first, !job.isBusy else { return false }
            job.open(url)
            return true
        }, isTargeted: { isDropTargeted = $0 })
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: Self.fileTypes) { result in
            if case .success(let url) = result { job.open(url) }
        }
    }

    @ViewBuilder
    private var summary: some View {
        if let sliced = job.sliced {
            SliceSummary(report: sliced.report)
        } else if job.activity == .opening || job.activity == .slicing {
            SliceSummary(report: GcodeReport()).skeleton(true)
        }
        if job.activity == .opening && job.settings == nil {
            SettingsGrid.placeholder.card().skeleton(true)
        }
    }

    private var dropArea: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "cube.transparent").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            VStack(spacing: Spacing.xxs) {
                Text("Drop a file here").font(.title3.weight(.semibold))
                Text("STL, OBJ, 3MF or G-code").font(.callout).foregroundStyle(.secondary)
            }
            Button("Choose file") { isChoosingFile = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .background(isDropTargeted ? Surface.selection : Surface.card, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    private var fileRow: some View {
        HStack {
            Text(job.fileName ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer()
            IconButton(systemImage: "xmark", label: "Close file") { job.clear() }
        }
    }

    private var progress: some View {
        JobProgressBlock(status: printer.status, isPaused: printer.phase.isPaused, isCompact: true).card()
    }

    private var runningJob: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                JobThumbnail(image: printer.jobThumbnail, isLoading: false, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text(printer.status.filename ?? String(localized: "Current print")).font(.headline).lineLimit(2).truncationMode(.middle)
                    Text("Its file was not found on this Mac.").font(.callout).foregroundStyle(.secondary)
                }
            }
            JobProgressBlock(status: printer.status, isPaused: printer.phase.isPaused, isCompact: true)
        }
        .card()
    }

    private var goalPicker: some View {
        SegmentBar(label: "Goal", segments: PrintGoal.allCases.map { .init(value: $0, title: $0.title) }, selection: job.goal, onSelect: job.choose(goal:))
        .disabled(job.isBusy)
    }

    private var advice: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if let note = job.aiNote {
                Label(note, systemImage: "sparkles").font(.caption)
            } else {
                ForEach(job.reasons, id: \.self) { Text($0).font(.caption) }
            }
            if let provider = job.aiProvider {
                Button {
                    if provider.isCloud { isConfirmingAI = true } else { job.askAI() }
                } label: { Label("Improve with AI", systemImage: "sparkles") }
                    .buttonStyle(.bordered)
                    .padding(.top, Spacing.xxs)
                    .disabled(job.isBusy)
                    .popover(isPresented: $isConfirmingAI, arrowEdge: .leading) { aiConsent(provider) }
            }
        }
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func aiConsent(_ provider: PrintAI.Provider) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("\(provider.title) will receive this information").font(.headline)
            Text("Only the numbers below are sent. The file, its name and printer data stay here.").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                CodeBlock(text: job.aiQuestion ?? "")
            }
            .frame(height: 240)
            Button("Send") {
                isConfirmingAI = false
                job.askAI()
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.md)
        .frame(width: 380)
    }

    @ViewBuilder
    private var notice: some View {
        if let message = job.errorMessage ?? job.blocker {
            Banner(tone: job.errorMessage == nil ? .warning : .critical, systemImage: "exclamationmark.triangle.fill", title: message)
        }
    }

    private var primaryButton: some View {
        Button {
            if job.sliced == nil { job.slice() } else { isConfirmingPrint = true }
        } label: {
            HStack(spacing: Spacing.xs) {
                if job.isBusy { ProgressView().controlSize(.small) }
                Text(job.activity.message ?? (job.sliced == nil ? String(localized: "Slice") : String(localized: "Print")))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(job.isBusy || (job.sliced == nil ? job.geometry?.fitsBed != true : job.blocker != nil))
        .confirmationDialog("Start printing?", isPresented: $isConfirmingPrint) {
            Button("Print") { job.print(onStarted: onStarted) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmation)
        }
    }

    private var confirmation: String {
        let slot = job.tray.map { String(localized: "Does slot A\($0.id + 1) really hold \($0.displayName)?") } ?? ""
        let report = job.sliced?.report
        return String(localized: "Is the bed empty and clean? \(slot)\n\(Format.duration(report?.seconds ?? 0)), \(Int((report?.grams ?? 0).rounded())) g. Bed leveling is off.")
    }
}

private struct SliceSummary: View {
    let report: GcodeReport

    var body: some View {
        HStack {
            Metric(label: "Time", value: Format.duration(report.seconds))
            Spacer()
            Metric(label: "Filament", value: "\(Int(report.grams.rounded())) g")
            Spacer()
            Metric(label: "Layer", value: "\(report.layers.count)")
            Spacer()
            Metric(label: "Support", value: report.hasSupport ? String(localized: "Yes") : String(localized: "None"))
        }
        .card()
    }
}

private struct GcodeSettings: View {
    let report: GcodeReport

    var body: some View {
        SettingsGrid(items: [
            ("Material", report.material ?? Format.unavailable),
            ("Plate side", report.plate == PrinterBed.plateName ? String(localized: "Textured PEI (A)") : report.plate ?? Format.unavailable),
            ("Nozzle", report.nozzleTemperature.map { "\($0) °C" } ?? Format.unavailable),
            ("Bed", report.bedTemperature.map { "\($0) °C" } ?? Format.unavailable),
            ("Layer", report.layerHeight.map { "\($0) mm" } ?? Format.unavailable),
            ("Walls", report.walls ?? Format.unavailable),
            ("Infill", Format.percent(report.infill.flatMap { Int($0.replacingOccurrences(of: "%", with: "")) })),
            ("Bed leveling", String(localized: "Off"))
        ])
        .card()
    }
}

struct SettingsGrid: View {
    static let placeholder = SettingsGrid(items: Array(repeating: ("Material", Format.unavailable), count: 8))

    let items: [(label: LocalizedStringKey, value: String)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: Spacing.sm) {
            ForEach(items.indices, id: \.self) { index in
                let (label, value) = items[index]
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
