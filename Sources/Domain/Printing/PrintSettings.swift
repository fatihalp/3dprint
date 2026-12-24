import Foundation

enum PrintGoal: String, CaseIterable, Identifiable, Sendable {
    case draft, normal, strong

    var id: String { rawValue }

    var title: String {
        switch self {
        case .draft: return "Hızlı taslak"
        case .normal: return "Normal"
        case .strong: return "Sağlam"
        }
    }

    var processProfile: String {
        switch self {
        case .draft: return "0.28mm Extra Draft @Elegoo CC2 0.4 nozzle"
        case .normal: return "0.20mm Standard @Elegoo CC2 0.4 nozzle"
        case .strong: return "0.20mm Strength @Elegoo CC2 0.4 nozzle"
        }
    }
}

enum InfillPattern: String, CaseIterable, Sendable {
    case rectilinear, grid, gyroid, lightning
    case adaptiveCubic = "adaptivecubic"

    var title: String {
        switch self {
        case .rectilinear: return "Düz çizgi"
        case .grid: return "Izgara"
        case .gyroid: return "Gyroid"
        case .lightning: return "Yıldırım"
        case .adaptiveCubic: return "Uyarlamalı küp"
        }
    }
}

/// ElegooSlicer's filament profile for this printer, reduced to what the app decides on.
struct FilamentPreset: Sendable, Equatable {
    var name: String
    var material: String
    var nozzle: Int
    var nozzleRange: ClosedRange<Int>
    var bed: Int
    var maximumFlow: Double
    /// False when the slot does not name an ELEGOO spool, so the profile is only a guess.
    var isKnownSpool = true

    var isPLA: Bool { material == "PLA" }
    var bedRange: ClosedRange<Int> { max(0, bed - 5)...min(PrinterLimits.bedTemperature.upperBound, bed + 5) }
}

/// The only settings the user, the advisor or an AI may change, each with its safe range.
struct PrintSettings: Sendable, Equatable {
    static let layerRange = 0.12...0.28
    static let wallRange = 1...6
    static let infillRange = 5...60
    static let shellRange = 2...7
    static let brimRange = 0...8
    static let wallSpeedRange = 40...200
    static let firstLayerSpeedRange = 15...50
    static let lineWidthRange = 0.42...0.55

    var layerHeight: Double
    var wallLoops: Int
    var infillPercent: Int
    var infillPattern: InfillPattern
    var topLayers: Int
    var bottomLayers: Int
    var support: Bool
    var brimWidth: Int
    var wallSpeed: Int
    var firstLayerSpeed: Int
    var lineWidth: Double
    var nozzle: Int
    var bed: Int

    var innerWallSpeed: Int { min(Self.wallSpeedRange.upperBound, wallSpeed * 5 / 4) }

    var report: JSONObject {
        [
            "layer_height": NSDecimalNumber(string: String(format: "%.2f", layerHeight)), "wall_loops": wallLoops, "infill_percent": infillPercent,
            "infill_pattern": infillPattern.rawValue, "top_layers": topLayers, "bottom_layers": bottomLayers,
            "support": support, "brim_width": brimWidth, "wall_speed": wallSpeed,
            "first_layer_speed": firstLayerSpeed, "line_width": NSDecimalNumber(string: String(format: "%.2f", lineWidth)), "nozzle": nozzle, "bed": bed
        ]
    }

    static func allowedReport(for filament: FilamentPreset) -> JSONObject {
        func text<Value>(_ range: ClosedRange<Value>) -> String { "\(range.lowerBound)...\(range.upperBound)" }
        return [
            "layer_height": text(layerRange), "wall_loops": text(wallRange), "infill_percent": text(infillRange),
            "infill_pattern": InfillPattern.allCases.map(\.rawValue).joined(separator: "|"),
            "top_layers": text(shellRange), "bottom_layers": text(shellRange), "support": "true|false",
            "brim_width": text(brimRange), "wall_speed": text(wallSpeedRange),
            "first_layer_speed": text(firstLayerSpeedRange), "line_width": text(lineWidthRange),
            "nozzle": text(filament.nozzleRange), "bed": text(filament.bedRange)
        ]
    }

