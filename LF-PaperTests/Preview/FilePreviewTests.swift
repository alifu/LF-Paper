//
//  FilePreviewTests.swift
//  LF-PaperTests
//

import AppKit
import PDFKit
import Testing
@testable import LF_Paper

/// YAML as a tree, and images and PDFs read safely from disk.
@MainActor
struct FilePreviewTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
    }

    // MARK: YAML

    @Test func yamlBecomesATreeInTheFilesOwnOrder() throws {
        let root = try YAMLPreview.tree(from: "name: app\nitems:\n  - 1\n  - 2\n")

        #expect(root.title == "root")
        #expect(root.children?.map(\.title) == ["name", "items"])
        #expect(root.children?.last?.children?.map(\.title) == ["[0]", "[1]"])
    }

    @Test func emptyYamlIsNull() throws {
        #expect(try YAMLPreview.tree(from: "").kind == .null)
    }

    @Test func invalidYamlSaysSo() {
        #expect(throws: ConversionError.self) { try YAMLPreview.tree(from: "a: [1, 2\nb: }") }
    }

    // MARK: Images

    private func pngData(width: Int, height: Int) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test func aSmallImageIsShownAtItsOwnSize() throws {
        try folder.makeFile("small.png", data: try pngData(width: 40, height: 20))

        let image = try #require(ImagePreview.load(folder.url.appending(path: "small.png")))

        #expect(image.cgImage.width == 40)
        #expect(image.cgImage.height == 20)
        #expect(image.pixelSize == CGSize(width: 40, height: 20))
    }

    @Test func aHugeImageIsShrunkToTheLimitButReportsItsRealSize() throws {
        try folder.makeFile("big.png", data: try pngData(width: 3_000, height: 1_000))

        let image = try #require(ImagePreview.load(folder.url.appending(path: "big.png"), maximumPixelSize: 500))

        #expect(max(image.cgImage.width, image.cgImage.height) == 500)
        #expect(image.pixelSize == CGSize(width: 3_000, height: 1_000))
    }

    @Test func somethingThatIsNotAnImageIsNil() throws {
        try folder.makeFile("fake.png", data: Data("not an image".utf8))

        #expect(ImagePreview.load(folder.url.appending(path: "fake.png")) == nil)
        #expect(ImagePreview.load(folder.url.appending(path: "missing.png")) == nil)
    }

    // MARK: PDF

    @Test func aPDFOpensWithItsPages() throws {
        let document = PDFDocument()
        let page = try #require(PDFPage(image: NSImage(size: NSSize(width: 50, height: 50), flipped: false) { _ in true }))
        document.insert(page, at: 0)
        document.insert(try #require(PDFPage(image: NSImage(size: NSSize(width: 50, height: 50), flipped: false) { _ in true })), at: 1)
        try folder.makeFile("two.pdf", data: try #require(document.dataRepresentation()))

        #expect(PDFPreview.load(folder.url.appending(path: "two.pdf"))?.pageCount == 2)
    }

    @Test func somethingThatIsNotAPDFIsNil() throws {
        try folder.makeFile("fake.pdf", data: Data("nope".utf8))

        #expect(PDFPreview.load(folder.url.appending(path: "fake.pdf")) == nil)
    }
}
