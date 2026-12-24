import Foundation

enum SlicerProfiles {
    static let application = URL(fileURLWithPath: "/Applications/ElegooSlicer.app/Contents")
    static let machine = "Elegoo Centauri Carbon 2 0.4 nozzle"
    private static let suffix = " @ECC2"

    private static let files: [String: URL] = {
        let root = application.appending(path: "Resources/profiles/Elegoo")
        let found = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return Dictionary(found.filter { $0.pathExtension == "json" }.map { ($0.deletingPathExtension().lastPathComponent, $0) }) { first, _ in first }
    }()

    static func flattened(_ name: String) throws -> JSONObject {
        guard let url = files[name], let data = try? Data(contentsOf: url), var preset = JSON.object(from: data) else {
            throw files.isEmpty ? SlicerError.notInstalled : SlicerError.failed(String(localized: "profile \(name) is missing"))
        }
        guard let parent = preset.removeValue(forKey: "inherits") as? String, !parent.isEmpty else { return preset }
        return try flattened(parent).merging(preset) { _, own in own }
    }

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
