//
//  PreviewPane.swift
//  LF-Paper
//

import SwiftUI

/// The preview column: rendered Markdown, or the tree for JSON.
struct PreviewPane: View {
    let model: WorkspaceModel

    var body: some View {
        if model.isJSONPreviewActive {
            JSONTreePane(model: model)
                .id(model.jsonPreviewID) // not the open file's tree, even at the same version
        } else if let document = model.document {
            switch FileKind(fileExtension: document.url.pathExtension) {
            case .markdown:
                MarkdownPreviewView(
                    markdown: document.text,
                    documentURL: document.url,
                    workspaceRoot: model.rootURL,
                    scrollTarget: model.scrollSync.previewTarget(for: document.id),
                    onScroll: { model.previewDidScroll(toLine: $0, in: document.id) }
                )
            case .json:
                JSONTreePane(model: model)
            case .yaml, .csv, .swift, .folder, nil:
                ContentUnavailableView(
                    "No Preview",
                    systemImage: "eye.slash",
                    description: Text("Preview is available for Markdown and JSON files. Convert YAML and CSV to JSON from the JSON menu.")
                )
            }
        } else {
            ContentUnavailableView(
                "Preview",
                systemImage: "eye",
                description: Text("Open a Markdown or JSON file to preview it here.")
            )
        }
    }
}
