//
//  WorkspaceModel+Tabs.swift
//  LF-Paper
//

import Foundation

/// The tab context menu's commands. Each goes through `closeTabs`, so unsaved changes are asked about
/// once for the whole group, and Cancel leaves every tab open.
extension WorkspaceModel {
    func closeAllTabs() {
        closeTabs(openTabs.documents.map(\.id))
    }

    /// Closes the tabs before `id`, keeping `id` and the ones after it.
    func closeTabs(toLeftOf id: UUID) {
        closeTabs(openTabs.ids(toLeftOf: id))
    }

    /// Closes the tabs after `id`, keeping `id` and the ones before it.
    func closeTabs(toRightOf id: UUID) {
        closeTabs(openTabs.ids(toRightOf: id))
    }

    /// Whether Close Tabs to the Left would close anything.
    func hasTabs(toLeftOf id: UUID) -> Bool {
        !openTabs.ids(toLeftOf: id).isEmpty
    }

    /// Whether Close Tabs to the Right would close anything.
    func hasTabs(toRightOf id: UUID) -> Bool {
        !openTabs.ids(toRightOf: id).isEmpty
    }
}
