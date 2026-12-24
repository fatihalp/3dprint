import Foundation

struct PrintAdvice: Sendable, Equatable {
    var settings: PrintSettings
    var reasons: [String]
}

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
            reasons.append(String(localized: "Large part: a single thick wall and little infill save the most time. It will not be strong."))
        case .draft:
            reasons.append(String(localized: "Thick layers and little infill for a quick trial."))
        case .normal where geometry.longestSide < smallSide:
            settings.layerHeight = 0.16
            reasons.append(String(localized: "Small part: thin layers keep the detail and cost little time."))
        case .normal where isLarge:
            settings.wallLoops = 4
            reasons.append(String(localized: "Large part: 4 walls add more strength than extra infill."))
        case .normal:
            reasons.append(String(localized: "ElegooSlicer's standard profile with one extra wall."))
        case .strong:
            reasons.append(String(localized: "Walls carry the load: 5 walls and gyroid infill that resists every direction."))
        }

        if geometry.needsSupport {
            settings.support = true
            reasons.append(String(localized: "\(Int(geometry.overhangCm2.rounded())) cm² has nothing underneath: support is on."))
        }

        let isUnsteady = geometry.contactCm2 < smallContactCm2 || geometry.slenderness > slender
        if isUnsteady {
            settings.brimWidth = 8
            settings.wallSpeed = min(settings.wallSpeed, 120)
            reasons.append(String(localized: "Little contact with the bed: a wide brim and slow walls keep it from tipping."))
        }
        if !filament.isKnownSpool {
            reasons.append(String(localized: "The printer does not know the spool's brand: flow is limited to \(filament.maximumFlow.formatted()) mm³/s."))
        }
        applyMaterial(filament, to: &settings, reasons: &reasons)

        let room = Int(geometry.maximumBrim)
        if settings.brimWidth > room {
            settings.brimWidth = room
            reasons.append(String(localized: "The bed is almost full: the brim is limited to \(room) mm."))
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
            reasons.append(String(localized: "PETG: slower walls reduce stringing."))
        case "TPU":
            settings.wallSpeed = min(settings.wallSpeed, 60)
            settings.firstLayerSpeed = 20
            reasons.append(String(localized: "TPU is flexible and needs low speed."))
        default:
            settings.brimWidth = 8
            reasons.append(String(localized: "\(filament.material) lifts while cooling: wide brim, lid closed."))
        }
    }
}
