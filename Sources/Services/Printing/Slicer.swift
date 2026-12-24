import Foundation

enum SlicerError: LocalizedError {
    case notInstalled
    case doesNotFit
    case failed(String)
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled: return "ElegooSlicer bulunamadı. Dilimleme için Uygulamalar klasöründe kurulu olmalı."
        case .doesNotFit: return "Model tablaya sığmıyor. Çevirmeyi deneyin."
        case .failed(let reason): return "Dilimleme başarısız: \(reason)"
        case .unexpected(let setting): return "Dilimleyici istenen ayarı uygulamadı: \(setting)"
        }
    }
}

/// ElegooSlicer's own presets for the Centauri Carbon 2 with a 0.4 mm nozzle.
enum SlicerProfiles {
    static let application = URL(fileURLWithPath: "/Applications/ElegooSlicer.app/Contents")
    static let machine = "Elegoo Centauri Carbon 2 0.4 nozzle"
    private static let suffix = " @ECC2"

    private static let files: [String: URL] = {
        let root = application.appending(path: "Resources/profiles/Elegoo")
        let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return Dictionary(found.filter { $0.pathExtension == "json" }.map { ($0.deletingPathExtension().lastPathComponent, $0) }) { first, _ in first }
    }()

    /// The command line does not follow `inherits`, so the chain is merged here.
    static func flattened(_ name: String) throws -> JSONObject {
        guard let url = files[name], let data = try? Data(contentsOf: url), var preset = JSON.object(from: data) else {
            throw files.isEmpty ? SlicerError.notInstalled : SlicerError.failed("\(name) profili yok")
        }
        guard let parent = preset.removeValue(forKey: "inherits") as? String, !parent.isEmpty else { return preset }
        return try flattened(parent).merging(preset) { _, own in own }
    }

    /// Picks the profile by the name on the spool, then by its material type.
    static func filament(for slot: FilamentSlot?) -> FilamentPreset {
        let type = slot.map { baseMaterial($0.filamentType) } ?? ""
        let material = type.isEmpty ? "PLA" : type
        let name = (slot?.material ?? "").replacingOccurrences(of: "ELEGOO ", with: "", options: .caseInsensitive)
        let candidates = [name, slot?.filamentType ?? "", material].filter { !$0.isEmpty }.map { "Elegoo \($0)\(suffix)" }
        let known = candidates.lazy.compactMap { wanted in files.keys.first { $0.caseInsensitiveCompare(wanted) == .orderedSame } }
        let found = known.compactMap(preset).first { baseMaterial($0.material) == material }
        guard var preset = found else { return fallback }
        if slot?.brand.caseInsensitiveCompare("ELEGOO") != .orderedSame {
            preset.isKnownSpool = false
            if preset.isPLA { preset.maximumFlow = min(preset.maximumFlow, unknownPLAFlow) }
        }
        return preset
    }

    private static let unknownPLAFlow = 16.0
    private static var fallback: FilamentPreset {
        FilamentPreset(name: "Elegoo PLA\(suffix)", material: "PLA", nozzle: 210, nozzleRange: 190...240, bed: 60, maximumFlow: unknownPLAFlow, isKnownSpool: false)
    }

    /// "PLA Matte", "PLA+" and "Rapid PLA" are all PLA to the heater.
    static func baseMaterial(_ type: String) -> String {
        let upper = type.uppercased()
        return ["PETG", "PLA", "TPU", "ABS", "ASA", "PAHT", "PET-CF", "PC", "PA"].first { upper.contains($0) } ?? upper
    }

    private static func preset(_ name: String) -> FilamentPreset? {
        guard let values = try? flattened(name) else { return nil }
        func first(_ key: String) -> String { (values[key] as? [String])?.first ?? values.string(key) ?? "" }
        guard let nozzle = Int(first("nozzle_temperature")), let bed = Int(first("textured_plate_temp_initial_layer")) else { return nil }
        let low = Int(first("nozzle_temperature_range_low")) ?? nozzle, high = Int(first("nozzle_temperature_range_high")) ?? nozzle
        return FilamentPreset(
            name: name, material: first("filament_type"), nozzle: nozzle, nozzleRange: min(low, nozzle)...max(high, nozzle),
            bed: bed, maximumFlow: Double(first("filament_max_volumetric_speed")) ?? 0
        )
    }
}

struct SlicedFile: Sendable {
    let url: URL
    let report: GcodeReport
}

