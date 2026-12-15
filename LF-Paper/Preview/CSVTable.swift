//
//  CSVTable.swift
//  LF-Paper
//

import Foundation

/// A CSV file as a table to show. Only the first rows and columns are kept, so the preview stays quick
/// and small however big the file is; the totals say how much was left out.
nonisolated struct CSVTable: Equatable, Sendable {
    static let maximumRows = 2_000
    static let maximumColumns = 100

    /// Column titles from the first row, padded to `columnCount`.
    let header: [String]
    /// Data rows (after the header), each padded to `columnCount`.
    let rows: [[String]]
    /// Data rows in the file.
    let totalRows: Int
    /// Widest row in the file.
    let totalColumns: Int

    var columnCount: Int { header.count }
    var isTruncated: Bool { totalRows > rows.count || totalColumns > columnCount }

    static func parse(_ csv: String) throws(ConversionError) -> CSVTable {
        let parsed = try CSVConversion.rows(fromCSV: csv)
        guard let first = parsed.first else {
            return CSVTable(header: [], rows: [], totalRows: 0, totalColumns: 0)
        }
        let widest = parsed.reduce(first.count) { max($0, $1.count) }
        let columns = min(widest, maximumColumns)
        let dataRows = parsed.dropFirst()
        return CSVTable(
            header: padded(first, to: columns),
            rows: dataRows.prefix(maximumRows).map { padded($0, to: columns) },
            totalRows: dataRows.count,
            totalColumns: widest
        )
    }

    private static func padded(_ row: [String], to count: Int) -> [String] {
        let kept = Array(row.prefix(count))
        return kept + Array(repeating: "", count: count - kept.count)
    }
}
