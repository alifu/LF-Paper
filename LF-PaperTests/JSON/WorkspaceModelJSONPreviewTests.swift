//
//  WorkspaceModelJSONPreviewTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// The JSON tab: pasted JSON parsed into a tree, never saved, and exclusive with the other tabs.
@MainActor
struct WorkspaceModelJSONPreviewTests {
    private func makeModel() throws -> WorkspaceModel {
        let defaults = try #require(UserDefaults(suiteName: "LFPaperTests.\(UUID().uuidString)"))
        return WorkspaceModel(
            fileService: LocalFileService(),
            bookmarkStore: BookmarkStore(defaults: defaults),
            recentFolders: RecentFolders(defaults: defaults),
            watchesFileSystem: false
        )
    }

    @Test func parsesPastedJSONIntoATree() async throws {
        let model = try makeModel()
        model.showJSONPreview()
        model.updateJSONPreviewText("{\"a\": 1}")
        await model.jsonPreview.session.analysisTask?.value

        #expect(model.isJSONPreviewActive)
        #expect(model.document == nil)
        #expect(model.jsonPreview.session.status == .valid)
        #expect(model.activeJSONSession.tree != nil)
    }

    @Test func reportsInvalidJSON() async throws {
        let model = try makeModel()
        model.showJSONPreview()
        model.updateJSONPreviewText("{\"a\": ")
        await model.jsonPreview.session.analysisTask?.value

        guard case .invalid = model.jsonPreview.session.status else {
            Issue.record("Expected invalid status")
            return
        }
    }

    @Test func showingTheScratchpadHidesTheJSONTab() throws {
        let model = try makeModel()
        model.showJSONPreview()
        model.showScratchpad()

        #expect(model.isScratchpadActive)
        #expect(!model.isJSONPreviewActive)
    }

    @Test func neverCountsAsUnsavedChanges() throws {
        let model = try makeModel()
        model.updateJSONPreviewText("{}")

        #expect(!model.hasUnsavedChanges)
    }
}
