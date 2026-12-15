//
//  FileTreeRow.swift
//  LF-Paper
//

import SwiftUI

/// One row in the sidebar tree. Folders load their children the first time they're expanded.
struct FileTreeRow: View {
    let item: FileItem
    let model: WorkspaceModel

    var body: some View {
        if item.isFolder {
            DisclosureGroup(isExpanded: isExpanded) {
                ForEach(model.children(of: item.url)) { child in
                    FileTreeRow(item: child, model: model)
                }
            } label: {
                FileLabel(item: item, isSelected: isSelected)
            }
        } else {
            FileLabel(item: item, isSelected: isSelected)
        }
    }

    private var isSelected: Bool {
        model.selection?.refersToSameFile(as: item.url) ?? false
    }

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { model.expandedFolders.contains(item.url) },
            set: { model.setExpanded(item.url, $0) }
        )
    }
}

struct FileLabel: View {
    private static let tintCornerRadius: CGFloat = 5
    /// How far the tint reaches beyond the label, so it reads as a row rather than a text highlight.
    private static let tintOutset: CGFloat = 3

    let item: FileItem
    let isSelected: Bool

    var body: some View {
        Label(item.name, systemImage: item.kind.systemImage)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if let tint = MarkdownRowTint.color(for: item.kind, isSelected: isSelected) {
                    RoundedRectangle(cornerRadius: Self.tintCornerRadius)
                        .fill(tint)
                        .padding(-Self.tintOutset)
                }
            }
            .accessibilityLabel("\(item.name), \(item.kind.accessibilityName)")
            .accessibilityIdentifier("file-\(item.name)")
    }
}
