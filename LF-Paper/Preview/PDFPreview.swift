//
//  PDFPreview.swift
//  LF-Paper
//

import Foundation
import PDFKit

/// Opens a PDF for the preview. PDFKit reads pages as they are shown, so a long document opens at once.
enum PDFPreview {
    /// `nil` when the file isn't a PDF, can't be read, or has no pages.
    static func load(_ url: URL) -> PDFDocument? {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
        return document
    }
}
