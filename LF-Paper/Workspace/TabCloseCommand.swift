//
//  TabCloseCommand.swift
//  LF-Paper
//

import SwiftUI

/// The ways to close tabs from a tab's right-click menu. One list drives both the menu and the
/// VoiceOver actions, so they always offer the same things.
enum TabCloseCommand: CaseIterable {
    case close
    case closeAll
    case closeToLeft
    case closeToRight

    var title: String {
        switch self {
        case .close: "Close"
        case .closeAll: "Close All"
        case .closeToLeft: "Close Tabs to the Left"
        case .closeToRight: "Close Tabs to the Right"
        }
    }

    /// Whether the command would close anything, counted from the tab `id` it was chosen on.
    func isEnabled(for id: UUID, in model: WorkspaceModel) -> Bool {
        switch self {
        case .close, .closeAll: true
        case .closeToLeft: model.hasTabs(toLeftOf: id)
        case .closeToRight: model.hasTabs(toRightOf: id)
        }
    }

    func perform(for id: UUID, in model: WorkspaceModel) {
        switch self {
        case .close: model.closeTab(id)
        case .closeAll: model.closeAllTabs()
        case .closeToLeft: model.closeTabs(toLeftOf: id)
        case .closeToRight: model.closeTabs(toRightOf: id)
        }
    }
}

/// The buttons for a tab's context menu and VoiceOver actions.
struct TabCloseCommands: View {
    let model: WorkspaceModel
    let tabID: UUID

    var body: some View {
        button(.close)
        button(.closeAll)
        Divider()
        button(.closeToLeft)
        button(.closeToRight)
    }

    private func button(_ command: TabCloseCommand) -> some View {
        Button(command.title) { command.perform(for: tabID, in: model) }
            .disabled(!command.isEnabled(for: tabID, in: model))
    }
}
