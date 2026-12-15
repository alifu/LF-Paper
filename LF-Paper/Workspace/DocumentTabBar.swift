//
//  DocumentTabBar.swift
//  LF-Paper
//

import SwiftUI

/// The pinned Scratch and JSON tabs, then a row of tabs for the open files: click to switch, × (or ⌘W) to close.
/// A dot marks unsaved changes. Middle-click a tab, or right-click it for Close, Close All and Close Tabs to the Left/Right.
struct DocumentTabBar: View {
    let model: WorkspaceModel

    var body: some View {
        HStack(spacing: 0) {
            DocumentTab(
                name: "Scratch",
                systemImage: "square.and.pencil",
                isActive: model.isScratchpadActive,
                hasUnsavedChanges: false,
                onSelect: { model.showScratchpad() },
                onClose: nil,
                tooltip: "Scratchpad: never saved (⇧⌘E)"
            )
            .fixedSize(horizontal: true, vertical: false) // pinned: only as wide as its label
            Divider()
            DocumentTab(
                name: "JSON",
                systemImage: "curlybraces",
                isActive: model.isJSONPreviewActive,
                hasUnsavedChanges: false,
                onSelect: { model.showJSONPreview() },
                onClose: nil,
                tooltip: "JSON preview: paste JSON to see it as a tree, never saved (⇧⌘J)"
            )
            .fixedSize(horizontal: true, vertical: false)
            Divider()
            fileTabs
        }
        .frame(height: DocumentTab.height)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open files")
    }

    private var fileTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(model.tabs) { document in
                        DocumentTab(
                            name: document.url.lastPathComponent,
                            systemImage: FileKind(fileExtension: document.url.pathExtension).systemImage,
                            isActive: document.id == model.document?.id,
                            hasUnsavedChanges: model.hasUnsavedChanges(inTab: document.id),
                            onSelect: { model.activateTab(document.id) },
                            onClose: { model.closeTab(document.id) }
                        )
                        .contextMenu { TabCloseCommands(model: model, tabID: document.id) }
                        .accessibilityActions { TabCloseCommands(model: model, tabID: document.id) }
                        .id(document.id)
                        Divider()
                    }
                }
            }
            .onChange(of: model.document?.id) { _, id in
                if let id { withAnimation { proxy.scrollTo(id) } }
            }
        }
    }
}

private struct DocumentTab: View {
    static let height: CGFloat = 30

    let name: String
    let systemImage: String
    let isActive: Bool
    let hasUnsavedChanges: Bool
    let onSelect: () -> Void
    /// `nil` for a tab that can't be closed (the pinned tabs).
    let onClose: (() -> Void)?
    var tooltip: String?

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
            if let onClose {
                closeButton(onClose)
            }
        }
        .font(.callout)
        .padding(.leading, 10)
        .padding(.trailing, onClose == nil ? 10 : 6)
        .frame(maxWidth: 220, maxHeight: .infinity)
        .background(isActive ? AnyShapeStyle(.background) : AnyShapeStyle(.clear))
        .overlay(alignment: .bottom) {
            if isActive {
                Rectangle().fill(.tint).frame(height: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .overlay {
            // Middle-click closes the tab, as in a browser. The pinned tabs can't be closed.
            if let onClose {
                MiddleClickArea(action: onClose)
            }
        }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hasUnsavedChanges ? "\(name), edited" : name)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityIdentifier("tab-\(name)")
        .help(tooltip ?? name)
    }

    /// A dot for unsaved changes that turns into × on hover, like Xcode and Safari.
    private func closeButton(_ onClose: @escaping () -> Void) -> some View {
        Button(action: onClose) {
            Image(systemName: hasUnsavedChanges && !isHovering ? "circle.fill" : "xmark")
                .font(.system(size: hasUnsavedChanges && !isHovering ? 7 : 9, weight: .semibold))
                .frame(width: 14, height: 14)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .opacity(isActive || isHovering || hasUnsavedChanges ? 1 : 0)
        .help("Close Tab (⌘W)")
    }
}
