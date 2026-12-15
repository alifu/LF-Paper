//
//  HTMLPreviewView.swift
//  LF-Paper
//

import SwiftUI
import WebKit

/// SwiftUI host for the HTML preview. The controller lives as long as the view.
struct HTMLPreviewView: NSViewRepresentable {
    let html: String
    let documentURL: URL
    let workspaceRoot: URL?

    func makeCoordinator() -> HTMLPreviewController {
        HTMLPreviewController()
    }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.workspaceRoot = workspaceRoot
        context.coordinator.scheduleRender(html: html, documentURL: documentURL)
    }
}
