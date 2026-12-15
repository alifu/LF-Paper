//
//  LineIndexTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

struct LineIndexTests {

    @Test func emptyTextHasOneLine() {
        let index = LineIndex(text: "")

        #expect(index.lineStarts == [0])
        #expect(index.lineCount == 1)
    }

    @Test func recordsTheStartOfEveryLine() {
        #expect(LineIndex(text: "ab\ncd\ne").lineStarts == [0, 3, 6])
    }

    @Test func trailingNewlineStartsAnEmptyLastLine() {
        #expect(LineIndex(text: "a\n").lineStarts == [0, 2])
    }

    @Test func windowsLineEndingsCountOnce() {
        #expect(LineIndex(text: "a\r\nb").lineStarts == [0, 3])
    }

    @Test func lineNumberIsOneBasedAndIncludesTheNewline() {
        let index = LineIndex(text: "ab\ncd\ne")

        #expect(index.lineNumber(at: 0) == 1)
        #expect(index.lineNumber(at: 2) == 1) // the "\n" ending line 1
        #expect(index.lineNumber(at: 3) == 2)
        #expect(index.lineNumber(at: 6) == 3)
        #expect(index.lineNumber(at: 7) == 3) // end of text
    }

    // MARK: Patching after an edit

    /// Applies one edit to `text` and returns the patched index, to compare with a fresh one.
    private func patched(_ index: LineIndex, _ text: String, replacing range: NSRange, with replacement: String) -> (LineIndex, String) {
        let result = (text as NSString).replacingCharacters(in: range, with: replacement)
        let newRange = NSRange(location: range.location, length: (replacement as NSString).length)
        var patched = index
        patched.apply(oldLength: range.length, newRange: newRange, in: result as NSString)
        return (patched, result)
    }

    @Test(arguments: [
        ("ab\ncd\ne", NSRange(location: 1, length: 0), "X"), // typing in a line
        ("ab\ncd\ne", NSRange(location: 2, length: 0), "\n"), // Return at the end of a line
        ("ab\ncd\ne", NSRange(location: 2, length: 1), ""), // deleting a line break joins two lines
        ("ab\ncd\ne", NSRange(location: 1, length: 4), "Z"), // replacing across lines
        ("ab\ncd\ne", NSRange(location: 3, length: 0), "x\ny\nz"), // pasting lines
        ("ab\ncd\ne", NSRange(location: 0, length: 7), ""), // clearing everything
        ("", NSRange(location: 0, length: 0), "a\nb"), // typing into an empty text
        ("a\n", NSRange(location: 2, length: 0), "b"), // typing on the empty last line
        ("a\r\nb", NSRange(location: 1, length: 1), ""), // deleting the carriage return
    ])
    func patchingGivesTheSameLinesAsStartingOver(start: String, range: NSRange, replacement: String) {
        let (index, text) = patched(LineIndex(text: start as NSString), start, replacing: range, with: replacement)

        #expect(index.lineStarts == LineIndex(text: text as NSString).lineStarts)
        #expect(index.length == (text as NSString).length)
    }

    @Test func manyRandomEditsNeverDriftFromAFreshIndex() {
        var generator = SplitMix64(seed: 42)
        let alphabet = ["a", "b", "\n", "\n", "é", "日本", "\r\n", " "]
        var text = "first\nsecond\n\nfourth"
        var index = LineIndex(text: text as NSString)

        for step in 0..<2_000 {
            let length = (text as NSString).length
            let location = Int(generator.next() % UInt64(length + 1))
            let removed = Int(generator.next() % UInt64(min(6, length - location) + 1))
            let inserted = (0..<Int(generator.next() % 5)).map { _ in alphabet[Int(generator.next() % UInt64(alphabet.count))] }.joined()
            (index, text) = patched(index, text, replacing: NSRange(location: location, length: removed), with: inserted)

            #expect(index.lineStarts == LineIndex(text: text as NSString).lineStarts, "after edit \(step)")
        }
    }

    @Test func lineStartsAndLineNumbersStayRightWhenEditsHappenInDifferentPlaces() {
        // Edits jump around, so the shifted part of the index moves back and forth.
        var text = (0..<50).map { "line \($0)" }.joined(separator: "\n")
        var index = LineIndex(text: text as NSString)
        let places = [40, 5, 45, 2, 30, 30, 31, 0, 1_000, 10]

        for place in places {
            let location = min(place, (text as NSString).length)
            (index, text) = patched(index, text, replacing: NSRange(location: location, length: 0), with: "ab")
            let fresh = LineIndex(text: text as NSString)

            #expect(index.lineStarts == fresh.lineStarts)
            for line in 0..<fresh.lineCount {
                #expect(index.start(ofLine: line) == fresh.lineStarts[line])
            }
            for position in stride(from: 0, through: (text as NSString).length, by: 7) {
                #expect(index.lineNumber(at: position) == fresh.lineNumber(at: position))
            }
        }
    }

    @Test func typingInOnePlaceTouchesNoLineStartsOtherThanTheEdit() {
        let line = "2026-12-15 12:00:00 INFO request handled path=/api/items/12345 status=200 user=alice\n"
        var text = String(repeating: line, count: 35_000) as NSString
        var index = LineIndex(text: text)
        let place = 1_500_000
        let clock = ContinuousClock()

        // The first edit may move the shifted part; the ones after it, in the same place, should not.
        text = text.replacingCharacters(in: NSRange(location: place, length: 0), with: "x") as NSString
        index.apply(oldLength: 0, newRange: NSRange(location: place, length: 1), in: text)
        var typing = Duration.zero
        for offset in 1...50 {
            text = text.replacingCharacters(in: NSRange(location: place + offset, length: 0), with: "x") as NSString
            typing += clock.measure { index.apply(oldLength: 0, newRange: NSRange(location: place + offset, length: 1), in: text) }
        }

        #expect(index.lineStarts == LineIndex(text: text).lineStarts)
        #expect(typing / 50 < .milliseconds(1), "each keystroke: \(typing / 50)")
    }

    @Test func aPatchTouchesTheEditNotTheWholeText() {
        let line = "2026-12-15 12:00:00 INFO request handled path=/api/items/12345 status=200 user=alice\n"
        let text = String(repeating: line, count: 35_000) // 3 MB in log-sized lines
        let index = LineIndex(text: text as NSString)
        let edited = (text as NSString).replacingCharacters(in: NSRange(location: 1_000_000, length: 0), with: "x") as NSString
        let editRange = NSRange(location: 1_000_000, length: 1)
        let clock = ContinuousClock()

        var patched = index
        let patchTime = clock.measure { patched.apply(oldLength: 0, newRange: editRange, in: edited) }
        let rebuildTime = clock.measure { _ = LineIndex(text: edited) }

        #expect(patched.lineStarts == LineIndex(text: edited).lineStarts)
        // Patching copies the line starts but never searches the text: well under a rebuild.
        #expect(patchTime < rebuildTime / 2)
    }
}

/// A small, fixed random sequence so a failure can be replayed.
private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
