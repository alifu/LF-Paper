//
//  MarkdownRowTintTests.swift
//  LF-PaperTests
//

import AppKit
import SwiftUI
import Testing
@testable import LF_Paper

/// Markdown files stand out in the project pane with a green background: dark green in dark mode,
/// light green in light mode, readable in both.
@MainActor
struct MarkdownRowTintTests {
    private nonisolated static let appearances: [NSAppearance.Name] = [.darkAqua, .aqua]

    // MARK: Which rows

    @Test func onlyUnselectedMarkdownRowsAreTinted() {
        #expect(MarkdownRowTint.color(for: .markdown, isSelected: false) != nil)
        #expect(MarkdownRowTint.color(for: .markdown, isSelected: true) == nil) // the selection highlight wins
        for kind in [FileKind.json, .yaml, .csv, .swift, .text, .binary, .folder] {
            #expect(MarkdownRowTint.color(for: kind, isSelected: false) == nil)
        }
    }

    // MARK: Color

    @Test func darkModeIsDarkGreenAndLightModeIsLightGreen() throws {
        let dark = try Self.resolved(MarkdownRowTint.nsColor, in: .darkAqua)
        let light = try Self.resolved(MarkdownRowTint.nsColor, in: .aqua)

        #expect(Self.luminance(dark) < 0.1)
        #expect(Self.luminance(light) > 0.7)
        for green in [dark, light] {
            #expect(green.greenComponent > green.redComponent)
            #expect(green.greenComponent > green.blueComponent)
        }
    }

    @Test(arguments: appearances)
    func fileNamesAreReadableOnTheTint(appearance: NSAppearance.Name) throws {
        let background = try Self.resolved(MarkdownRowTint.nsColor, in: appearance)
        let text = try Self.resolved(.labelColor, in: appearance, over: background)

        #expect(Self.contrast(text, background) >= 4.5)
    }

    @Test(arguments: appearances)
    func iconsAreVisibleOnTheTint(appearance: NSAppearance.Name) throws {
        let background = try Self.resolved(MarkdownRowTint.nsColor, in: appearance)
        let icon = try Self.resolved(.secondaryLabelColor, in: appearance, over: background)

        #expect(Self.contrast(icon, background) >= 3)
    }

    // MARK: Drawing

    @Test(arguments: appearances)
    func aMarkdownRowIsDrawnOnTheTint(appearance: NSAppearance.Name) throws {
        let tint = try Self.resolved(MarkdownRowTint.nsColor, in: appearance)
        let markdown = try Self.render(FileItem(url: URL(filePath: "/tmp/README.md"), kind: .markdown), appearance: appearance)
        let json = try Self.render(FileItem(url: URL(filePath: "/tmp/data.json"), kind: .json), appearance: appearance)
        try OffscreenRenderer.attach(markdown, named: "markdown-row-\(appearance.rawValue)")

        #expect(Self.pixels(in: markdown, near: tint) > 200)
        #expect(Self.pixels(in: json, near: tint) == 0)
    }

    @Test(arguments: appearances)
    func aSelectedMarkdownRowKeepsTheSelectionLook(appearance: NSAppearance.Name) throws {
        let tint = try Self.resolved(MarkdownRowTint.nsColor, in: appearance)
        let item = FileItem(url: URL(filePath: "/tmp/README.md"), kind: .markdown)

        let selected = try Self.render(item, isSelected: true, appearance: appearance)

        #expect(Self.pixels(in: selected, near: tint) == 0)
    }

    // MARK: Helpers

    private static func render(_ item: FileItem, isSelected: Bool = false, appearance: NSAppearance.Name) throws -> NSBitmapImageRep {
        try OffscreenRenderer.render(
            FileLabel(item: item, isSelected: isSelected).padding(8),
            size: NSSize(width: 220, height: 32),
            appearance: appearance
        )
    }

    /// `color` as it looks in `appearance`, composited over `background` when it is translucent.
    private static func resolved(_ color: NSColor, in appearance: NSAppearance.Name, over background: NSColor? = nil) throws -> NSColor {
        var rgb: NSColor?
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            rgb = color.usingColorSpace(.sRGB)
        }
        let foreground = try #require(rgb)
        guard let background else { return foreground }
        let alpha = foreground.alphaComponent
        return NSColor(
            srgbRed: foreground.redComponent * alpha + background.redComponent * (1 - alpha),
            green: foreground.greenComponent * alpha + background.greenComponent * (1 - alpha),
            blue: foreground.blueComponent * alpha + background.blueComponent * (1 - alpha),
            alpha: 1
        )
    }

    /// WCAG relative luminance.
    private static func luminance(_ color: NSColor) -> CGFloat {
        func channel(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
    }

    private static func contrast(_ first: NSColor, _ second: NSColor) -> CGFloat {
        let (lighter, darker) = (max(luminance(first), luminance(second)), min(luminance(first), luminance(second)))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Pixels within a small distance of `color` (summed over the channels; drawing is colour-managed, so not exact).
    private static func pixels(in bitmap: NSBitmapImageRep, near color: NSColor, tolerance: CGFloat = 0.12) -> Int {
        var count = 0
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let distance = abs(pixel.redComponent - color.redComponent)
                    + abs(pixel.greenComponent - color.greenComponent)
                    + abs(pixel.blueComponent - color.blueComponent)
                if distance < tolerance { count += 1 }
            }
        }
        return count
    }
}
