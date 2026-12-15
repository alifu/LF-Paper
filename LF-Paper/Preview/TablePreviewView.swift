//
//  TablePreviewView.swift
//  LF-Paper
//

import SwiftUI

/// A CSV table: a pinned header row, a row-number column, and rows drawn only as they scroll into view.
struct TablePreviewView: View {
    let table: CSVTable

    private static let rowNumberWidth: CGFloat = 52
    private static let characterWidth: CGFloat = 7
    private static let cellPadding: CGFloat = 16
    private static let narrowestColumn = 6
    private static let widestColumn = 40
    /// Rows looked at to size a column, so a huge table doesn't cost a pass over every cell.
    private static let rowsToMeasure = 200

    /// How wide each column is: its longest text among the header and the first rows, within limits.
    static func columnWidths(for table: CSVTable) -> [CGFloat] {
        (0..<table.columnCount).map { column in
            let longest = ([table.header[column]] + table.rows.prefix(rowsToMeasure).map { $0[column] })
                .map { min($0.count, widestColumn) }
                .max() ?? 0
            return CGFloat(max(longest, narrowestColumn)) * characterWidth + cellPadding
        }
    }

    var body: some View {
        if table.columnCount == 0 {
            ContentUnavailableView("Empty File", systemImage: "tablecells")
        } else {
            VStack(spacing: 0) {
                grid
                if table.isTruncated {
                    Divider()
                    Text(truncationNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var grid: some View {
        let widths = Self.columnWidths(for: table)
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(table.rows.indices, id: \.self) { index in
                        row(table.rows[index], number: index + 1, widths: widths, isHeader: false)
                            .background(index.isMultiple(of: 2) ? Color.clear : Color.secondary.opacity(0.08))
                    }
                } header: {
                    row(table.header, number: nil, widths: widths, isHeader: true)
                        .background(.bar)
                }
            }
        }
        .accessibilityIdentifier("csv-table")
    }

    private func row(_ cells: [String], number: Int?, widths: [CGFloat], isHeader: Bool) -> some View {
        HStack(spacing: 0) {
            Text(number.map(String.init) ?? "")
                .foregroundStyle(.secondary)
                .frame(width: Self.rowNumberWidth, alignment: .trailing)
                .padding(.trailing, 8)
            ForEach(cells.indices, id: \.self) { column in
                Text(cells[column])
                    .fontWeight(isHeader ? .semibold : .regular)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(cells[column])
                    .frame(width: widths[column], alignment: .leading)
            }
        }
        .font(.system(.body, design: .monospaced))
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private var truncationNote: String {
        var parts: [String] = []
        if table.totalRows > table.rows.count {
            parts.append("first \(table.rows.count.formatted()) of \(table.totalRows.formatted()) rows")
        }
        if table.totalColumns > table.columnCount {
            parts.append("first \(table.columnCount.formatted()) of \(table.totalColumns.formatted()) columns")
        }
        return "Showing the " + parts.joined(separator: " and ") + ". Open the file to see it all."
    }
}
