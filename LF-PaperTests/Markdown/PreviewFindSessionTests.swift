//
//  PreviewFindSessionTests.swift
//  LF-PaperTests
//

import AppKit
import Testing
@testable import LF_Paper

@MainActor
private final class FakeFinder: PreviewFinding {
    var queries: [PreviewFindQuery?] = []
    var steps: [Int] = []
    var result = PreviewFindResult(count: 4, current: 0)
    var onFindResult: (PreviewFindResult) -> Void = { _ in }

    func find(_ query: PreviewFindQuery?) async -> PreviewFindResult {
        queries.append(query)
        return query == nil ? .none : result
    }

    func findNext() async -> PreviewFindResult {
        steps.append(1)
        return PreviewFindResult(count: result.count, current: 1)
    }

    func findPrevious() async -> PreviewFindResult {
        steps.append(-1)
        return PreviewFindResult(count: result.count, current: 3)
    }
}

@MainActor
struct PreviewFindSessionTests {
    private let finder = FakeFinder()
    private let session = PreviewFindSession(debounce: .zero)

    init() {
        session.attach(finder)
    }

    @Test func showingRevealsTheBarAndAsksForFocus() {
        let before = session.focusRequest

        session.show()

        #expect(session.isShown)
        #expect(session.focusRequest == before + 1)
    }

    @Test func typingSearchesAfterTheDebounce() async {
        session.show()

        session.query = "needle"
        await session.searchTask?.value

        #expect(finder.queries == [PreviewFindQuery(text: "needle", isCaseSensitive: false)])
        #expect(session.result == PreviewFindResult(count: 4, current: 0))
    }

    @Test func togglingCaseSearchesAgain() async {
        session.show()
        session.query = "a"
        await session.searchTask?.value

        session.isCaseSensitive = true
        await session.searchTask?.value

        #expect(finder.queries.last == PreviewFindQuery(text: "a", isCaseSensitive: true))
    }

    @Test func fastTypingOnlySearchesForTheLastText() async {
        let slow = PreviewFindSession(debounce: .milliseconds(50))
        slow.attach(finder)
        slow.show()

        slow.query = "n"
        slow.query = "ne"
        slow.query = "nee"
        await slow.searchTask?.value

        #expect(finder.queries == [PreviewFindQuery(text: "nee", isCaseSensitive: false)])
    }

    @Test func nextAndPreviousMoveTheCurrentMatch() async {
        session.show()
        session.query = "x"
        await session.searchTask?.value

        await session.next()
        #expect(session.result.current == 1)
        await session.previous()
        #expect(session.result.current == 3)
        #expect(finder.steps == [1, -1])
    }

    @Test func hidingClearsTheHighlights() async {
        session.show()
        session.query = "x"
        await session.searchTask?.value

        session.hide()
        await session.searchTask?.value

        #expect(!session.isShown)
        #expect(finder.queries.last == .some(nil))
        #expect(session.result == .none)
    }

    @Test func showingAgainRestoresTheSearch() async {
        session.show()
        session.query = "x"
        await session.searchTask?.value
        session.hide()
        await session.searchTask?.value

        session.show()
        await session.searchTask?.value

        #expect(finder.queries.last == PreviewFindQuery(text: "x", isCaseSensitive: false))
    }

    @Test func resultsReportedByThePreviewAreShown() {
        finder.onFindResult(PreviewFindResult(count: 9, current: 2))

        #expect(session.result == PreviewFindResult(count: 9, current: 2))
    }

    @Test func menuActionsDriveTheSession() async {
        session.handle(.showFindInterface)
        #expect(session.isShown)

        session.query = "x"
        await session.searchTask?.value
        session.handle(.nextMatch)
        await session.searchTask?.value
        session.handle(.previousMatch)
        await session.searchTask?.value
        #expect(finder.steps == [1, -1])

        session.handle(.hideFindInterface)
        #expect(!session.isShown)
    }
}
