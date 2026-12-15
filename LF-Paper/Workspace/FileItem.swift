//
//  FileItem.swift
//  LF-Paper
//

import Foundation

/// The kinds of items the workspace shows. A file with no special support is plain `.text`.
nonisolated enum FileKind: Sendable, Equatable {
    case folder
    case markdown
    case json
    /// Shown and edited as plain text; converts to and from JSON.
    case yaml
    case csv
    /// Shown and edited as text with simple highlighting, such as a generated model.
    case swift
    /// Any other file: edited as plain text, with no highlighting or conversions.
    case text
    /// A file that can't be edited as text (an image, an archive); it is never read into the editor.
    case binary

    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let jsonExtensions: Set<String> = ["json"]
    private static let yamlExtensions: Set<String> = ["yaml", "yml"]
    private static let csvExtensions: Set<String> = ["csv"]
    private static let swiftExtensions: Set<String> = ["swift"]
    /// Extensions known to hold binary data. Content decides the rest when a file is opened.
    private static let binaryExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "tiff", "tif", "bmp", "ico", "webp", "icns", "psd",
        "pdf", "zip", "gz", "tgz", "bz2", "xz", "7z", "rar", "tar", "dmg", "pkg", "iso",
        "mp3", "m4a", "wav", "aac", "flac", "mp4", "mov", "m4v", "avi", "mkv", "webm",
        "ttf", "otf", "woff", "woff2", "sqlite", "sqlite3", "db",
        "o", "a", "dylib", "so", "exe", "dll", "bin", "class", "jar", "car", "nib"
    ]

    /// The kind for a file with this extension. Unknown extensions (and none at all) are `.text`.
    init(fileExtension: String) {
        let lowercased = fileExtension.lowercased()
        if Self.markdownExtensions.contains(lowercased) {
            self = .markdown
        } else if Self.jsonExtensions.contains(lowercased) {
            self = .json
        } else if Self.yamlExtensions.contains(lowercased) {
            self = .yaml
        } else if Self.csvExtensions.contains(lowercased) {
            self = .csv
        } else if Self.swiftExtensions.contains(lowercased) {
            self = .swift
        } else if Self.binaryExtensions.contains(lowercased) {
            self = .binary
        } else {
            self = .text
        }
    }

    /// Whether the workspace has special support for this kind (a highlighter, preview or
    /// conversion), as opposed to plain text, binary data or a folder.
    var isRecognized: Bool {
        switch self {
        case .markdown, .json, .yaml, .csv, .swift: true
        case .folder, .text, .binary: false
        }
    }

    /// What VoiceOver says after the name.
    var accessibilityName: String {
        switch self {
        case .folder: "folder"
        case .markdown: "Markdown file"
        case .json: "JSON file"
        case .yaml: "YAML file"
        case .csv: "CSV file"
        case .swift: "Swift file"
        case .text: "text file"
        case .binary: "binary file"
        }
    }

    var systemImage: String {
        switch self {
        case .folder: "folder"
        case .markdown: "doc.richtext"
        case .json: "curlybraces"
        case .yaml: "list.bullet.indent"
        case .csv: "tablecells"
        case .swift: "swift"
        case .text: "doc.text"
        case .binary: "doc"
        }
    }
}

/// One file or folder in the workspace tree.
nonisolated struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let kind: FileKind

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var isFolder: Bool { kind == .folder }
}
