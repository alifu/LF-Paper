//
//  TabCloseCommandTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// The right-click menu of a tab: what it offers, when each item is available, and what it does.
@MainActor
struct TabCloseCommandTests {
    private let workspace: TestWorkspace

    init() throws {
        let files = Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "e"].map { ("\($0).md", $0.uppercased()) })
        workspace = try TestWorkspace(files: files)
        for name in ["a", "b", "c", "d", "e"] {
            try workspace.open("\(name).md")
        }
    }

    private var model: WorkspaceModel { workspace.model }

    private func id(_ name: String) throws -> UUID {
        try #require(model.tabs.first { $0.url.lastPathComponent == "\(name).md" }).id
    }

    private var tabNames: [String] {
        model.tabs.map { $0.url.deletingPathExtension().lastPathComponent }
    }

    private func isEnabled(_ command: TabCloseCommand, on name: String) throws -> Bool {
        command.isEnabled(for: try id(name), in: model)
    }

    // MARK: What the menu offers

    @Test func theMenuListsFourCommandsInOrder() {
        #expect(TabCloseCommand.allCases.map(\.title) == [
            "Close", "Close All", "Close Tabs to the Left", "Close Tabs to the Right",
        ])
    }

    // MARK: When each item is available

    @Test func closeAndCloseAllAreAlwaysAvailable() throws {
        for name in ["a", "c", "e"] {
            #expect(try isEnabled(.close, on: name))
            #expect(try isEnabled(.closeAll, on: name))
        }
    }

    @Test func closeToTheLeftIsUnavailableOnTheFirstTab() throws {
        #expect(try !isEnabled(.closeToLeft, on: "a"))
        #expect(try isEnabled(.closeToLeft, on: "b"))
        #expect(try isEnabled(.closeToLeft, on: "e"))
    }

    @Test func closeToTheRightIsUnavailableOnTheLastTab() throws {
        #expect(try isEnabled(.closeToRight, on: "a"))
        #expect(try isEnabled(.closeToRight, on: "d"))
        #expect(try !isEnabled(.closeToRight, on: "e"))
    }

    @Test func aLoneTabHasNothingToItsSides() throws {
        model.closeTabs(toLeftOf: try id("e"))
        #expect(tabNames == ["e"])

        #expect(try !isEnabled(.closeToLeft, on: "e"))
        #expect(try !isEnabled(.closeToRight, on: "e"))
    }

    // MARK: What each does

    @Test func closeClosesJustThatTab() throws {
        TabCloseCommand.close.perform(for: try id("c"), in: model)

        #expect(tabNames == ["a", "b", "d", "e"])
    }

    @Test func closeAllClosesEveryTab() throws {
        TabCloseCommand.closeAll.perform(for: try id("c"), in: model)

        #expect(model.tabs.isEmpty)
    }

    @Test func closeToTheLeftKeepsThatTabAndTheRest() throws {
        TabCloseCommand.closeToLeft.perform(for: try id("c"), in: model)

        #expect(tabNames == ["c", "d", "e"])
    }

    @Test func closeToTheRightKeepsThatTabAndTheRest() throws {
        TabCloseCommand.closeToRight.perform(for: try id("c"), in: model)

        #expect(tabNames == ["a", "b", "c"])
    }

    @Test func theCommandsAskAboutUnsavedChangesLikeEveryOtherWayOfClosing() throws {
        model.activateTab(try id("a"))
        model.updateDocumentText("A edited")

        TabCloseCommand.closeAll.perform(for: try id("c"), in: model)

        #expect(model.pendingAction != nil)
        #expect(model.tabs.count == 5)
    }
}
