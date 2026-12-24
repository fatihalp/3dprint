import Foundation

enum CameraTileSize: String, Codable, CaseIterable {
    case small, medium, large

    /// Edge length in grid cells. Powers of two pack together without gaps.
    var span: Int {
        switch self {
        case .small: return 1
        case .medium: return 2
        case .large: return 4
        }
    }

    var label: String {
        switch self {
        case .small: return "Küçük"
        case .medium: return "Orta"
        case .large: return "Büyük"
        }
    }

    var larger: CameraTileSize? {
        switch self {
        case .small: return .medium
        case .medium: return .large
        case .large: return nil
        }
    }

    var smaller: CameraTileSize? {
        switch self {
        case .small: return nil
        case .medium: return .small
        case .large: return .medium
        }
    }
}

struct CameraTilePreference: Codable, Equatable {
    var size = CameraTileSize.medium
    var isHidden = false
}

/// Packs square spans into the column count that makes the tiles as large as the container allows.
struct CameraWallGrid: Equatable {
    struct Cell: Equatable {
        let column: Int
        let row: Int
    }

    let columns: Int
    let rows: Int
    let cells: [Cell]

    static func best(for spans: [Int], in size: CGSize, aspectRatio: CGFloat) -> CameraWallGrid? {
        guard let widest = spans.max(), size.width > 0, size.height > 0 else { return nil }
        var best: (grid: CameraWallGrid, cellWidth: CGFloat)?
        for columns in widest...spans.reduce(0, +) {
            let grid = packed(spans, columns: columns)
            let cellWidth = grid.cellWidth(in: size, aspectRatio: aspectRatio)
            if cellWidth > (best?.cellWidth ?? 0) + 0.01 { best = (grid, cellWidth) }
        }
        return best?.grid
    }

    func cellWidth(in size: CGSize, aspectRatio: CGFloat) -> CGFloat {
        min(size.width / CGFloat(columns), size.height / CGFloat(rows) * aspectRatio)
    }

    static func packed(_ spans: [Int], columns: Int) -> CameraWallGrid {
        var occupied: [[Bool]] = []
        var cells: [Cell] = []
        var usedColumns = 0

        for span in spans {
            var row = 0
            search: while true {
                while occupied.count < row + span { occupied.append(Array(repeating: false, count: columns)) }
                for column in 0...(columns - span) {
                    let isFree = (row..<row + span).allSatisfy { y in !occupied[y][column..<column + span].contains(true) }
                    guard isFree else { continue }
                    for y in row..<row + span { for x in column..<column + span { occupied[y][x] = true } }
                    cells.append(Cell(column: column, row: row))
                    usedColumns = max(usedColumns, column + span)
                    break search
                }
                row += 1
            }
        }
        let usedRows = occupied.lastIndex { $0.contains(true) }.map { $0 + 1 } ?? 0
        return CameraWallGrid(columns: max(usedColumns, 1), rows: max(usedRows, 1), cells: cells)
    }
}
