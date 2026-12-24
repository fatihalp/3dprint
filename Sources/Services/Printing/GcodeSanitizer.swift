import Foundation

enum GcodeSanitizer {
    static let leveling = "BED_MESH_CALIBRATE"

    static func withoutBedLeveling(_ file: URL) throws -> Data {
        guard var data = try? Data(contentsOf: file, options: .mappedIfSafe) else { throw GcodeError.unreadable }
        let command = Data(leveling.utf8)
        var search = data.startIndex
        while let match = data.range(of: command, in: search..<data.endIndex) {
            search = match.upperBound
            let lineStart = data[..<match.lowerBound].lastIndex(of: UInt8(ascii: "\n")).map { $0 + 1 } ?? data.startIndex
            guard data[lineStart..<match.lowerBound].allSatisfy({ $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\t") }) else { continue }
            data.insert(UInt8(ascii: ";"), at: lineStart)
            search += 1
        }
        return data
    }
}
