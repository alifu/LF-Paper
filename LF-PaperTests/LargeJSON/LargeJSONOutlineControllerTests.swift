//
//  LargeJSONOutlineControllerTests.swift
//  LF-PaperTests
//

import AppKit
import SwiftUI
import Testing
@testable import LF_Paper

@MainActor
struct LargeJSONOutlineControllerTests {
    private let controller = LargeJSONOutlineController()
    private let window: NSWindow

    init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
    }

    private func title(ofRow row: Int) -> String? {
        (controller.outlineView.item(atRow: row) as? LargeJSONOutlineItem)?.title
    }

    @Test func showsTheRootWithItsTopLevelOpen() throws {
        let document = try LargeJSONDocumentTests.document(#"{"a": 1, "b": [true]}"#)

        controller.show(document)

        #expect(controller.outlineView.numberOfRows == 3)
        #expect((0..<3).map(title(ofRow:)) == ["root", "a", "b"])
    }

    @Test func bigContainersShowGroupsOfAThousand() throws {
        let document = try LargeJSONDocumentTests.document("[[" + (0..<2_500).map(String.init).joined(separator: ",") + "]]")
        controller.show(document)
        let inner = try #require(controller.outlineView.item(atRow: 1) as? LargeJSONOutlineItem)

        controller.outlineView.expandItem(inner)

        #expect(controller.outlineView.numberOfRows == 5)
        #expect((2..<5).map(title(ofRow:)) == ["[0 … 999]", "[1000 … 1999]", "[2000 … 2499]"])
        let last = try #require(controller.outlineView.item(atRow: 4) as? LargeJSONOutlineItem)
        #expect(last.summary == "500 items")
        controller.outlineView.expandItem(last)
        #expect(controller.outlineView.numberOfRows == 505)
        #expect(title(ofRow: 504) == "[2499]")
        #expect((controller.outlineView.item(atRow: 504) as? LargeJSONOutlineItem)?.node.summary == "2499")
    }

    @Test func expandingAMillionItemsIsQuick() throws {
        let document = try LargeJSONDocumentTests.document("[[" + Array(repeating: "1", count: 1_000_000).joined(separator: ",") + "]]")
        controller.show(document)
        let inner = try #require(controller.outlineView.item(atRow: 1) as? LargeJSONOutlineItem)

        let duration = ContinuousClock().measure { controller.outlineView.expandItem(inner) }

        #expect(controller.outlineView.numberOfRows == 2 + 1_000)
        #expect(duration < .milliseconds(200), "expanding reads groups, not a million values (took \(duration))")
    }

    @Test func revealOpensGroupsOnTheWay() throws {
        let document = try LargeJSONDocumentTests.document("[" + (0..<3_000).map { #"{"id": \#($0)}"# }.joined(separator: ",") + "]")
        controller.show(document)
        let target = try #require(document.node(at: JSONPath(components: [.index(2_345), .key("id")])))

        controller.reveal(document.steps(to: target), id: UUID())

        let selected = controller.outlineView.item(atRow: controller.outlineView.selectedRow) as? LargeJSONOutlineItem
        #expect(selected?.node.path == target.path)
        #expect(selected?.isGroup == false)
    }

    @Test func revealOpensTheWayAndSelectsTheValue() throws {
        let document = try LargeJSONDocumentTests.document(#"{"users": [{"name": "Ann"}, {"name": "Bob"}]}"#)
        controller.show(document)
        var selected: [LargeJSONNode] = []
        controller.onSelect = { selected.append($0) }
        let bob = try #require(document.node(at: JSONPath(components: [.key("users"), .index(1), .key("name")])))

        controller.reveal(document.steps(to: bob), id: UUID())

        let row = controller.outlineView.selectedRow
        #expect((controller.outlineView.item(atRow: row) as? LargeJSONOutlineItem)?.node.path == bob.path)
        #expect(selected.isEmpty, "revealing selects without reporting it back")
    }

    @Test func eachRevealRequestIsAppliedOnce() throws {
        let document = try LargeJSONDocumentTests.document(#"{"a": {"b": 1}}"#)
        controller.show(document)
        let id = UUID()
        let b = try #require(document.node(at: JSONPath(components: [.key("a"), .key("b")])))
        controller.reveal(document.steps(to: b), id: id)
        controller.outlineView.deselectAll(nil)

        controller.reveal(document.steps(to: b), id: id)

        #expect(controller.outlineView.selectedRow == -1)
    }

    @Test func copiesPathsAndKeys() throws {
        let document = try LargeJSONDocumentTests.document(#"{"a b": 1}"#)
        controller.show(document)
        let pasteboard = NSPasteboard.withUniqueName()
        controller.pasteboard = pasteboard

        controller.copyPath(row: 1)
        #expect(pasteboard.string(forType: .string) == #"$["a b"]"#)
        controller.copyKey(row: 1)
        #expect(pasteboard.string(forType: .string) == "a b")
    }
}

/// The large-file window, drawn offscreen once the file is indexed.
@MainActor
struct LargeJSONViewRenderingTests {
    private static let size = NSSize(width: 900, height: 520)

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func readyWindowShowsTreeAndStatistics(appearance: NSAppearance.Name) async throws {
        let folder = try TemporaryDirectory()
        let url = try folder.makeFile("big.json", contents: #"{"users": [{"name": "Ann", "age": 31}, {"name": "Bob", "age": 42}], "total": 2}"#)
        let session = LargeJSONSession(url: url)
        session.open()
        await session.indexTask?.value
        try #require(session.state == .ready)

        let bitmap = try OffscreenRenderer.render(LargeJSONView(session: session).background(Color(nsColor: .windowBackgroundColor)), size: Self.size, appearance: appearance)
        try OffscreenRenderer.attach(bitmap, named: "large-json-\(appearance.rawValue).png")

        #expect(OffscreenRenderer.pixelsStandingOut(in: bitmap) > 1_000)
    }

    private func readySession(in folder: TemporaryDirectory) async throws -> LargeJSONSession {
        let url = try folder.makeFile("big.json", contents: #"{"users": [{"name": "Ann", "age": 31}, {"name": "Bob", "age": 42}], "total": 2}"#)
        let session = LargeJSONSession(url: url)
        session.open()
        await session.indexTask?.value
        try #require(session.state == .ready)
        return session
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func selectedValueIsShownPrettyPrinted(appearance: NSAppearance.Name) async throws {
        let folder = try TemporaryDirectory()
        let session = try await readySession(in: folder)
        let user = try #require(session.document?.node(at: JSONPath(components: [.key("users"), .index(0)])))
        session.reveal(user)
        await session.valueTask?.value

        let view = LargeJSONInspectorView(session: session).background(Color(nsColor: .windowBackgroundColor))
        let bitmap = try OffscreenRenderer.render(view, size: NSSize(width: 420, height: 360), appearance: appearance)
        try OffscreenRenderer.attach(bitmap, named: "large-json-value-\(appearance.rawValue).png")

        #expect(session.valueText?.text.contains("\"name\": \"Ann\"") == true)
        #expect(OffscreenRenderer.pixelsStandingOut(in: bitmap) > 500)
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func searchResultsListTheirPaths(appearance: NSAppearance.Name) async throws {
        let folder = try TemporaryDirectory()
        let session = try await readySession(in: folder)
        session.query = "o"
        session.runSearch()
        await session.searchTask?.value

        let view = LargeJSONBrowserView(session: session).background(Color(nsColor: .windowBackgroundColor))
        let bitmap = try OffscreenRenderer.render(view, size: NSSize(width: 420, height: 300), appearance: appearance)
        try OffscreenRenderer.attach(bitmap, named: "large-json-results-\(appearance.rawValue).png")

        guard case .found(let nodes, _) = session.search else {
            Issue.record("expected results")
            return
        }
        #expect(nodes.map(\.path.description) == ["$.users[1].name", "$.total"])
        #expect(OffscreenRenderer.pixelsStandingOut(in: bitmap) > 200)
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func invalidFileExplainsWhy(appearance: NSAppearance.Name) async throws {
        let folder = try TemporaryDirectory()
        let url = try folder.makeFile("bad.json", contents: "[1,,2]")
        let session = LargeJSONSession(url: url)
        session.open()
        await session.indexTask?.value

        let bitmap = try OffscreenRenderer.render(LargeJSONView(session: session).background(Color(nsColor: .windowBackgroundColor)), size: Self.size, appearance: appearance)
        try OffscreenRenderer.attach(bitmap, named: "large-json-error-\(appearance.rawValue).png")

        #expect(OffscreenRenderer.pixelsStandingOut(in: bitmap) > 500)
    }
}
