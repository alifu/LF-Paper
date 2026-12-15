//
//  LargeTextIndex.swift
//  LF-Paper
//

import Foundation

nonisolated enum LargeTextError: Error, Equatable, Sendable {
    case cancelled
}

/// Where the lines of a huge text file start, so any line can be found without reading the ones before it.
///
/// Lines end at `\n`; `\r\n` counts as one line break, and a final line break doesn't start another line
/// ("a\nb\n" has two lines, "a\nb" too, an empty file none).
///
/// Costs, for a file of N bytes and L lines, with a checkpoint every `stride` lines (32 by default):
/// - building: O(N) time, one pass in chunks that can be cancelled between, with progress;
///   O(L / stride) memory, which stays small even for a file of nothing but line breaks
///   (a million lines take 31 250 offsets, 250 KB, where one offset per line would take 8 MB);
/// - finding line *k*: O(stride) `memchr` calls from the nearest checkpoint, no matter how big the file is;
/// - finding the line holding a byte offset: O(log(L / stride)) to pick the checkpoint, then O(stride) lines.
///
/// The index describes one version of one file: every lookup takes the bytes and refuses to answer (`nil`)
/// if their size is not the size that was indexed.
nonisolated struct LargeTextIndex: Sendable {
    static let defaultStride = 32
    /// How many bytes are scanned between checks for cancelling and progress reports.
    static let defaultChunkSize = 4 << 20
    private static let lineFeed: Int32 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D

    /// What building did, to show in tests that the work stays linear.
    struct Work: Equatable, Sendable {
        /// Bytes searched for a line break. Each byte once, so this equals the file size.
        let bytesScanned: Int
        /// Calls to the search; at most one per line break plus one per chunk, so no search starts over.
        let searchCalls: Int
    }

    let byteCount: Int
    let lineCount: Int
    let stride: Int
    /// The byte offset where line `0`, `stride`, `2 × stride`, … starts.
    let checkpoints: ContiguousArray<UInt64>
    let work: Work

    // MARK: Building

    /// Indexes `bytes` in the background-friendly way: `isCancelled` is asked and `progress` (0…1) reported
    /// once per chunk, so a huge file never holds the thread for long between checks.
    static func build(
        bytes: UnsafeBufferPointer<UInt8>,
        stride: Int = defaultStride,
        chunkSize: Int = defaultChunkSize,
        isCancelled: () -> Bool = { false },
        progress: (Double) -> Void = { _ in }
    ) throws(LargeTextError) -> LargeTextIndex {
        let stride = max(1, stride)
        let chunkSize = max(1, chunkSize)
        let total = bytes.count
        guard let base = bytes.baseAddress, total > 0 else {
            return LargeTextIndex(byteCount: 0, lineCount: 0, stride: stride, checkpoints: [], work: Work(bytesScanned: 0, searchCalls: 0))
        }

        var checkpoints: ContiguousArray<UInt64> = [0]
        var lineBreaks = 0
        var searchCalls = 0
        var position = 0
        while position < total {
            if isCancelled() { throw .cancelled }
            let chunkEnd = min(position + chunkSize, total)
            var cursor = position
            while cursor < chunkEnd {
                searchCalls += 1
                guard let found = memchr(base + cursor, lineFeed, chunkEnd - cursor) else { break }
                cursor = UnsafeRawPointer(base).distance(to: UnsafeRawPointer(found)) + 1
                lineBreaks += 1
                // The line after the break starts at `cursor`; a break at the very end starts no line.
                if lineBreaks.isMultiple(of: stride), cursor < total {
                    checkpoints.append(UInt64(cursor))
                }
            }
            position = chunkEnd
            progress(Double(position) / Double(total))
        }

        let endsWithLineBreak = bytes[total - 1] == UInt8(lineFeed)
        return LargeTextIndex(
            byteCount: total,
            lineCount: lineBreaks + (endsWithLineBreak ? 0 : 1),
            stride: stride,
            checkpoints: checkpoints,
            work: Work(bytesScanned: total, searchCalls: searchCalls)
        )
    }

    // MARK: Looking up

    /// Where line `line` (counted from 0) starts, or `nil` if there is no such line.
    func lineStart(_ line: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        guard matches(bytes), line >= 0, line < lineCount else { return nil }
        var current = (line / stride) * stride
        var offset = Int(checkpoints[line / stride])
        while current < line {
            guard let lineBreak = Self.lineBreak(in: bytes, from: offset) else { return nil }
            offset = lineBreak + 1
            current += 1
        }
        return offset
    }

    /// The bytes of line `line` without its line break (`\n` or `\r\n`), or `nil` if there is no such line.
    func lineRange(_ line: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Range<Int>? {
        guard let start = lineStart(line, in: bytes) else { return nil }
        return Self.contentRange(startingAt: start, in: bytes)
    }

    /// Up to `count` lines from line `first` on, read in one pass: the start is looked up once.
    func lines(from first: Int, count: Int, in bytes: UnsafeBufferPointer<UInt8>) -> [Range<Int>] {
        guard count > 0, var start = lineStart(first, in: bytes) else { return [] }
        let last = min(first + count, lineCount)
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity(last - first)
        for _ in first..<last {
            ranges.append(Self.contentRange(startingAt: start, in: bytes))
            guard let lineBreak = Self.lineBreak(in: bytes, from: start) else { break }
            start = lineBreak + 1
        }
        return ranges
    }

    /// The line (counted from 0) that holds the byte at `offset`. A line break belongs to the line it ends,
    /// and an offset past the end belongs to the last line. `nil` for an empty file.
    func line(containing offset: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        guard matches(bytes), lineCount > 0 else { return nil }
        let target = min(max(offset, 0), byteCount - 1)
        var probes = 0
        let checkpoint = Self.lastCheckpoint(atOrBefore: target, in: checkpoints, probes: &probes)
        var line = checkpoint * stride
        var position = Int(checkpoints[checkpoint])
        while let lineBreak = Self.lineBreak(in: bytes, from: position), lineBreak < target {
            line += 1
            position = lineBreak + 1
        }
        return min(line, lineCount - 1)
    }

    /// The index of the last checkpoint at or before `offset` (the first one if none is), found by binary
    /// search. `probes` counts the checkpoints compared, at most ⌈log₂ n⌉ + 1.
    static func lastCheckpoint(atOrBefore offset: Int, in checkpoints: ContiguousArray<UInt64>, probes: inout Int) -> Int {
        var low = 0
        var high = checkpoints.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            probes += 1
            if checkpoints[middle] <= UInt64(offset) {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    // MARK: Helpers

    /// An index only describes the file it was built from; a file that changed size is not read through it.
    private func matches(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        bytes.count == byteCount
    }

    /// The offset of the next `\n` at or after `start`, if any.
    private static func lineBreak(in bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
        guard start < bytes.count, let base = bytes.baseAddress,
              let found = memchr(base + start, lineFeed, bytes.count - start)
        else { return nil }
        return UnsafeRawPointer(base).distance(to: UnsafeRawPointer(found))
    }

    /// The line that starts at `start`, without its line break.
    private static func contentRange(startingAt start: Int, in bytes: UnsafeBufferPointer<UInt8>) -> Range<Int> {
        guard let lineBreak = lineBreak(in: bytes, from: start) else { return start..<bytes.count }
        let hasCarriageReturn = lineBreak > start && bytes[lineBreak - 1] == carriageReturn
        return start..<(hasCarriageReturn ? lineBreak - 1 : lineBreak)
    }
}
