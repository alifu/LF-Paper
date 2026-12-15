//
//  PreviewKind.swift
//  LF-Paper
//

import Foundation

/// The files the preview column can show, decided by extension.
nonisolated enum PreviewKind: Equatable, Sendable {
    case markdown
    case json
    case yaml
    case csv
    case image
    case pdf
    case html

    private static let htmlExtensions: Set<String> = ["html", "htm", "xhtml"]
    /// What ImageIO reads. SVG is left out: it is text, so it opens in the editor.
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "tiff", "tif", "bmp", "ico", "icns", "webp"]

    /// `nil` when there is nothing to preview for this file.
    init?(url: URL) {
        let fileExtension = url.pathExtension.lowercased()
        if Self.imageExtensions.contains(fileExtension) {
            self = .image
        } else if fileExtension == "pdf" {
            self = .pdf
        } else if Self.htmlExtensions.contains(fileExtension) {
            self = .html
        } else {
            switch FileKind(fileExtension: fileExtension) {
            case .markdown: self = .markdown
            case .json: self = .json
            case .yaml: self = .yaml
            case .csv: self = .csv
            case .swift, .text, .binary, .folder: return nil
            }
        }
    }
}
