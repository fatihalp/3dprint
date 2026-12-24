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
                if let sliced = job.sliced { SliceSummary(report: sliced.report) }
                if let settings = Binding($job.settings) {
                    SettingsCard(settings: settings, filament: job.filament, geometry: job.geometry, isEditing: $isEditing)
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

    private var dropArea: some View {
        VStack(spacing: Spacing.md) {
            Image(systemName: "cube.transparent").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(isDropTargeted ? Color.accentColor : .secondary)
            VStack(spacing: Spacing.xxs) {
                Text("Dosyayı buraya bırakın").font(.title3.weight(.semibold))
                Text("STL, OBJ, 3MF veya G-code").font(.callout).foregroundStyle(.secondary)
            }
            Button("Dosya seç") { isChoosingFile = true }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .background(isDropTargeted ? Surface.selection : Surface.card, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    private var fileRow: some View {
        HStack {
            Text(job.fileName ?? "").font(.headline).lineLimit(1).truncationMode(.middle)
            Spacer()
            IconButton(systemImage: "xmark", label: "Dosyayı kapat") { job.clear() }
        }
    }

    private var progress: some View {
        JobProgressBlock(status: printer.status, isPaused: printer.phase.isPaused, percentFont: .system(size: 36, weight: .light, design: .rounded)).card()
    }

    /// A print whose file is not on this Mac, for example one started on the printer's screen.
    private var runningJob: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                JobThumbnail(image: printer.jobThumbnail, isLoading: false, size: 72)
                VStack(alignment: .leading, spacing: 2) {
                    Text(printer.status.filename ?? "Süren baskı").font(.headline).lineLimit(2).truncationMode(.middle)
                    Text("Dosyası bu Mac'te bulunamadı.").font(.callout).foregroundStyle(.secondary)
                }
            }
            JobProgressBlock(status: printer.status, isPaused: printer.phase.isPaused, percentFont: .system(size: 36, weight: .light, design: .rounded))
        }
        .card()
    }

    private var goalPicker: some View {
        SegmentBar(label: "Amaç", segments: PrintGoal.allCases.map { .init(value: $0, title: $0.title) }, selection: job.goal, onSelect: job.choose(goal:))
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
                } label: { Label("Yapay zeka ile iyileştir", systemImage: "sparkles") }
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
            Text("\(provider.title) bu bilgileri alacak").font(.headline)
            Text("Yalnız aşağıdaki sayılar gider. Dosya, dosya adı ve yazıcı bilgisi gitmez.").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                CodeBlock(text: job.aiQuestion ?? "")
            }
            .frame(height: 240)
            Button("Gönder") {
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
                Text(job.activity.message ?? (job.sliced == nil ? "Dilimle" : "Yazdır"))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(job.isBusy || (job.sliced == nil ? job.geometry?.fitsBed != true : job.blocker != nil))
        .confirmationDialog("Baskı başlasın mı?", isPresented: $isConfirmingPrint) {
            Button("Yazdır") { job.print(onStarted: onStarted) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text(confirmation)
        }
    }

    private var confirmation: String {
        let slot = job.tray.map { "A\($0.id + 1) yuvasındaki makara gerçekten \($0.displayName) mı?" } ?? ""
        let report = job.sliced?.report
        return "Tabla boş ve temiz mi? \(slot)\n\(Format.turkishDuration(report?.seconds ?? 0)), \(Int((report?.grams ?? 0).rounded())) g. Tabla ölçümü kapalı."
    }
}

private struct SliceSummary: View {
    let report: GcodeReport

    var body: some View {
        HStack {
            Metric(label: "Süre", value: Format.turkishDuration(report.seconds))
            Spacer()
            Metric(label: "Filament", value: "\(Int(report.grams.rounded())) g")
            Spacer()
            Metric(label: "Katman", value: "\(report.layers.count)")
            Spacer()
            Metric(label: "Destek", value: report.hasSupport ? "Var" : "Yok")
        }
        .card()
    }
}

/// Settings of a ready G-code file, which can be read but not changed.
private struct GcodeSettings: View {
    let report: GcodeReport

    var body: some View {
        SettingsGrid(items: [
            ("Malzeme", report.material ?? Format.unavailable),
            ("Tabla yüzü", report.plate == PrinterBed.plateName ? "Dokulu PEI (A)" : report.plate ?? Format.unavailable),
            ("Nozul", report.nozzleTemperature.map { "\($0) °C" } ?? Format.unavailable),
            ("Tabla", report.bedTemperature.map { "\($0) °C" } ?? Format.unavailable),
            ("Katman", report.layerHeight.map { "\($0) mm" } ?? Format.unavailable),
            ("Duvar", report.walls ?? Format.unavailable),
            ("Dolgu", report.infill.map { "%" + $0.replacingOccurrences(of: "%", with: "") } ?? Format.unavailable),
            ("Tabla ölçümü", "Kapalı")
        ])
        .card()
    }
}

struct SettingsGrid: View {
    let items: [(String, String)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: Spacing.sm) {
            ForEach(items, id: \.0) { label, value in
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
