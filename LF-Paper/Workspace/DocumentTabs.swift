//
//  DocumentTabs.swift
//  LF-Paper
//

import Foundation

/// The open files of a workspace, in tab order, and which one is showing.
/// Immutable: every change returns a new value.
nonisolated struct DocumentTabs: Equatable, Sendable {
    static let empty = DocumentTabs(documents: [], activeID: nil, missingOnDisk: [])

    let documents: [OpenDocument]
    let activeID: UUID?
    /// Documents whose file was deleted on disk while they had unsaved changes. Saving recreates them.
    let missingOnDisk: Set<UUID>

    var active: OpenDocument? {
        activeID.flatMap(document(withID:))
    }

    var hasUnsavedChanges: Bool {
        documents.contains { hasUnsavedChanges($0.id) }
    }

    func hasUnsavedChanges(_ id: UUID) -> Bool {
        missingOnDisk.contains(id) || document(withID: id)?.isDirty == true
    }

    /// The tabs among `ids` that hold unsaved changes (edited, or whose file was deleted), in tab order. O(T).
    func unsavedDocuments(among ids: Set<UUID>) -> [OpenDocument] {
        documents.filter { ids.contains($0.id) && ($0.isDirty || missingOnDisk.contains($0.id)) }
    }

    func document(withID id: UUID) -> OpenDocument? {
        documents.first { $0.id == id }
    }

    func document(at url: URL) -> OpenDocument? {
        documents.first { $0.url.refersToSameFile(as: url) }
    }

    /// Adds a tab just after the active one and shows it.
    func opening(_ document: OpenDocument) -> DocumentTabs {
        let insertion = activeIndex.map { $0 + 1 } ?? documents.endIndex
        var reordered = documents
        reordered.insert(document, at: insertion)
        return DocumentTabs(documents: reordered, activeID: document.id, missingOnDisk: missingOnDisk)
    }

    func activating(_ id: UUID) -> DocumentTabs {
        guard document(withID: id) != nil else { return self }
        return DocumentTabs(documents: documents, activeID: id, missingOnDisk: missingOnDisk)
    }

    /// Replaces the document with the same id (an edit, save, rename or revert).
    func replacing(_ document: OpenDocument) -> DocumentTabs {
        DocumentTabs(
            documents: documents.map { $0.id == document.id ? document : $0 },
            activeID: activeID,
            missingOnDisk: missingOnDisk
        )
    }

    /// Replaces a document with a freshly loaded one (a new id), keeping its place and active state.
    func reloading(_ id: UUID, with document: OpenDocument) -> DocumentTabs {
        DocumentTabs(
            documents: documents.map { $0.id == id ? document : $0 },
            activeID: activeID == id ? document.id : activeID,
            missingOnDisk: missingOnDisk.subtracting([id])
        )
    }

    /// Removes a tab. Closing the active tab shows its right neighbour, or else its left one.
    func closing(_ id: UUID) -> DocumentTabs {
        closing([id])
    }

    /// Removes several tabs in one pass, O(T) for T tabs. If the active tab is among them, the nearest
    /// tab that stays on its right shows next, or else the nearest on its left. Ids that aren't open are ignored.
    func closing(_ ids: Set<UUID>) -> DocumentTabs {
        let remaining = documents.filter { !ids.contains($0.id) }
        guard remaining.count != documents.count else { return self }
        return DocumentTabs(
            documents: remaining,
            activeID: activeID.flatMap { nextActiveID(afterClosing: ids, from: $0) },
            missingOnDisk: missingOnDisk.subtracting(ids)
        )
    }

    /// Every tab: nothing stays open and nothing shows.
    func closingAll() -> DocumentTabs {
        .empty
    }

    /// The tabs before `id`, in tab order; none if `id` isn't open.
    func ids(toLeftOf id: UUID) -> [UUID] {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return [] }
        return documents[..<index].map(\.id)
    }

    /// The tabs after `id`, in tab order; none if `id` isn't open.
    func ids(toRightOf id: UUID) -> [UUID] {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return [] }
        return documents[(index + 1)...].map(\.id)
    }

    /// Closes every tab before `id`; `id` shows if the active tab was one of them.
    func closing(toLeftOf id: UUID) -> DocumentTabs {
        closing(Set(ids(toLeftOf: id)))
    }

    /// Closes every tab after `id`; `id` shows if the active tab was one of them.
    func closing(toRightOf id: UUID) -> DocumentTabs {
        closing(Set(ids(toRightOf: id)))
    }

    func marking(_ id: UUID, missingOnDisk isMissing: Bool) -> DocumentTabs {
        let missing = isMissing ? missingOnDisk.union([id]) : missingOnDisk.subtracting([id])
        return DocumentTabs(documents: documents, activeID: activeID, missingOnDisk: missing)
    }

    /// The tab `offset` places from the active one, wrapping around the ends.
    func neighbour(offset: Int) -> UUID? {
        guard let activeIndex, !documents.isEmpty else { return nil }
        let count = documents.count
        return documents[((activeIndex + offset) % count + count) % count].id
    }

    /// The tab to show once `ids` are closed: the active one if it stays, else the nearest survivor to
    /// its right, else the nearest to its left, else none.
    private func nextActiveID(afterClosing ids: Set<UUID>, from active: UUID) -> UUID? {
        guard ids.contains(active), let activeIndex = documents.firstIndex(where: { $0.id == active }) else { return active }
        var nearestBefore: UUID?
        var nearestAfter: UUID?
        for (index, document) in documents.enumerated() where !ids.contains(document.id) {
            if index < activeIndex {
                nearestBefore = document.id
            } else if nearestAfter == nil {
                nearestAfter = document.id
            }
        }
        return nearestAfter ?? nearestBefore
    }

    private var activeIndex: Int? {
        documents.firstIndex { $0.id == activeID }
    }
}

extension URL {
    /// Whether both URLs name the same path, ignoring spelling differences such as a trailing slash.
    nonisolated func refersToSameFile(as other: URL) -> Bool {
        standardizedFileURL.pathComponents == other.standardizedFileURL.pathComponents
    }
}
