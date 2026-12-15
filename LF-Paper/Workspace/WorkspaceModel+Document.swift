//
//  WorkspaceModel+Document.swift
//  LF-Paper
//

import Foundation

/// How the active document is edited: its kind, very long lines and line wrapping.
extension WorkspaceModel {
    var isJSONDocument: Bool {
        document.map { FileKind(fileExtension: $0.url.pathExtension) == .json } ?? false
    }

    /// How far a heavy file's length must move before it is searched for long lines again.
    static let longLineRecheckDistance = 50_000

    /// The active file has a line so long (usually minified JSON) that it's edited without highlighting.
    var editsAsPlainText: Bool {
        guard let document else { return false }
        let length = document.text.utf16.count
        if let check = longLineChecks[document.id] {
            if check.length == length { return check.hasLongLine }
            // Searching a heavy file for long lines takes O(N), and typing changes its length every time.
            // A small change can't create or remove a long line by itself in any way that matters for
            // speed, so the earlier answer stands until the length has moved a long way.
            if isHeavyDocument, abs(check.length - length) < Self.longLineRecheckDistance { return check.hasLongLine }
        }
        longLineScanCount += 1
        let hasLongLine = LongLines.containsLongLine(document.text)
        longLineChecks[document.id] = (length, hasLongLine)
        return hasLongLine
    }

    /// The active file is over the size where highlighting makes typing slow (about 2 MB, counted in
    /// UTF-16 units). `utf16.count` is cheap for the text the editor hands back (bridged from an
    /// `NSString`) as well as for native strings; `utf8.count` would scan the whole text for the former.
    var isHeavyDocument: Bool {
        (document?.text.utf16.count ?? 0) > FileProbe.heavyThreshold
    }

    /// The editor shows the active file as plain text: it is heavy, or has a very long line.
    var showsWithoutHighlighting: Bool {
        isHeavyDocument || editsAsPlainText
    }

    /// Offer to format a JSON file with a very long line, unless that was turned down.
    var offersFormatting: Bool {
        guard let document, isJSONDocument, !declinedFormatOffers.contains(document.id) else { return false }
        return editsAsPlainText
    }

    /// Whether the editor wraps lines, given the View › Wrap Lines setting. The scratchpad (prose)
    /// always wraps, and so do files with a very long line: laying out a megabyte-long line on every
    /// keystroke makes typing slow (about 0.3 s instead of 16 ms).
    func wrapsLines(preference: Bool) -> Bool {
        isScratchpadActive || editsAsPlainText || preference
    }

    func declineFormatting() {
        guard let document else { return }
        declinedFormatOffers.insert(document.id)
    }
}
