//
//  PreviewFindTests.swift
//  LF-PaperTests
//

import AppKit
import Testing
import WebKit
@testable import LF_Paper

/// Find in the Markdown preview, driven on a real offscreen WKWebView.
@MainActor
final class PreviewFindTests {
    private let controller = MarkdownPreviewController()
    private let window: NSWindow
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = controller.webView
        controller.workspaceRoot = folder.url
    }

    private func show(_ html: String) async {
        await controller.show(bodyHTML: html, documentFolder: folder.url)
    }

    private func evaluate(_ script: String) async throws -> Any? {
        try await controller.webView.callAsyncJavaScript(script, contentWorld: .defaultClient)
    }

    private func markedTexts() async throws -> [String] {
        try await evaluate("return [...document.querySelectorAll('mark.lf-find')].map(m => m.textContent)") as? [String] ?? []
    }

    private func currentText() async throws -> String? {
        try await evaluate("return [...document.querySelectorAll('mark.lf-find-current')].map(m => m.textContent).join('')") as? String
    }

    @Test func findCountsAndHighlightsEveryMatchIgnoringCase() async throws {
        await show("<p>Apple and apple</p><p>APPLE pie</p>")

        let result = await controller.find(PreviewFindQuery(text: "apple", isCaseSensitive: false))

        #expect(result == PreviewFindResult(count: 3, current: 0))
        #expect(try await markedTexts() == ["Apple", "apple", "APPLE"])
        #expect(try await currentText() == "Apple")
    }

    @Test func caseSensitiveFindOnlyMatchesExactCase() async throws {
        await show("<p>Apple and apple</p>")

        let result = await controller.find(PreviewFindQuery(text: "apple", isCaseSensitive: true))

        #expect(result == PreviewFindResult(count: 1, current: 0))
        #expect(try await markedTexts() == ["apple"])
    }

    @Test func matchesSpanningInlineTagsAreFound() async throws {
        await show("<p>foo <strong>bar</strong> baz</p>")

        let result = await controller.find(PreviewFindQuery(text: "foo bar", isCaseSensitive: false))

        #expect(result.count == 1)
        #expect(try await currentText() == "foo bar")
        let bold = try await evaluate("return document.querySelector('strong').textContent") as? String
        #expect(bold == "bar", "the page structure stays intact")
    }

    @Test func specialCharactersAreMatchedLiterally() async throws {
        await show("<p>a.b axb (c) [d]</p>")

        #expect(await controller.find(PreviewFindQuery(text: "a.b", isCaseSensitive: false)).count == 1)
        #expect(await controller.find(PreviewFindQuery(text: "(c)", isCaseSensitive: false)).count == 1)
        #expect(await controller.find(PreviewFindQuery(text: "[d]", isCaseSensitive: false)).count == 1)
    }

    @Test func nextAndPreviousWrapAround() async throws {
        await show("<p>one x two x three x</p>")
        _ = await controller.find(PreviewFindQuery(text: "x", isCaseSensitive: false))

        #expect(await controller.findNext() == PreviewFindResult(count: 3, current: 1))
        #expect(await controller.findNext() == PreviewFindResult(count: 3, current: 2))
        #expect(await controller.findNext() == PreviewFindResult(count: 3, current: 0))
        #expect(await controller.findPrevious() == PreviewFindResult(count: 3, current: 2))
    }

    @Test func noMatchesReportsZero() async throws {
        await show("<p>hello</p>")

        let result = await controller.find(PreviewFindQuery(text: "absent", isCaseSensitive: false))

        #expect(result == .none)
        #expect(try await markedTexts().isEmpty)
        #expect(await controller.findNext() == .none)
    }

    @Test func clearingRestoresTheOriginalText() async throws {
        await show("<p>foo <em>bar</em> foo</p>")
        _ = await controller.find(PreviewFindQuery(text: "foo", isCaseSensitive: false))

        let result = await controller.find(nil)

        #expect(result == .none)
        #expect(try await markedTexts().isEmpty)
        let html = try await evaluate("return document.getElementById('content').innerHTML") as? String
        #expect(html == "<p>foo <em>bar</em> foo</p>")
    }

    @Test func newSearchReplacesTheOldHighlights() async throws {
        await show("<p>cat dog cat</p>")
        _ = await controller.find(PreviewFindQuery(text: "cat", isCaseSensitive: false))

        let result = await controller.find(PreviewFindQuery(text: "dog", isCaseSensitive: false))

        #expect(result.count == 1)
        #expect(try await markedTexts() == ["dog"])
    }

    @Test func searchRunsAgainAfterTheContentChanges() async throws {
        await show("<p>x</p>")
        _ = await controller.find(PreviewFindQuery(text: "x", isCaseSensitive: false))
        var reported: [PreviewFindResult] = []
        controller.onFindResult = { reported.append($0) }

        await show("<p>x x x</p>")

        #expect(try await markedTexts() == ["x", "x", "x"])
        #expect(reported.last?.count == 3)
    }

    @Test func currentMatchIsKeptAcrossContentChanges() async throws {
        await show("<p>x x x</p>")
        _ = await controller.find(PreviewFindQuery(text: "x", isCaseSensitive: false))
        _ = await controller.findNext()

        await show("<p>x x x y</p>")

        #expect(controller.findResult == PreviewFindResult(count: 3, current: 1))
    }

    @Test func searchSetBeforeThePageLoadsRunsOnceItLoads() async throws {
        _ = await controller.find(PreviewFindQuery(text: "late", isCaseSensitive: false))

        await show("<p>late arrival, late again</p>")

        #expect(controller.findResult.count == 2)
    }

    @Test func scriptsAndStylesAreNotSearched() async throws {
        await show("<p>visible</p><style>.visible { color: red }</style>")

        #expect(await controller.find(PreviewFindQuery(text: "visible", isCaseSensitive: false)).count == 1)
    }

    /// Pixels close to the current match's orange (#ff9632).
    private static func orangePixels(in bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent > 0.85, (0.45...0.7).contains(color.greenComponent), color.blueComponent < 0.35 {
                    count += 1
                }
            }
        }
        return count
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func currentMatchIsVisiblyHighlighted(appearanceName: NSAppearance.Name) async throws {
        window.appearance = NSAppearance(named: appearanceName)
        await show("<h1>Searching the preview</h1><p>Highlighted words stand out.</p>")
        let before = try #require(try await controller.webView.takeSnapshot(configuration: nil).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))

        _ = await controller.find(PreviewFindQuery(text: "Searching", isCaseSensitive: false))
        let after = try #require(try await controller.webView.takeSnapshot(configuration: nil).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try OffscreenRenderer.attach(after, named: "preview-find-\(appearanceName.rawValue).png")

        #expect(Self.orangePixels(in: before) == 0)
        #expect(Self.orangePixels(in: after) > 200, "the current match should be drawn orange")
    }

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func findBarDrawsItsControls(appearance: NSAppearance.Name) async throws {
        let session = PreviewFindSession(debounce: .zero)
        session.show()
        session.query = "needle"
        let size = NSSize(width: 520, height: 40)

        let bitmap = try OffscreenRenderer.render(PreviewFindBar(session: session), size: size, appearance: appearance)
        try OffscreenRenderer.attach(bitmap, named: "preview-find-bar-\(appearance.rawValue).png")

        // A thin bar is mostly background; count what stands out from it (text, borders, buttons).
        #expect(OffscreenRenderer.pixelsStandingOut(in: bitmap) > 150)
    }

    @Test func resultLabels() {
        #expect(PreviewFindResult.none.label == "No matches")
        #expect(PreviewFindResult(count: 17, current: 2).label == "3 of 17")
        #expect(PreviewFindResult(count: PreviewSearch.matchLimit, current: 0).label == "1 of \(PreviewSearch.matchLimit.formatted())+")
    }

    @Test func matchesDoNotRunFromOneBlockIntoTheNext() async throws {
        await show("<p>foo</p><p>bar</p><ul><li>one</li><li>two</li></ul><table><tr><td>ab</td><td>cd</td></tr></table>")

        #expect(await controller.find(PreviewFindQuery(text: "foobar", isCaseSensitive: false)).count == 0)
        #expect(await controller.find(PreviewFindQuery(text: "onetwo", isCaseSensitive: false)).count == 0)
        #expect(await controller.find(PreviewFindQuery(text: "abcd", isCaseSensitive: false)).count == 0)
        #expect(await controller.find(PreviewFindQuery(text: "bar", isCaseSensitive: false)).count == 1)
    }

    @Test func manyMatchesAcrossManyNodesAreAllWrapped() async throws {
        let html = String(repeating: "<p>a <em>b</em> a</p>", count: 300)
        await show(html)

        let result = await controller.find(PreviewFindQuery(text: "a", isCaseSensitive: false))

        #expect(result.count == 600)
        #expect(try await markedTexts().count == 600)
        _ = await controller.find(nil)
        let restored = try await evaluate("return document.getElementById('content').innerHTML") as? String
        #expect(restored == html)
    }

    @Test func textFinderActionsReachTheHandler() throws {
        var actions: [NSTextFinder.Action] = []
        controller.onTextFinderAction = { actions.append($0) }
        let item = NSMenuItem(title: "Find", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "")

        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        controller.webView.performTextFinderAction(item)
        item.tag = NSTextFinder.Action.nextMatch.rawValue
        controller.webView.performTextFinderAction(item)

        #expect(actions == [.showFindInterface, .nextMatch])
        #expect(controller.webView.validateUserInterfaceItem(item))
    }
}
