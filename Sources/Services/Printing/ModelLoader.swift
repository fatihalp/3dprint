import Foundation
import simd

enum ModelError: LocalizedError {
    case unsupported(String)
    case unreadable
    case severalObjects(Int)

    var errorDescription: String? {
        switch self {
        case .unsupported(let type): return String(localized: "\(type) files cannot be opened. Choose STL, OBJ, 3MF or G-code.")
        case .unreadable: return String(localized: "The model could not be read.")
        case .severalObjects(let count): return String(localized: "The 3MF holds \(count) objects. Choose a file with a single object.")
        }
    }
}

enum ModelLoader {
    static let extensions = ["stl", "obj", "3mf"]

    static func load(_ url: URL) async throws -> Model {
        let type = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        switch type {
        case "stl": return Model(name: name, vertices: try stl(at: url))
        case "obj": return Model(name: name, vertices: try obj(at: url))
        case "3mf": return Model(name: name, vertices: try stl(at: try await Slicer.exportSTL(from: url)))
        default: throw ModelError.unsupported(type.uppercased())
        }
    }

    static func write(_ model: Model, to url: URL) throws {
        let triangleCount = model.triangleCount
        var data = Data(count: 84 + triangleCount * 50)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            var count = UInt32(triangleCount).littleEndian
            memcpy(base.advanced(by: 80), &count, 4)

            func writeVector(_ vector: SIMD3<Float>, at offset: Int) {
                var x = vector.x.bitPattern.littleEndian
                var y = vector.y.bitPattern.littleEndian
                var z = vector.z.bitPattern.littleEndian
                memcpy(base.advanced(by: offset), &x, 4)
                memcpy(base.advanced(by: offset + 4), &y, 4)
                memcpy(base.advanced(by: offset + 8), &z, 4)
            }

            for triangle in 0..<triangleCount {
                let vertexIndex = triangle * 3
                let a = model.vertices[vertexIndex]
                let b = model.vertices[vertexIndex + 1]
                let c = model.vertices[vertexIndex + 2]
                let cross = simd_cross(b - a, c - a)
                let normal = simd_length(cross) > 0 ? simd_normalize(cross) : .zero
                let offset = 84 + triangle * 50
                writeVector(normal, at: offset)
                writeVector(a, at: offset + 12)
                writeVector(b, at: offset + 24)
                writeVector(c, at: offset + 36)
            }
        }
        try data.write(to: url)
    }

    private static func stl(at url: URL) throws -> [SIMD3<Float>] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 84 else { throw ModelError.unreadable }
        let vertices = data.withUnsafeBytes { bytes -> [SIMD3<Float>]? in
            let count = Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: 80, as: UInt32.self)))
            guard count > 0, bytes.count == 84 + count * 50 else { return nil }
            var result: [SIMD3<Float>] = []
            result.reserveCapacity(count * 3)
            for triangle in 0..<count {
                for corner in 0..<3 {
                    let offset = 84 + triangle * 50 + 12 + corner * 12
                    func value(_ axis: Int) -> Float {
                        Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset + axis * 4, as: UInt32.self)))
                    }
                    result.append(SIMD3(value(0), value(1), value(2)))
                }
            }
            return result
        }
        return try checked(vertices ?? asciiSTL(data))
    }

    private static func asciiSTL(_ data: Data) -> [SIMD3<Float>] {
        String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count == 4, words[0] == "vertex" else { return nil }
            return vector(words.dropFirst())
        }
    }

    private static func obj(at url: URL) throws -> [SIMD3<Float>] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw ModelError.unreadable }
        var points: [SIMD3<Float>] = []
        var result: [SIMD3<Float>] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            if words.first == "v", let point = vector(words.dropFirst().prefix(3)) { points.append(point) }
            guard words.first == "f" else { continue }
            let corners = try words.dropFirst().map { word -> SIMD3<Float> in
                guard let index = word.split(separator: "/").first.flatMap({ Int($0) }) else { throw ModelError.unreadable }
                let position = index > 0 ? index - 1 : points.count + index
                guard points.indices.contains(position) else { throw ModelError.unreadable }
                return points[position]
            }
            for index in 1..<max(1, corners.count - 1) { result += [corners[0], corners[index], corners[index + 1]] }
        }
        return try checked(result)
    }

    private static func vector(_ words: ArraySlice<Substring>) -> SIMD3<Float>? {
        let values = words.compactMap { Float($0) }
        return values.count == 3 ? SIMD3(values[0], values[1], values[2]) : nil
    }

    private static func checked(_ vertices: [SIMD3<Float>]) throws -> [SIMD3<Float>] {
        guard vertices.count >= 12, vertices.count % 3 == 0,
              vertices.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { throw ModelError.unreadable }
        return vertices
    }
}
