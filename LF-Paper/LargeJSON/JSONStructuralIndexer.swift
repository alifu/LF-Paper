//
//  JSONStructuralIndexer.swift
//  LF-Paper
//

import Foundation

/// Why indexing a large file stopped.
nonisolated enum LargeJSONError: Error, Equatable, Sendable, LocalizedError {
    /// The file isn't valid JSON. Offset is in bytes; line and column are 1-based.
    case invalid(reason: JSONParseError.Reason, offset: Int, line: Int, column: Int)
    case cancelled
    case unreadable(AppError)

    var errorDescription: String? {
        switch self {
        case .invalid(let reason, _, let line, let column):
            "Line \(line), column \(column): \(JSONParseError.explanation(for: reason))"
        case .cancelled:
            "Opening was cancelled."
        case .unreadable(let error):
            error.localizedDescription
        }
    }
}

/// Checks a whole file against RFC 8259 in one pass and records its structure (`LargeJSONIndex`).
///
/// Works on raw UTF-8 bytes with an explicit stack, so it neither copies the text nor recurses.
/// Time O(N) for N bytes; memory O(C + depth) for C containers. Strings are checked for escapes and
/// control characters, not for valid UTF-8.
nonisolated struct JSONStructuralIndexer {
    /// Much deeper than `JSONParser` allows: the stack lives on the heap here.
    static let maximumDepth = 10_000
    /// Distinct keys counted for statistics; keys first seen after this aren't counted.
    static let keyLimit = 10_000
    /// Keys longer than this (in bytes) aren't counted, to keep the pass fast.
    static let countedKeyLength = 64
    /// Progress is reported, and cancellation checked, this often (in bytes).
    static let progressInterval = 16 << 20

    private struct Frame {
        let container: Int
        let isObject: Bool
        var childCount = 0
        var checkpoints: [ChildCheckpoint] = []
    }

    private let bytes: UnsafeBufferPointer<UInt8>
    private let isCancelled: () -> Bool
    private let progress: (Double) -> Void
    private var index = 0
    private var nextProgress = 0
    private var containers: [ContainerEntry] = []
    private var checkpoints: [Int: [ChildCheckpoint]] = [:]
    private var stack: [Frame] = []
    private var stats = LargeJSONStats()
    private var keyCounts: [String: Int] = [:]

    /// Indexes `bytes`. `isCancelled` and `progress` (0...1) are called every few megabytes.
    static func index(
        _ bytes: UnsafeBufferPointer<UInt8>,
        isCancelled: @escaping () -> Bool = { false },
        progress: @escaping (Double) -> Void = { _ in }
    ) throws(LargeJSONError) -> LargeJSONIndex {
        var indexer = JSONStructuralIndexer(bytes: bytes, isCancelled: isCancelled, progress: progress)
        return try indexer.run()
    }

    private init(bytes: UnsafeBufferPointer<UInt8>, isCancelled: @escaping () -> Bool, progress: @escaping (Double) -> Void) {
        self.bytes = bytes
        self.isCancelled = isCancelled
        self.progress = progress
    }

    private mutating func run() throws(LargeJSONError) -> LargeJSONIndex {
        if bytes.count >= 3, Array(bytes[0..<3]) == Byte.byteOrderMark {
            index = 3
        }
        skipWhitespace()
        let rootStart = index
        try parseValues()
        let rootEnd = index
        skipWhitespace()
        guard index == bytes.count else { throw error(.trailingContent) }
        stats.keys = keyCounts
            .map { LargeJSONStats.KeyCount(key: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.key < $1.key }
        progress(1)
        return LargeJSONIndex(containers: containers, checkpoints: checkpoints, rootRange: rootStart..<rootEnd, stats: stats)
    }

    // MARK: Structure

    /// Reads the top-level value and everything inside it.
    private mutating func parseValues() throws(LargeJSONError) {
        while true {
            try reportProgress()
            if try readValueStart() {
                continue // opened a non-empty container; its first child comes next
            }
            // A value is complete: hand it to its container, closing containers while the text allows.
            while !stack.isEmpty {
                stack[stack.count - 1].childCount += 1
                skipWhitespace()
                if consume(Byte.comma) {
                    skipWhitespace()
                    try beginChild()
                    break
                }
                try closeContainer()
            }
            if stack.isEmpty { return }
        }
    }

    /// Reads a scalar or empty container (returns `false`), or opens a non-empty one (returns `true`).
    private mutating func readValueStart() throws(LargeJSONError) -> Bool {
        guard index < bytes.count else { throw error(.unexpectedEnd(expected: "a value")) }
        switch bytes[index] {
        case Byte.openBrace, Byte.openBracket:
            return try openContainer()
        case Byte.quote:
            try scanString()
            stats.strings += 1
        case Byte.lowerT:
            try expectLiteral("true")
            stats.booleans += 1
        case Byte.lowerF:
            try expectLiteral("false")
            stats.booleans += 1
        case Byte.lowerN:
            try expectLiteral("null")
            stats.nulls += 1
        case Byte.minus, Byte.zero...Byte.nine:
            try scanNumber()
            stats.numbers += 1
        default:
            throw unexpected(expected: "a value")
        }
        return false
    }

    private mutating func openContainer() throws(LargeJSONError) -> Bool {
        guard stack.count < Self.maximumDepth else { throw error(.nestingTooDeep(limit: Self.maximumDepth)) }
        let isObject = bytes[index] == Byte.openBrace
        if isObject { stats.objects += 1 } else { stats.arrays += 1 }
        let parent = stack.last.map { UInt32($0.container) } ?? ContainerEntry.noParent
        containers.append(ContainerEntry(start: UInt64(index), end: 0, childCount: 0, descendants: 0, parent: parent))
        stack.append(Frame(container: containers.count - 1, isObject: isObject))
        stats.maximumDepth = max(stats.maximumDepth, stack.count)
        index += 1
        skipWhitespace()
        if consume(isObject ? Byte.closeBrace : Byte.closeBracket) {
            finish(stack.removeLast())
            return false
        }
        try beginChild()
        return true
    }

    /// At the start of a child (after `[`, `{` or a comma): note a checkpoint, and read an object's key.
    private mutating func beginChild() throws(LargeJSONError) {
        // Read fields, not the whole frame: a copy of it would share its checkpoint array, and each
        // append below would then copy that array (quadratic on arrays of millions of items).
        let top = stack.count - 1
        let childCount = stack[top].childCount
        if childCount > 0, childCount.isMultiple(of: LargeJSONIndex.checkpointInterval) {
            stack[top].checkpoints.append(
                ChildCheckpoint(ordinal: childCount, offset: index, containerCursor: containers.count)
            )
        }
        guard stack[top].isObject else { return }
        guard index < bytes.count, bytes[index] == Byte.quote else { throw unexpected(expected: "a string key") }
        let keyStart = index
        let hasEscapes = try scanString()
        countKey(keyStart..<index, hasEscapes: hasEscapes)
        skipWhitespace()
        guard consume(Byte.colon) else { throw unexpected(expected: "':' after the key") }
        skipWhitespace()
    }

    private mutating func closeContainer() throws(LargeJSONError) {
        let isObject = stack[stack.count - 1].isObject
        guard consume(isObject ? Byte.closeBrace : Byte.closeBracket) else {
            throw unexpected(expected: isObject ? "',' or '}'" : "',' or ']'")
        }
        finish(stack.removeLast())
    }

    /// Fills in a container's end, size and descendants once its closing bracket is read.
    private mutating func finish(_ frame: Frame) {
        let open = containers[frame.container]
        containers[frame.container] = ContainerEntry(
            start: open.start,
            end: UInt64(index),
            childCount: UInt32(frame.childCount),
            descendants: UInt32(containers.count - frame.container - 1),
            parent: open.parent
        )
        if !frame.checkpoints.isEmpty {
            checkpoints[frame.container] = frame.checkpoints
        }
    }

    private mutating func countKey(_ range: Range<Int>, hasEscapes: Bool) {
        guard range.count - 2 <= Self.countedKeyLength else { return }
        let key = hasEscapes
            ? JSONBytes.decodeString(bytes, in: range).text
            : String(decoding: UnsafeBufferPointer(rebasing: bytes[(range.lowerBound + 1)..<(range.upperBound - 1)]), as: UTF8.self)
        if let count = keyCounts[key] {
            keyCounts[key] = count + 1
        } else if keyCounts.count < Self.keyLimit {
            keyCounts[key] = 1
        } else {
            stats.hasMoreKeys = true
        }
    }

    private mutating func reportProgress() throws(LargeJSONError) {
        guard index >= nextProgress else { return }
        nextProgress = index + Self.progressInterval
        if isCancelled() { throw .cancelled }
        progress(bytes.isEmpty ? 0 : Double(index) / Double(bytes.count))
    }

    // MARK: Scalars

    /// Checks the string starting at the quote; returns whether it has escapes.
    @discardableResult
    private mutating func scanString() throws(LargeJSONError) -> Bool {
        let start = index
        index += 1
        var hasEscapes = false
        while index < bytes.count {
            let byte = bytes[index]
            if byte == Byte.quote {
                index += 1
                return hasEscapes
            } else if byte == Byte.backslash {
                hasEscapes = true
                try scanEscape()
            } else if byte < 0x20 {
                throw error(.unescapedControlCharacter)
            } else {
                index += 1
            }
        }
        throw error(.unterminatedString, at: start)
    }

    private mutating func scanEscape() throws(LargeJSONError) {
        let escapeStart = index
        index += 1
        guard index < bytes.count else { throw error(.invalidEscape, at: escapeStart) }
        switch bytes[index] {
        case Byte.quote, Byte.backslash, Byte.slash, Byte.lowerB, Byte.lowerF, Byte.lowerN, Byte.lowerR, Byte.lowerT:
            index += 1
        case Byte.lowerU:
            guard index + 5 <= bytes.count else { throw error(.invalidEscape, at: escapeStart) }
            for offset in 1...4 where Byte.hexValue(bytes[index + offset]) == nil {
                throw error(.invalidEscape, at: escapeStart)
            }
            index += 5
        default:
            throw error(.invalidEscape, at: escapeStart)
        }
    }

    /// `-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?`
    private mutating func scanNumber() throws(LargeJSONError) {
        let start = index
        _ = consume(Byte.minus)
        if !consume(Byte.zero) {
            guard consumeDigits() > 0 else { throw error(.invalidNumber, at: start) }
        }
        if consume(Byte.dot) {
            guard consumeDigits() > 0 else { throw error(.invalidNumber, at: start) }
        }
        if consume(Byte.lowerE) || consume(Byte.upperE) {
            _ = consume(Byte.plus) || consume(Byte.minus)
            guard consumeDigits() > 0 else { throw error(.invalidNumber, at: start) }
        }
    }

    private mutating func consumeDigits() -> Int {
        let start = index
        while index < bytes.count, Byte.isDigit(bytes[index]) {
            index += 1
        }
        return index - start
    }

    private mutating func expectLiteral(_ word: StaticString) throws(LargeJSONError) {
        let expected = UnsafeBufferPointer(start: word.utf8Start, count: word.utf8CodeUnitCount)
        guard index + expected.count <= bytes.count,
              expected.indices.allSatisfy({ bytes[index + $0] == expected[$0] })
        else {
            throw error(.unexpectedCharacter(found: character(at: index), expected: "\(word)"))
        }
        index += expected.count
    }

    // MARK: Scanning

    private mutating func consume(_ byte: UInt8) -> Bool {
        guard index < bytes.count, bytes[index] == byte else { return false }
        index += 1
        return true
    }

    private mutating func skipWhitespace() {
        index = JSONBytes.skipWhitespace(bytes, from: index)
    }

    // MARK: Errors

    private func error(_ reason: JSONParseError.Reason, at offset: Int? = nil) -> LargeJSONError {
        let position = offset ?? index
        let (line, column) = JSONBytes.lineAndColumn(bytes, of: position)
        return .invalid(reason: reason, offset: position, line: line, column: column)
    }

    private func unexpected(expected: String) -> LargeJSONError {
        guard index < bytes.count else { return error(.unexpectedEnd(expected: expected)) }
        return error(.unexpectedCharacter(found: character(at: index), expected: expected))
    }

    /// The whole character at `offset` (it may take several bytes).
    private func character(at offset: Int) -> String {
        var end = offset + 1
        while end < bytes.count, end - offset < 4, bytes[end] & 0xC0 == 0x80 {
            end += 1
        }
        return String(decoding: UnsafeBufferPointer(rebasing: bytes[offset..<end]), as: UTF8.self)
    }
}
