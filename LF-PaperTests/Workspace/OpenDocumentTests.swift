//
//  OpenDocumentTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

struct OpenDocumentTests {
    private let document = OpenDocument(url: URL(filePath: "/tmp/notes.md"), text: "saved")

    @Test func newDocumentIsClean() {
        #expect(!document.isDirty)
    }

    @Test func editingReturnsDirtyCopyAndLeavesOriginalUntouched() {
        let edited = document.editing("changed")

        #expect(edited.isDirty)
        #expect(edited.text == "changed")
        #expect(document.text == "saved")
    }

    @Test func editingBackToSavedTextIsClean() {
        #expect(!document.editing("changed").editing("saved").isDirty)
    }

    @Test func movingKeepsTextAndUnsavedChanges() {
        let moved = document.editing("changed").moving(to: URL(filePath: "/tmp/renamed.md"))

        #expect(moved.url.lastPathComponent == "renamed.md")
        #expect(moved.text == "changed")
        #expect(moved.isDirty)
    }

    @Test func editsMovesAndSavesKeepTheSameIdentity() {
        let changed = document.editing("changed").moving(to: URL(filePath: "/tmp/other.md")).markingSaved()

        #expect(changed.id == document.id)
    }

    @Test func separatelyOpenedDocumentsHaveDifferentIdentities() {
        let reopened = OpenDocument(url: document.url, text: document.text)

        #expect(reopened.id != document.id)
    }

    @Test func revertingRestoresTheSavedText() {
        let reverted = document.editing("changed").reverted()

        #expect(reverted.text == "saved")
        #expect(!reverted.isDirty)
    }

    @Test func aNewDocumentIsUTF8() {
        #expect(document.encoding == .utf8)
    }

    @Test func theEncodingSurvivesEditsMovesSavesAndReverts() {
        let latin1 = TextEncoding(kind: .windows1252, hasBOM: false)
        let opened = OpenDocument(url: document.url, text: "café", encoding: latin1)

        let changed = opened.editing("x").moving(to: URL(filePath: "/tmp/other.txt"))

        #expect(changed.encoding == latin1)
        #expect(changed.markingSaved().encoding == latin1)
        #expect(changed.reverted().encoding == latin1)
    }

    @Test func markingSavedClearsDirtyState() {
        let saved = document.editing("changed").markingSaved()

        #expect(!saved.isDirty)
        #expect(saved.text == "changed")
    }
}
