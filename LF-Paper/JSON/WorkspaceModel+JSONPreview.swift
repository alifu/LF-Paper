//
//  WorkspaceModel+JSONPreview.swift
//  LF-Paper
//

import Foundation

/// The JSON tab: pasted JSON beside its tree, in place of the file tabs.
extension WorkspaceModel {
    var isJSONPreviewActive: Bool { jsonPreview.isActive }

    var jsonPreviewText: String { jsonPreview.text }

    var jsonPreviewID: UUID { jsonPreview.id }

    /// The session behind the tree on screen: the JSON tab's, or the open file's.
    var activeJSONSession: JSONSession { isJSONPreviewActive ? jsonPreview.session : json }

    func showJSONPreview() {
        setJSONPreviewActive(true)
        syncSelectionWithActiveTab()
    }

    /// Shows the JSON tab, or goes back to the last file tab when it's already showing.
    func toggleJSONPreview() {
        guard isJSONPreviewActive else {
            showJSONPreview()
            return
        }
        guard let lastTab = openTabs.active else { return }
        activateTab(lastTab.id)
    }

    func updateJSONPreviewText(_ text: String) {
        jsonPreview.update(text)
    }
}
