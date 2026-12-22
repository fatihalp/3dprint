import AppKit
import Foundation

struct GcodeFile: Equatable {
    let url: URL
    let sizeDescription: String?
    let thumbnail: NSImage?

    var name: String { url.lastPathComponent }
}

enum GcodeInspector {
    private static let headerBytes = 512 * 1024

    static func inspect(_ url: URL) -> GcodeFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }
        return GcodeFile(
            url: url,
            sizeDescription: size.map { Format.bytes(Int64($0)) },
            thumbnail: largestThumbnail(in: url)
        )
    }

    private static func largestThumbnail(in url: URL) -> NSImage? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: headerBytes),
              let text = String(data: header, encoding: .utf8) ?? String(data: header, encoding: .ascii) else { return nil }

        var best: NSImage?
        var encodedLines: [String]?
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("; thumbnail") && line.contains(" begin") {
                encodedLines = []
            } else if line.hasPrefix("; thumbnail") && line.contains(" end") {
                if let encoded = encodedLines?.joined(),
                   let data = Data(base64Encoded: encoded),
                   let image = NSImage(data: data),
                   image.size.width > (best?.size.width ?? 0) {
                    best = image
                }
                encodedLines = nil
            } else if encodedLines != nil, line.hasPrefix(";") {
                encodedLines?.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
            }
        }
        return best
    }
}
