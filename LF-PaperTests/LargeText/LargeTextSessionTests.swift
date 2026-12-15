//
//  LargeTextSessionTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

@MainActor
struct LargeTextSessionTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    private func openSession(_ text: String = "alpha\nbeta\ngamma\nalpha again\n") async throws -> LargeTextSession {
        try await openSession(data: Data(text.utf8))
    }

    private func openSession(data: Data, name: String = "big.log") async throws -> LargeTextSession {
        let url = folder.url.appending(path: name)
        try data.write(to: url)
        let session = LargeTextSession(url: url)
        session.open()
        await session.indexTask?.value
        return session
    }

    private func search(_ session: LargeTextSession, for query: String, matchCase: Bool = false) async {
        session.query = query
        session.isCaseSensitive = matchCase
        session.runSearch()
        await session.searchTask?.value
    }

    // MARK: Opening

    @Test func opensAndIndexesTheFile() async throws {
        let session = try await openSession()

        #expect(session.state == .ready)
        #expect(session.document?.lineCount == 4)
        #expect(session.fileName == "big.log")
    }

    @Test func anEmptyFileOpensWithNoLines() async throws {
        let session = try await openSession("")

        #expect(session.state == .ready)
        #expect(session.document?.lineCount == 0)
    }

    @Test func aMissingFileCannotBeOpened() async throws {
        let session = LargeTextSession(url: folder.url.appending(path: "missing.log"))

        session.open()
        await session.indexTask?.value

        guard case .failed(let message) = session.state else {
            Issue.record("expected a failure, got \(session.state)")
            return
        }
        #expect(message.contains("missing.log"))
        #expect(session.document == nil)
    }

    @Test func aBinaryFileIsNotOpenedAsText() async throws {
        let session = try await openSession(data: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x00, 0x0D]), name: "logo.dat")

        guard case .failed(let message) = session.state else {
            Issue.record("expected a failure, got \(session.state)")
            return
        }
        #expect(message.contains("isn’t a text file"))
    }

    @Test func cancellingWhileIndexingSaysSo() async throws {
        let url = folder.url.appending(path: "big.log")
        try Data("a\nb\n".utf8).write(to: url)
        let session = LargeTextSession(url: url)

        session.open()
        session.cancel()
        await session.indexTask?.value

        guard case .failed = session.state else {
            Issue.record("expected a failure, got \(session.state)")
            return
        }
        #expect(session.document == nil)
    }

    @Test func aFileThatChangedOnDiskIsLetGo() async throws {
        let session = try await openSession()
        let handle = try FileHandle(forWritingTo: session.url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more\n".utf8))
        try handle.close()

        session.checkForChanges()

        guard case .failed(let message) = session.state else {
            Issue.record("expected a failure, got \(session.state)")
            return
        }
        #expect(message.contains("changed on disk"))
        #expect(session.document == nil)
    }

    @Test func anUnchangedFileStaysOpen() async throws {
        let session = try await openSession()

        session.checkForChanges()

        #expect(session.state == .ready)
    }

    // MARK: Searching

    @Test func searchFindsEveryHit() async throws {
        let session = try await openSession()

        await search(session, for: "alpha")

        #expect(session.search == .found(hits: [0, 17], length: 5, isCapped: false))
    }

    @Test func searchHonoursMatchCase() async throws {
        let session = try await openSession("Alpha\nalpha\nALPHA\n")

        await search(session, for: "alpha", matchCase: true)
        #expect(session.search == .found(hits: [6], length: 5, isCapped: false))

        await search(session, for: "alpha", matchCase: false)
        #expect(session.search == .found(hits: [0, 6, 12], length: 5, isCapped: false))
    }

    @Test func searchingJumpsToTheFirstHit() async throws {
        let session = try await openSession()

        await search(session, for: "gamma")

        #expect(session.currentHit == 0)
        #expect(session.revealRequest?.line == 2)
        #expect(session.revealRequest?.highlight == 11..<16)
    }

    @Test func nextAndPreviousMoveThroughTheHitsAndWrapAround() async throws {
        let session = try await openSession()
        await search(session, for: "alpha")
        #expect(session.revealRequest?.line == 0)

        session.nextHit()
        #expect(session.currentHit == 1)
        #expect(session.revealRequest?.line == 3)

        session.nextHit()
        #expect(session.currentHit == 0)

        session.previousHit()
        #expect(session.currentHit == 1)
    }

    @Test func eachJumpIsANewRequestEvenToTheSameLine() async throws {
        let session = try await openSession()
        await search(session, for: "gamma")
        let first = session.revealRequest?.id

        session.nextHit() // one hit: lands on it again

        #expect(session.revealRequest?.id != first)
    }

    @Test func noHitsIsFoundWithNothingToJumpTo() async throws {
        let session = try await openSession()

        await search(session, for: "zebra")

        #expect(session.search == .found(hits: [], length: 5, isCapped: false))
        #expect(session.currentHit == nil)
        session.nextHit() // nothing to move to; must not crash
    }

    @Test func anEmptyQueryClearsTheSearch() async throws {
        let session = try await openSession()
        await search(session, for: "alpha")

        session.query = ""
        session.runSearch()

        #expect(session.search == .idle)
        #expect(session.currentHit == nil)
    }

    @Test func aVeryLongQueryIsRefused() async throws {
        let session = try await openSession()

        await search(session, for: String(repeating: "a", count: LargeTextSession.maximumQueryBytes + 1))

        guard case .failed = session.search else {
            Issue.record("expected a failure, got \(session.search)")
            return
        }
    }

    @Test func clearingTheSearchForgetsTheHits() async throws {
        let session = try await openSession()
        await search(session, for: "alpha")

        session.clearSearch()

        #expect(session.search == .idle)
        #expect(session.currentHit == nil)
    }

    @Test func searchingBeforeTheFileIsReadyDoesNothing() {
        let session = LargeTextSession(url: folder.url.appending(path: "big.log"))
        session.query = "a"

        session.runSearch()

        #expect(session.search == .idle)
    }

    @Test func hitsAreReportedAsCappedWhenThereAreTooMany() async throws {
        let session = try await openSession(String(repeating: "a\n", count: LargeTextSearch.hitLimit + 5))

        await search(session, for: "a")

        guard case .found(let hits, _, let isCapped) = session.search else {
            Issue.record("expected hits")
            return
        }
        #expect(hits.count == LargeTextSearch.hitLimit)
        #expect(isCapped)
    }

    // MARK: Going to a line

    @Test func goingToALineRevealsItCountedFromOne() async throws {
        let session = try await openSession()

        session.goToLine(3)

        #expect(session.revealRequest?.line == 2)
        #expect(session.revealRequest?.highlight == nil)
    }

    @Test func goingToALineOutOfRangeLandsOnTheNearestEnd() async throws {
        let session = try await openSession()

        session.goToLine(500)
        #expect(session.revealRequest?.line == 3)

        session.goToLine(0)
        #expect(session.revealRequest?.line == 0)
    }

    @Test func goingToALineInAnEmptyFileDoesNothing() async throws {
        let session = try await openSession("")

        session.goToLine(1)

        #expect(session.revealRequest == nil)
    }
}
