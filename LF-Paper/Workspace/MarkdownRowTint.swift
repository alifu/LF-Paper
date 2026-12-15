//
//  MarkdownRowTint.swift
//  LF-Paper
//

import AppKit
import SwiftUI

/// The green background behind Markdown files in the project pane: dark green in dark mode, light
/// green in light mode. Both keep the file name above 4.5:1 contrast (checked in the tests).
enum MarkdownRowTint {
    private static let darkGreen = NSColor(srgbRed: 0.122, green: 0.239, blue: 0.169, alpha: 1) // #1F3D2B
    private static let lightGreen = NSColor(srgbRed: 0.875, green: 0.949, blue: 0.890, alpha: 1) // #DFF2E3

    /// Follows the appearance of whatever draws it, so a window can switch between light and dark.
    static let nsColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkGreen : lightGreen
    }

    /// The tint for a row, or `nil` for rows that have none. A selected row keeps the system
    /// selection highlight, which would otherwise be hidden under the green.
    static func color(for kind: FileKind, isSelected: Bool) -> Color? {
        kind == .markdown && !isSelected ? Color(nsColor: nsColor) : nil
    }
}
