//
//  LargeJSONTreeView.swift
//  LF-Paper
//

import AppKit
import SwiftUI

/// SwiftUI host for the large-file outline.
struct LargeJSONTreeView: NSViewRepresentable {
    let session: LargeJSONSession

    func makeCoordinator() -> LargeJSONOutlineController {
        LargeJSONOutlineController()
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let controller = context.coordinator
        controller.onSelect = { [weak session] in session?.select($0) }
        controller.show(session.document)
        if let request = session.revealRequest {
            controller.reveal(request.steps, id: request.id)
        }
    }
}

/// Selectable, monospaced text that can't be edited: the selected value in the inspector.
struct ReadOnlyTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = false
            textView.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            textView.textContainerInset = NSSize(width: 6, height: 6)
            textView.setAccessibilityIdentifier("large-json-value")
        }
        scrollView.borderType = .noBorder
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
    }
}
