//
//  FileIndexerTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// The list of every file that could be text under a folder, for Quick Open and search.
struct FileIndexerTests {
    private let folder: TemporaryDirectory

    init() throws {
        folder = try TemporaryDirectory()
        try folder.makeFile("README.md")
        try folder.makeFile("data.json")
        try folder.makeFile("image.png")
        try folder.makeFile("notes.txt")
        try folder.makeFile("Makefile")
        try folder.makeFile("src/main.rs")
        try folder.makeFile("archive.zip")
        try folder.makeFile(".DS_Store")
        try folder.makeFile("docs/guide/intro.markdown")
        try folder.makeFile(".hidden/secret.md")
        try folder.makeFile(".notes.md")
        try folder.makeFile("node_modules/pkg/package.json")
        try folder.makeFolder("App.app/Contents")
        try folder.makeFile("App.app/Contents/inside.json")
    }

    @Test func findsEveryFileThatCouldBeTextInEveryFolderSortedByPath() {
        let files = FileIndexer.index(root: folder.url, includeHidden: false)

        #expect(files.map(\.relativePath) == ["data.json", "docs/guide/intro.markdown", "Makefile", "notes.txt", "README.md", "src/main.rs"])
        #expect(files.map(\.kind) == [.json, .markdown, .text, .text, .markdown, .text])
    }

    @Test func skipsKnownBinaryFilesAndFinderLeftovers() {
        let paths = FileIndexer.index(root: folder.url, includeHidden: true).map(\.relativePath)

        #expect(!paths.contains("image.png"))
        #expect(!paths.contains("archive.zip"))
        #expect(!paths.contains(".DS_Store"))
    }

    @Test func includesHiddenFilesOnlyWhenAsked() {
        let files = FileIndexer.index(root: folder.url, includeHidden: true)

        #expect(files.map(\.relativePath).contains(".hidden/secret.md"))
        #expect(files.map(\.relativePath).contains(".notes.md"))
    }

    @Test func skipsDependencyFoldersAndPackages() {
        let paths = FileIndexer.index(root: folder.url, includeHidden: true).map(\.relativePath)

        #expect(!paths.contains { $0.hasPrefix("node_modules/") })
        #expect(!paths.contains { $0.hasPrefix("App.app/") })
    }

    @Test func urlsAreSpelledLikeTheRootSoTheSidebarCanFindThem() throws {
        let file = try #require(FileIndexer.index(root: folder.url, includeHidden: false).first { $0.name == "intro.markdown" })

        #expect(file.url == folder.url.appending(path: "docs/guide/intro.markdown"))
    }

    @Test func stopsAtTheFileLimit() {
        let files = FileIndexer.index(root: folder.url, includeHidden: false, limit: 2)

        #expect(files.count == 2)
    }
}
