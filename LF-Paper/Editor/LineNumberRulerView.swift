//
//  LineNumberRulerView.swift
//  LF-Paper
//

import AppKit

/// Line numbers in the gutter of a TextKit 1 `NSTextView`. Numbers count "\n" lines,
/// so a long wrapped line gets one number.
final class LineNumberRulerView: NSRulerView {
    private static let horizontalPadding: CGFloat = 8
    private static let minimumDigits = 3

    private var labelFontSize: CGFloat = 11
    /// The numbers' colour; the editor sets it from its palette.
    private(set) var labelColor: NSColor = EditorPalette.system.gutterText
    /// Matches the editor's background.
    private(set) var gutterBackground: NSColor = EditorPalette.system.background
    private var labelAttributes = LineNumberRulerView.labelAttributes(fontSize: 11, color: EditorPalette.system.gutterText)
    private weak var textView: NSTextView?
    private(set) var lineIndex = LineIndex(text: "")

    /// Call after the text view is the scroll view's document view.
    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        // Since macOS 14 views don't clip drawing to their bounds by default; without this
        // the ruler's background paints over the text next to it and the editor looks empty.
        clipsToBounds = true
        clientView = textView
        updateThickness()
        observeLayoutChanges(of: textView)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    /// Line numbers are drawn a little smaller than the editor text.
    func matchEditorFontSize(_ editorFontSize: CGFloat) {
        labelFontSize = max(editorFontSize - 2, 9)
        labelAttributes = Self.labelAttributes(fontSize: labelFontSize, color: labelColor)
        updateThickness()
        needsDisplay = true
    }

    /// The gutter takes the editor's background and the palette's number colour.
    func apply(_ palette: EditorPalette) {
        labelColor = palette.gutterText
        gutterBackground = palette.background
        labelAttributes = Self.labelAttributes(fontSize: labelFontSize, color: labelColor)
        needsDisplay = true
    }

    private static func labelAttributes(fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: color,
        ]
    }

    /// Re-counts lines. The editor calls this whenever the characters change, with the edit's range in the
    /// new text and how much longer the text got. Only the edit is searched for line breaks, so typing in
    /// a file of many megabytes stays quick; the whole text is searched only if the count was missed.
    func textDidChange(editedRange: NSRange, changeInLength delta: Int) {
        guard let text = textView?.textStorage?.mutableString else { return }
        if lineIndex.length + delta == text.length {
            lineIndex.apply(oldLength: editedRange.length - delta, newRange: editedRange, in: text)
        } else {
            lineIndex = LineIndex(text: text)
        }
        updateThickness()
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer
        else { return }

        gutterBackground.setFill()
        bounds.intersection(rect).fill()

        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: textContainer)
        let visibleCharacters = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        let textLength = textView.textStorage?.length ?? 0

        var line = lineIndex.lineNumber(at: visibleCharacters.location)
        while line <= lineIndex.lineCount {
            let lineStart = lineIndex.start(ofLine: line - 1)
            guard lineStart <= NSMaxRange(visibleCharacters) else { break }
            let fragment = lineStart < textLength
                ? layoutManager.lineFragmentRect(
                    forGlyphAt: layoutManager.glyphIndexForCharacter(at: lineStart),
                    effectiveRange: nil
                )
                : layoutManager.extraLineFragmentRect // the empty line after a trailing newline
            drawLabel(for: line, alignedWith: fragment, in: textView)
            line += 1
        }
    }

    private func drawLabel(for line: Int, alignedWith fragment: NSRect, in textView: NSTextView) {
        let label = String(line) as NSString
        let size = label.size(withAttributes: labelAttributes)
        let fragmentTop = convert(NSPoint(x: 0, y: fragment.minY + textView.textContainerOrigin.y), from: textView).y
        let origin = NSPoint(
            x: ruleThickness - Self.horizontalPadding - size.width,
            y: fragmentTop + (fragment.height - size.height) / 2
        )
        label.draw(at: origin, withAttributes: labelAttributes)
    }

    /// Crossing a digit width (999 → 1000 lines, or back) changes how wide the gutter needs to be.
    private func updateThickness() {
        let digits = max(Self.minimumDigits, String(lineIndex.lineCount).count)
        let digitWidth = ("8" as NSString).size(withAttributes: labelAttributes).width
        let thickness = ceil(CGFloat(digits) * digitWidth + 2 * Self.horizontalPadding)
        guard ruleThickness != thickness else { return }
        // Setting ruleThickness re-tiles the whole scroll view synchronously, which can ask the
        // text view to size itself, reaching into the layout manager. `textDidChange()` (this
        // method's usual caller) runs from inside NSTextStorage's own edit notification, while a
        // text replacement is still in progress; reentering layout then found the layout manager
        // still holding stale state for the text's old (often much longer) length and crashed
        // with an out-of-bounds range. One run-loop turn later, the edit has settled.
        DispatchQueue.main.async { [weak self] in
            self?.ruleThickness = thickness
        }
    }

    /// Redraw when scrolling or when resizing re-wraps lines.
    private func observeLayoutChanges(of textView: NSTextView) {
        let center = NotificationCenter.default
        if let clipView = textView.enclosingScrollView?.contentView {
            clipView.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(layoutDidChange), name: NSView.boundsDidChangeNotification, object: clipView)
        }
        textView.postsFrameChangedNotifications = true
        center.addObserver(self, selector: #selector(layoutDidChange), name: NSView.frameDidChangeNotification, object: textView)
    }

    @objc private func layoutDidChange(_ notification: Notification) {
        needsDisplay = true
    }
}
