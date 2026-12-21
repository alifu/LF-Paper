//
//  MainMenuTests.swift
//  LF-PaperTests
//

import AppKit
import Testing
@testable import LF_Paper

/// Reads the running app's real menu bar: SwiftUI silently drops a command group whose placement
/// the app doesn't have, which no test of the model can notice.
@MainActor
struct MainMenuTests {
    private func fileMenuItems() async throws -> [NSMenuItem] {
        // The menu bar is filled in shortly after launch.
        for _ in 0..<50 {
            if let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { $0.title == "File" }) {
                menu.update()
                return menu.items
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        return []
    }

    @Test(arguments: [
        ("Save", "s", NSEvent.ModifierFlags.command.rawValue),
        ("Save All", "s", NSEvent.ModifierFlags([.command, .option]).rawValue),
    ])
    func fileMenuOffersTheCommandWithItsShortcut(title: String, key: String, modifiers: UInt) async throws {
        let items = try await fileMenuItems()

        // The first item holding a shortcut is the one that receives it.
        let first = try #require(items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask.rawValue == modifiers })
        #expect(first.title == title)
    }

    @Test(arguments: ["Close Tab", "Compare with Saved Version", "Compare with Last Commit", "Export as HTML…", "Export as PDF…"])
    func fileMenuOffersTheDocumentCommand(title: String) async throws {
        let items = try await fileMenuItems()

        #expect(items.contains { $0.title == title })
    }
}
