import simd

enum TestPart {
    static let name = "Test_Print"

    private static let baseTop: Float = 1.2
    private static let bridgeBottom: Float = 12
    private static let bridgeTop: Float = 14

    enum Step: Int, CaseIterable, Identifiable, Sendable {
        case firstLayer, base, towers, bridge, finish

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .firstLayer: return String(localized: "First layer")
            case .base: return String(localized: "Base")
            case .towers: return String(localized: "Towers and overhang")
            case .bridge: return String(localized: "Bridge")
            case .finish: return String(localized: "Finished part")
            }
        }

        var advice: String {
            switch self {
            case .firstLayer: return String(localized: "Lines must stick to the bed and to each other. No line may lift or drag.")
            case .base: return String(localized: "The surface must be closed and flat. Corners must not lift.")
            case .towers: return String(localized: "Towers must be straight and the sloped face must not sag.")
            case .bridge: return String(localized: "The bridge between the towers must not sag or drop strands.")
            case .finish: return String(localized: "No strings between the towers, no shifts or gaps in the walls.")
            }
        }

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

    static func settings(for filament: FilamentPreset) -> PrintSettings {
        var settings = PrintAdvisor.recommend(for: ModelAnalyzer.analyze(model), filament: filament, goal: .normal).settings
        settings.support = false
        return settings
    }

    private static func box(from low: SIMD3<Float>, to high: SIMD3<Float>) -> [SIMD3<Float>] {
        prism([[low.x, low.z], [high.x, low.z], [high.x, high.z], [low.x, high.z]], y: low.y...high.y)
    }

    private static let overhang = prism([[39, 4], [40, 4], [47, 11], [39, 11]], y: 11...19)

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
