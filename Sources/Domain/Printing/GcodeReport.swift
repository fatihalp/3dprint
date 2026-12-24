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
        case .outerWall: return "Dış duvar"
        case .innerWall: return "İç duvar"
        case .infill: return "Dolgu"
        case .solid: return "Alt/üst yüzey"
        case .support: return "Destek"
        case .brim: return "Kenarlık"
        case .other: return "Diğer"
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

/// What a sliced file will really do, read from the file itself.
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
    var hasActiveLeveling = false
    var reservedMoves = 0
    var outsideMoves = 0

    var hasSupport: Bool { layers.contains { $0.segments.contains { $0.kind == .support } } }

    /// Reasons not to print this file. Bed leveling is not among them, because uploading always disables it.
    var problems: [String] {
        var found: [String] = []
        if layers.isEmpty { found.append("Dosyada baskı yolu yok.") }
        if let plate, plate != PrinterBed.plateName { found.append("Tabla yüzü yanlış: \(plate).") }
        if material == "PLA", let bedTemperature, bedTemperature < 60 { found.append("PLA için tabla soğuk: \(bedTemperature) °C.") }
        if bedTemperature == nil { found.append("Dosya tablayı ısıtmıyor.") }
        if reservedMoves > 0 { found.append("Baskı, sağ ön köşedeki yasak bölgeye giriyor.") }
        if outsideMoves > 0 { found.append("Baskı tablanın dışına taşıyor.") }
        return found
    }

    func mismatch(with slot: FilamentSlot?) -> String? {
        guard let slot else { return "Seçilen yuvanın durumu bilinmiyor." }
        if slot.isEmpty { return "A\(slot.id + 1) yuvası boş." }
        let loaded = SlicerProfiles.baseMaterial(slot.filamentType)
        guard let material, !loaded.isEmpty, loaded != SlicerProfiles.baseMaterial(material) else { return nil }
        return "Dosya \(material) için, A\(slot.id + 1) yuvasında \(slot.filamentType) var."
    }
}
