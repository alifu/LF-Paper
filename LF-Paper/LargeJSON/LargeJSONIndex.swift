//
//  LargeJSONIndex.swift
//  LF-Paper
//

import Foundation

/// One object or array in a large file. 32 bytes each; scalars aren't stored at all.
nonisolated struct ContainerEntry: Equatable, Sendable {
    static let noParent = UInt32.max

    /// Offset of the `{` or `[`.
    let start: UInt64
    /// Offset just past the `}` or `]`.
    let end: UInt64
    let childCount: UInt32
    /// Containers nested anywhere inside this one; the next sibling container is `index + descendants + 1`.
    let descendants: UInt32
    /// Index of the enclosing container, or `noParent` for the root.
    let parent: UInt32
}

/// Where the `ordinal`-th child of a container starts, so a page of children can be read without
/// scanning the ones before it. `containerCursor` is the index of the next container at or after it.
nonisolated struct ChildCheckpoint: Equatable, Sendable {
    let ordinal: Int
    let offset: Int
    let containerCursor: Int
}

/// What one pass over the file counted.
nonisolated struct LargeJSONStats: Equatable, Sendable {
    nonisolated struct KeyCount: Equatable, Sendable {
        let key: String
        let count: Int
    }

    var objects = 0
    var arrays = 0
    var strings = 0
    var numbers = 0
    var booleans = 0
    var nulls = 0
    var maximumDepth = 0
    /// Object keys and how often each appears, most frequent first (limited; see the indexer).
    var keys: [KeyCount] = []
    /// `true` when there were more distinct keys than were counted.
    var hasMoreKeys = false

    var values: Int { objects + arrays + strings + numbers + booleans + nulls }
}

/// The structure of a large JSON file: every container, where pages of children start, and stats.
/// Memory is O(C) for C containers (32 bytes each), plus one checkpoint per 1,000 children.
nonisolated struct LargeJSONIndex: Sendable {
    static let checkpointInterval = 1_000

    let containers: [ContainerEntry]
    /// Checkpoints of containers with more than `checkpointInterval` children, by container index.
    let checkpoints: [Int: [ChildCheckpoint]]
    /// Where the top-level value sits (it may be a scalar, with no containers at all).
    let rootRange: Range<Int>
    let stats: LargeJSONStats

    /// The innermost container whose brackets enclose `offset`, or `nil`. O(log C + depth).
    ///
    /// Containers are sorted by start, and nest properly, so every container holding `offset` is the
    /// last container starting at or before it, or one of its ancestors.
    func innermostContainer(containing offset: Int) -> Int? {
        var low = 0
        var high = containers.count
        while low < high {
            let middle = (low + high) / 2
            if containers[middle].start <= UInt64(offset) {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var candidate = low - 1
        while candidate >= 0 {
            let entry = containers[candidate]
            if entry.end > UInt64(offset) { return candidate }
            guard entry.parent != ContainerEntry.noParent else { return nil }
            candidate = Int(entry.parent)
        }
        return nil
    }

    /// The checkpoint to start from to reach child `ordinal` of `container`.
    func checkpoint(before ordinal: Int, in container: Int) -> ChildCheckpoint? {
        guard let list = checkpoints[container] else { return nil }
        let position = ordinal / Self.checkpointInterval - 1 // checkpoint 0 is the container's start
        guard position >= 0 else { return nil }
        return list[min(position, list.count - 1)]
    }

    /// The last checkpoint of `container` at or before `offset`.
    func checkpoint(atOrBefore offset: Int, in container: Int) -> ChildCheckpoint? {
        guard let list = checkpoints[container] else { return nil }
        var low = 0
        var high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle].offset <= offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? list[low - 1] : nil
    }

    /// The `limit` arrays with the most items, largest first. O(C · limit), with a small `limit`.
    func largestArrays(in bytes: UnsafeBufferPointer<UInt8>, limit: Int) -> [Int] {
        var top: [Int] = []
        for (index, entry) in containers.enumerated() where entry.childCount > 0 && bytes[Int(entry.start)] == Byte.openBracket {
            guard top.count < limit || entry.childCount > containers[top[top.count - 1]].childCount else { continue }
            let position = top.firstIndex { containers[$0].childCount < entry.childCount } ?? top.count
            top.insert(index, at: position)
            if top.count > limit {
                top.removeLast()
            }
        }
        return top
    }
}
