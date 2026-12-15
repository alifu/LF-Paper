//
//  PDFPreviewView.swift
//  LF-Paper
//

import PDFKit
import SwiftUI

/// A PDF with PDFKit's own scrolling, zoom and text selection.
private struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = document
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}

struct PDFPreviewPane: View {
    let url: URL
    @State private var document: PDFDocument?
    @State private var failed = false

    var body: some View {
        Group {
            if let document {
                PDFKitView(document: document)
            } else if failed {
                ContentUnavailableView("Can’t Preview", systemImage: "doc.richtext", description: Text("“\(url.lastPathComponent)” couldn’t be read as a PDF."))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            document = PDFPreview.load(url)
            failed = document == nil
        }
    }
}
