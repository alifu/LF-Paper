//
//  LargeTextSearchTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// Searching a mapped file: exact answers at chunk edges, and work that stays linear and stoppable.
struct LargeTextSearchTests {
    private func search(
        _ text: String, for query: String, matchCase: Bool = true, chunkSize: Int = 4 << 20,
        limit: Int = LargeTextSearch.hitLimit, isCancelled: () -> Bool = { false }, progress: (Double) -> Void = { _ in }
    ) throws -> LargeTextSearch.Result {
        try Data(text.utf8).withUnsafeBytes { raw in
            try LargeTextSearch.run(
                needle: Array(query.utf8), isCaseSensitive: matchCase, in: raw.bindMemory(to: UInt8.self),
                chunkSize: chunkSize, limit: limit, isCancelled: isCancelled, progress: progress
            )
        }
    }

    // MARK: Matching

    @Test func findsEveryOccurrenceByByteOffset() throws {
        let result = try search("one two one three one", for: "one")

        #expect(result.hits == [0, 8, 18])
        #expect(!result.isCapped)
    }

    @Test func nothingFoundIsAnEmptyResult() throws {
        #expect(try search("abc", for: "z").hits.isEmpty)
    }

    @Test func anEmptyQueryFindsNothing() throws {
        #expect(try search("abc", for: "").hits.isEmpty)
    }

    @Test func aQueryLongerThanTheFileFindsNothing() throws {
        #expect(try search("ab", for: "abcdef").hits.isEmpty)
    }

    @Test func occurrencesDoNotOverlap() throws {
        #expect(try search("aaaa", for: "aa").hits == [0, 2])
    }

    @Test func offsetsAreBytesForMultiByteText() throws {
        #expect(try search("é✓ needle", for: "needle").hits == ["é✓ ".utf8.count])
    }

    @Test func anEmptyFileFindsNothing() throws {
        #expect(try search("", for: "a").hits.isEmpty)
    }

    // MARK: Case

    @Test func matchCaseOnIsExact() throws {
        #expect(try search("Error error ERROR", for: "error").hits == [6])
    }

    @Test func matchCaseOffIgnoresASCIICase() throws {
        #expect(try search("Error error ERROR", for: "error", matchCase: false).hits == [0, 6, 12])
        #expect(try search("Error error ERROR", for: "ERROR", matchCase: false).hits == [0, 6, 12])
    }

    @Test func matchCaseOffLeavesNonASCIILettersExact() throws {
        #expect(try search("É é", for: "é", matchCase: false).hits == ["É ".utf8.count])
    }

    // MARK: Chunks

    @Test(arguments: [1, 2, 3, 5, 8, 13])
    func aMatchAcrossAChunkEdgeIsFoundOnce(chunkSize: Int) throws {
        let text = "xxneedlexxneedleneedlexx"

        let chunked = try search(text, for: "needle", chunkSize: chunkSize)

        #expect(chunked.hits == (try search(text, for: "needle").hits))
        #expect(chunked.hits == [2, 10, 16])
    }

    @Test(arguments: [1, 3, 4, 7])
    func caseInsensitiveMatchesAcrossChunkEdgesAreFoundOnce(chunkSize: Int) throws {
        #expect(try search("aNEEDLEbneedleC", for: "needle", matchCase: false, chunkSize: chunkSize).hits == [1, 8])
    }

    // MARK: Limits and stopping

    @Test func stopsAtTheLimitAndSaysSo() throws {
        let result = try search(String(repeating: "a ", count: 100), for: "a", limit: 10)

        #expect(result.hits.count == 10)
        #expect(result.isCapped)
    }

    @Test func exactlyTheLimitIsNotCappedWhenThereAreNoMore() throws {
        let result = try search("a a a", for: "a", limit: 3)

        #expect(result.hits.count == 3)
        #expect(!result.isCapped)
    }

    @Test func cancellingStopsTheSearch() throws {
        var checks = 0

        #expect(throws: LargeTextError.cancelled) {
            try search(String(repeating: "abc ", count: 10_000), for: "abc", chunkSize: 1_000, isCancelled: {
                checks += 1
                return checks > 3
            })
        }
    }

    @Test func progressClimbsToOne() throws {
        var reported: [Double] = []

        _ = try search(String(repeating: "abc ", count: 5_000), for: "zzz", chunkSize: 1_000, progress: { reported.append($0) })

        #expect(reported == reported.sorted())
        #expect(reported.last == 1)
    }

    // MARK: Cost

    @Test(arguments: [true, false])
    func eachByteIsSearchedOnceApartFromTheEdgeOfEachChunk(matchCase: Bool) throws {
        let text = String(repeating: "lorem ipsum ", count: 5_000)
        let query = "dolor"

        let result = try search(text, for: query, matchCase: matchCase, chunkSize: 1_000)

        let chunks = (text.utf8.count + 999) / 1_000
        #expect(result.work.windows == chunks)
        #expect(result.work.bytesScanned <= text.utf8.count + chunks * (query.utf8.count - 1))
        #expect(result.work.bytesScanned >= text.utf8.count)
    }

    @Test func doublingTheFileDoublesTheWork() throws {
        let small = try search(String(repeating: "lorem ipsum ", count: 4_000), for: "dolor", chunkSize: 4_096)
        let large = try search(String(repeating: "lorem ipsum ", count: 8_000), for: "dolor", chunkSize: 4_096)

        let ratio = Double(large.work.bytesScanned) / Double(small.work.bytesScanned)

        #expect(ratio > 1.9 && ratio < 2.1)
    }
}
