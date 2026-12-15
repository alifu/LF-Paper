//
//  MiddleClickAreaTests.swift
//  LF-PaperTests
//

import AppKit
import Testing
@testable import LF_Paper

/// The overlay that lets a tab close on a middle click without getting in the way of any other mouse input.
@MainActor
struct MiddleClickAreaTests {
    // A view far bigger than the point the synthesized events carry, so "inside" holds without a window.
    private let view = MiddleClickView(frame: NSRect(x: -100_000, y: -100_000, width: 200_000, height: 200_000))
    private let clicks = ClickCounter()

    init() {
        let counter = clicks
        view.onMiddleClick = { counter.count += 1 }
    }

    private final class ClickCounter {
        var count = 0
    }

    private func event(_ type: CGEventType, button: CGMouseButton) throws -> NSEvent {
        let cgEvent = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: button))
        return try #require(NSEvent(cgEvent: cgEvent))
    }

    private func hitTest(during event: NSEvent?) -> NSView? {
        view.currentEvent = { event }
        return view.hitTest(.zero)
    }

    // MARK: Staying out of the way

    @Test func theViewTakesPartOnlyInMiddleButtonEvents() throws {
        #expect(hitTest(during: try event(.otherMouseDown, button: .center)) === view)
        #expect(hitTest(during: try event(.otherMouseUp, button: .center)) === view)
    }

    @Test func leftAndRightClicksPassThroughToTheTab() throws {
        #expect(hitTest(during: try event(.leftMouseDown, button: .left)) == nil)
        #expect(hitTest(during: try event(.leftMouseUp, button: .left)) == nil)
        #expect(hitTest(during: try event(.rightMouseDown, button: .right)) == nil)
    }

    @Test func otherMouseButtonsPassThrough() throws {
        let fourthButton = try #require(CGMouseButton(rawValue: 3))

        #expect(hitTest(during: try event(.otherMouseDown, button: fourthButton)) == nil)
    }

    @Test func movingTheMouseAndNoEventPassThrough() throws {
        #expect(hitTest(during: try event(.mouseMoved, button: .left)) == nil) // hover
        #expect(hitTest(during: nil) == nil)
    }

    // MARK: Closing

    @Test func releasingTheMiddleButtonClicks() throws {
        view.otherMouseUp(with: try event(.otherMouseUp, button: .center))

        #expect(clicks.count == 1)
    }

    @Test func otherButtonsDoNotClick() throws {
        let fourthButton = try #require(CGMouseButton(rawValue: 3))

        view.otherMouseUp(with: try event(.otherMouseUp, button: fourthButton))

        #expect(clicks.count == 0)
    }

    @Test func releasingOutsideTheViewDoesNotClick() throws {
        view.frame = NSRect(x: 500, y: 500, width: 10, height: 10) // the event is at (0, 0)

        view.otherMouseUp(with: try event(.otherMouseUp, button: .center))

        #expect(clicks.count == 0)
    }

    @Test func pressingTheMiddleButtonDoesNotClickYet() throws {
        view.otherMouseDown(with: try event(.otherMouseDown, button: .center))

        #expect(clicks.count == 0)
    }
}
