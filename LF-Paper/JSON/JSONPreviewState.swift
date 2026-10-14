//
//  JSONPreviewState.swift
//  LF-Paper
//

import Foundation
import Observation

/// JSON pasted into the JSON tab to look at as a tree. Never saved, restored or counted as
/// unsaved changes; the workspace decides when it shows.
@Observable
final class JSONPreviewState {
    /// Whether the JSON tab is showing instead of the active file tab.
    var isActive = false
    private(set) var text = ""
    /// The editor identity, stable so the tab keeps its own undo history.
    let id = UUID()
    /// The pasted text, parsed in the background.
    let session = JSONSession()

    func update(_ text: String) {
        self.text = text
        session.textDidChange(text, documentID: id)
    }
}
