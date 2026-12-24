import Foundation

enum PathKind: UInt8, CaseIterable, Sendable {
    case outerWall, innerWall, infill, solid, support, brim, other

    init(type: String) {
        switch type {
        case "Outer wall", "Overhang wall": self = .outerWall
        case "Inner wall", "Gap infill": self = .innerWall
        case "Sparse infill": self = .infill
        case "Top surface", "Bottom surface", "Internal solid infill", "Bridge", "Internal Bridge", "Ironing": self = .solid
        case "Support", "Support interface", "Support transition": self = .support
        case "Brim", "Skirt": self = .brim
        default: self = .other
        }
    }

    var title: String {
        switch self {
        case .outerWall: return String(localized: "Outer wall")
        case .innerWall: return String(localized: "Inner wall")
        case .infill: return String(localized: "Infill")
        case .solid: return String(localized: "Top/bottom surface")
        case .support: return String(localized: "Support")
        case .brim: return String(localized: "Brim")
        case .other: return String(localized: "Other")
        }
    }
}

struct PathSegment: Sendable {
    var from: SIMD2<Float>
    var to: SIMD2<Float>
    var width: Float
    var kind: PathKind
}

struct PathLayer: Sendable {
    var z: Float
    var height: Float
    var segments: [PathSegment] = []
}

struct GcodeReport: Sendable {
    var layers: [PathLayer] = []
    var seconds = 0
    var grams = 0.0
    var material: String?
    var plate: String?
    var bedTemperature: Int?
    var nozzleTemperature: Int?
    var layerHeight: String?
    var walls: String?
    var infill: String?
    var hasSupport = false
    var hasActiveLeveling = false
    var reservedMoves = 0
    var outsideMoves = 0

    var problems: [String] {
        var found: [String] = []
        if layers.isEmpty { found.append(String(localized: "The file has no print path.")) }
        if let plate, plate != PrinterBed.plateName { found.append(String(localized: "Wrong plate side: \(plate).")) }
        if material == "PLA", let bedTemperature, bedTemperature < 60 { found.append(String(localized: "The bed is too cold for PLA: \(bedTemperature) °C.")) }
        if bedTemperature == nil { found.append(String(localized: "The file does not heat the bed.")) }
        if reservedMoves > 0 { found.append(String(localized: "The print enters the reserved corner at the front right.")) }
        if outsideMoves > 0 { found.append(String(localized: "The print extends beyond the bed.")) }
        return found
    }

    func mismatch(with slot: FilamentSlot?) -> String? {
        guard let slot else { return String(localized: "The state of the chosen slot is unknown.") }
        if slot.isEmpty { return String(localized: "Slot A\(slot.id + 1) is empty.") }
        let loaded = SlicerProfiles.baseMaterial(slot.filamentType)
        guard let material, !loaded.isEmpty, loaded != SlicerProfiles.baseMaterial(material) else { return nil }
        return String(localized: "The file is for \(material), but slot A\(slot.id + 1) holds \(slot.filamentType).")
    }
}
