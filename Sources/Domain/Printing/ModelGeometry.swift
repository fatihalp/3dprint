import Foundation
import simd

/// Triangle soup in millimetres, three vertices per triangle.
struct Model: Sendable {
    let name: String
    let vertices: [SIMD3<Float>]

    var triangleCount: Int { vertices.count / 3 }

    var bounds: (low: SIMD3<Float>, high: SIMD3<Float>) {
        guard let first = vertices.first else { return (.zero, .zero) }
        return vertices.reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }

    func rotated(about axis: Axis) -> Model {
        Model(name: name, vertices: vertices.map { v in
            switch axis {
            case .x: return SIMD3(v.x, -v.z, v.y)
            case .y: return SIMD3(v.z, v.y, -v.x)
            case .z: return SIMD3(-v.y, v.x, v.z)
            }
        })
    }

    func moved(by offset: SIMD3<Float>) -> Model {
        Model(name: name, vertices: vertices.map { $0 + offset })
    }
}

/// Bed of the Centauri Carbon 2. The front right corner belongs to the machine and must stay empty.
enum PrinterBed {
    static let size: Float = 256
    static let height: Float = 256
    static let reservedX: ClosedRange<Float> = 246...256
    static let reservedY: ClosedRange<Float> = 0...20
    static let plateName = "Textured PEI Plate"

    static func isReserved(x: Float, y: Float) -> Bool { reservedX.contains(x) && reservedY.contains(y) }

    /// Centre of a footprint that stays on the bed and off the reserved corner, or nil when it does not fit.
    static func center(width: Float, depth: Float) -> SIMD2<Float>? {
        guard width <= size, depth <= size else { return nil }
        let middle = size / 2
        if middle + width / 2 <= reservedX.lowerBound || middle - depth / 2 >= reservedY.upperBound { return SIMD2(middle, middle) }
        if width <= reservedX.lowerBound { return SIMD2(reservedX.lowerBound - width / 2, middle) }
        if depth <= size - reservedY.upperBound { return SIMD2(middle, reservedY.upperBound + depth / 2) }
        return nil
    }
}

struct ModelGeometry: Sendable, Equatable {
    var size: SIMD3<Float>
    var volumeCm3: Double
    var contactCm2: Double
    var overhangCm2: Double
    var triangles: Int

    var longestSide: Double { Double(max(size.x, size.y, size.z)) }
    /// Height over the width of a square with the same contact area; high means easy to knock over.
    var slenderness: Double { Double(size.z) / max(1, (contactCm2 * 100).squareRoot()) }
    var needsSupport: Bool { overhangCm2 > PrintAdvisor.supportThresholdCm2 }

    /// Room left around the part for a brim.
    var maximumBrim: Double {
        for width in stride(from: Double(PrintSettings.brimRange.upperBound), through: 0, by: -1) {
            let margin = Float(width) * 2
            if PrinterBed.center(width: size.x + margin, depth: size.y + margin) != nil { return width }
        }
        return 0
    }

    var fitsBed: Bool { size.z <= PrinterBed.height && PrinterBed.center(width: size.x, depth: size.y) != nil }

    var report: JSONObject {
        func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }
        return [
            "size_mm": [rounded(Double(size.x)), rounded(Double(size.y)), rounded(Double(size.z))],
            "volume_cm3": rounded(volumeCm3),
            "bed_contact_cm2": rounded(contactCm2),
            "overhang_cm2": rounded(overhangCm2),
            "slenderness": rounded(slenderness)
        ]
    }
}

enum ModelAnalyzer {
    /// Matches the 30° support threshold of the ElegooSlicer profiles.
    private static let overhangNormalZ: Float = -0.866
    private static let contactTolerance: Float = 0.05

    static func analyze(_ model: Model) -> ModelGeometry {
        let (low, high) = model.bounds
        var volume = 0.0, contact = 0.0, overhang = 0.0
        for index in stride(from: 0, to: model.vertices.count - 2, by: 3) {
            let a = model.vertices[index] - low, b = model.vertices[index + 1] - low, c = model.vertices[index + 2] - low
            volume += Double(simd_dot(a, simd_cross(b, c))) / 6
            let normal = simd_cross(b - a, c - a)
            let length = simd_length(normal)
            guard length > 0, normal.z / length < overhangNormalZ else { continue }
            if max(a.z, b.z, c.z) < contactTolerance { contact += Double(length) / 2 } else { overhang += Double(length) / 2 }
        }
        return ModelGeometry(
            size: high - low,
            volumeCm3: abs(volume) / 1000,
            contactCm2: contact / 100,
            overhangCm2: overhang / 100,
            triangles: model.triangleCount
        )
    }
}
