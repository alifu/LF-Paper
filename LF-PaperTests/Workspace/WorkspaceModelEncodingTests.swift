//
//  WorkspaceModelEncodingTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// Opening, editing and saving files of any kind: the bytes on disk change only where the text did.
@MainActor
struct WorkspaceModelEncodingTests {
    private static let latin1Cafe = Data([0x63, 0x61, 0x66, 0xE9])
    private static let windows1252 = TextEncoding(kind: .windows1252, hasBOM: false)

    private func workspace(with name: String, data: Data) throws -> TestWorkspace {
        let workspace = try TestWorkspace()
        try workspace.folder.makeFile(name, data: data)
        workspace.model.reloadAll()
        return workspace
    }

    @Test(arguments: ["notes.txt", "Makefile", "server.log", "config.toml"])
    func anyTextFileOpensEditsAndSaves(name: String) throws {
        let workspace = try workspace(with: name, data: Data("old".utf8))
        try workspace.open(name)

        workspace.model.updateDocumentText("new")
        #expect(workspace.model.save())

        #expect(try workspace.folder.contents(of: name) == "new")
    }

    @Test func aLatin1FileIsSavedAsLatin1() throws {
        let workspace = try workspace(with: "old.txt", data: Self.latin1Cafe)
        try workspace.open("old.txt")
        #expect(workspace.model.document?.text == "café")

        workspace.model.updateDocumentText("café au lait")
        #expect(workspace.model.save())

        #expect(try workspace.folder.bytes(of: "old.txt") == Self.latin1Cafe + Data(" au lait".utf8))
    }

    @Test func aUTF16FileKeepsItsByteOrderMark() throws {
        let utf16 = TextEncoding(kind: .utf16LittleEndian, hasBOM: true)
        let original = try #require(utf16.data(for: "hi"))
        let workspace = try workspace(with: "wide.txt", data: original)
        try workspace.open("wide.txt")

        workspace.model.updateDocumentText("hi!")
        #expect(workspace.model.save())

        #expect(try workspace.folder.bytes(of: "wide.txt") == utf16.data(for: "hi!"))
    }

    @Test func textTheFileEncodingCannotHoldIsNotSavedSilentlyInAnotherEncoding() throws {
        let workspace = try workspace(with: "old.txt", data: Self.latin1Cafe)
        try workspace.open("old.txt")

        workspace.model.updateDocumentText("日本語")
        let saved = workspace.model.save()

        #expect(!saved)
        #expect(workspace.model.presentedError == .unrepresentableText(workspace.url("old.txt")))
        #expect(try workspace.folder.bytes(of: "old.txt") == Self.latin1Cafe)
        #expect(workspace.model.document?.isDirty == true)
    }

    @Test func renamingKeepsTheEncoding() throws {
        let workspace = try workspace(with: "old.txt", data: Self.latin1Cafe)
        try workspace.open("old.txt")
        let item = try #require(workspace.model.children(of: workspace.folder.url).first)

        workspace.model.rename(item, to: "renamed.txt")
        workspace.model.updateDocumentText("café!")
        #expect(workspace.model.save())

        #expect(try workspace.folder.bytes(of: "renamed.txt") == Self.latin1Cafe + Data("!".utf8))
    }

    @Test func aReloadFromDiskPicksUpTheNewEncoding() throws {
        let workspace = try workspace(with: "a.txt", data: Data("plain".utf8))
        try workspace.open("a.txt")

        try workspace.folder.makeFile("a.txt", data: Self.latin1Cafe)
        workspace.model.reloadAll()

        #expect(workspace.model.document?.text == "café")
        #expect(workspace.model.document?.encoding == Self.windows1252)
    }

    @Test func aBinaryFileIsNeverOpenedAsText() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00])
        let workspace = try workspace(with: "logo.png", data: png)

        try workspace.open("logo.png")

        #expect(workspace.model.tabs.isEmpty)
        #expect(workspace.model.presentedError == nil, "a placeholder says so; no alert")
        #expect(workspace.model.unopenableFile == workspace.url("logo.png"))
    }
}
