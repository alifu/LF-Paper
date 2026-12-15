//
//  HTMLPreviewControllerTests.swift
//  LF-PaperTests
//

import AppKit
import Testing
import WebKit
@testable import LF_Paper

/// Drives the real, locked-down WKWebView offscreen.
@MainActor
final class HTMLPreviewControllerTests {
    private static let size = NSSize(width: 500, height: 300)

    private let controller = HTMLPreviewController()
    private let window: NSWindow
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = controller.webView
        controller.workspaceRoot = folder.url
    }

    private func evaluate(_ script: String) async throws -> Any? {
        try await controller.webView.callAsyncJavaScript(script, contentWorld: .defaultClient)
    }

    private func show(_ html: String, name: String = "page.html") async {
        await controller.show(html: html, documentURL: folder.url.appending(path: name))
    }

    private func writePNG(to url: URL) throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    private func imageWidth(_ source: String) async throws -> Int {
        await show(#"<img id="i" src="\#(source)">"#)
        return try await evaluate("""
            const img = document.getElementById('i');
            if (!img.complete) { await new Promise(done => { img.onload = done; img.onerror = done; }); }
            return img.naturalWidth;
            """) as? Int ?? 0
    }

    // MARK: Nothing runs

    @Test func pageJavaScriptDoesNotRun() async throws {
        await show(#"<p id="p">unchanged</p><script>document.getElementById('p').innerText = 'ran'</script>"#)

        #expect(try await evaluate("return document.getElementById('p').innerText") as? String == "unchanged")
    }

    @Test func eventHandlersAndJavaScriptLinksDoNotRun() async throws {
        await show(#"<img id="i" src="x" onerror="document.title='ran'"><a id="a" href="javascript:document.title='ran'">x</a>"#)
        _ = try await evaluate("document.getElementById('a').click(); return 1")

        #expect(try await evaluate("return document.title") as? String == "")
    }

    @Test func theWebViewItselfHasScriptsOffAndStoresNothing() {
        // Independent of the page's policy, which would also stop inline scripts.
        let configuration = controller.webView.configuration

        #expect(!configuration.defaultWebpagePreferences.allowsContentJavaScript)
        #expect(!configuration.preferences.javaScriptCanOpenWindowsAutomatically)
        #expect(!configuration.websiteDataStore.isPersistent)
    }

    @Test func theNetworkBlockingRulesAreInstalledBeforeAPageLoads() async throws {
        await show("<p>x</p>")

        #expect(controller.blocksNetworkRequests)
    }

    @Test func theSecurityPolicyIsInThePageAndTheDoctypeKeepsItOutOfQuirksMode() async throws {
        await show("<!doctype html><html><head><title>t</title></head><body>x</body></html>")

        #expect(try await evaluate("return document.querySelector('meta[http-equiv=\"Content-Security-Policy\"]') !== null") as? Bool == true)
        #expect(try await evaluate("return document.compatMode") as? String == "CSS1Compat")
    }

    @Test func aBaseTagCannotRedirectWhereFilesAreLoadedFrom() async throws {
        await show(#"<base href="https://evil.example/"><p>x</p>"#)

        let base = try await evaluate("return document.baseURI") as? String
        #expect(base?.hasPrefix("\(PreviewAssets.scheme)://") == true, "base was \(base ?? "nil")")
    }

    @Test func aMetaRefreshDoesNotLeaveThePage() async throws {
        await show(#"<meta http-equiv="refresh" content="0;url=https://evil.example/"><p>stay</p>"#)
        try await Task.sleep(for: .milliseconds(300))

        let location = try await evaluate("return location.href") as? String
        #expect(location?.hasPrefix("\(PreviewAssets.scheme)://") == true, "location was \(location ?? "nil")")
    }

    // MARK: What does load

    @Test func relativeImagesInsideTheWorkspaceLoad() async throws {
        try writePNG(to: folder.url.appending(path: "pic.png"))

        #expect(try await imageWidth("pic.png") == 4)
    }

    @Test func imagesOutsideTheWorkspaceDoNotLoad() async throws {
        let outside = try TemporaryDirectory()
        try writePNG(to: outside.url.appending(path: "secret.png"))

        #expect(try await imageWidth("\(PreviewAssets.baseURL(for: outside.url).absoluteString)secret.png") == 0)
    }

    @Test func pageStylesApply() async throws {
        await show("<style>body { color: rgb(1, 2, 3); }</style><p>x</p>")

        #expect(try await evaluate("return getComputedStyle(document.body).color") as? String == "rgb(1, 2, 3)")
    }

    // MARK: Updating

    @Test func editsToTheSamePageKeepTheScrollPosition() async throws {
        let tall = "<div style=\"height: 3000px\">tall</div>"
        await show(tall + "<p>one</p>")
        _ = try await evaluate("window.scrollTo(0, 400); return window.scrollY")

        await show(tall + "<p>two</p>")

        #expect(try await evaluate("return window.scrollY") as? Double == 400)
        #expect(try await evaluate("return document.body.innerText.includes('two')") as? Bool == true)
    }

    @Test func anotherPageStartsAtTheTop() async throws {
        let tall = "<div style=\"height: 3000px\">tall</div>"
        await show(tall, name: "a.html")
        _ = try await evaluate("window.scrollTo(0, 400); return window.scrollY")

        await show(tall, name: "b.html")

        #expect(try await evaluate("return window.scrollY") as? Double == 0)
    }
}
