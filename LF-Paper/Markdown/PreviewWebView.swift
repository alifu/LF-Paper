//
//  PreviewWebView.swift
//  LF-Paper
//

import AppKit
import WebKit

/// The preview's web view. Edit › Find (⌘F, ⌘G, ⇧⌘G) reaches it when it has focus; it hands those
/// actions to the preview's own find bar instead of WebKit's.
final class PreviewWebView: WKWebView {
    private static let handledActions: Set<NSTextFinder.Action> = [
        .showFindInterface, .nextMatch, .previousMatch, .hideFindInterface,
    ]

    var onTextFinderAction: (NSTextFinder.Action) -> Void = { _ in }

    override func performTextFinderAction(_ sender: Any?) {
        guard let action = Self.action(of: sender) else {
            super.performTextFinderAction(sender)
            return
        }
        onTextFinderAction(action)
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(performTextFinderAction(_:)), Self.action(of: item) != nil {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    private static func action(of sender: Any?) -> NSTextFinder.Action? {
        guard let tag = (sender as? NSValidatedUserInterfaceItem)?.tag,
              let action = NSTextFinder.Action(rawValue: tag),
              handledActions.contains(action)
        else { return nil }
        return action
    }
}
