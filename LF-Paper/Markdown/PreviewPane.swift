//
//  PreviewPane.swift
//  LF-Paper
//

import SwiftUI

/// The preview column: rendered Markdown, the tree for JSON and YAML, a table for CSV, HTML, images and PDFs.
struct PreviewPane: View {
    let model: WorkspaceModel
    @State private var find = PreviewFindSession()

    var body: some View {
        if model.isJSONPreviewActive {
            JSONTreePane(model: model)
                .id(model.jsonPreviewID) // not the open file's tree, even at the same version
        } else if let file = model.unopenableFile {
            // A file the editor can't open: an image or PDF still has something to show.
            switch PreviewKind(url: file) {
            case .image: ImagePreviewPane(url: file)
            case .pdf: PDFPreviewPane(url: file)
            case .markdown, .json, .yaml, .csv, .html, nil: noPreview(for: file.lastPathComponent)
            }
        } else if let document = model.document {
            switch PreviewKind(url: document.url) {
            case .markdown:
                VStack(spacing: 0) {
                    if find.isShown {
                        PreviewFindBar(session: find)
                    }
                    MarkdownPreviewView(
                        markdown: document.text,
                        documentURL: document.url,
                        workspaceRoot: model.rootURL,
                        scrollTarget: model.scrollSync.previewTarget(for: document.id),
                        onScroll: { model.previewDidScroll(toLine: $0, in: document.id) },
                        find: find
                    )
                }
            case .json:
                JSONTreePane(model: model)
            case .yaml:
                TextPreview(text: document.text, parse: { (text: String) throws(ConversionError) in try YAMLPreview.tree(from: text) }) { root, version in
                    JSONTreeView(root: root, version: version, visiblePaths: nil, onSelect: { _ in })
                }
            case .csv:
                TextPreview(text: document.text, parse: { (text: String) throws(ConversionError) in try CSVTable.parse(text) }) { table, _ in
                    TablePreviewView(table: table)
                }
            case .html:
                if document.text.utf16.count > TooLargeToPreviewView.sizeLimit {
                    TooLargeToPreviewView()
                } else {
                    HTMLPreviewView(html: document.text, documentURL: document.url, workspaceRoot: model.rootURL)
                }
            case .image, .pdf, nil:
                noPreview(for: document.url.lastPathComponent)
            }
        } else {
            ContentUnavailableView(
                "Preview",
                systemImage: "eye",
                description: Text("Open a file to preview it here.")
            )
        }
    }

    private func noPreview(for name: String) -> some View {
        ContentUnavailableView(
            "No Preview",
            systemImage: "eye.slash",
            description: Text("There’s no preview for “\(name)”. Markdown, HTML, JSON, YAML and CSV files, images and PDFs have one.")
        )
    }
}
