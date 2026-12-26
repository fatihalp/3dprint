import AppKit
import SceneKit
import simd

struct PathGeometry: @unchecked Sendable {
    let layers: [[(kind: PathKind, geometry: SCNGeometry)]]
}

enum PreviewGeometry {
    private static let largestDetailedPreview = 1_500_000

    static func mesh(_ model: Model) -> SCNGeometry {
        var normals: [SIMD3<Float>] = []
        normals.reserveCapacity(model.vertices.count)
        for index in stride(from: 0, to: model.vertices.count - 2, by: 3) {
            let cross = simd_cross(model.vertices[index + 1] - model.vertices[index], model.vertices[index + 2] - model.vertices[index])
            let normal = simd_length(cross) > 0 ? simd_normalize(cross) : SIMD3(0, 0, 1)
            normals.append(normal)
            normals.append(normal)
            normals.append(normal)
        }
        let element = SCNGeometryElement(data: nil, primitiveType: .triangles, primitiveCount: model.triangleCount, bytesPerIndex: 0)
        return SCNGeometry(sources: [source(model.vertices, .vertex), source(normals, .normal)], elements: [element])
    }

    static func paths(_ layers: [PathLayer]) -> PathGeometry {
        let count = layers.reduce(0) { $0 + $1.segments.count }
        let step = max(1, Int((Double(count) / Double(largestDetailedPreview)).rounded(.up)))
        let material = SCNMaterial()
        material.isDoubleSided = true
        return PathGeometry(layers: layers.enumerated().map { index, layer in
            guard index % step == 0 || index == layers.count - 1 else { return [] }
            return Dictionary(grouping: layer.segments, by: \.kind).map { kind, segments in
                (kind, geometry(segments, of: kind, in: layer, material: material))
            }
        })
    }

    private static func geometry(_ segments: [PathSegment], of kind: PathKind, in layer: PathLayer, material: SCNMaterial) -> SCNGeometry {
        var vertices: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], colors: [SIMD3<Float>] = [], indices: [UInt32] = []
        vertices.reserveCapacity(segments.count * 6)
        normals.reserveCapacity(segments.count * 6)
        colors.reserveCapacity(segments.count * 6)
        indices.reserveCapacity(segments.count * 12)
        let up = SIMD3<Float>(0, 0, 1), color = kind.linearColor
        let heightOffset = up * layer.height
        let bevelUp = up * 0.6
        for segment in segments {
            let along = simd_normalize(segment.to - segment.from)
            let side = SIMD3(-along.y, along.x, 0)
            let base = UInt32(vertices.count), half = side * (segment.width * 0.5)
            let rightNormal = simd_normalize(side + bevelUp)
            let leftNormal = simd_normalize(bevelUp - side)

            let startTop = SIMD3(segment.from.x, segment.from.y, layer.z)
            let startLow = startTop - heightOffset
            vertices.append(startLow + half)
            vertices.append(startTop)
            vertices.append(startLow - half)
            normals.append(rightNormal)
            normals.append(up)
            normals.append(leftNormal)
            colors.append(color)
            colors.append(color)
            colors.append(color)

            let endTop = SIMD3(segment.to.x, segment.to.y, layer.z)
            let endLow = endTop - heightOffset
            vertices.append(endLow + half)
            vertices.append(endTop)
            vertices.append(endLow - half)
            normals.append(rightNormal)
            normals.append(up)
            normals.append(leftNormal)
            colors.append(color)
            colors.append(color)
            colors.append(color)

            indices.append(base)
            indices.append(base + 1)
            indices.append(base + 4)
            indices.append(base)
            indices.append(base + 4)
            indices.append(base + 3)

            let next = base + 1
            indices.append(next)
            indices.append(next + 1)
            indices.append(next + 4)
            indices.append(next)
            indices.append(next + 4)
            indices.append(next + 3)
        }
        let geometry = SCNGeometry(
            sources: [source(vertices, .vertex), source(normals, .normal), source(colors, .color)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        geometry.materials = [material]
        return geometry
    }

    private static func source(_ values: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        SCNGeometrySource(
            data: values.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: values.count, usesFloatComponents: true,
            componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
    }
}

extension PathKind {
    var color: SIMD3<Float> {
        switch self {
        case .outerWall: return SIMD3(0.95, 0.45, 0.10)
        case .innerWall: return SIMD3(0.98, 0.78, 0.25)
        case .infill: return SIMD3(0.65, 0.20, 0.20)
        case .solid: return SIMD3(0.45, 0.35, 0.85)
        case .support: return SIMD3(0.15, 0.65, 0.35)
        case .brim: return SIMD3(0.20, 0.60, 0.85)
        case .other: return SIMD3(0.55, 0.55, 0.55)
        }
    }

    var colorName: String {
        switch self {
        case .outerWall: return "orange"
        case .innerWall: return "yellow"
        case .infill: return "red"
        case .solid: return "purple"
        case .support: return "green"
        case .brim: return "blue"
        case .other: return "grey"
        }
    }

    var linearColor: SIMD3<Float> { SIMD3(pow(color.x, 2.2), pow(color.y, 2.2), pow(color.z, 2.2)) }

    var swatch: NSColor { NSColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1) }
}