    /// Applies suggested values. Anything unknown, of the wrong type or outside its range is ignored and listed.
    func merging(_ values: JSONObject, filament: FilamentPreset, geometry: ModelGeometry) -> (settings: PrintSettings, rejected: [String]) {
        var result = self
        var rejected: [String] = []

        func number(_ value: Any) -> Double? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.doubleValue
        }
        func whole(_ key: String, _ value: Any, _ range: ClosedRange<Int>, _ path: WritableKeyPath<PrintSettings, Int>) {
            guard let number = number(value), let integer = Int(exactly: number.rounded()), range.contains(integer) else {
                rejected.append(key)
                return
            }
            result[keyPath: path] = integer
        }
        func decimal(_ key: String, _ value: Any, _ range: ClosedRange<Double>, _ path: WritableKeyPath<PrintSettings, Double>) {
            guard let number = number(value).map({ ($0 * 100).rounded() / 100 }), range.contains(number) else {
                rejected.append(key)
                return
            }
            result[keyPath: path] = number
        }

        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            switch key {
            case "layer_height": decimal(key, value, Self.layerRange, \.layerHeight)
            case "line_width": decimal(key, value, Self.lineWidthRange, \.lineWidth)
            case "wall_loops": whole(key, value, Self.wallRange, \.wallLoops)
            case "infill_percent": whole(key, value, Self.infillRange, \.infillPercent)
            case "top_layers": whole(key, value, Self.shellRange, \.topLayers)
            case "bottom_layers": whole(key, value, Self.shellRange, \.bottomLayers)
            case "brim_width": whole(key, value, Self.brimRange, \.brimWidth)
            case "wall_speed": whole(key, value, Self.wallSpeedRange, \.wallSpeed)
            case "first_layer_speed": whole(key, value, Self.firstLayerSpeedRange, \.firstLayerSpeed)
            case "nozzle": whole(key, value, filament.nozzleRange, \.nozzle)
            case "bed": whole(key, value, filament.bedRange, \.bed)
            case "support":
                // Dropping support that the shape needs is not an optimisation.
                if let flag = value as? Bool, flag || !geometry.needsSupport { result.support = flag } else { rejected.append(key) }
            case "infill_pattern":
                if let pattern = (value as? String).flatMap(InfillPattern.init) { result.infillPattern = pattern } else { rejected.append(key) }
            default: rejected.append(key)
            }
        }
        result.brimWidth = min(result.brimWidth, Int(geometry.maximumBrim))
        return (result, rejected)
    }

    /// Slicer keys that differ from the ElegooSlicer profile.
    func processOptions(for goal: PrintGoal) -> JSONObject {
        func text(_ value: Double) -> String { String(format: "%.2f", value) }
        var options: JSONObject = [
            "layer_height": text(layerHeight),
            "initial_layer_print_height": text(max(0.2, layerHeight)),
            "wall_loops": "\(wallLoops)",
            "sparse_infill_density": "\(infillPercent)%",
            "sparse_infill_pattern": infillPattern.rawValue,
            "top_shell_layers": "\(topLayers)",
            "bottom_shell_layers": "\(bottomLayers)",
            "outer_wall_line_width": text(lineWidth),
            "inner_wall_line_width": text(max(lineWidth, 0.45)),
            "initial_layer_line_width": "0.55",
            "outer_wall_speed": "\(wallSpeed)",
            "inner_wall_speed": "\(innerWallSpeed)",
            "initial_layer_speed": "\(firstLayerSpeed)",
            "initial_layer_infill_speed": "\(firstLayerSpeed)",
            "initial_layer_acceleration": "500",
            "initial_layer_travel_speed": "150",
            "slow_down_layers": "5",
            "enable_support": support ? "1" : "0",
            "support_type": "normal(auto)",
            "support_style": "snug",
            "support_base_pattern_spacing": "3.5",
            "brim_type": brimWidth > 0 ? "outer_only" : "no_brim",
            "brim_width": "\(brimWidth)",
            "curr_bed_type": PrinterBed.plateName
        ]
        if goal == .draft {
            // Without these the profile adds solid layers back for strength.
            options.merge([
                "top_shell_thickness": "0", "bottom_shell_thickness": "0",
                "ensure_vertical_shell_thickness": "none", "support_base_pattern_spacing": "8"
            ]) { _, new in new }
        }
        return options
    }

    func filamentOptions(for filament: FilamentPreset) -> JSONObject {
        var options: JSONObject = [
            "nozzle_temperature_initial_layer": ["\(nozzle)"],
            "nozzle_temperature": ["\(nozzle)"],
            "textured_plate_temp_initial_layer": ["\(bed)"],
            "textured_plate_temp": ["\(bed)"],
            "filament_max_volumetric_speed": [String(format: "%g", filament.maximumFlow)]
        ]
        if filament.isPLA {
            options["close_fan_the_first_x_layers"] = ["3"]
            options["full_fan_speed_layer"] = ["6"]
        }
        return options
    }
}
