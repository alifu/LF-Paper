//
//  LargeTextIndexTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// The line index of a huge text file: right answers at every edge, and the costs the design promises.
struct LargeTextIndexTests {
    // MARK: Helpers

    private func build(
        _ data: Data,
        stride: Int = 4,
        chunkSize: Int = 4 << 20,
        isCancelled: () -> Bool = { false },
        progress: (Double) -> Void = { _ in }
    ) throws -> LargeTextIndex {
        try data.withUnsafeBytes { raw in
            try LargeTextIndex.build(
                bytes: raw.bindMemory(to: UInt8.self), stride: stride, chunkSize: chunkSize,
                isCancelled: isCancelled, progress: progress
            )
        }
    }

    private func build(_ text: String, stride: Int = 4, chunkSize: Int = 4 << 20) throws -> LargeTextIndex {
        try build(Data(text.utf8), stride: stride, chunkSize: chunkSize)
    }

    /// The text of every line, read back through the index.
    private func lines(_ text: String, stride: Int = 4, chunkSize: Int = 4 << 20) throws -> [String] {
        let data = Data(text.utf8)
        let index = try build(data, stride: stride, chunkSize: chunkSize)
        return data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            return (0..<index.lineCount).map { line in
                let range = index.lineRange(line, in: bytes) ?? 0..<0
                return String(decoding: data[range], as: UTF8.self)
            }
        }
    }

    /// A file of `count` lines, "line 0\n", "line 1\n", …
    private func numbered(_ count: Int) -> String {
        (0..<count).map { "line \($0)\n" }.joined()
    }

    // MARK: Counting lines

    @Test func anEmptyFileHasNoLines() throws {
        let index = try build("")

        #expect(index.lineCount == 0)
        #expect(index.checkpoints.isEmpty)
        #expect(try lines("").isEmpty)
    }

    @Test(arguments: [
        ("abc", 1), ("abc\n", 1), ("a\nb", 2), ("a\nb\n", 2), ("\n", 1), ("\n\n", 2), ("\n\n\n", 3), ("a\n\nb", 3),
    ])
    func linesAreCountedTheWayAViewerShowsThem(text: String, expected: Int) throws {
        #expect(try build(text).lineCount == expected)
    }

    @Test func linesComeBackWithoutTheirLineBreaks() throws {
        #expect(try lines("alpha\nbeta\ngamma") == ["alpha", "beta", "gamma"])
        #expect(try lines("alpha\nbeta\n") == ["alpha", "beta"])
        #expect(try lines("a\n\nb") == ["a", "", "b"])
    }

    @Test func windowsLineBreaksAreNotPartOfTheLine() throws {
        #expect(try lines("one\r\ntwo\r\nthree") == ["one", "two", "three"])
        #expect(try lines("a\rb\r\nc") == ["a\rb", "c"]) // a lone CR stays in the line
    }

    @Test func offsetsAreBytesNotCharacters() throws {
        #expect(try lines("é✓\n日本語\nx") == ["é✓", "日本語", "x"])
    }

    // MARK: Looking lines up

    @Test(arguments: [1, 2, 3, 7, 32])
    func everyLineIsFoundWhateverTheCheckpointSpacing(stride: Int) throws {
        let text = numbered(500)

        let found = try lines(text, stride: stride)

        #expect(found == (0..<500).map { "line \($0)" })
    }

    @Test func aLineOutOfRangeIsNotFound() throws {
        let data = Data("a\nb\n".utf8)
        let index = try build(data)

        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            #expect(index.lineRange(2, in: bytes) == nil)
            #expect(index.lineRange(-1, in: bytes) == nil)
        }
    }

    @Test func aFileThatChangedSizeIsNotReadThroughAnOutdatedIndex() throws {
        let index = try build("a\nb\nc\n")
        let longer = Data("a\nb\nc\nd\n".utf8)

        longer.withUnsafeBytes { raw in
            #expect(index.lineRange(0, in: raw.bindMemory(to: UInt8.self)) == nil)
            #expect(index.line(containing: 0, in: raw.bindMemory(to: UInt8.self)) == nil)
        }
    }

    @Test func theLineHoldingAnOffsetIsFoundForEveryOffset() throws {
        let text = numbered(120)
        let data = Data(text.utf8)
        let index = try build(data, stride: 5)
        let expected = data.indices.map { offset in data[..<offset].filter { $0 == 0x0A }.count }

        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let found = data.indices.map { index.line(containing: $0, in: bytes) }
            #expect(found == expected)
        }
    }

    @Test func anOffsetPastTheEndBelongsToTheLastLine() throws {
        let data = Data("a\nb\n".utf8)
        let index = try build(data)

        data.withUnsafeBytes { raw in
            #expect(index.line(containing: data.count, in: raw.bindMemory(to: UInt8.self)) == 1)
        }
    }

    @Test func aWindowOfLinesIsReadInOnePass() throws {
        let data = Data(numbered(100).utf8)
        let index = try build(data, stride: 8)

        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let window = index.lines(from: 37, count: 3, in: bytes)

            #expect(window.map { String(decoding: data[$0], as: UTF8.self) } == ["line 37", "line 38", "line 39"])
            #expect(index.lines(from: 98, count: 10, in: bytes).count == 2) // cut at the end
            #expect(index.lines(from: 100, count: 10, in: bytes).isEmpty)
        }
    }

    // MARK: Chunks

    @Test(arguments: [1, 2, 3, 7, 64])
    func theChunkSizeDoesNotChangeTheIndex(chunkSize: Int) throws {
        let text = "short\n" + String(repeating: "x", count: 100) + "\n\nend"

        let chunked = try build(text, stride: 2, chunkSize: chunkSize)
        let whole = try build(text, stride: 2)

        #expect(chunked.lineCount == whole.lineCount)
        #expect(chunked.checkpoints == whole.checkpoints)
        #expect(try lines(text, stride: 2, chunkSize: chunkSize) == ["short", String(repeating: "x", count: 100), "", "end"])
    }

    // MARK: Cost

    @Test func memoryHoldsOneCheckpointPerStrideLinesNotOnePerLine() throws {
        let index = try build(numbered(10_000), stride: 32)

        #expect(index.lineCount == 10_000)
        #expect(index.checkpoints.count == (10_000 - 1) / 32 + 1) // 313 offsets for 10 000 lines
    }

    @Test func aFileOfNothingButLineBreaksStaysSmall() throws {
        let index = try build(Data(repeating: 0x0A, count: 1_000_000), stride: 32)

        #expect(index.lineCount == 1_000_000)
        #expect(index.checkpoints.count == 31_250)
    }

    @Test func everyByteIsLookedAtOnceAndNoSearchStartsOver() throws {
        let data = Data(numbered(5_000).utf8)

        let index = try build(data, chunkSize: 1_000)

        let chunks = (data.count + 999) / 1_000
        #expect(index.work.bytesScanned == data.count)
        #expect(index.work.searchCalls <= 5_000 + chunks)
    }

    @Test func doublingTheFileDoublesTheWork() throws {
        let small = try build(numbered(4_000), chunkSize: 4_096)
        let large = try build(numbered(8_000), chunkSize: 4_096)

        let ratio = Double(large.work.bytesScanned) / Double(small.work.bytesScanned)
        let callRatio = Double(large.work.searchCalls) / Double(small.work.searchCalls)

        #expect(ratio > 1.9 && ratio < 2.6)
        #expect(callRatio > 1.9 && callRatio < 2.6)
    }

    @Test func findingTheCheckpointOfAMillionTakesAtMostTwentyOneProbes() {
        let checkpoints = ContiguousArray((0..<1_000_000).map { UInt64($0 * 10) })
        var worst = 0

        for offset in stride(from: 0, to: 10_000_000, by: 99_991) {
            var probes = 0
            let found = LargeTextIndex.lastCheckpoint(atOrBefore: offset, in: checkpoints, probes: &probes)
            #expect(found == offset / 10)
            worst = max(worst, probes)
        }

        #expect(worst <= 21)
    }

    // MARK: Progress and cancelling

    @Test func progressClimbsToOne() throws {
        var reported: [Double] = []

        _ = try build(Data(numbered(2_000).utf8), chunkSize: 1_000, progress: { reported.append($0) })

        #expect(reported == reported.sorted())
        #expect(reported.last == 1)
        #expect(reported.count > 1)
    }

    @Test func cancellingStopsAfterTheChunkInProgress() throws {
        var checks = 0
        var reported = 0

        #expect(throws: LargeTextError.cancelled) {
            try build(Data(numbered(5_000).utf8), chunkSize: 1_000, isCancelled: {
                checks += 1
                return checks > 2
            }, progress: { _ in reported += 1 })
        }

        #expect(reported == 2)
    }
}
