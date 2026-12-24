import Foundation

enum SlicerError: LocalizedError {
    case notInstalled
    case doesNotFit
    case failed(String)
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled: return String(localized: "ElegooSlicer was not found. It must be installed in the Applications folder to slice.")
        case .doesNotFit: return String(localized: "The model does not fit on the bed. Try turning it.")
        case .failed(let reason): return String(localized: "Slicing failed: \(reason)")
        case .unexpected(let setting): return String(localized: "The slicer did not apply the requested setting: \(setting)")
        }
    }
}

struct SlicedFile: Sendable {
    let url: URL
    let report: GcodeReport
}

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
        guard FileManager.default.fileExists(atPath: raw.path) else { throw SlicerError.failed(String(localized: "no G-code was created")) }
        let result = folder.appending(path: "\(PrinterUploader.safeName(model.name))_\(goal.rawValue)_\(filament.material).gcode")
        try GcodeSanitizer.withoutBedLeveling(raw).write(to: result)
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
            throw SlicerError.failed(failure.diagnostics.split(separator: "\n").last.map(String.init) ?? String(localized: "exit code \(failure.status)"))
        }
    }

    private static func verify(_ report: GcodeReport, settings: PrintSettings, filament: FilamentPreset) throws {
        if report.plate != PrinterBed.plateName { throw SlicerError.unexpected(String(localized: "plate side \(report.plate ?? "?")")) }
        if report.bedTemperature != settings.bed { throw SlicerError.unexpected(String(localized: "bed \(report.bedTemperature ?? 0) °C")) }
        if report.nozzleTemperature != settings.nozzle { throw SlicerError.unexpected(String(localized: "nozzle \(report.nozzleTemperature ?? 0) °C")) }
        if report.hasActiveLeveling { throw SlicerError.unexpected(String(localized: "bed leveling")) }
        if report.material != filament.material { throw SlicerError.unexpected(String(localized: "material \(report.material ?? "?")")) }
        if report.walls != "\(settings.wallLoops)" { throw SlicerError.unexpected(String(localized: "walls \(report.walls ?? "?")")) }
    }

    private static func writePreset(_ name: String, _ options: JSONObject, to url: URL) throws -> URL {
        var preset = try SlicerProfiles.flattened(name)
        switch preset.string("type") {
        case "machine": preset["printer_settings_id"] = name
        case "process": preset["print_settings_id"] = name
        default: preset["filament_settings_id"] = [name]
        }
        preset.merge(options) { _, new in new }
        guard let data = JSON.data(preset) else { throw SlicerError.failed(String(localized: "\(name) could not be written")) }
        try data.write(to: url)
        return url
    }

    private static func workFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "3dprint-slices/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
