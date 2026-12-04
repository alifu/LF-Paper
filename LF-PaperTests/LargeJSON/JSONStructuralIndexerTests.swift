//
//  JSONStructuralIndexerTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

struct JSONStructuralIndexerTests {
    private func index(_ text: String) throws(LargeJSONError) -> LargeJSONIndex {
        let bytes = Array(text.utf8)
        return try bytes.withUnsafeBufferPointer { buffer throws(LargeJSONError) in
            try JSONStructuralIndexer.index(buffer)
        }
    }

    private func failure(_ text: String) -> LargeJSONError? {
        do throws(LargeJSONError) {
            _ = try index(text)
            return nil
        } catch {
            return error
        }
    }

    // MARK: Accepts what JSONParser accepts

    @Test(arguments: [
        "0", "-0", "42", "3.14", "-0.5e10", "1E+2", "true", "false", "null", #""text""#,
        "[]", "{}", "[1, [2, [3]]]", #"{"a": {"b": [true, null]}}"#, " \n\t[ 1 ,2 ] \r\n",
        #""esc \" \\ \/ \b \f \n \r \t é 😀""#, "\u{FEFF}[1]", #"{"a":1,"a":2}"#,
    ])
    func acceptsValidJSON(text: String) throws {
        #expect(throws: Never.self) { try JSONParser.parse(text) }
        #expect(failure(text) == nil)
    }

    @Test(arguments: [
        "", "[1,]", #"{"a":1,}"#, #"{"a" 1}"#, "[1", "01", "1.", "-", "1e", "-.5", "tru", "nul",
        "[1] 2", "// c\n1", #""\x""#, "\"a\u{01}b\"", #""open"#, "{1:2}", "[}", "{]",
    ])
    func rejectsWhatJSONParserRejects(text: String) {
        #expect(throws: JSONParseError.self) { try JSONParser.parse(text) }
        guard case .invalid = failure(text) else {
            Issue.record("expected \(text.debugDescription) to be rejected")
            return
        }
    }

    @Test func errorsReportLineColumnAndReason() {
        let error = failure("{\n  \"a\": 1,\n  \"é\": x\n}")

        #expect(error == .invalid(reason: .unexpectedCharacter(found: "x", expected: "a value"), offset: 20, line: 3, column: 8))
        #expect(error?.errorDescription == "Line 3, column 8: Expected a value but found “x”.")
    }

    @Test func unterminatedStringPointsAtItsStart() {
        guard case .invalid(.unterminatedString, let offset, _, _) = failure(#"["ok", "open]"#) else {
            Issue.record("expected an unterminated string")
            return
        }
        #expect(offset == 7)
    }

    @Test func deepNestingIsAllowedWellPastTheEditorsLimit() throws {
        let depth = 5_000
        let text = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)

        let result = try index(text)

        #expect(result.containers.count == depth)
        #expect(result.stats.maximumDepth == depth)
    }

    @Test func nestingBeyondTheLimitIsRejected() {
        let depth = JSONStructuralIndexer.maximumDepth + 1
        let text = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)

        #expect(failure(text) == .invalid(reason: .nestingTooDeep(limit: JSONStructuralIndexer.maximumDepth), offset: depth - 1, line: 1, column: depth))
    }

    // MARK: Structure

    @Test func recordsContainersInDocumentOrder() throws {
        let text = #"{"a": [1, {"b": 2}], "c": {}}"#

        let result = try index(text)

        #expect(result.containers == [
            ContainerEntry(start: 0, end: 29, childCount: 2, descendants: 3, parent: ContainerEntry.noParent),
            ContainerEntry(start: 6, end: 19, childCount: 2, descendants: 1, parent: 0),
            ContainerEntry(start: 10, end: 18, childCount: 1, descendants: 0, parent: 1),
            ContainerEntry(start: 26, end: 28, childCount: 0, descendants: 0, parent: 0),
        ])
        #expect(result.rootRange == 0..<29)
    }

    @Test func scalarRootHasNoContainers() throws {
        let result = try index("  42 ")

        #expect(result.containers.isEmpty)
        #expect(result.rootRange == 2..<4)
    }

    @Test func checkpointsAreRecordedEveryThousandChildren() throws {
        let text = "[" + (0..<2_500).map(String.init).joined(separator: ",") + "]"

        let result = try index(text)
        let checkpoints = try #require(result.checkpoints[0])

        #expect(checkpoints.map(\.ordinal) == [1_000, 2_000])
        #expect(text.utf8.dropFirst(checkpoints[0].offset).prefix(4).elementsEqual("1000".utf8))
    }

    @Test func smallContainersHaveNoCheckpoints() throws {
        #expect(try index("[1,2,3]").checkpoints.isEmpty)
    }

    @Test func innermostContainerFindsTheEnclosingBrackets() throws {
        let text = #"{"a": [1, {"b": 2}], "c": {}}"#
        let result = try index(text)

        #expect(result.innermostContainer(containing: 16) == 2) // the 2 inside {"b": 2}
        #expect(result.innermostContainer(containing: 7) == 1) // the 1 in the array
        #expect(result.innermostContainer(containing: 21) == 0) // "c"
        #expect(result.innermostContainer(containing: 29) == nil) // past the end
    }

    // MARK: Statistics

    @Test func countsValuesByKindDepthAndKeys() throws {
        let text = #"[{"id": 1, "tags": ["x", "y"], "ok": true}, {"id": 2, "tags": [], "ok": null}]"#

        let stats = try index(text).stats

        #expect(stats.objects == 2)
        #expect(stats.arrays == 3)
        #expect(stats.strings == 2)
        #expect(stats.numbers == 2)
        #expect(stats.booleans == 1)
        #expect(stats.nulls == 1)
        #expect(stats.values == 11)
        #expect(stats.maximumDepth == 3)
        #expect(stats.keys == [.init(key: "id", count: 2), .init(key: "ok", count: 2), .init(key: "tags", count: 2)])
    }

    @Test func escapedKeysAreCountedDecoded() throws {
        let stats = try index(#"[{"café": 1}, {"café": 2}]"#).stats

        #expect(stats.keys == [.init(key: "café", count: 2)])
    }

    @Test func largestArraysComeFirst() throws {
        let text = "[[1,2,3], [1], [1,2,3,4,5], {}, []]"
        let bytes = Array(text.utf8)
        let result = try index(text)

        let largest = bytes.withUnsafeBufferPointer { result.largestArrays(in: $0, limit: 2) }

        #expect(largest.map { result.containers[$0].childCount } == [5, 5])
        #expect(largest == [0, 3])
    }

    // MARK: Progress and cancellation

    @Test func cancellationStopsTheIndexing() {
        let bytes = Array(("[" + String(repeating: "1,", count: 10) + "1]").utf8)

        let error = bytes.withUnsafeBufferPointer { buffer -> LargeJSONError? in
            do throws(LargeJSONError) {
                _ = try JSONStructuralIndexer.index(buffer, isCancelled: { true })
                return nil
            } catch {
                return error
            }
        }

        #expect(error == .cancelled)
    }

    @Test func progressEndsAtOne() throws {
        var reports: [Double] = []
        let bytes = Array("[1, 2, 3]".utf8)

        _ = try bytes.withUnsafeBufferPointer { buffer throws(LargeJSONError) in
            try JSONStructuralIndexer.index(buffer, progress: { reports.append($0) })
        }

        #expect(reports.first == 0)
        #expect(reports.last == 1)
    }
}
