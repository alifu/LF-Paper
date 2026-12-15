//
//  FileKindTests.swift
//  LF-PaperTests
//

import Testing
@testable import LF_Paper

struct FileKindTests {
    @Test(arguments: [("md", FileKind.markdown), ("MARKDOWN", .markdown), ("json", .json), ("swift", .swift)])
    func supportedExtensions(fileExtension: String, kind: FileKind) {
        #expect(FileKind(fileExtension: fileExtension) == kind)
    }

    @Test(arguments: ["txt", "log", "env", "toml", "", "unknownext"])
    func otherExtensionsAreEditedAsText(fileExtension: String) {
        #expect(FileKind(fileExtension: fileExtension) == .text)
    }

    @Test(arguments: ["png", "JPG", "pdf", "zip", "dmg", "mp4", "sqlite"])
    func knownBinaryExtensionsAreBinary(fileExtension: String) {
        #expect(FileKind(fileExtension: fileExtension) == .binary)
    }

    @Test func onlyTypesWithSpecialSupportAreRecognized() {
        #expect(FileKind.markdown.isRecognized)
        #expect(FileKind.json.isRecognized)
        #expect(FileKind.swift.isRecognized)
        #expect(!FileKind.text.isRecognized)
        #expect(!FileKind.binary.isRecognized)
        #expect(!FileKind.folder.isRecognized)
    }

    @Test @MainActor func plainTextAndBinaryHaveNoHighlighter() {
        #expect(SyntaxHighlighters.highlighter(for: .text) == nil)
        #expect(SyntaxHighlighters.highlighter(for: .binary) == nil)
    }

    @Test func plainTextAndBinaryHaveIcons() {
        #expect(FileKind.text.systemImage == "doc.text")
        #expect(FileKind.binary.systemImage == "doc")
    }

    @Test func eachKindHasASpokenName() {
        #expect(FileKind.folder.accessibilityName == "folder")
        #expect(FileKind.markdown.accessibilityName == "Markdown file")
        #expect(FileKind.json.accessibilityName == "JSON file")
        #expect(FileKind.swift.accessibilityName == "Swift file")
        #expect(FileKind.text.accessibilityName == "text file")
        #expect(FileKind.binary.accessibilityName == "binary file")
    }
}
