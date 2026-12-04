//
//  LargeJSONSearchTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

struct LargeJSONSearchTests {
    private func hits(_ query: String, in text: String, isCaseSensitive: Bool = false, limit: Int = 10) throws -> LargeJSONSearchHits {
        let bytes = Array(text.utf8)
        return try bytes.withUnsafeBufferPointer { buffer throws(LargeJSONError) in
            try LargeJSONSearch.find(query, isCaseSensitive: isCaseSensitive, in: buffer, limit: limit)
        }
    }

    /// The obvious O(N·m) search, to check the fast one against.
    private func naiveOffsets(_ query: String, in text: String, isCaseSensitive: Bool) -> [Int] {
        let haystack = Array((isCaseSensitive ? text : text.lowercased()).utf8)
        let needle = Array((isCaseSensitive ? query : query.lowercased()).utf8)
        var offsets: [Int] = []
        var start = 0
        while start + needle.count <= haystack.count {
            if Array(haystack[start..<(start + needle.count)]) == needle {
                offsets.append(start)
                start += needle.count
            } else {
                start += 1
            }
        }
        return offsets
    }

    @Test func findsEveryOccurrenceInFileOrder() throws {
        let result = try hits("an", in: #"["Ann", "banana", "plan"]"#)

        #expect(result == LargeJSONSearchHits(offsets: [2, 10, 12, 21], total: 4))
    }

    @Test func ignoresASCIICaseUnlessAsked() throws {
        let text = #"{"Name": "NAME", "name": 1}"#

        #expect(try hits("name", in: text).total == 3)
        #expect(try hits("name", in: text, isCaseSensitive: true).total == 1)
    }

    @Test func findsNonASCIITextExactly() throws {
        #expect(try hits("café", in: #"["café", "cafe"]"#).offsets == [2])
    }

    @Test func listsOnlyUpToTheLimitButCountsEverything() throws {
        let text = "[" + Array(repeating: "\"x\"", count: 50).joined(separator: ",") + "]"

        let result = try hits("x", in: text, limit: 5)

        #expect(result.offsets.count == 5)
        #expect(result.total == 50)
    }

    @Test(arguments: ["a", "ab", "aab", "abc", "zzz", "ABa"])
    func agreesWithANaiveSearch(query: String) throws {
        let text = "aaabaabcabcabzzabcaAbAAbaBc" + String(repeating: "abcab", count: 40)

        for isCaseSensitive in [true, false] {
            let result = try hits(query, in: text, isCaseSensitive: isCaseSensitive, limit: .max)
            #expect(result.offsets == naiveOffsets(query, in: text, isCaseSensitive: isCaseSensitive), "\(query) case-sensitive: \(isCaseSensitive)")
        }
    }

    @Test func emptyOrTooLongQueriesFindNothing() throws {
        #expect(try hits("", in: "[1]").total == 0)
        #expect(try hits("longer than the file", in: "[1]").total == 0)
    }

    @Test func hitsBecomeTheirValuesOnceEach() throws {
        let text = #"{"users": [{"name": "Anna Ann"}, {"name": "Bob"}, {"note": "ann"}]}"#
        let document = try LargeJSONDocumentTests.document(text)
        let found = try hits("ann", in: text, limit: .max)

        let nodes = LargeJSONSearch.nodes(holding: found, in: document)

        #expect(nodes.map(\.path.description) == ["$.users[0].name", "$.users[2].note"])
    }

    // MARK: Paths

    @Test func plainPathsAreAccepted() throws {
        let path = try LargeJSONSearch.path(from: " $.users[3]['full name'] ")

        #expect(path == JSONPath(components: [.key("users"), .index(3), .key("full name")]))
    }

    @Test(arguments: ["$..name", "$.users[*]", "$[0:2]", "$[?(@.a)]", "$['a','b']"])
    func pathsThatNeedTheWholeFileAreRefused(text: String) {
        #expect(throws: JSONPathQueryError.self) { try LargeJSONSearch.path(from: text) }
    }
}
