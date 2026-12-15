//
//  CodeTextView.swift
//  LF-Paper
//

import AppKit
import SwiftUI

/// Plain-text code editor on a TextKit 1 `NSTextView`: monospaced, line numbers, find bar,
/// a separate undo history (and selection) per open document, and syntax highlighting of the lines being edited.
struct CodeTextView: NSViewRepresentable {
    let text: String
    /// Changing this loads `text` as another document, with that document's own undo history.
    let documentID: UUID
    let fileKind: FileKind?
    var fontSize: CGFloat = EditorTheme.defaultFontSize
    /// The colours; the caller picks the variant for the current appearance.
    var palette: EditorPalette = .system
    /// Documents still open in tabs; the undo histories of all others are dropped.
    var openDocumentIDs: Set<UUID>? = nil
    /// Wrap long lines at the editor's width, or let them run on and scroll sideways.
    var wrapsLines = true
    /// Selects and scrolls to a range once per request (e.g. a JSON error or a tree value).
    var revealRequest: RevealRequest?
    let onTextChange: @MainActor (String) -> Void
    /// The selection of the showing document, as it changes (for restoring tabs later).
    var onSelectionChange: @MainActor (UUID, NSRange) -> Void = { _, _ in }
    /// Scrolls a line to the top once per request (the preview scrolled, or a heading was chosen).
    var scrollRequest: EditorScrollRequest?
    /// The top visible line as the user scrolls, for the preview to follow.
    var onScrollLine: @MainActor (UUID, Double) -> Void = { _, _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(onTextChange: onTextChange)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let views = Self.makeEditorViews()
        context.coordinator.attach(textView: views.textView, ruler: views.ruler)
        updateCoordinator(context.coordinator)
        return views.scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.onTextChange = onTextChange
        context.coordinator.onSelectionChange = onSelectionChange
        context.coordinator.onScrollLine = onScrollLine
        updateCoordinator(context.coordinator)
    }

    private func updateCoordinator(_ coordinator: Coordinator) {
        coordinator.update(
            text: text,
            documentID: documentID,
            fileKind: fileKind,
            revealRequest: revealRequest,
            fontSize: fontSize,
            palette: palette,
            openDocumentIDs: openDocumentIDs,
            wrapsLines: wrapsLines,
            scrollRequest: scrollRequest
        )
    }

    /// The scroll view, text view and line-number ruler, configured and connected.
    /// Internal (not private) so tests exercise exactly what the app shows.
    static func makeEditorViews() -> (scrollView: NSScrollView, textView: NSTextView, ruler: LineNumberRulerView) {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        let textView = makeTextView()
        scrollView.documentView = textView

        let ruler = LineNumberRulerView(textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        return (scrollView, textView, ruler)
    }

    private static func makeTextView() -> NSTextView {
        let textView = CodeEditorTextView(usingTextLayoutManager: false)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 4, height: 8)

        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.setAccessibilityIdentifier("editor")

        let theme = EditorTheme.standard
        textView.font = theme.font
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.typingAttributes = theme.baseAttributes
        return textView
    }
}

extension CodeTextView {
    final class Coordinator: NSObject, NSTextViewDelegate {
        /// Bigger documents are shown as plain text so typing stays responsive.
        private static let highlightingLimit = 2_000_000

        /// What's kept for a document while another tab is showing.
        private struct DocumentState {
            let undoManager: UndoManager
            let selectedRange: NSRange
            /// The text when the document was hidden; its undo history ends there.
            let text: String
        }

        var onTextChange: @MainActor (String) -> Void
        var onSelectionChange: @MainActor (UUID, NSRange) -> Void = { _, _ in }
        var onScrollLine: @MainActor (UUID, Double) -> Void = { _, _ in }
        private weak var textView: NSTextView?
        private weak var ruler: LineNumberRulerView?
        private var documentID: UUID?
        private var fileKind: FileKind?
        private var highlighter: (any SyntaxHighlighter)?
        private var undoManager = UndoManager()
        private var savedStates: [UUID: DocumentState] = [:]
        private var isReplacingText = false
        private var lastRevealID: UUID?
        private var theme = EditorTheme.standard
        /// The first update applies the palette's colours even when it's the default one.
        private var hasAppliedPalette = false
        /// `nil` until the first update, so the first one always applies the setting.
        private var wrapsLines: Bool?
        private var lastScrollRequestID: UUID?
        /// Set while scrolling on request, so that scroll isn't reported back as the user's.
        private var isScrollingOnRequest = false
        /// Line starts of the current text; rebuilt after edits.
        private var cachedLineIndex: LineIndex?

