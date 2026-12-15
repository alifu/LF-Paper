//
//  HTMLPreviewController.swift
//  LF-Paper
//

import AppKit
import os
import WebKit

/// Owns the HTML preview's `WKWebView`: a locked-down page that shows the editor's HTML as it is typed.
///
/// Page scripts are off, the network is blocked (see `HTMLPreviewPage`), nothing is stored (no cookies or
/// cache), and links open in the browser. Images and styles next to the file load through the same
/// folder-limited scheme the Markdown preview uses. Each edit reloads the page, putting the reader back
/// where they were.
final class HTMLPreviewController: NSObject {
    private static let logger = Logger(subsystem: "AppWork.LF-Paper", category: "HTMLPreview")
    static let rulesIdentifier = "lfpaper-html-preview-block-network"
    /// Pause after typing before the page is reloaded.
    private static let renderDelay: Duration = .milliseconds(250)

    let webView: WKWebView
    private let assetHandler: PreviewAssetSchemeHandler
    private var pageURL: URL?
    private var shownDocument: URL?
    private var isPageLoaded = false
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []
    private var renderTask: Task<Void, Never>?
    private var lastRequest: (html: String, documentURL: URL)?
    /// Whether the network-blocking rules are on this web view.
    private(set) var blocksNetworkRequests = false
    /// Adds the network-blocking rules; the first page waits for it.
    private var setupTask: Task<Void, Never>?

    override init() {
        let assetHandler = PreviewAssetSchemeHandler()
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(assetHandler, forURLScheme: PreviewAssets.scheme)
        self.assetHandler = assetHandler
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        setupTask = Task { [weak self] in await self?.installNetworkRules() }
    }

    /// Local files are only served from inside this folder.
    var workspaceRoot: URL? {
        get { assetHandler.root }
        set { assetHandler.root = newValue }
    }

    private func installNetworkRules() async {
        do {
            let rules = try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: Self.rulesIdentifier,
                encodedContentRuleList: HTMLPreviewPage.networkBlockRules
            )
            if let rules {
                webView.configuration.userContentController.add(rules)
                blocksNetworkRequests = true
            }
        } catch {
            // The page's own policy and the web view's switches still keep it off the network.
            Self.logger.error("Could not install the network rules: \(error.localizedDescription)")
        }
    }

    // MARK: Showing

    /// Shows `html` soon: edits to the same file wait for a pause in typing, another file shows at once.
    func scheduleRender(html: String, documentURL: URL) {
        guard lastRequest?.html != html || lastRequest?.documentURL != documentURL else { return }
        let isNewDocument = documentURL != lastRequest?.documentURL
        lastRequest = (html, documentURL)
        renderTask?.cancel()
        renderTask = Task {
            if !isNewDocument {
                try? await Task.sleep(for: Self.renderDelay)
            }
            guard !Task.isCancelled else { return }
            await show(html: html, documentURL: documentURL)
        }
    }

    /// Loads the page and waits for it. The same file keeps its scroll position; another starts at the top.
    func show(html: String, documentURL: URL) async {
        await setupTask?.value
        let isNewDocument = documentURL != shownDocument
        let scrollY = isPageLoaded && !isNewDocument ? await currentScroll() : 0
        shownDocument = documentURL
        let base = PreviewAssets.baseURL(for: documentURL.deletingLastPathComponent())
        pageURL = base
        isPageLoaded = false
        webView.loadHTMLString(HTMLPreviewPage.secured(html), baseURL: base)
        await withCheckedContinuation { loadWaiters.append($0) }
        if scrollY > 0, isPageLoaded {
            _ = try? await webView.callAsyncJavaScript("window.scrollTo(0, y)", arguments: ["y": scrollY], contentWorld: .defaultClient)
        }
    }

    private func currentScroll() async -> Double {
        let value = try? await webView.callAsyncJavaScript("return window.scrollY", contentWorld: .defaultClient)
        return (value as? NSNumber)?.doubleValue ?? 0
    }

    private func finishLoading(succeeded: Bool) {
        isPageLoaded = succeeded
        let waiters = loadWaiters
        loadWaiters = []
        waiters.forEach { $0.resume() }
    }
}

extension HTMLPreviewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let decision = PreviewNavigationPolicy.decide(
            url: navigationAction.request.url,
            isLinkClick: navigationAction.navigationType == .linkActivated,
            pageURL: pageURL
        )
        switch decision {
        case .allow:
            return .allow
        case .openExternally(let url):
            NSWorkspace.shared.open(url)
            return .cancel
        case .deny:
            // A refused load produces no finish/fail callback; don't leave `show` waiting forever.
            if !isPageLoaded {
                finishLoading(succeeded: false)
            }
            return .cancel
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(succeeded: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        report(error)
    }

    private func report(_ error: any Error) {
        // A load replaced by the next one is cancelled; the next one finishes and wakes everyone waiting.
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        Self.logger.error("HTML preview failed to load: \(error.localizedDescription)")
        finishLoading(succeeded: false)
    }
}
