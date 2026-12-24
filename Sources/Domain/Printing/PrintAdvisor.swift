import Foundation

struct PrintAdvice: Sendable, Equatable {
    var settings: PrintSettings
    var reasons: [String]
}

/// Rule-based recommendation: ElegooSlicer's profile values, changed only where the shape or material gives a reason.
enum PrintAdvisor {
    static let supportThresholdCm2 = 1.0

    private static let largeSide = 150.0
    private static let smallSide = 40.0
    private static let smallContactCm2 = 6.0
    private static let slender = 4.0
    private static let plaBed = 65
    private static let plaNozzle = 220

    static func recommend(for geometry: ModelGeometry, filament: FilamentPreset, goal: PrintGoal) -> PrintAdvice {
        var reasons: [String] = []
        var settings = base(goal)
        settings.nozzle = filament.isPLA ? max(filament.nozzle, plaNozzle).clamped(to: filament.nozzleRange) : filament.nozzle
        settings.bed = filament.isPLA ? plaBed : filament.bed

        let isLarge = geometry.longestSide > largeSide
        switch goal {
        case .draft where isLarge:
            settings.wallLoops = 1
            settings.lineWidth = 0.55
            settings.topLayers = 2
            settings.bottomLayers = 2
            reasons.append("Büyük parça: tek kalın duvar ve az dolgu süreyi en çok kısaltır. Dayanıklı olmaz.")
        case .draft:
            reasons.append("Kalın katman ve az dolgu, hızlı deneme için.")
        case .normal where geometry.longestSide < smallSide:
            settings.layerHeight = 0.16
            reasons.append("Küçük parça: ince katman ayrıntıyı korur, süreyi az uzatır.")
        case .normal where isLarge:
            settings.wallLoops = 4
            reasons.append("Büyük parça: 4 duvar, dolguyu artırmaktan daha çok sağlamlık verir.")
        case .normal:
            reasons.append("ElegooSlicer'ın standart profili, bir duvar fazlasıyla.")
        case .strong:
            reasons.append("Yükü duvarlar taşır: 5 duvar ve her yöne dayanan gyroid dolgu.")
        }

        if geometry.needsSupport {
            settings.support = true
            reasons.append(String(format: "Altı boşta %.0f cm² yüzey var: destek açık.", geometry.overhangCm2))
        }

        let isUnsteady = geometry.contactCm2 < smallContactCm2 || geometry.slenderness > slender
        if isUnsteady {
            settings.brimWidth = 8
            settings.wallSpeed = min(settings.wallSpeed, 120)
            reasons.append("Tablaya az değiyor: geniş kenarlık ve yavaş duvar devrilmeyi önler.")
        }
        if !filament.isKnownSpool {
            reasons.append(String(format: "Yazıcı makaranın markasını bilmiyor: akış en çok %g mm³/s.", filament.maximumFlow))
        }
        applyMaterial(filament, to: &settings, reasons: &reasons)

        let room = Int(geometry.maximumBrim)
        if settings.brimWidth > room {
            settings.brimWidth = room
            reasons.append("Tabla neredeyse dolu: kenarlık \(room) mm ile sınırlı.")
        }
        return PrintAdvice(settings: settings, reasons: reasons)
    }

    private static func base(_ goal: PrintGoal) -> PrintSettings {
        var settings = PrintSettings(
            layerHeight: 0.2, wallLoops: 3, infillPercent: 15, infillPattern: .rectilinear, topLayers: 5, bottomLayers: 3,
            support: false, brimWidth: 4, wallSpeed: 160, firstLayerSpeed: 25, lineWidth: 0.42, nozzle: 0, bed: 0
        )
        switch goal {
        case .normal: break
        case .draft:
            settings.layerHeight = 0.28
            settings.wallLoops = 2
            settings.infillPercent = 5
            settings.infillPattern = .lightning
            settings.topLayers = 3
            settings.bottomLayers = 2
        case .strong:
            settings.wallLoops = 5
            settings.infillPercent = 25
            settings.infillPattern = .gyroid
            settings.topLayers = 6
            settings.bottomLayers = 5
        }
        return settings
    }

    private static func applyMaterial(_ filament: FilamentPreset, to settings: inout PrintSettings, reasons: inout [String]) {
        switch filament.material {
        case "PLA": break
        case "PETG":
            settings.wallSpeed = min(settings.wallSpeed, 140)
            reasons.append("PETG: duvar yavaşlatıldı, ip bırakması azalır.")
        case "TPU":
            settings.wallSpeed = min(settings.wallSpeed, 60)
            settings.firstLayerSpeed = 20
            reasons.append("TPU esnek: düşük hız gerekir.")
        default:
            settings.brimWidth = 8
            reasons.append("\(filament.material) soğurken kalkar: geniş kenarlık, kapak kapalı.")
        }
    }
}
