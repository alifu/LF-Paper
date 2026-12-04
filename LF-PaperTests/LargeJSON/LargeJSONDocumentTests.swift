//
//  LargeJSONDocumentTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// The lazy tree over bytes must show exactly what the regular tree shows.
struct LargeJSONDocumentTests {
    static func document(_ text: String) throws -> LargeJSONDocument {
        let file = MappedFile(url: URL(filePath: "/test.json"), data: Data(text.utf8))
        let index = try file.withBytes { bytes throws(LargeJSONError) in try JSONStructuralIndexer.index(bytes) }
        return LargeJSONDocument(file: file, index: index)
    }

    private static let samples = [
        #"{"name": "LF", "tags": ["a", "b"], "nested": {"deep": [1, 2.5e3, -0, true, false, null]}, "empty": {}, "none": []}"#,
        #"[{"café": "😀 \"quoted\""}, "  spaced  ", 0]"#,
        "  \n[ 1 ,\n  { \"a\" : [ ] } , \"x\" ]  ",
        #""just a string""#,
        "12345",
        "[" + (0..<3_210).map { #"{"i": \#($0), "v": [\#($0)]}"# }.joined(separator: ",") + "]",
        "{" + (0..<2_345).map { #""k\#($0)": \#($0)"# }.joined(separator: ", ") + "}",
    ]

    /// Compares every node, at every depth, with `JSONTreeNode`.
    private func expectSameTree(_ large: LargeJSONDocument, _ node: LargeJSONNode, _ expected: JSONTreeNode) {
        #expect(node.path == expected.path)
        #expect(node.title == expected.title)
        #expect(node.kind == expected.kind)
        #expect(node.isExpandable == expected.isExpandable)
        #expect(node.summary == expected.summary)
        let expectedChildren = expected.children ?? []
        let children = large.children(of: node, in: 0..<node.childCount)
        #expect(children.count == expectedChildren.count)
        for (child, expectedChild) in zip(children, expectedChildren) {
            expectSameTree(large, child, expectedChild)
        }
    }

    @Test(arguments: samples.indices)
    func treeMatchesTheRegularParser(sample: Int) throws {
        let text = Self.samples[sample]
        let large = try Self.document(text)
        let expected = JSONTreeNode(root: try JSONParser.parse(text).value)

        expectSameTree(large, large.root, expected)
    }

    @Test func pagesInTheMiddleOfBigContainersStartFromCheckpoints() throws {
        let text = "[" + (0..<5_000).map(String.init).joined(separator: ",") + "]"
        let large = try Self.document(text)

        let page = large.children(of: large.root, in: 3_998..<4_003)

        #expect(page.map(\.title) == ["[3998]", "[3999]", "[4000]", "[4001]", "[4002]"])
        #expect(page.map(\.summary) == ["3998", "3999", "4000", "4001", "4002"])
    }

    @Test func pagesAreClampedToTheChildren() throws {
        let large = try Self.document("[1, 2, 3]")

        #expect(large.children(of: large.root, in: 2..<10).map(\.summary) == ["3"])
        #expect(large.children(of: large.root, in: 5..<10).isEmpty)
    }

    @Test func longStringsAreShortenedInTheSummary() throws {
        let long = String(repeating: "é", count: 500)
        let large = try Self.document(#"["\#(long)"]"#)

        let summary = try #require(large.children(of: large.root, in: 0..<1).first?.summary)

        #expect(summary == JSONFormatter.quoted(String(repeating: "é", count: LargeJSONDocument.summaryLimit) + "…"))
    }

    // MARK: From a byte offset back to a path

    @Test func stepsLeadToTheValueHoldingAnOffset() throws {
        let text = #"{"users": [{"name": "Ann"}, {"name": "Bob"}]}"#
        let large = try Self.document(text)
        let offset = try #require(text.utf8.firstRange(of: "Bob".utf8)).lowerBound
        let byteOffset = text.utf8.distance(from: text.utf8.startIndex, to: offset)

        let nodes = large.nodes(along: large.steps(toOffset: byteOffset))

        #expect(nodes.last?.path.description == "$.users[1].name")
    }

    @Test func offsetsInKeysPointAtTheirValue() throws {
        let text = #"{"alpha": 1, "beta": 2}"#
        let large = try Self.document(text)

        let nodes = large.nodes(along: large.steps(toOffset: 15)) // inside "beta"

        #expect(nodes.map(\.path.description) == ["$.beta"])
    }

    @Test func stepsWorkPastCheckpoints() throws {
        let text = "[" + (0..<3_000).map { #"{"id": \#($0)}"# }.joined(separator: ",") + "]"
        let large = try Self.document(text)
        let needle = #"{"id": 2717}"#
        let offset = text.utf8.distance(from: text.utf8.startIndex, to: try #require(text.utf8.firstRange(of: needle.utf8)).lowerBound) + 7

        let nodes = large.nodes(along: large.steps(toOffset: offset))

        #expect(nodes.last?.path.description == "$[2717].id")
        #expect(nodes.last?.summary == "2717")
    }

    @Test func containersAreFoundThemselvesNotTheirFirstChild() throws {
        let large = try Self.document(#"{"a": [[1, 2], {"b": [3]}]}"#)

        let paths = large.index.containers.indices.map { large.node(forContainer: $0).path.description }

        #expect(paths == ["$", "$.a", "$.a[0]", "$.a[1]", "$.a[1].b"])
        let inner = large.node(forContainer: 4)
        #expect(large.nodes(along: large.steps(to: inner)).last?.path == inner.path)
    }

    @Test func scalarRootHasNoSteps() throws {
        #expect(try Self.document("42").steps(toOffset: 0).isEmpty)
    }

    // MARK: Paths and text

    @Test func nodeAtPathFollowsKeysAndIndexes() throws {
        let large = try Self.document(#"{"a": [{"b": "x"}, {"b": "y"}], "a b": 1}"#)

        #expect(large.node(at: JSONPath(components: [.key("a"), .index(1), .key("b")]))?.summary == #""y""#)
        #expect(large.node(at: JSONPath(components: [.key("a"), .index(-1), .key("b")]))?.summary == #""y""#)
        #expect(large.node(at: JSONPath(components: [.key("a b")]))?.summary == "1")
        #expect(large.node(at: JSONPath(components: [.key("missing")])) == nil)
        #expect(large.node(at: JSONPath(components: [.key("a"), .index(9)])) == nil)
    }

    @Test func duplicateKeysResolveToTheLastOne() throws {
        let large = try Self.document(#"{"a": 1, "a": 2}"#)

        #expect(large.node(at: JSONPath(components: [.key("a")]))?.summary == "2")
    }

    @Test func textIsCutAtACharacterBoundary() throws {
        let large = try Self.document(#"["ééé"]"#)

        let (text, isTruncated) = large.text(in: large.root.valueRange, limit: 4)

        #expect(isTruncated)
        #expect(text == #"["é"#)
    }
}
