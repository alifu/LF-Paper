//
//  LargeJSONSearch.swift
//  LF-Paper
//

import Foundation

/// Where a text search found the query in a large file.
nonisolated struct LargeJSONSearchHits: Equatable, Sendable {
    /// Byte offsets of the first hits, in file order.
    let offsets: [Int]
    /// Every hit in the file, including those past the limit.
    let total: Int
}

/// Searching a large file's raw bytes, and going to a value by path.
nonisolated enum LargeJSONSearch {
    /// Hits past this are counted but not listed.
    static let hitLimit = 500
    /// Cancellation is checked this often (in bytes).
    static let cancellationInterval = 16 << 20

    /// Finds `query` in the bytes with Boyer–Moore–Horspool: O(N) worst case, usually less, and
    /// O(1) extra memory besides the listed hits. Without case sensitivity, ASCII letters match in
    /// either case; other characters must match exactly. Text is matched as it is written in the
    /// file, so `é` doesn't find `é`.
    static func find(
        _ query: String,
        isCaseSensitive: Bool,
        in bytes: UnsafeBufferPointer<UInt8>,
        limit: Int = hitLimit,
        isCancelled: () -> Bool = { false }
    ) throws(LargeJSONError) -> LargeJSONSearchHits {
        let foldsCase = !isCaseSensitive
        let needle = Array(query.utf8).map { fold($0, foldsCase) }
        guard !needle.isEmpty, needle.count <= bytes.count else { return LargeJSONSearchHits(offsets: [], total: 0) }

        let last = needle.count - 1
        var shift = [Int](repeating: needle.count, count: 256)
        for (position, byte) in needle.enumerated().dropLast() {
            shift[Int(byte)] = last - position
        }

        var offsets: [Int] = []
        var total = 0
        var start = 0
        var nextCheck = cancellationInterval
        while start + last < bytes.count {
            if start >= nextCheck {
                if isCancelled() { throw .cancelled }
                nextCheck = start + cancellationInterval
            }
            var position = last
            while position >= 0, fold(bytes[start + position], foldsCase) == needle[position] {
                position -= 1
            }
            if position < 0 {
                total += 1
                if offsets.count < limit {
                    offsets.append(start)
                }
                start += needle.count // hits don't overlap
            } else {
                start += shift[Int(fold(bytes[start + last], foldsCase))]
            }
        }
        return LargeJSONSearchHits(offsets: offsets, total: total)
    }

    /// ASCII `A`–`Z` become lowercase when folding; every other byte stays as it is.
    @inline(__always)
    private static func fold(_ byte: UInt8, _ foldsCase: Bool) -> UInt8 {
        foldsCase && byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte
    }

    /// The values holding each hit, once each, in file order. O(hits · d · (log C + 1,000)).
    static func nodes(holding hits: LargeJSONSearchHits, in document: LargeJSONDocument) -> [LargeJSONNode] {
        var seen: Set<JSONPath> = []
        return hits.offsets.compactMap { offset in
            let nodes = document.nodes(along: document.steps(toOffset: offset))
            let node = nodes.last ?? document.root
            return seen.insert(node.path).inserted ? node : nil
        }
    }

    /// A path written as `$.a.b[3]['c d']`: plain names and indexes only, followed one level at a
    /// time (O(Σ children along the path)). Wildcards, `..`, slices and filters would mean reading
    /// the whole file, so they're refused with a message.
    static func path(from text: String) throws(JSONPathQueryError) -> JSONPath {
        let query = try JSONPathQuery.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var components: [JSONPathComponent] = []
        for segment in query.segments {
            guard case .child(let selectors) = segment, selectors.count == 1 else { throw unsupported }
            switch selectors[0] {
            case .name(let name): components.append(.key(name))
            case .index(let index): components.append(.index(index))
            default: throw unsupported
            }
        }
        return JSONPath(components: components)
    }

    private static var unsupported: JSONPathQueryError {
        JSONPathQueryError(message: "Large files support plain paths only, such as $.users[3].name.", column: 1)
    }
}
