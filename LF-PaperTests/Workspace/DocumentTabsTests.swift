//
//  DocumentTabsTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// The pure tab list: which tabs close, which one is showing afterwards.
struct DocumentTabsTests {
    private let docs = ["a", "b", "c", "d", "e"].map { OpenDocument(url: URL(filePath: "/tmp/\($0).md"), text: "") }

    private var a: OpenDocument { docs[0] }
    private var b: OpenDocument { docs[1] }
    private var c: OpenDocument { docs[2] }
    private var d: OpenDocument { docs[3] }
    private var e: OpenDocument { docs[4] }

    /// a b c d e, with `active` showing.
    private func tabs(active: OpenDocument, missing: [OpenDocument] = []) -> DocumentTabs {
        DocumentTabs(documents: docs, activeID: active.id, missingOnDisk: Set(missing.map(\.id)))
    }

    private func names(_ tabs: DocumentTabs) -> [String] {
        tabs.documents.map { $0.url.deletingPathExtension().lastPathComponent }
    }

    // MARK: Which tabs

    @Test func tabsToTheLeftOfATabAreThoseBeforeIt() {
        #expect(tabs(active: a).ids(toLeftOf: c.id) == [a.id, b.id])
        #expect(tabs(active: a).ids(toLeftOf: a.id).isEmpty)
    }

    @Test func tabsToTheRightOfATabAreThoseAfterIt() {
        #expect(tabs(active: a).ids(toRightOf: c.id) == [d.id, e.id])
        #expect(tabs(active: a).ids(toRightOf: e.id).isEmpty)
    }

    @Test func aTabThatIsNotOpenHasNoNeighbours() {
        let stranger = OpenDocument(url: URL(filePath: "/tmp/z.md"), text: "")

        #expect(tabs(active: a).ids(toLeftOf: stranger.id).isEmpty)
        #expect(tabs(active: a).ids(toRightOf: stranger.id).isEmpty)
    }

    // MARK: Close to the left

    @Test func closingToTheLeftKeepsTheTabAndEverythingAfterIt() {
        let result = tabs(active: d).closing(toLeftOf: c.id)

        #expect(names(result) == ["c", "d", "e"])
    }

    @Test func closingToTheLeftKeepsTheActiveTabWhenItSurvives() {
        #expect(tabs(active: d).closing(toLeftOf: c.id).activeID == d.id)
        #expect(tabs(active: c).closing(toLeftOf: c.id).activeID == c.id)
    }

    @Test func closingToTheLeftShowsTheKeptTabWhenTheActiveTabClosed() {
        #expect(tabs(active: a).closing(toLeftOf: c.id).activeID == c.id)
        #expect(tabs(active: b).closing(toLeftOf: c.id).activeID == c.id)
    }

    @Test func closingToTheLeftOfTheFirstTabChangesNothing() {
        let before = tabs(active: b)

        #expect(before.closing(toLeftOf: a.id) == before)
    }

    // MARK: Close to the right

    @Test func closingToTheRightKeepsTheTabAndEverythingBeforeIt() {
        let result = tabs(active: b).closing(toRightOf: c.id)

        #expect(names(result) == ["a", "b", "c"])
    }

    @Test func closingToTheRightKeepsTheActiveTabWhenItSurvives() {
        #expect(tabs(active: a).closing(toRightOf: c.id).activeID == a.id)
        #expect(tabs(active: c).closing(toRightOf: c.id).activeID == c.id)
    }

    @Test func closingToTheRightShowsTheKeptTabWhenTheActiveTabClosed() {
        #expect(tabs(active: e).closing(toRightOf: c.id).activeID == c.id)
        #expect(tabs(active: d).closing(toRightOf: c.id).activeID == c.id)
    }

    @Test func closingToTheRightOfTheLastTabChangesNothing() {
        let before = tabs(active: b)

        #expect(before.closing(toRightOf: e.id) == before)
    }

    @Test func closingNextToATabThatIsNotOpenChangesNothing() {
        let before = tabs(active: b)
        let stranger = OpenDocument(url: URL(filePath: "/tmp/z.md"), text: "")

        #expect(before.closing(toLeftOf: stranger.id) == before)
        #expect(before.closing(toRightOf: stranger.id) == before)
    }

    // MARK: Close all

    @Test func closingAllLeavesNoTabsAndNoActiveTab() {
        let result = tabs(active: c, missing: [b]).closingAll()

        #expect(result.documents.isEmpty)
        #expect(result.activeID == nil)
        #expect(result.missingOnDisk.isEmpty)
    }

    @Test func closingAllOfNoTabsIsFine() {
        #expect(DocumentTabs.empty.closingAll() == .empty)
    }

    // MARK: Missing files

    @Test func closedTabsAreForgottenAsMissingButKeptTabsStayMissing() {
        let result = tabs(active: a, missing: [a, d]).closing(toRightOf: c.id)

        #expect(result.missingOnDisk == [a.id])
    }

    // MARK: Closing a set of tabs

    @Test func closingASetShowsTheNearestSurvivorOnTheRightOfTheActiveTab() {
        let result = tabs(active: b).closing([b.id, c.id])

        #expect(names(result) == ["a", "d", "e"])
        #expect(result.activeID == d.id)
    }

    @Test func closingASetFallsBackToTheNearestSurvivorOnTheLeft() {
        let result = tabs(active: d).closing([d.id, e.id])

        #expect(result.activeID == c.id)
    }

    @Test func closingASetThatLeavesTheActiveTabKeepsIt() {
        #expect(tabs(active: a).closing([c.id, d.id]).activeID == a.id)
    }

    @Test func closingASingleTabStillActivatesItsRightNeighbourOrElseItsLeft() {
        #expect(tabs(active: c).closing(c.id).activeID == d.id)
        #expect(tabs(active: e).closing(e.id).activeID == d.id)
    }

    @Test func closingIdsThatAreNotOpenChangesNothing() {
        let before = tabs(active: b)

        #expect(before.closing([UUID()]) == before)
    }

    // MARK: Unsaved tabs among some

    @Test func unsavedTabsAmongSomeAreTheEditedAndTheMissingOnesInTabOrder() {
        let edited = c.editing("changed")
        let list = DocumentTabs(documents: [a, b, edited, d, e], activeID: a.id, missingOnDisk: [d.id])

        let found = list.unsavedDocuments(among: [a.id, c.id, d.id, e.id])

        #expect(found.map(\.id) == [c.id, d.id])
    }

    @Test func tabsOutsideTheSetAreNotAskedAbout() {
        let list = DocumentTabs(documents: [a, b.editing("changed")], activeID: a.id, missingOnDisk: [])

        #expect(list.unsavedDocuments(among: [a.id]).isEmpty)
    }

    // MARK: Many tabs

    @Test func closingHalfOfManyTabsKeepsTheOtherHalfInOrder() {
        let many = (0..<5_000).map { OpenDocument(url: URL(filePath: "/tmp/\($0).md"), text: "") }
        let all = DocumentTabs(documents: many, activeID: many[0].id, missingOnDisk: [])

        let result = all.closing(toRightOf: many[2_499].id)

        #expect(result.documents == Array(many[0...2_499]))
        #expect(result.activeID == many[0].id)
    }
}
