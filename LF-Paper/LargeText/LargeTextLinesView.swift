//
//  LargeTextLinesView.swift
//  LF-Paper
//

import AppKit
import SwiftUI

/// The canvas with a vertical and a horizontal scroller. The vertical scroller's position is a line
/// number scaled to 0…1, so dragging it works the same for ten lines and for a billion.
final class LargeTextLinesContainer: NSView {
    let canvas = LargeTextCanvas(frame: .zero)
    let verticalScroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 15, height: 100))
    let horizontalScroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 100, height: 15))
    private static let scrollerStyle = NSScroller.Style.legacy

    private var scrollerThickness: CGFloat {
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: Self.scrollerStyle)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for scroller in [verticalScroller, horizontalScroller] {
            scroller.scrollerStyle = Self.scrollerStyle
            scroller.controlSize = .regular
            scroller.target = self
            addSubview(scroller)
        }
        verticalScroller.action = #selector(verticalScrolled(_:))
        horizontalScroller.action = #selector(horizontalScrolled(_:))
        addSubview(canvas)
        canvas.onChange = { [weak self] in self?.syncScrollers() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let thickness = scrollerThickness
        canvas.frame = NSRect(x: 0, y: 0, width: max(0, bounds.width - thickness), height: max(0, bounds.height - thickness))
        verticalScroller.frame = NSRect(x: canvas.frame.maxX, y: 0, width: thickness, height: canvas.frame.height)
        horizontalScroller.frame = NSRect(x: 0, y: canvas.frame.maxY, width: canvas.frame.width, height: thickness)
        syncScrollers()
    }

    /// Puts both knobs where the canvas is. Sizes and positions only; no scrolling happens here.
    func syncScrollers() {
        let scroll = canvas.scroll
        verticalScroller.isEnabled = scroll.maxTopLine > 0
        verticalScroller.knobProportion = CGFloat(scroll.knobProportion)
        verticalScroller.doubleValue = scroll.fraction

        let overflow = canvas.maximumLeftOffset
        horizontalScroller.isEnabled = overflow > 0
        horizontalScroller.knobProportion = overflow > 0 ? canvas.textAreaWidth / canvas.contentWidth : 1
        horizontalScroller.doubleValue = overflow > 0 ? Double(canvas.leftOffset / overflow) : 0
    }

    @objc private func verticalScrolled(_ scroller: NSScroller) {
        switch scroller.hitPart {
        case .decrementPage: canvas.pageUp()
        case .incrementPage: canvas.pageDown()
        case .decrementLine: canvas.scroll(byLines: -1)
        case .incrementLine: canvas.scroll(byLines: 1)
        default: canvas.scroll(toFraction: scroller.doubleValue)
        }
    }

    @objc private func horizontalScrolled(_ scroller: NSScroller) {
        switch scroller.hitPart {
        case .decrementPage: canvas.scrollSideways(byPoints: -canvas.textAreaWidth)
        case .incrementPage: canvas.scrollSideways(byPoints: canvas.textAreaWidth)
        default: canvas.scrollSideways(toFraction: scroller.doubleValue)
        }
    }
}

/// SwiftUI host for the lines of a large text file.
struct LargeTextLinesView: NSViewRepresentable {
    let document: LargeTextDocument
    let hits: [Int]
    let hitLength: Int
    let currentHit: Int?
    let revealRequest: LargeTextSession.RevealRequest?

    /// Remembers which reveal request was handled. Not main-actor isolated, on purpose: SwiftUI releases it
    /// while tearing a view down, and an isolated deinit there crashes. It is only touched from the main actor.
    nonisolated final class Coordinator {
        var lastRevealID: UUID?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> LargeTextLinesContainer {
        let container = LargeTextLinesContainer()
        container.canvas.setDocument(document)
        return container
    }

    func updateNSView(_ container: LargeTextLinesContainer, context: Context) {
        container.canvas.setHits(hits, length: hitLength, current: currentHit)
        guard let request = revealRequest, request.id != context.coordinator.lastRevealID else { return }
        context.coordinator.lastRevealID = request.id
        container.canvas.reveal(line: request.line, highlight: request.highlight)
    }
}
