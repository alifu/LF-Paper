//
//  WorkspaceModelCloseTabsTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// Close All, Close Tabs to the Left and Close Tabs to the Right: one prompt for the lot, all or nothing.
@MainActor
final class WorkspaceModelCloseTabsTests {
    private let suiteName = "LFPaperTests.\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let folder: TemporaryDirectory
    private let model: WorkspaceModel

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        folder = try TemporaryDirectory()
        for name in ["a", "b", "c", "d", "e"] {
            try folder.makeFile("\(name).md", contents: name.uppercased())
        }
        model = WorkspaceModel(
            fileService: LocalFileService(),
            bookmarkStore: BookmarkStore(defaults: defaults),
            recentFolders: RecentFolders(defaults: defaults),
            watchesFileSystem: false
        )
        model.openFolder(folder.url)
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    /// Opens a.md … e.md in order, so the tabs read a b c d e with e showing.
    private func openAll() throws {
        for name in ["a", "b", "c", "d", "e"] {
            model.selection = try #require(model.children(of: folder.url).first { $0.name == "\(name).md" }).url
        }
    }

    private func id(_ name: String) throws -> UUID {
        try #require(model.tabs.first { $0.url.lastPathComponent == "\(name).md" }).id
    }

    private func edit(_ name: String, to text: String) throws {
        model.activateTab(try id(name))
        model.updateDocumentText(text)
    }

    private var tabNames: [String] {
        model.tabs.map { $0.url.deletingPathExtension().lastPathComponent }
    }

    // MARK: Without unsaved changes

    @Test func closeAllClosesEveryTabWithoutAsking() throws {
        try openAll()

        model.closeAllTabs()

        #expect(model.tabs.isEmpty)
        #expect(model.pendingAction == nil)
        #expect(model.selection == nil)
    }

    @Test func closeToTheLeftKeepsTheTabAndTheOnesAfterIt() throws {
        try openAll()

        model.closeTabs(toLeftOf: try id("c"))

        #expect(tabNames == ["c", "d", "e"])
        #expect(model.pendingAction == nil)
    }

    @Test func closeToTheRightKeepsTheTabAndTheOnesBeforeIt() throws {
        try openAll()

        model.closeTabs(toRightOf: try id("c"))

        #expect(tabNames == ["a", "b", "c"])
        #expect(model.document?.url.lastPathComponent == "c.md") // e was showing and closed
    }

    @Test func closingNothingDoesNotAsk() throws {
        try openAll()
        try edit("e", to: "unsaved")

        model.closeTabs(toRightOf: try id("e"))

        #expect(tabNames == ["a", "b", "c", "d", "e"])
        #expect(model.pendingAction == nil)
    }

    @Test func unsavedChangesInATabThatStaysDoNotMatter() throws {
        try openAll()
        try edit("e", to: "unsaved")

        model.closeTabs(toLeftOf: try id("c"))

        #expect(tabNames == ["c", "d", "e"])
        #expect(model.pendingAction == nil)
        #expect(model.hasUnsavedChanges(inTab: try id("e")))
    }

    @Test func offersTheCommandsOnlyWhenTheyWouldCloseSomething() throws {
        try openAll()

        #expect(!model.hasTabs(toLeftOf: try id("a")))
        #expect(model.hasTabs(toRightOf: try id("a")))
        #expect(model.hasTabs(toLeftOf: try id("e")))
        #expect(!model.hasTabs(toRightOf: try id("e")))
    }

    // MARK: With unsaved changes

    @Test func unsavedChangesAmongTheClosingTabsAskOnceAndCloseNothingYet() throws {
        try openAll()
        try edit("a", to: "A edited")
        try edit("b", to: "B edited")

        model.closeAllTabs()

        #expect(model.pendingAction == .closeTabs(model.tabs.map(\.id)))
        #expect(model.pendingActionDocuments.map(\.url.lastPathComponent) == ["a.md", "b.md"])
        #expect(model.tabs.count == 5)
    }

    @Test func savingWritesEveryEditedTabAndClosesThemAll() throws {
        try openAll()
        try edit("a", to: "A edited")
        try edit("b", to: "B edited")
        model.closeAllTabs()

        model.resolvePendingAction(.save)

        #expect(try folder.contents(of: "a.md") == "A edited")
        #expect(try folder.contents(of: "b.md") == "B edited")
        #expect(model.tabs.isEmpty)
        #expect(model.pendingAction == nil)
    }

    @Test func discardingClosesThemAllAndLeavesTheFilesAlone() throws {
        try openAll()
        try edit("a", to: "A edited")
        model.closeTabs(toLeftOf: try id("c"))
        #expect(model.pendingAction != nil)

        model.resolvePendingAction(.discard)

        #expect(tabNames == ["c", "d", "e"])
        #expect(try folder.contents(of: "a.md") == "A")
    }

    @Test func cancellingClosesNothingAndKeepsTheEdits() throws {
        try openAll()
        try edit("a", to: "A edited")
        model.closeAllTabs()

        model.resolvePendingAction(.cancel)

        #expect(model.tabs.count == 5)
        #expect(model.pendingAction == nil)
        #expect(model.tabs.first { $0.url.lastPathComponent == "a.md" }?.text == "A edited")
        #expect(try folder.contents(of: "a.md") == "A")
    }

    @Test func aTabThatCannotBeSavedKeepsEveryTabOpen() throws {
        try folder.makeFile("old.txt", data: Data([0x63, 0x61, 0x66, 0xE9])) // Latin-1 "café"
        model.reloadAll()
        model.selection = try #require(model.children(of: folder.url).first { $0.name == "old.txt" }).url
        model.updateDocumentText("日本語") // Latin-1 can't hold this, so saving refuses
        try openAll()
        try edit("b", to: "B edited")
        model.closeAllTabs()

        model.resolvePendingAction(.save)

        #expect(model.tabs.count == 6)
        #expect(model.presentedError == .unrepresentableText(folder.url.appending(path: "old.txt")))
    }

    @Test func theMessageNamesTheOneEditedFileOrCountsSeveral() throws {
        try openAll()
        try edit("a", to: "A edited")
        model.closeAllTabs()
        #expect(UnsavedChangesPrompt.message(for: model.pendingActionDocuments)
            == "Do you want to save the changes you made to “a.md”?")
        model.resolvePendingAction(.cancel)

        try edit("b", to: "B edited")
        model.closeAllTabs()

        #expect(UnsavedChangesPrompt.message(for: model.pendingActionDocuments)
            == "You have unsaved changes in 2 files. Do you want to save them?")
    }
}
