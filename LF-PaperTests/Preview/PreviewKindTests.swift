//
//  PreviewKindTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// Which files the preview column can show.
struct PreviewKindTests {
    @Test(arguments: [
        ("notes.md", PreviewKind.markdown), ("README.MARKDOWN", .markdown),
        ("data.json", .json),
        ("config.yaml", .yaml), ("ci.YML", .yaml),
        ("table.csv", .csv),
        ("logo.png", .image), ("photo.JPG", .image), ("photo.jpeg", .image), ("anim.gif", .image),
        ("shot.heic", .image), ("scan.tiff", .image), ("icon.icns", .image), ("pic.webp", .image),
        ("paper.pdf", .pdf),
    ])
    func previewsTheFilesItCanRender(name: String, kind: PreviewKind) {
        #expect(PreviewKind(url: URL(filePath: "/folder/\(name)")) == kind)
    }

    @Test(arguments: ["main.swift", "notes.txt", "Makefile", "archive.zip", "song.mp3", "app.exe", "page.html", ".gitignore"])
    func hasNoPreviewForTheRest(name: String) {
        #expect(PreviewKind(url: URL(filePath: "/folder/\(name)")) == nil)
    }
}
