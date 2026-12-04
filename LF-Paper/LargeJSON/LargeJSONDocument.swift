//
//  LargeJSONDocument.swift
//  LF-Paper
//

import Foundation

/// A value in a large file, as the tree shows it. Built on demand from the index and the bytes.
nonisolated struct LargeJSONNode: Equatable, Sendable {
    let path: JSONPath
    /// The key, `[index]`, or "root".
    let title: String
    let kind: JSONTreeNode.Kind
    /// The value's bytes in the file (without its key).
    let valueRange: Range<Int>
    /// Index of the container, for objects and arrays.
    let container: Int?
    let childCount: Int
    /// "3 keys", "12 items", or the scalar (long strings shortened).
    let summary: String

    var isExpandable: Bool { childCount > 0 }
}

/// One step from a container down to the child that holds something.
nonisolated struct LargeJSONStep: Equatable, Sendable {
    let container: Int
    let ordinal: Int
}

/// A large JSON file opened read-only: the mapped bytes plus their index.
///
/// Costs, for N bytes, C containers, depth d and k children:
/// - children ordinals `a..<b` of a container: O((b − a) + 1,000), from the nearest checkpoint;
/// - the path to a byte offset: O(d · (log C + 1,000));
/// - a node's summary: O(1) for containers, O(length) up to 120 characters for scalars.
nonisolated final class LargeJSONDocument: Sendable {
    /// Strings longer than this are shortened in summaries (as in the regular tree).
    static let summaryLimit = 120

    let file: MappedFile
    let index: LargeJSONIndex

    init(file: MappedFile, index: LargeJSONIndex) {
        self.file = file
        self.index = index
    }

    var root: LargeJSONNode {
        file.withBytes { bytes in
            let range = index.rootRange
            let container = index.containers.first.flatMap { $0.start == UInt64(range.lowerBound) ? 0 : nil }
            return makeNode(bytes, path: .root, title: "root", valueRange: range, container: container)
        }
    }

    /// The children of `node` with ordinals in `ordinals` (clamped to what exists).
    func children(of node: LargeJSONNode, in ordinals: Range<Int>) -> [LargeJSONNode] {
        guard let container = node.container else { return [] }
        let isObject = node.kind == .object
        return file.withBytes { bytes in
            entries(bytes, of: container, in: ordinals).map { entry in
                let component: JSONPathComponent
                let title: String
                if isObject, let keyRange = entry.keyRange {
                    let key = JSONBytes.decodeString(bytes, in: keyRange).text
                    component = .key(key)
                    title = key
                } else {
                    component = .index(entry.ordinal)
                    title = "[\(entry.ordinal)]"
                }
                return makeNode(bytes, path: node.path.appending(component), title: title, valueRange: entry.valueRange, container: entry.container)
            }
        }
    }

    /// The containers and child ordinals leading from the root to the value holding byte `offset`.
    /// Empty when the offset is outside every container (or the root is a scalar).
    func steps(toOffset offset: Int) -> [LargeJSONStep] {
        guard let container = index.innermostContainer(containing: offset) else { return [] }
        return steps(to: offset, in: container)
    }

    /// The steps to `node` itself (for a container, not to its first child).
    func steps(to node: LargeJSONNode) -> [LargeJSONStep] {
        guard let container = node.container else { return steps(toOffset: node.valueRange.lowerBound) }
        let parent = index.containers[container].parent
        guard parent != ContainerEntry.noParent else { return [] }
        return steps(to: node.valueRange.lowerBound, in: Int(parent))
    }

    /// The node for a container, found from its position.
    func node(forContainer container: Int) -> LargeJSONNode {
        let entry = index.containers[container]
        guard entry.parent != ContainerEntry.noParent else { return root }
        return nodes(along: steps(to: Int(entry.start), in: Int(entry.parent))).last ?? root
    }

    private func steps(to offset: Int, in innermost: Int) -> [LargeJSONStep] {
        var container = innermost
        var target = offset
        var steps: [LargeJSONStep] = []
        while true {
            if let ordinal = ordinal(of: target, in: container) {
                steps.append(LargeJSONStep(container: container, ordinal: ordinal))
            }
            let entry = index.containers[container]
            guard entry.parent != ContainerEntry.noParent else { break }
            target = Int(entry.start)
            container = Int(entry.parent)
        }
        return steps.reversed()
    }

    /// The nodes along `steps`, root first (the root itself not included).
    func nodes(along steps: [LargeJSONStep]) -> [LargeJSONNode] {
        var node = root
        var nodes: [LargeJSONNode] = []
        for step in steps {
            guard node.container == step.container,
                  let child = children(of: node, in: step.ordinal..<(step.ordinal + 1)).first
            else { break }
            nodes.append(child)
            node = child
        }
        return nodes
    }

    /// The node at a path of plain keys and indexes, following them one level at a time.
    func node(at path: JSONPath) -> LargeJSONNode? {
        var node = root
        for component in path.components {
            guard let next = child(of: node, matching: component) else { return nil }
            node = next
        }
        return node
    }

    /// The raw text of `range`, at most `limit` bytes (cut at a character boundary).
    func text(in range: Range<Int>, limit: Int) -> (text: String, isTruncated: Bool) {
        let isTruncated = range.count > limit
        var end = range.lowerBound + min(range.count, limit)
        return file.withBytes { bytes in
            while isTruncated, end > range.lowerBound, bytes[end] & 0xC0 == 0x80 {
                end -= 1
            }
            let text = String(decoding: UnsafeBufferPointer(rebasing: bytes[range.lowerBound..<end]), as: UTF8.self)
            return (text, isTruncated)
        }
    }

    // MARK: Children

    private struct Entry {
        let ordinal: Int
        let keyRange: Range<Int>?
        let valueRange: Range<Int>
        let container: Int?
    }

    private func child(of node: LargeJSONNode, matching component: JSONPathComponent) -> LargeJSONNode? {
        switch (component, node.kind) {
        case (.index(let wanted), .array):
            let ordinal = wanted < 0 ? node.childCount + wanted : wanted
            guard (0..<node.childCount).contains(ordinal) else { return nil }
            return children(of: node, in: ordinal..<(ordinal + 1)).first
        case (.key(let key), .object):
            // Keys aren't indexed: look through the children a page at a time. The last duplicate wins.
            var match: LargeJSONNode?
            let page = LargeJSONIndex.checkpointInterval
            for start in stride(from: 0, to: node.childCount, by: page) {
                match = children(of: node, in: start..<(start + page)).last { $0.title == key } ?? match
            }
            return match
        default:
            return nil
        }
    }

    /// Walks a container's children from the nearest checkpoint, collecting those in `ordinals`.
    private func entries(_ bytes: UnsafeBufferPointer<UInt8>, of container: Int, in ordinals: Range<Int>) -> [Entry] {
        let entry = index.containers[container]
        let wanted = ordinals.clamped(to: 0..<Int(entry.childCount))
        guard !wanted.isEmpty else { return [] }
        var position = JSONBytes.skipWhitespace(bytes, from: Int(entry.start) + 1)
        var cursor = container + 1
        var ordinal = 0
        if let checkpoint = index.checkpoint(before: wanted.lowerBound, in: container) {
            (position, cursor, ordinal) = (checkpoint.offset, checkpoint.containerCursor, checkpoint.ordinal)
        }
        let isObject = bytes[Int(entry.start)] == Byte.openBrace
        var found: [Entry] = []
        found.reserveCapacity(wanted.count)
        while ordinal < wanted.upperBound {
            let child = readChild(bytes, at: position, ordinal: ordinal, isObject: isObject, cursor: &cursor)
            if ordinal >= wanted.lowerBound {
                found.append(child)
            }
            ordinal += 1
            // Past the value: whitespace, a comma, whitespace.
            position = JSONBytes.skipWhitespace(bytes, from: child.valueRange.upperBound) + 1
            position = JSONBytes.skipWhitespace(bytes, from: position)
        }
        return found
    }

    private func readChild(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int, ordinal: Int, isObject: Bool, cursor: inout Int) -> Entry {
        var position = start
        var keyRange: Range<Int>?
        if isObject {
            let keyEnd = JSONBytes.endOfString(bytes, at: position)
            keyRange = position..<keyEnd
            position = JSONBytes.skipWhitespace(bytes, from: keyEnd) + 1 // the colon
            position = JSONBytes.skipWhitespace(bytes, from: position)
        }
        switch bytes[position] {
        case Byte.openBrace, Byte.openBracket:
            let nested = cursor
            let entry = index.containers[nested]
            cursor = nested + Int(entry.descendants) + 1
            return Entry(ordinal: ordinal, keyRange: keyRange, valueRange: position..<Int(entry.end), container: nested)
        case Byte.quote:
            return Entry(ordinal: ordinal, keyRange: keyRange, valueRange: position..<JSONBytes.endOfString(bytes, at: position), container: nil)
        default:
            return Entry(ordinal: ordinal, keyRange: keyRange, valueRange: position..<JSONBytes.endOfLiteral(bytes, at: position), container: nil)
        }
    }

    /// Which child of `container` holds byte `target` (its key or value), if any.
    private func ordinal(of target: Int, in container: Int) -> Int? {
        let entry = index.containers[container]
        guard entry.childCount > 0 else { return nil }
        let start = index.checkpoint(atOrBefore: target, in: container)?.ordinal ?? 0
        let pageEnd = min(start + LargeJSONIndex.checkpointInterval, Int(entry.childCount))
        return file.withBytes { bytes in
            let page = entries(bytes, of: container, in: start..<pageEnd)
            // The first child ending after the target; a target on a comma goes to the next child.
            return (page.first { $0.valueRange.upperBound > target } ?? page.last)?.ordinal
        }
    }

    // MARK: Nodes

    private func makeNode(_ bytes: UnsafeBufferPointer<UInt8>, path: JSONPath, title: String, valueRange: Range<Int>, container: Int?) -> LargeJSONNode {
        let kind = Self.kind(of: bytes[valueRange.lowerBound])
        let childCount = container.map { Int(index.containers[$0].childCount) } ?? 0
        return LargeJSONNode(
            path: path,
            title: title,
            kind: kind,
            valueRange: valueRange,
            container: container,
            childCount: childCount,
            summary: summary(bytes, kind: kind, range: valueRange, childCount: childCount)
        )
    }

    private func summary(_ bytes: UnsafeBufferPointer<UInt8>, kind: JSONTreeNode.Kind, range: Range<Int>, childCount: Int) -> String {
        switch kind {
        case .object:
            return "\(childCount) \(childCount == 1 ? "key" : "keys")"
        case .array:
            return "\(childCount) \(childCount == 1 ? "item" : "items")"
        case .string:
            let (text, isTruncated) = JSONBytes.decodeString(bytes, in: range, limit: Self.summaryLimit)
            return JSONFormatter.quoted(isTruncated ? text + "…" : text)
        case .number, .bool, .null:
            let end = min(range.upperBound, range.lowerBound + Self.summaryLimit)
            return String(decoding: UnsafeBufferPointer(rebasing: bytes[range.lowerBound..<end]), as: UTF8.self)
        }
    }

    private static func kind(of firstByte: UInt8) -> JSONTreeNode.Kind {
        switch firstByte {
        case Byte.openBrace: .object
        case Byte.openBracket: .array
        case Byte.quote: .string
        case Byte.lowerT, Byte.lowerF: .bool
        case Byte.lowerN: .null
        default: .number
        }
    }
}