        init(onTextChange: @escaping @MainActor (String) -> Void) {
            self.onTextChange = onTextChange
        }

        func attach(textView: NSTextView, ruler: LineNumberRulerView) {
            self.textView = textView
            self.ruler = ruler
            textView.delegate = self
            textView.textStorage?.delegate = self
            if let clipView = textView.enclosingScrollView?.contentView {
                clipView.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self,
                    selector: #selector(clipViewDidScroll),
                    name: NSView.boundsDidChangeNotification,
                    object: clipView
                )
            }
        }

        var currentDocumentID: UUID? { documentID }

        /// Loads text for another document (restoring its undo history and selection if it was shown
        /// before). For the same document, text changed outside the editor (Format, Minify, revert)
        /// is applied as an undoable edit. Typing reaches the model through `textDidChange` instead.
        func update(
            text: String,
            documentID: UUID,
            fileKind: FileKind?,
            revealRequest: RevealRequest? = nil,
            fontSize: CGFloat = EditorTheme.defaultFontSize,
            palette: EditorPalette = .system,
            openDocumentIDs: Set<UUID>? = nil,
            wrapsLines: Bool = true,
            scrollRequest: EditorScrollRequest? = nil
        ) {
            guard let textView else { return }
            let isNewDocument = documentID != self.documentID
            let isNewKind = fileKind != self.fileKind
            let isNewFontSize = fontSize != theme.font.pointSize
            let isNewPalette = palette != theme.palette || !hasAppliedPalette
            if isNewDocument, let previousID = self.documentID {
                savedStates[previousID] = DocumentState(undoManager: undoManager, selectedRange: textView.selectedRange(), text: textView.string)
            }
            if let openDocumentIDs {
                savedStates = savedStates.filter { openDocumentIDs.contains($0.key) }
            }
            self.documentID = documentID
            self.fileKind = fileKind
            if isNewKind {
                highlighter = SyntaxHighlighters.highlighter(for: fileKind)
            }
            if isNewFontSize || isNewPalette {
                theme = EditorTheme(fontSize: fontSize, palette: palette)
                textView.font = theme.font
                textView.typingAttributes = theme.baseAttributes
            }
            if isNewFontSize {
                ruler?.matchEditorFontSize(fontSize)
            }
            if isNewPalette {
                applyColors(of: palette, to: textView)
            }
            if wrapsLines != self.wrapsLines {
                self.wrapsLines = wrapsLines
                applyLineWrapping(wrapsLines, to: textView)
            }

            if isNewDocument {
                show(text, restoring: savedStates.removeValue(forKey: documentID), in: textView)
            } else if textView.string != text {
                applyUndoableEdit(in: textView, replacingAllWith: text)
            } else if isNewKind || isNewFontSize || isNewPalette, let storage = textView.textStorage {
                // Renamed to another file type, a new font size or theme: same text, restyled.
                applyStyle(to: NSRange(location: 0, length: storage.length), in: storage)
            }
            reveal(revealRequest, in: textView)
            if let scrollRequest, scrollRequest.id != lastScrollRequestID {
                lastScrollRequestID = scrollRequest.id
                scroll(toLine: scrollRequest.line, in: textView)
            }
        }

        // MARK: Scroll sync

