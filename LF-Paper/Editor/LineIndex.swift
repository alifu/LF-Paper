//
//  LineIndex.swift
//  LF-Paper
//

import Foundation

/// Where each line starts, for turning character positions into line numbers.
/// Lines end at "\n", so "\r\n" counts as a single line break.
///
/// After an edit it is patched rather than rebuilt (`apply`): the starts of the lines after the edit are
/// stored with one shared offset (`shift`), so typing in one place costs the same however long the file is.
/// Like the gap of a gap buffer, the shifted part only moves when edits move to another place.
nonisolated struct LineIndex: Sendable {
    /// UTF-16 offset of the first character of each line, before `shift` is added to the ones at
    /// `shiftedFrom` and after. Sorted once `shift` is applied.
    private var stored: [Int]
    private var shiftedFrom: Int
    private var shift: Int
    /// The length of the text this describes (UTF-16 units), so a caller can tell the index is out of date.
    private(set) var length: Int

    init(text: NSString) {
        var starts = [0]
        var searchRange = NSRange(location: 0, length: text.length)
        while true {
            let newline = text.range(of: "\n", options: .literal, range: searchRange)
            guard newline.location != NSNotFound else { break }
            let nextLineStart = NSMaxRange(newline)
            starts.append(nextLineStart)
            searchRange = NSRange(location: nextLineStart, length: text.length - nextLineStart)
        }
        stored = starts
        shiftedFrom = starts.count
        shift = 0
        length = text.length
    }

    var lineCount: Int { stored.count }

    /// UTF-16 offset of the first character of the line (counted from 0).
    func start(ofLine line: Int) -> Int {
        line < shiftedFrom ? stored[line] : stored[line] + shift
    }

    /// Every line start, in order. O(L): for tests and one-off uses; loops use `start(ofLine:)`.
    var lineStarts: [Int] {
        (0..<lineCount).map(start(ofLine:))
    }

    /// The 1-based line containing the character at `characterIndex`.
    func lineNumber(at characterIndex: Int) -> Int {
        var low = 0
        var high = lineCount - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if start(ofLine: middle) <= characterIndex {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low + 1
    }

    /// Brings the index up to date after an edit, without searching the whole text again.
    ///
    /// `oldLength` characters were replaced by the ones at `newRange` of `text` (the text after the edit).
    /// Only that new range is searched for line breaks. Finding the edit takes O(log L); the starts after
    /// it are not touched, only the shared offset changes, unless the previous edit was somewhere else:
    /// then the starts between the two places are rewritten (O(distance)).
    mutating func apply(oldLength: Int, newRange: NSRange, in text: NSString) {
        let oldEnd = newRange.location + oldLength
        // A line start is the position after a "\n". Those after the edit's first character and up to its
        // old end belonged to breaks that no longer exist.
        let kept = firstLine(whereStartExceeds: newRange.location)
        let moved = firstLine(whereStartExceeds: oldEnd)
        let delta = newRange.length - oldLength

        var inserted: [Int] = []
        var searchRange = newRange
        while searchRange.length > 0 {
            let newline = text.range(of: "\n", options: .literal, range: searchRange)
            guard newline.location != NSNotFound else { break }
            inserted.append(NSMaxRange(newline))
            searchRange = NSRange(location: NSMaxRange(newline), length: NSMaxRange(newRange) - NSMaxRange(newline))
        }

        moveShiftedPart(to: moved)
        shift += delta
        stored.replaceSubrange(kept..<moved, with: inserted)
        shiftedFrom = kept + inserted.count
        length += delta
    }

    /// Makes `line` the first one stored with the offset, by writing the real starts of the lines
    /// between the old place and the new one.
    private mutating func moveShiftedPart(to line: Int) {
        guard shift != 0 else { return } // nothing to write: stored and real starts are the same
        if shiftedFrom < line {
            for index in shiftedFrom..<line { stored[index] += shift }
        } else if shiftedFrom > line {
            for index in line..<shiftedFrom { stored[index] -= shift }
        }
        shiftedFrom = line
    }

    /// The index of the first line whose start is greater than `position`. O(log L).
    private func firstLine(whereStartExceeds position: Int) -> Int {
        var low = 0
        var high = lineCount
        while low < high {
            let middle = (low + high) / 2
            if start(ofLine: middle) <= position { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
