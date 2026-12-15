//
//  LargeTextCanvas.swift
//  LF-Paper
//

import AppKit

/// Draws the visible lines of a `LargeTextDocument` and takes scrolling input. It never lays out more than
/// fits on screen: with a million lines it still holds the 40 or so it draws, so cost depends on the
/// window, not the file. The vertical position is a line number (`LargeTextScrollModel`), not a point offset.
final class LargeTextCanvas: NSView {
    static let fontSize: CGFloat = 12
    private static let rowPadding: CGFloat = 2
    private static let gutterPadding: CGFloat = 8
    private static let minimumGutterDigits = 4
    private static let mouseWheelLinesPerNotch: CGFloat = 3
    private static let hitScrollMargin: CGFloat = 40

    private let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    let rowHeight: CGFloat
    let characterWidth: CGFloat

    private(set) var document: LargeTextDocument?
    private(set) var scroll = LargeTextScrollModel(lineCount: 0, visibleLines: 0)
    /// How far the text is scrolled sideways, in points.
    private(set) var leftOffset: CGFloat = 0
    /// The lines drawn now, and only those: the canvas never decodes more than fits in view.
    private(set) var lines: [DisplayLine] = []
    private var attributedLines: [NSAttributedString] = []
    private(set) var contentWidth: CGFloat = 0

    private var hits: [Int] = []
    private var hitLength = 0
    private var currentHit: Int?
    private var pendingScroll: CGFloat = 0

    /// Called whenever what is shown changes, so the scrollers can follow.
    var onChange: () -> Void = {}

