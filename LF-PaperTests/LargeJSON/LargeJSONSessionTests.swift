//
//  LargeJSONSessionTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

@MainActor
struct LargeJSONSessionTests {
    private static let sample = #"{"users": [{"name": "Ann", "tags": ["a", "b"]}, {"name": "Bob", "tags": []}], "count": 2}"#

    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    private func openSession(_ text: String = sample) async throws -> LargeJSONSession {
        let url = folder.url.appending(path: "big.json")
        try Data(text.utf8).write(to: url)
        let session = LargeJSONSession(url: url)
        session.open()
        await session.indexTask?.value
        return session
    }

    @Test func opensAndIndexesTheFile() async throws {
        let session = try await openSession()

        #expect(session.state == .ready)
        #expect(session.document?.root.summary == "2 keys")
        #expect(session.document?.index.stats.objects == 3)
        #expect(session.indexingDuration != nil)
        #expect(session.largestArrays.map(\.path.description) == ["$.users", "$.users[0].tags"])
    }

    @Test func invalidJSONReportsWhereItBroke() async throws {
        let session = try await openSession("[1, 2,]")

        #expect(session.state == .failed("Line 1, column 7: Expected a value but found “]”."))
        #expect(session.document == nil)
    }

    @Test func missingFileCannotBeOpened() async throws {
        let session = LargeJSONSession(url: folder.url.appending(path: "missing.json"))

        session.open()
        await session.indexTask?.value

        guard case .failed = session.state else {
            Issue.record("expected a failure, got \(session.state)")
            return
        }
    }

    @Test func cancellingWhileIndexingFails() throws {
        let url = folder.url.appending(path: "big.json")
        try Data(Self.sample.utf8).write(to: url)
        let session = LargeJSONSession(url: url)
        session.open()

        session.cancel()

        #expect(session.state == .failed("Opening was cancelled."))
    }

    @Test func textSearchListsTheValuesHoldingHits() async throws {
        let session = try await openSession()

        session.query = "bob"
        session.runSearch()
        await session.searchTask?.value

        guard case .found(let nodes, let total) = session.search else {
            Issue.record("expected results, got \(session.search)")
            return
        }
        #expect(nodes.map(\.path.description) == ["$.users[1].name"])
        #expect(total == 1)
    }

    @Test func pathsGoStraightToTheValue() async throws {
        let session = try await openSession()

        session.query = "$.users[0].tags[1]"
        session.runSearch()
        await session.searchTask?.value
        await session.valueTask?.value

        #expect(session.search == .idle)
        #expect(session.selection?.summary == #""b""#)
        #expect(session.revealRequest?.steps.map(\.ordinal) == [0, 0, 1, 1])
        #expect(session.valueText?.text == "b")
    }

    @Test func unknownOrUnsupportedPathsSayWhy() async throws {
        let session = try await openSession()

        session.query = "$.nobody"
        session.runSearch()
        await session.searchTask?.value
        #expect(session.search == .failed("Nothing at $.nobody."))

        session.query = "$..name"
        session.runSearch()
        await session.searchTask?.value
        guard case .failed(let message) = session.search else {
            Issue.record("expected a failure")
            return
        }
        #expect(message.contains("plain paths"))
    }

    @Test func selectingAContainerPrettyPrintsIt() async throws {
        let session = try await openSession()
        let users = try #require(session.document?.node(at: JSONPath(components: [.key("users"), .index(1)])))

        session.select(users)
        await session.valueTask?.value

        #expect(session.valueText?.text == "{\n  \"name\": \"Bob\",\n  \"tags\": []\n}")
        #expect(session.valueText?.isTruncated == false)
    }

    @Test func aFileChangedOnDiskIsLetGo() async throws {
        let session = try await openSession()
        session.select(session.document?.root)
        try await Task.sleep(for: .milliseconds(20)) // a modification date that differs
        try Data("[1]".utf8).write(to: session.url) // cut short in place

        session.checkForChanges()

        #expect(session.document == nil)
        #expect(session.selection == nil)
        #expect(session.state == .failed("“big.json” changed on disk. Open it again to see the new contents."))
        session.open()
        await session.indexTask?.value
        #expect(session.document?.root.summary == "1 item")
    }

    @Test func anUnchangedFileIsKept() async throws {
        let session = try await openSession()

        session.checkForChanges()

        #expect(session.state == .ready)
    }

    @Test func clearingTheSearchGoesBackToTheTree() async throws {
        let session = try await openSession()
        session.query = "ann"
        session.runSearch()
        await session.searchTask?.value

        session.clearSearch()

        #expect(session.query.isEmpty)
        #expect(session.search == .idle)
    }
}
