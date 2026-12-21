//
//  SidebarRenameKeyTests.swift
//  LF-PaperTests
//

import AppKit
import SwiftUI
import Testing
@testable import LF_Paper

/// Pressing Return on the selected sidebar row asks for its new name, as in Finder.
@MainActor
struct SidebarRenameKeyTests {
    private static let returnKeyCode: UInt16 = 36

    @Test func returnOnTheSelectedFileAsksForANewName() async throws {
        let workspace = try TestWorkspace(files: ["a.md": "A"])
        try workspace.open("a.md")

        let window = try await pressReturnInSidebar(of: workspace.model)

        #expect(window.attachedSheet != nil)
    }

    @Test func returnWithNothingSelectedDoesNothing() async throws {
        let workspace = try TestWorkspace(files: ["a.md": "A"])

        let window = try await pressReturnInSidebar(of: workspace.model)

        #expect(window.attachedSheet == nil)
    }

    private func pressReturnInSidebar(of model: WorkspaceModel) async throws -> NSWindow {
        let view = SidebarView(model: model).environment(CompareModel())
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 300, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        let list = try #require(window.contentView.flatMap(tableView(in:)))
        window.makeFirstResponder(list)
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: Self.returnKeyCode
        ))
        window.sendEvent(event)
        try await Task.sleep(for: .milliseconds(500))
        return window
    }

    private func tableView(in view: NSView) -> NSTableView? {
        (view as? NSTableView) ?? view.subviews.lazy.compactMap(tableView(in:)).first
    }
}
