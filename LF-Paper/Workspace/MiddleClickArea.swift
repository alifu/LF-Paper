//
//  MiddleClickArea.swift
//  LF-Paper
//

import AppKit
import SwiftUI

/// Reports a click of the middle mouse button (the scroll wheel), which SwiftUI has no gesture for.
/// Lay it over a view with `.overlay`: it ignores every other kind of mouse input, so clicks, drags,
/// context menus and hover reach the view underneath as if it weren't there.
struct MiddleClickArea: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> MiddleClickView {
        let view = MiddleClickView()
        view.onMiddleClick = action
        return view
    }

    func updateNSView(_ view: MiddleClickView, context: Context) {
        view.onMiddleClick = action
    }
}

/// The AppKit side of `MiddleClickArea`.
final class MiddleClickView: NSView {
    /// The button number AppKit gives the middle button; 0 is left and 1 is right.
    private static let middleButtonNumber = 2

    var onMiddleClick: () -> Void = {}
    /// The event being handled, which decides whether this view is hit. Replaceable for tests.
    var currentEvent: () -> NSEvent? = { NSApp.currentEvent }

    /// Only a middle-button event lands here; for any other event (including hover) the view is invisible
    /// to hit testing, so the SwiftUI view underneath keeps working as usual.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = currentEvent(), Self.isMiddleButton(event) else { return nil }
        return super.hitTest(point)
    }

    /// The press is taken so that the release is sent here too.
    override func otherMouseDown(with event: NSEvent) {
        guard Self.isMiddleButton(event) else { return super.otherMouseDown(with: event) }
    }

    /// Releasing over the view counts as a click; pressing and dragging away before releasing doesn't.
    override func otherMouseUp(with event: NSEvent) {
        guard Self.isMiddleButton(event), bounds.contains(convert(event.locationInWindow, from: nil)) else {
            return super.otherMouseUp(with: event)
        }
        onMiddleClick()
    }

    private static func isMiddleButton(_ event: NSEvent) -> Bool {
        let isOtherButtonEvent = event.type == .otherMouseDown || event.type == .otherMouseUp || event.type == .otherMouseDragged
        return isOtherButtonEvent && event.buttonNumber == middleButtonNumber
    }
}