    override init(frame: NSRect) {
        rowHeight = ceil(font.ascender - font.descender + font.leading) + Self.rowPadding
        characterWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        super.init(frame: frame)
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("File contents, read only")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: Layout

    private var gutterWidth: CGFloat {
        let digits = max(Self.minimumGutterDigits, String(max(1, document?.lineCount ?? 0)).count)
        return ceil(CGFloat(digits) * characterWidth) + 2 * Self.gutterPadding
    }

    var textAreaWidth: CGFloat { max(0, bounds.width - gutterWidth) }
    private var visibleLineCapacity: Int { max(0, Int(bounds.height / rowHeight)) }
    var maximumLeftOffset: CGFloat { max(0, contentWidth - textAreaWidth) }

    override func layout() {
        super.layout()
        scroll = scroll.resized(toVisibleLines: visibleLineCapacity)
        reload()
    }

    // MARK: Content

    func setDocument(_ document: LargeTextDocument?) {
        self.document = document
        scroll = LargeTextScrollModel(lineCount: document?.lineCount ?? 0, visibleLines: visibleLineCapacity)
        leftOffset = 0
        hits = []
        currentHit = nil
        reload()
    }

    func setHits(_ hits: [Int], length: Int, current: Int?) {
        guard hits != self.hits || length != hitLength || current != currentHit else { return }
        self.hits = hits
        hitLength = length
        currentHit = current
        reload()
    }

    /// Decodes the lines in view and what is drawn for them. O(visible lines), whatever the file's size.
    private func reload() {
        lines = document?.displayLines(from: scroll.topLine, count: scroll.visibleLines) ?? []
        attributedLines = lines.map(attributedText(for:))
        setAccessibilityValue(lines.map(\.text).joined(separator: "\n"))
        contentWidth = attributedLines.map { $0.size().width }.max() ?? 0
        leftOffset = min(leftOffset, maximumLeftOffset)
        needsDisplay = true
        onChange()
    }

    private func attributedText(for line: DisplayLine) -> NSAttributedString {
        let text = NSMutableAttributedString(string: line.text, attributes: [.font: font, .foregroundColor: NSColor.textColor])
        for hit in hitRanges(in: line) {
            text.addAttribute(.backgroundColor, value: hit.isCurrent ? Self.currentHitColor : Self.hitColor, range: hit.range)
        }
        if let note = line.truncationNote {
            text.append(NSAttributedString(string: "  " + note, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        }
        return text
    }

    private static let hitColor = NSColor.systemYellow.withAlphaComponent(0.35)
    private static let currentHitColor = NSColor.systemOrange.withAlphaComponent(0.6)

    /// The hits inside `line`'s drawn text. Hits are sorted, so the first is found by binary search.
    private func hitRanges(in line: DisplayLine) -> [(range: NSRange, isCurrent: Bool)] {
        guard let document, hitLength > 0 else { return [] }
        var index = Self.firstIndex(in: hits, atOrAfter: line.byteRange.lowerBound)
        var found: [(NSRange, Bool)] = []
        while index < hits.count, hits[index] < line.byteRange.upperBound {
            let hit = hits[index]
            if let range = document.displayRange(ofHit: hit..<(hit + hitLength), in: line) {
                found.append((range, index == currentHit))
            }
            index += 1
        }
        return found
    }

    /// The first index whose value is at least `value`, in a sorted array. O(log n).
    private static func firstIndex(in sorted: [Int], atOrAfter value: Int) -> Int {
        var low = 0
        var high = sorted.count
        while low < high {
            let middle = (low + high) / 2
            if sorted[middle] < value { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: Scrolling

    private func apply(_ model: LargeTextScrollModel) {
        guard model != scroll else { return }
        scroll = model
        reload()
    }

    func scroll(byLines delta: Int) { apply(scroll.scrolled(byLines: delta)) }
    func scroll(toFraction fraction: Double) { apply(scroll.scrolled(toFraction: fraction)) }
    func pageDown() { apply(scroll.pagedDown()) }
    func pageUp() { apply(scroll.pagedUp()) }
    func scrollToStart() { apply(scroll.scrolledToStart()) }
    func scrollToEnd() { apply(scroll.scrolledToEnd()) }

    func scrollSideways(byPoints delta: CGFloat) {
        setLeftOffset(leftOffset + delta)
    }

    func scrollSideways(toFraction fraction: Double) {
        setLeftOffset(CGFloat(min(max(0, fraction), 1)) * maximumLeftOffset)
    }

    private func setLeftOffset(_ offset: CGFloat) {
        let clamped = min(max(0, offset), maximumLeftOffset)
        guard clamped != leftOffset else { return }
        leftOffset = clamped
        needsDisplay = true
        onChange()
    }

    /// Scrolls so `line` (counted from 0) shows, and if `highlight` is set, so does that text.
    func reveal(line: Int, highlight: Range<Int>?) {
        apply(scroll.revealing(line: line))
        guard let highlight, let document,
              let drawn = lines.firstIndex(where: { $0.byteRange.contains(highlight.lowerBound) }),
              let range = document.displayRange(ofHit: highlight, in: lines[drawn])
        else { return }
        let line = attributedLines[drawn]
        let start = line.attributedSubstring(from: NSRange(location: 0, length: range.location)).size().width
        let end = line.attributedSubstring(from: NSRange(location: 0, length: range.location + range.length)).size().width
        if start < leftOffset || end > leftOffset + textAreaWidth {
            setLeftOffset(start - Self.hitScrollMargin)
        }
    }

    // MARK: Input

    override func scrollWheel(with event: NSEvent) {
        let isTrackpad = event.hasPreciseScrollingDeltas
        // Content follows the fingers: a positive delta shows earlier lines.
        let lines = isTrackpad ? event.scrollingDeltaY / rowHeight : event.scrollingDeltaY * Self.mouseWheelLinesPerNotch
        pendingScroll += lines
        let whole = Int(pendingScroll.rounded(.towardZero))
        if whole != 0 {
            pendingScroll -= CGFloat(whole)
            scroll(byLines: -whole)
        }
        if event.scrollingDeltaX != 0 {
            scrollSideways(byPoints: -event.scrollingDeltaX * (isTrackpad ? 1 : characterWidth * Self.mouseWheelLinesPerNotch))
        }
    }

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.specialKey {
        case .upArrow: command ? scrollToStart() : scroll(byLines: -1)
        case .downArrow: command ? scrollToEnd() : scroll(byLines: 1)
        case .pageUp: pageUp()
        case .pageDown: pageDown()
        case .home: scrollToStart()
        case .end: scrollToEnd()
        case .leftArrow: scrollSideways(byPoints: -characterWidth * 4)
        case .rightArrow: scrollSideways(byPoints: characterWidth * 4)
        default:
            if event.characters == " " {
                event.modifierFlags.contains(.shift) ? pageUp() : pageDown()
            } else {
                super.keyDown(with: event)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let gutter = gutterWidth
        NSColor.controlBackgroundColor.setFill()
        NSRect(x: 0, y: 0, width: gutter, height: bounds.height).fill()
        NSColor.separatorColor.setFill()
        NSRect(x: gutter - 1, y: 0, width: 1, height: bounds.height).fill()

        let numberAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: gutter, y: 0, width: textAreaWidth, height: bounds.height)).addClip()
        for (row, text) in attributedLines.enumerated() {
            text.draw(at: NSPoint(x: gutter + Self.gutterPadding - leftOffset, y: CGFloat(row) * rowHeight + Self.rowPadding / 2))
        }
        NSGraphicsContext.restoreGraphicsState()

        for (row, line) in lines.enumerated() {
            let number = NSAttributedString(string: String(line.number), attributes: numberAttributes)
            let x = gutter - Self.gutterPadding - number.size().width
            number.draw(at: NSPoint(x: x, y: CGFloat(row) * rowHeight + Self.rowPadding / 2))
        }
    }
}
