//
//  PreviewRenderingTests.swift
//  LF-PaperTests
//

import AppKit
import SwiftUI
import Testing
@testable import LF_Paper

/// Draws the table and image previews offscreen (no waiting: see the note in `OffscreenRenderer` users).
@MainActor
struct PreviewRenderingTests {
    private static let size = NSSize(width: 520, height: 300)

    private func table(rows: Int = 30) throws -> CSVTable {
        let csv = "name,city,score\n" + (1...rows).map { "person \($0),town \($0),\($0 * 7)" }.joined(separator: "\n")
        return try CSVTable.parse(csv)
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func theTableIsDrawnInBothAppearances(appearance: NSAppearance.Name) throws {
        let picture = try OffscreenRenderer.render(TablePreviewView(table: try table()), size: Self.size, appearance: appearance)
        try OffscreenRenderer.attach(picture, named: "csv-table-\(appearance.rawValue)")

        let blank = try OffscreenRenderer.blankContentPixels(size: Self.size, appearance: appearance)
        #expect(OffscreenRenderer.contentPixels(in: picture, appearance: appearance) > blank + 800)
    }

    @Test func aTruncatedTableSaysSoAtTheBottom() throws {
        // The same rows twice; only the totals differ, so the note is the only difference between the pictures.
        let shown = try table(rows: 30)
        let whole = CSVTable(header: shown.header, rows: shown.rows, totalRows: shown.rows.count, totalColumns: shown.columnCount)
        let truncated = CSVTable(header: shown.header, rows: shown.rows, totalRows: 5_000, totalColumns: shown.columnCount)
        #expect(truncated.isTruncated && !whole.isTruncated)

        let withNote = try OffscreenRenderer.render(TablePreviewView(table: truncated), size: Self.size, appearance: .aqua)
        let without = try OffscreenRenderer.render(TablePreviewView(table: whole), size: Self.size, appearance: .aqua)

        // The note takes the bottom strip, which shows table rows when there is none.
        var differing = 0
        for y in (withNote.pixelsHigh - 40)..<withNote.pixelsHigh {
            for x in 0..<withNote.pixelsWide {
                let a = withNote.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                let b = without.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                if let a, let b, abs(a.redComponent - b.redComponent) + abs(a.alphaComponent - b.alphaComponent) > 0.3 { differing += 1 }
            }
        }
        #expect(differing > 100)
    }

    @Test func anEmptyTableSaysSo() throws {
        let empty = try OffscreenRenderer.render(TablePreviewView(table: try CSVTable.parse("")), size: Self.size, appearance: .aqua)
        let blank = try OffscreenRenderer.blankContentPixels(size: Self.size, appearance: .aqua)

        #expect(OffscreenRenderer.contentPixels(in: empty, appearance: .aqua) > blank + 100)
    }

    @Test func columnsFitTheirTextWithinLimits() throws {
        let table = try CSVTable.parse("a,long header here\nxx,y\n\(String(repeating: "z", count: 500)),y")

        let widths = TablePreviewView.columnWidths(for: table)

        #expect(widths.count == 2)
        #expect(widths[0] > 6 * 7, "wider than the minimum because of the long cell")
        #expect(widths[0] < 41 * 7 + 20, "a 500-character cell does not make a 3,500 pt column")
        #expect(widths[1] > widths[0] * 0.3)
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func anImageIsDrawnToFitWithItsSize(appearance: NSAppearance.Name) throws {
        let context = try #require(CGContext(
            data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let image = ImagePreview.Loaded(cgImage: try #require(context.makeImage()), pixelSize: CGSize(width: 2_000, height: 1_000))

        let picture = try OffscreenRenderer.render(
            ImagePreviewView(name: "red.png", image: image, fileSize: 12_345), size: Self.size, appearance: appearance
        )
        try OffscreenRenderer.attach(picture, named: "image-preview-\(appearance.rawValue)")

        var red = 0
        for x in stride(from: 0, to: picture.pixelsWide, by: 2) {
            for y in stride(from: 0, to: picture.pixelsHigh, by: 2) {
                if let color = picture.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.redComponent > 0.8, color.greenComponent < 0.25 { red += 1 }
            }
        }
        #expect(red > 1_500, "the picture fills most of the column")
    }
}
