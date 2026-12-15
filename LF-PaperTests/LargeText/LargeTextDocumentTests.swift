//
//  LargeTextDocumentTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// What the viewer shows for a line: bounded work and bounded text, whatever the file holds.
struct LargeTextDocumentTests {
    private func document(_ text: String, stride: Int = 4) throws -> LargeTextDocument {
        try document(Data(text.utf8), stride: stride)
    }

    private func document(_ data: Data, stride: Int = 4) throws -> LargeTextDocument {
        let file = MappedFile(url: URL(filePath: "/tmp/big.log"), data: data)
        let index = try file.withBytes { bytes throws(LargeTextError) in
            try LargeTextIndex.build(bytes: bytes, stride: stride)
        }
        return LargeTextDocument(file: file, index: index)
    }

    // MARK: Lines

    @Test func linesAreNumberedFromOneAndLackTheirLineBreaks() throws {
        let doc = try document("alpha\r\nbeta\n\ngamma")

        let lines = doc.displayLines(from: 0, count: 10)

        #expect(lines.map(\.number) == [1, 2, 3, 4])
        #expect(lines.map(\.text) == ["alpha", "beta", "", "gamma"])
    }

    @Test func aWindowOfLinesIsClampedToTheFile() throws {
        let doc = try document((0..<50).map { "line \($0)" }.joined(separator: "\n"))

        #expect(doc.displayLines(from: 10, count: 3).map(\.text) == ["line 10", "line 11", "line 12"])
        #expect(doc.displayLines(from: 48, count: 10).map(\.number) == [49, 50])
        #expect(doc.displayLines(from: 50, count: 10).isEmpty)
        #expect(doc.displayLines(from: -5, count: 2).isEmpty)
        #expect(doc.displayLines(from: 0, count: 0).isEmpty)
    }

    @Test func lineCountIsTheIndexsLineCount() throws {
        #expect(try document("a\nb\nc\n").lineCount == 3)
        #expect(try document("").lineCount == 0)
    }

    // MARK: Making text safe to draw

    @Test func tabsBecomeFourSpaces() throws {
        #expect(try document("a\tb").displayLines(from: 0, count: 1).first?.text == "a    b")
    }

    @Test func otherControlCharactersAreShownAsADot() throws {
        #expect(try document("a\u{1B}[0m\u{7}b").displayLines(from: 0, count: 1).first?.text == "a·[0m·b")
    }

    @Test func invalidUTF8BecomesReplacementCharactersInsteadOfFailing() throws {
        let doc = try document(Data([0x61, 0xFF, 0xFE, 0x62]))

        #expect(doc.displayLines(from: 0, count: 1).first?.text == "a\u{FFFD}\u{FFFD}b")
    }

    // MARK: Long lines

    @Test func aLongLineIsCutToTheLimitAndSaysHowMuchIsHidden() throws {
        let limit = LargeTextDocument.maximumDisplayedBytes
        let doc = try document(String(repeating: "x", count: limit + 3_000) + "\nnext")

        let line = try #require(doc.displayLines(from: 0, count: 1).first)

        #expect(line.text.utf8.count == limit)
        #expect(line.hiddenByteCount == 3_000)
        #expect(line.truncationNote?.hasSuffix("more bytes") == true)
        #expect(doc.displayLines(from: 1, count: 1).first?.truncationNote == nil)
    }

    @Test func aLineExactlyAtTheLimitIsNotCut() throws {
        let limit = LargeTextDocument.maximumDisplayedBytes
        let doc = try document(String(repeating: "x", count: limit))

        #expect(doc.displayLines(from: 0, count: 1).first?.hiddenByteCount == 0)
    }

    @Test func cuttingNeverSplitsACharacter() throws {
        let limit = LargeTextDocument.maximumDisplayedBytes
        let doc = try document(String(repeating: "€", count: limit)) // 3 bytes each, so the limit falls inside one

        let line = try #require(doc.displayLines(from: 0, count: 1).first)

        #expect(!line.text.contains("\u{FFFD}"))
        #expect(line.text.allSatisfy { $0 == "€" })
        #expect(line.text.utf8.count <= limit)
        #expect(line.text.utf8.count + line.hiddenByteCount == limit * 3)
    }

    @Test func aHugeLineCostsAsMuchAsTheLimitNotAsMuchAsTheLine() throws {
        let doc = try document(String(repeating: "y", count: 5_000_000))

        let line = try #require(doc.displayLines(from: 0, count: 1).first)

        #expect(line.text.utf8.count == LargeTextDocument.maximumDisplayedBytes)
        #expect(line.hiddenByteCount == 5_000_000 - LargeTextDocument.maximumDisplayedBytes)
    }

    // MARK: Finding a position

    @Test func theLineHoldingAByteOffsetIsFound() throws {
        let doc = try document("one\ntwo\nthree\n")

        #expect(doc.line(containing: 0) == 0)
        #expect(doc.line(containing: 4) == 1)
        #expect(doc.line(containing: 9) == 2)
    }

    @Test func aHitIsMappedToItsColumnsInTheDrawnText() throws {
        let doc = try document("a\tbXYZ\nsecond")
        let line = try #require(doc.displayLines(from: 0, count: 1).first)

        // "XYZ" is bytes 3..<6; before it the drawn text is "a" + 4 spaces + "b".
        #expect(doc.displayRange(ofHit: 3..<6, in: line) == NSRange(location: 6, length: 3))
    }

    @Test func columnsCountUTF16UnitsOfWhatComesBefore() throws {
        let doc = try document("é€😀XYZ")
        let line = try #require(doc.displayLines(from: 0, count: 1).first)
        let hitStart = "é€😀".utf8.count

        #expect(doc.displayRange(ofHit: hitStart..<(hitStart + 3), in: line) == NSRange(location: 4, length: 3)) // é, €, and 😀's two units
    }

    @Test func aHitInTheCutPartOfALineHasNoColumns() throws {
        let limit = LargeTextDocument.maximumDisplayedBytes
        let doc = try document(String(repeating: "x", count: limit) + "HIT")
        let line = try #require(doc.displayLines(from: 0, count: 1).first)

        #expect(doc.displayRange(ofHit: limit..<(limit + 3), in: line) == nil)
    }

    @Test func aHitOnAnotherLineHasNoColumns() throws {
        let doc = try document("first\nHIT")
        let line = try #require(doc.displayLines(from: 0, count: 1).first)

        #expect(doc.displayRange(ofHit: 6..<9, in: line) == nil)
    }
}