/// Runs ElegooSlicer one at a time, because copies running side by side mix up each other's settings.
private actor SlicerQueue {
    static let shared = SlicerQueue()

    private var last: Task<Void, Never>?

    func run(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let previous = last
        let task = Task {
            await previous?.value
            try Task.checkCancellation()
            try await work()
        }
        last = Task { _ = try? await task.value }
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

enum Slicer {
    private static var binary: String { SlicerProfiles.application.appending(path: "MacOS/ElegooSlicer").path }
    private static let output = "plate_1.gcode"

    /// Moves the model to its place on the bed, clear of the reserved corner and with room for the brim.
    static func placed(_ model: Model, brim: Int) throws -> Model {
        let (low, high) = model.bounds
        let size = high - low
        guard size.z <= PrinterBed.height,
              let center = PrinterBed.center(width: size.x + Float(brim) * 2, depth: size.y + Float(brim) * 2) else { throw SlicerError.doesNotFit }
        return model.moved(by: SIMD3(center.x - (low.x + high.x) / 2, center.y - (low.y + high.y) / 2, -low.z))
    }

    static func slice(_ model: Model, settings: PrintSettings, filament: FilamentPreset, goal: PrintGoal) async throws -> SlicedFile {
        let folder = try workFolder()
        let source = folder.appending(path: "model.stl")
        try ModelLoader.write(try placed(model, brim: settings.brimWidth), to: source)

        let machine = try writePreset(SlicerProfiles.machine, ["curr_bed_type": PrinterBed.plateName], to: folder.appending(path: "machine.json"))
        let process = try writePreset(goal.processProfile, settings.processOptions(for: goal), to: folder.appending(path: "process.json"))
        let material = try writePreset(filament.name, settings.filamentOptions(for: filament), to: folder.appending(path: "filament.json"))
        try await run([
            "--load-settings", "\(machine.path);\(process.path)", "--load-filaments", material.path,
            "--arrange", "0", "--orient", "0", "--outputdir", folder.path, "--slice", "0", source.path
        ])

        let raw = folder.appending(path: output)
        guard FileManager.default.fileExists(atPath: raw.path) else { throw SlicerError.failed("G-code oluşmadı") }
        let clean = try GcodeSanitizer.withoutBedLeveling(raw)
        let result = folder.appending(path: "\(PrinterUploader.safeName(model.name))_\(goal.rawValue)_\(filament.material).gcode")
        try FileManager.default.copyItem(at: clean, to: result)
        let report = try GcodeReader.read(result)
        try verify(report, settings: settings, filament: filament)
        return SlicedFile(url: result, report: report)
    }

    static func exportSTL(from project: URL) async throws -> URL {
        let folder = try workFolder()
        try await run(["--export-stl", "--outputdir", folder.path, project.path])
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "stl" } ?? []
        guard found.count < 2 else { throw ModelError.severalObjects(found.count) }
        guard let file = found.first else { throw ModelError.unreadable }
        return file
    }

    private static func run(_ arguments: [String]) async throws {
        guard FileManager.default.isExecutableFile(atPath: binary) else { throw SlicerError.notInstalled }
        do {
            let binary = binary
            try await SlicerQueue.shared.run { _ = try await ProcessRunner.run(binary, arguments: arguments, allowsEmptyOutput: true) }
        } catch let failure as ProcessFailure {
            throw SlicerError.failed(failure.diagnostics.split(separator: "\n").last.map(String.init) ?? "çıkış kodu \(failure.status)")
        }
    }

    private static func verify(_ report: GcodeReport, settings: PrintSettings, filament: FilamentPreset) throws {
        if report.plate != PrinterBed.plateName { throw SlicerError.unexpected("tabla yüzü \(report.plate ?? "?")") }
        if report.bedTemperature != settings.bed { throw SlicerError.unexpected("tabla \(report.bedTemperature ?? 0) °C") }
        if report.nozzleTemperature != settings.nozzle { throw SlicerError.unexpected("nozul \(report.nozzleTemperature ?? 0) °C") }
        if report.hasActiveLeveling { throw SlicerError.unexpected("tabla ölçümü") }
        if report.material != filament.material { throw SlicerError.unexpected("malzeme \(report.material ?? "?")") }
        if report.walls != "\(settings.wallLoops)" { throw SlicerError.unexpected("duvar \(report.walls ?? "?")") }
    }

    private static func writePreset(_ name: String, _ options: JSONObject, to url: URL) throws -> URL {
        var preset = try SlicerProfiles.flattened(name)
        switch preset.string("type") {
        case "machine": preset["printer_settings_id"] = name
        case "process": preset["print_settings_id"] = name
        default: preset["filament_settings_id"] = [name]
        }
        preset.merge(options) { _, new in new }
        guard let data = JSON.data(preset) else { throw SlicerError.failed("\(name) yazılamadı") }
        try data.write(to: url)
        return url
    }

    private static func workFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "3dprint-slices/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
