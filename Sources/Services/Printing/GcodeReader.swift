import Foundation

enum GcodeError: LocalizedError {
    case unreadable

    var errorDescription: String? { String(localized: "The G-code file could not be read.") }
}

enum GcodeReader {
    private static let bedTolerance: Float = 0.5

    static func read(_ url: URL) throws -> GcodeReport {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw GcodeError.unreadable }
        return data.withUnsafeBytes { parse($0) }
    }

    static func parse(_ bytes: UnsafeRawBufferPointer) -> GcodeReport {
        var report = GcodeReport()
        var layer: PathLayer?
        var position = SIMD2<Float>.zero
        var kind = PathKind.other
        var width: Float = 0.45
        var isAbsoluteExtrusion = false
        var lastExtrusion: Float = 0
        let newline = UInt8(ascii: "\n")
        let bedLimit = -bedTolerance...(PrinterBed.size + bedTolerance)

        func finishLayer() {
            if let done = layer, !done.segments.isEmpty { report.layers.append(done) }
        }

        var start = 0
        while start < bytes.count {
            var end = start
            while end < bytes.count, bytes[end] != newline { end += 1 }
            let line = UnsafeRawBufferPointer(rebasing: bytes[start..<end])
            start = end + 1
            guard let first = line.first else { continue }

            if first == UInt8(ascii: "G"), line.count > 3, line[2] == UInt8(ascii: " "), (UInt8(ascii: "0")...UInt8(ascii: "3")).contains(line[1]) {
                let move = Move(line)
                let target = SIMD2(move.x ?? position.x, move.y ?? position.y)
                var extruded = move.e ?? 0
                if isAbsoluteExtrusion, let e = move.e {
                    extruded = e - lastExtrusion
                    lastExtrusion = e
                }
                if extruded > 0, layer != nil, target != position {
                    let from = position
                    layer?.segments.append(PathSegment(from: from, to: target, width: width, kind: kind))
                    if kind == .support { report.hasSupport = true }
                    if PrinterBed.isReserved(x: target.x, y: target.y) { report.reservedMoves += 1 }
                    if !bedLimit.contains(target.x) || !bedLimit.contains(target.y) { report.outsideMoves += 1 }
                }
                position = target
            } else if first == UInt8(ascii: ";") {
                let text = String(decoding: line.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if text == ";LAYER_CHANGE" {
                    finishLayer()
                    layer = PathLayer(z: 0, height: 0.2)
                } else if let value = text.value(after: ";Z:") {
                    layer?.z = Float(value) ?? 0
                } else if let value = text.value(after: ";HEIGHT:") {
                    layer?.height = Float(value) ?? 0.2
                } else if let value = text.value(after: ";WIDTH:") {
                    width = Float(value) ?? 0.45
                } else if let value = text.value(after: ";TYPE:") {
                    if value == "Custom" {
                        finishLayer()
                        layer = nil
                    }
                    kind = PathKind(type: value)
                } else {
                    readHeader(text, into: &report)
                }
            } else {
                let text = String(decoding: line.prefix(120), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if text.hasPrefix("M82") { isAbsoluteExtrusion = true }
                if text.hasPrefix("M83") { isAbsoluteExtrusion = false }
                if text.hasPrefix("G92"), text.contains("E") { lastExtrusion = Move(line).e ?? 0 }
                if text.hasPrefix("M190"), report.bedTemperature == nil { report.bedTemperature = text.temperature }
                if text.hasPrefix("M109"), report.nozzleTemperature == nil { report.nozzleTemperature = text.temperature }
                if text.hasPrefix(GcodeSanitizer.leveling) { report.hasActiveLeveling = true }
            }
        }
        finishLayer()
        return report
    }

    private static func readHeader(_ text: String, into report: inout GcodeReport) {
        guard let split = text.range(of: " = ") else { return }
        let key = text[text.index(after: text.startIndex)..<split.lowerBound].trimmingCharacters(in: .whitespaces)
        let value = String(text[split.upperBound...])
        switch key {
        case "total filament used [g]": report.grams = Double(value) ?? 0
        case "estimated printing time (normal mode)": report.seconds = seconds(value)
        case "filament_type": report.material = value.split(separator: ";").first.map(String.init)
        case "curr_bed_type": report.plate = value
        case "layer_height": report.layerHeight = value
        case "wall_loops": report.walls = value
        case "sparse_infill_density": report.infill = value
        default: break
        }
    }

    private static func seconds(_ text: String) -> Int {
        let units: [Character: Int] = ["d": 86_400, "h": 3600, "m": 60, "s": 1]
        return text.split(separator: " ").reduce(0) { sum, part in
            guard let unit = part.last.flatMap({ units[$0] }), let count = Int(part.dropLast()) else { return sum }
            return sum + count * unit
        }
    }
}

private struct Move {
    var x: Float?
    var y: Float?
    var e: Float?

    init(_ line: UnsafeRawBufferPointer) {
        var index = 2
        while index < line.count {
            let byte = line[index]
            index += 1
            if byte == UInt8(ascii: ";") { return }
            guard byte == UInt8(ascii: "X") || byte == UInt8(ascii: "Y") || byte == UInt8(ascii: "E") else { continue }
            let value = Self.number(line, &index)
            switch byte {
            case UInt8(ascii: "X"): x = value
            case UInt8(ascii: "Y"): y = value
            default: e = value
            }
        }
    }

    private static func number(_ line: UnsafeRawBufferPointer, _ index: inout Int) -> Float {
        var sign: Float = 1, value: Float = 0, scale: Float = 0
        while index < line.count {
            let byte = line[index]
            switch byte {
            case UInt8(ascii: "-"): sign = -1
            case UInt8(ascii: "+"): break
            case UInt8(ascii: "."): scale = 1
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                value = value * 10 + Float(byte - UInt8(ascii: "0"))
                scale *= 10
            default: return sign * value / max(scale, 1)
            }
            index += 1
        }
        return sign * value / max(scale, 1)
    }
}

private extension String {
    func value(after prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }

    var temperature: Int? {
        let code = split(separator: ";", maxSplits: 1).first ?? Substring(self)
        return code.split(whereSeparator: \.isWhitespace).first { $0.hasPrefix("S") }.flatMap { Double($0.dropFirst()) }.map { Int($0) }
    }
}