        /// The (fractional, 1-based) line at the top of the editor: 12.4 is 40% into line 12,
        /// measured through its wrapped height.
        func topVisibleLine() -> Double? {
            guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer else { return nil }
            let string = textView.string as NSString
            guard string.length > 0 else { return 1 }
            let top = max(textView.visibleRect.minY - textView.textContainerOrigin.y, 0)
            let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: top), in: container)
            let character = min(layoutManager.characterIndexForGlyph(at: glyph), string.length - 1)
            let paragraph = string.paragraphRange(for: NSRange(location: character, length: 0))
            let rect = layoutManager.boundingRect(
                forGlyphRange: layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil),
                in: container
            )
            let fraction = rect.height > 0 ? min(max((top - rect.minY) / rect.height, 0), 0.999) : 0
            return Double(lineIndex(of: string).lineNumber(at: paragraph.location)) + fraction
        }

        private func scroll(toLine line: Double, in textView: NSTextView) {
            guard let layoutManager = textView.layoutManager, let container = textView.textContainer else { return }
            let string = textView.string as NSString
            let lines = lineIndex(of: string)
            let clamped = min(max(line, 1), Double(lines.lineCount))
            let start = lines.start(ofLine: Int(clamped) - 1)
            let paragraph = string.paragraphRange(for: NSRange(location: min(start, string.length), length: 0))
            let rect = layoutManager.boundingRect(
                forGlyphRange: layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil),
                in: container
            )
            let y = rect.minY + (clamped - clamped.rounded(.down)) * rect.height + textView.textContainerOrigin.y
            // Layout is lazy: lay out one screen past the target and grow the view to it, or the
            // scroll is clamped short of the line. Cheaper than laying out a whole large document.
            // Resizing moves the clip view too, so nothing here is reported as the user's scrolling.
            isScrollingOnRequest = true
            defer { isScrollingOnRequest = false }
            let visibleHeight = textView.visibleRect.height
            layoutManager.ensureLayout(forBoundingRect: NSRect(x: 0, y: rect.minY, width: container.size.width, height: visibleHeight * 2), in: container)
            textView.sizeToFit()
            textView.scroll(NSPoint(x: textView.visibleRect.minX, y: y))
        }

        @objc private func clipViewDidScroll() {
            guard !isScrollingOnRequest, let documentID, let line = topVisibleLine() else { return }
            onScrollLine(documentID, line)
        }

        /// Keeps the cached line index current after an edit instead of throwing it away, so scrolling
        /// right after typing doesn't search the whole text again.
        fileprivate func patchCachedLineIndex(oldLength: Int, newRange: NSRange, in text: NSString) {
            guard var cached = cachedLineIndex else { return }
            cachedLineIndex = nil // so the patch below is the only reference and nothing is copied
            guard cached.length - oldLength + newRange.length == text.length else { return }
            cached.apply(oldLength: oldLength, newRange: newRange, in: text)
            cachedLineIndex = cached
        }

        private func lineIndex(of string: NSString) -> LineIndex {
            if let cachedLineIndex, cachedLineIndex.length == string.length { return cachedLineIndex }
            let index = LineIndex(text: string)
            cachedLineIndex = index
            return index
        }

        /// Wrapping: the text container follows the view's width. Not wrapping: the container is
        /// unlimited, the view grows with the longest line and the scroll view scrolls sideways.
        private func applyLineWrapping(_ wraps: Bool, to textView: NSTextView) {
            guard let container = textView.textContainer else { return }
            let scrollView = textView.enclosingScrollView
            let visibleWidth = scrollView?.contentSize.width ?? textView.frame.width
            scrollView?.hasHorizontalScroller = !wraps
            textView.isHorizontallyResizable = !wraps
            textView.autoresizingMask = wraps ? [.width] : [.width, .height]
            container.widthTracksTextView = wraps
            if wraps {
                // Back to the visible width; the container then follows the view again.
                textView.setFrameSize(NSSize(width: visibleWidth, height: textView.frame.height))
                container.containerSize = NSSize(width: visibleWidth, height: .greatestFiniteMagnitude)
            } else {
                container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            }
            textView.sizeToFit()
        }

        /// Shows a document. If its text changed while it was hidden (Replace All), the change is
        /// applied on top of its restored history, so Undo still works in that tab.
        private func show(_ text: String, restoring state: DocumentState?, in textView: NSTextView) {
            let restoredText = state?.text ?? text
            replaceText(in: textView, with: restoredText)
            undoManager = state?.undoManager ?? UndoManager()
            let selection = Self.clamped(state?.selectedRange ?? NSRange(location: 0, length: 0), toLength: (restoredText as NSString).length)
            textView.setSelectedRange(selection)
            if restoredText != text {
                textView.breakUndoCoalescing() // its own undo step, not merged with the last typing
                applyUndoableEdit(in: textView, replacingAllWith: text)
                textView.setSelectedRange(Self.clamped(selection, toLength: (text as NSString).length))
            }
            textView.scrollRangeToVisible(textView.selectedRange())
        }

        /// Background, cursor, selection, current line and gutter; the text is restyled separately.
        private func applyColors(of palette: EditorPalette, to textView: NSTextView) {
            hasAppliedPalette = true
            textView.backgroundColor = palette.background
            textView.insertionPointColor = palette.cursor
            var selection: [NSAttributedString.Key: Any] = [.backgroundColor: palette.selection]
            selection[.foregroundColor] = palette.selectedText
            textView.selectedTextAttributes = selection
            (textView as? CodeEditorTextView)?.currentLineColor = palette.currentLine
            textView.enclosingScrollView?.backgroundColor = palette.background
            ruler?.apply(palette)
        }

        private func applyUndoableEdit(in textView: NSTextView, replacingAllWith text: String) {
            let everything = NSRange(location: 0, length: (textView.string as NSString).length)
            isReplacingText = true
            defer { isReplacingText = false }
            guard textView.shouldChangeText(in: everything, replacementString: text) else { return }
            textView.textStorage?.replaceCharacters(in: everything, with: text)
            textView.didChangeText()
            textView.typingAttributes = theme.baseAttributes
        }

        private func reveal(_ request: RevealRequest?, in textView: NSTextView) {
            guard let request, request.id != lastRevealID else { return }
            lastRevealID = request.id
            let range = Self.clamped(request.range, toLength: (textView.string as NSString).length)
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            if request.focusesEditor {
                textView.window?.makeFirstResponder(textView)
            }
            if request.highlights, range.length > 0 {
                textView.showFindIndicator(for: range)
            }
        }

        private static func clamped(_ range: NSRange, toLength length: Int) -> NSRange {
            let location = min(max(range.location, 0), length)
            return NSRange(location: location, length: min(max(range.length, 0), length - location))
        }

        private func replaceText(in textView: NSTextView, with text: String) {
            cachedLineIndex = nil
            isReplacingText = true
            textView.string = text
            isReplacingText = false
            // Typing takes its style from the text at the cursor; start from the theme, not stale styles.
            textView.typingAttributes = theme.baseAttributes
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView, let documentID else { return }
            onSelectionChange(documentID, textView.selectedRange())
        }

        func textDidChange(_ notification: Notification) {
            guard !isReplacingText, let textView else { return }
            onTextChange(textView.string)
        }

        /// Resets the edited lines to the theme's font and appearance-adaptive color, then
        /// highlights them. Text inserted programmatically arrives with no attributes at all,
        /// which would draw as black 12 pt Helvetica — unreadable in dark mode.
        fileprivate func applyStyle(to editedRange: NSRange, in storage: NSTextStorage) {
            let text = storage.mutableString
            let shouldHighlight = highlighter != nil && storage.length <= Self.highlightingLimit
            // Without highlighting nothing depends on the surrounding text, so only the edit is restyled
            // (restyling the whole line made typing in a 1 MB line slow).
            let range = shouldHighlight
                ? highlighter?.invalidationRange(for: editedRange, in: text) ?? editedRange
                : TextRanges.clamped(editedRange, in: text)
            storage.setAttributes(theme.baseAttributes, range: range)

            guard shouldHighlight, let highlighter else { return }
            for token in highlighter.tokens(in: text, range: range) {
                storage.addAttributes(theme.attributes(for: token.kind), range: token.range)
            }
        }
    }
}

extension CodeTextView.Coordinator: @preconcurrency NSTextStorageDelegate {
    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        ruler?.textDidChange(editedRange: editedRange, changeInLength: delta)
        patchCachedLineIndex(oldLength: editedRange.length - delta, newRange: editedRange, in: textStorage.mutableString)
        applyStyle(to: editedRange, in: textStorage)
    }
}
