//
//  LargeTextDocument.swift
//  LF-Paper
//

import Foundation

/// A line ready to draw.
nonisolated struct DisplayLine: Equatable, Sendable {
    /// Counted from 1, as in a gutter.
    let number: Int
    /// The text to draw: tabs and control characters replaced, and cut if the line is very long.
    let text: String
    /// The whole line's bytes in the file, without its line break.
    let byteRange: Range<Int>
    /// The bytes `text` stands for; the rest of the line is cut.
    let shownByteRange: Range<Int>

    var hiddenByteCount: Int { byteRange.count - shownByteRange.count }

    var truncationNote: String? {
        hiddenByteCount > 0 ? "… \(hiddenByteCount.formatted(.number)) more bytes" : nil
    }
}

/// A huge text file mapped into memory, with its line index: gives out the lines to draw and nothing else.
/// Reading a window of lines costs O(window + stride), however big the file or its lines are: each line
/// shows at most `maximumDisplayedBytes`, so a one-gigabyte line is no slower than a short one.
nonisolated struct LargeTextDocument: Sendable {
    /// A line longer than this is cut. About two screens of text; a longer line can't be read in a viewer anyway.
    static let maximumDisplayedBytes = 2_000
    private static let tabWidth = 4
    private static let controlCharacterStandIn: Character = "·"
    private static let firstContinuationByte: UInt8 = 0x80
    private static let firstLeadOrAsciiByte: UInt8 = 0xC0

    let file: MappedFile
    let index: LargeTextIndex

    var lineCount: Int { index.lineCount }

    /// Up to `count` lines from line `first` (counted from 0), cut at the end of the file.
    func displayLines(from first: Int, count: Int) -> [DisplayLine] {
        guard first >= 0 else { return [] }
        return file.withBytes { bytes in
            index.lines(from: first, count: count, in: bytes).enumerated().map { offset, range in
                Self.displayLine(number: first + offset + 1, range: range, in: bytes)
            }
        }
    }

    /// The line (counted from 0) holding the byte at `offset`.
    func line(containing offset: Int) -> Int? {
        file.withBytes { index.line(containing: offset, in: $0) }
    }

    /// Where `hit` (bytes in the file) falls in `line.text`, in UTF-16 units, or `nil` if it isn't
    /// inside the part of the line that is drawn.
    func displayRange(ofHit hit: Range<Int>, in line: DisplayLine) -> NSRange? {
        guard hit.lowerBound >= line.shownByteRange.lowerBound, hit.upperBound <= line.shownByteRange.upperBound else { return nil }
        return file.withBytes { bytes in
            let before = Self.text(of: line.byteRange.lowerBound..<hit.lowerBound, in: bytes)
            let inside = Self.text(of: hit, in: bytes)
            return NSRange(location: before.utf16.count, length: inside.utf16.count)
        }
    }

    // MARK: Making a line

    private static func displayLine(number: Int, range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> DisplayLine {
        let shown = range.lowerBound..<cutPoint(of: range, in: bytes)
        return DisplayLine(number: number, text: text(of: shown, in: bytes), byteRange: range, shownByteRange: shown)
    }

    /// Where a long line is cut: `maximumDisplayedBytes` in, moved back so no character is split.
    private static func cutPoint(of range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> Int {
        guard range.count > maximumDisplayedBytes else { return range.upperBound }
        var cut = range.lowerBound + maximumDisplayedBytes
        while cut > range.lowerBound, isContinuation(bytes[cut]) {
            cut -= 1
        }
        return cut
    }

    /// A UTF-8 byte in the middle of a character (10xxxxxx).
    private static func isContinuation(_ byte: UInt8) -> Bool {
        byte >= firstContinuationByte && byte < firstLeadOrAsciiByte
    }

    /// The bytes as text that is safe to draw. Invalid UTF-8 becomes U+FFFD rather than failing.
    private static func text(of range: Range<Int>, in bytes: UnsafeBufferPointer<UInt8>) -> String {
        sanitized(String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self))
    }

    private static func sanitized(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x09: result.append(String(repeating: " ", count: tabWidth))
            case 0..<0x20, 0x7F: result.append(controlCharacterStandIn)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
