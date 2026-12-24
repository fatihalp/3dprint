import simd

/// A small part that shows the common print faults: a flat base, two towers, an overhang and a bridge between the towers.
enum TestPart {
    static let name = "Test_Baskisi"

    private static let baseTop: Float = 1.2
    private static let bridgeBottom: Float = 12
    private static let bridgeTop: Float = 14

    /// What to look at while the part grows. Every step ends at a height of the part.
    enum Step: Int, CaseIterable, Identifiable, Sendable {
        case firstLayer, base, towers, bridge, finish

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .firstLayer: return "İlk katman"
            case .base: return "Taban"
            case .towers: return "Kuleler ve çıkıntı"
            case .bridge: return "Köprü"
            case .finish: return "Bitmiş parça"
            }
        }

        var advice: String {
            switch self {
            case .firstLayer: return "Çizgiler tablaya ve birbirine yapışık olmalı. Kalkan ya da sürüklenen çizgi olmamalı."
            case .base: return "Yüzey dolu ve düz olmalı. Köşeler kalkmamalı."
            case .towers: return "Kuleler düz çıkmalı, eğik yüz sarkmamalı."
            case .bridge: return "Kuleler arasındaki köprü sarkmamalı, altından ip sallanmamalı."
            case .finish: return "Kuleler arasında ip, duvarlarda kayma ya da boşluk olmamalı."
            }
        }

        /// The last layer of this step, counted from 1.
        func lastLayer(in layers: [PathLayer]) -> Int {
            func count(below height: Float) -> Int { max(1, layers.filter { $0.z <= height + 0.01 }.count) }
            switch self {
            case .firstLayer: return 1
            case .base: return count(below: TestPart.baseTop)
            case .towers: return count(below: TestPart.bridgeBottom)
            case .bridge: return count(below: TestPart.bridgeTop)
            case .finish: return layers.count
            }
        }
    }

    static let model = Model(
        name: name,
        vertices: box(from: [0, 0, 0], to: [50, 30, baseTop])
            + box(from: [4, 11, 0], to: [12, 19, 20])
            + box(from: [32, 11, 0], to: [40, 19, 20])
            + box(from: [11, 11, bridgeBottom], to: [33, 19, bridgeTop])
            + overhang
    )

    /// The slicer settings of a normal print, without the support that would hide a sagging bridge.
    static func settings(for filament: FilamentPreset) -> PrintSettings {
        var settings = PrintAdvisor.recommend(for: ModelAnalyzer.analyze(model), filament: filament, goal: .normal).settings
        settings.support = false
        return settings
    }

    private static func box(from low: SIMD3<Float>, to high: SIMD3<Float>) -> [SIMD3<Float>] {
        prism([[low.x, low.z], [high.x, low.z], [high.x, high.z], [low.x, high.z]], y: low.y...high.y)
    }

    /// Grows out of the right tower at 45 degrees. It starts inside the tower, so both become one solid.
    private static let overhang = prism([[39, 4], [40, 4], [47, 11], [39, 11]], y: 11...19)

    /// A convex outline in the XZ plane, counterclockwise with X to the right and Z up, extended along Y.
    private static func prism(_ outline: [SIMD2<Float>], y: ClosedRange<Float>) -> [SIMD3<Float>] {
        let front = outline.map { SIMD3($0.x, y.lowerBound, $0.y) }, back = outline.map { SIMD3($0.x, y.upperBound, $0.y) }
        var triangles: [SIMD3<Float>] = []
        for index in 1..<outline.count - 1 {
            triangles += [front[0], front[index], front[index + 1], back[0], back[index + 1], back[index]]
        }
        for index in outline.indices {
            let next = (index + 1) % outline.count
            triangles += [front[index], back[index], back[next], front[index], back[next], front[next]]
        }
        return triangles
    }
}
