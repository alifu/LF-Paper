//
//  WorkspaceModelLargeJSONTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

@MainActor
struct WorkspaceModelLargeJSONTests {
    @Test func thresholdComesFromSettingsAndIsClamped() throws {
        let defaults = try #require(UserDefaults(suiteName: "large-json-\(UUID())"))

        #expect(AppSettings.largeFileThreshold(in: defaults) == 100 << 20)
        defaults.set(250, forKey: AppSettings.Key.largeFileThresholdMB)
        #expect(AppSettings.largeFileThreshold(in: defaults) == 250 << 20)
        defaults.set(1, forKey: AppSettings.Key.largeFileThresholdMB)
        #expect(AppSettings.largeFileThreshold(in: defaults) == 10 << 20)
    }

    @Test func jsonOverTheThresholdOpensInTheViewerNotATab() throws {
        let workspace = try TestWorkspace(files: ["small.json": "[1]", "big.json": "[" + String(repeating: "1,", count: 6_000_000) + "1]"])
        workspace.defaults?.set(10, forKey: AppSettings.Key.largeFileThresholdMB) // the 12 MB file is over it
        #expect(!workspace.model.opensInLargeFileViewer(workspace.url("small.json")))
        #expect(workspace.model.opensInLargeFileViewer(workspace.url("big.json")))

        try workspace.open("big.json")

        #expect(workspace.model.largeJSONRequest?.lastPathComponent == "big.json")
        #expect(workspace.model.tabs.isEmpty)
        workspace.model.didOpenLargeJSONViewer()
        #expect(workspace.model.largeJSONRequest == nil)
    }

    @Test func choosingTheSameLargeFileAgainReopensTheViewer() throws {
        let workspace = try TestWorkspace(files: ["small.json": "[1]", "big.json": "[" + String(repeating: "1,", count: 6_000_000) + "1]"])
        workspace.defaults?.set(10, forKey: AppSettings.Key.largeFileThresholdMB)
        try workspace.open("small.json")
        try workspace.open("big.json")
        workspace.model.didOpenLargeJSONViewer()

        #expect(workspace.model.selection?.lastPathComponent == "small.json", "the sidebar goes back to the open tab")
        try workspace.open("big.json")

        #expect(workspace.model.largeJSONRequest?.lastPathComponent == "big.json")
        #expect(workspace.model.document?.url.lastPathComponent == "small.json")
    }

    @Test func smallJSONStillOpensInATab() throws {
        let workspace = try TestWorkspace(files: ["small.json": "[1]"])

        try workspace.open("small.json")

        #expect(workspace.model.largeJSONRequest == nil)
        #expect(workspace.model.document?.url.lastPathComponent == "small.json")
    }

    @Test func largeJSONNeverUsesTheTextViewer() throws {
        let workspace = try TestWorkspace(files: ["big.json": "[" + String(repeating: "1,", count: 6_000_000) + "1]"])
        workspace.defaults?.set(10, forKey: AppSettings.Key.largeFileThresholdMB)

        try workspace.open("big.json")

        #expect(workspace.model.largeTextRequest == nil)
        #expect(workspace.model.largeJSONRequest != nil)
    }
}
