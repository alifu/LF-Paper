//
//  LargeTextSearch.swift
//  LF-Paper
//

import Foundation

/// Finds text in a mapped file without reading it into memory.
///
/// O(N) time for N bytes: the file is searched in chunks (`memmem`, which is fast on the raw bytes), each
/// chunk's window reaching `needle.count - 1` bytes into the next so a match across the edge is found, once.
/// O(1) extra memory besides the hits, which stop at `hitLimit`. Cancellable between chunks.
nonisolated enum LargeTextSearch {
    /// Enough hits to browse; a search that finds more says so instead of filling memory.
    static let hitLimit = 10_000
    static let defaultChunkSize = 4 << 20

    /// What the search did, to show in tests that the work stays linear.
    struct Work: Equatable, Sendable {
        /// Bytes searched, counting the few bytes of overlap at the end of each chunk twice.
        let bytesScanned: Int
        let windows: Int
    }

    struct Result: Equatable, Sendable {
        /// Where each match starts, in bytes, in file order. Matches don't overlap.
        let hits: [Int]
        /// There were more matches than `limit`.
        let isCapped: Bool
        let work: Work
    }

    /// `isCaseSensitive == false` ignores the case of ASCII letters only; other characters match exactly.
    static func run(
        needle: [UInt8],
        isCaseSensitive: Bool,
        in bytes: UnsafeBufferPointer<UInt8>,
        chunkSize: Int = defaultChunkSize,
        limit: Int = hitLimit,
        isCancelled: () -> Bool = { false },
        progress: (Double) -> Void = { _ in }
    ) throws(LargeTextError) -> Result {
        let total = bytes.count
        let length = needle.count
        guard length > 0, length <= total, let base = bytes.baseAddress else {
            return Result(hits: [], isCapped: false, work: Work(bytesScanned: 0, windows: 0))
        }
        let chunkSize = max(1, chunkSize)
        let target = isCaseSensitive ? needle : needle.map(folded)

        var hits: [Int] = []
        var isCapped = false
        var scanned = 0
        var windows = 0
        var cursor = 0
        while cursor < total, !isCapped {
            if isCancelled() { throw .cancelled }
            let chunkEnd = min(cursor + chunkSize, total)
            let windowEnd = min(chunkEnd + length - 1, total)
            windows += 1
            scanned += windowEnd - cursor

            var from = cursor
            var next = chunkEnd
            // The window ends `length - 1` bytes past the chunk, so a match that fits in it starts inside the
            // chunk: each match is found by exactly one window, and one across the edge is not missed.
            while from + length <= windowEnd,
                  let start = firstMatch(of: target, isCaseSensitive: isCaseSensitive, in: base, from: from, to: windowEnd) {
                hits.append(start)
                if hits.count > limit {
                    hits.removeLast()
                    isCapped = true
                    break
                }
                from = start + length
                next = max(next, from)
            }
            cursor = next
            progress(Double(cursor) / Double(total))
        }
        return Result(hits: hits, isCapped: isCapped, work: Work(bytesScanned: scanned, windows: windows))
    }

    // MARK: Matching

    private static func firstMatch(
        of needle: [UInt8], isCaseSensitive: Bool, in base: UnsafePointer<UInt8>, from: Int, to end: Int
    ) -> Int? {
        if isCaseSensitive {
            guard let found = memmem(base + from, end - from, needle, needle.count) else { return nil }
            return UnsafeRawPointer(base).distance(to: UnsafeRawPointer(found))
        }
        return firstFoldedMatch(of: needle, in: base, from: from, to: end)
    }

    /// `needle` is already lowercased; the text is lowercased byte by byte as it is compared.
    private static func firstFoldedMatch(of needle: [UInt8], in base: UnsafePointer<UInt8>, from: Int, to end: Int) -> Int? {
        let length = needle.count
        let first = needle[0]
        var start = from
        while start + length <= end {
            if folded(base[start]) == first {
                var matched = 1
                while matched < length, folded(base[start + matched]) == needle[matched] {
                    matched += 1
                }
                if matched == length { return start }
            }
            start += 1
        }
        return nil
    }

    private static let upperA: UInt8 = 0x41
    private static let upperZ: UInt8 = 0x5A
    private static let caseOffset: UInt8 = 0x20

    private static func folded(_ byte: UInt8) -> UInt8 {
        byte >= upperA && byte <= upperZ ? byte + caseOffset : byte
    }
}
