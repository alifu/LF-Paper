//
//  LargeTextSession.swift
//  LF-Paper
//

import Foundation
import Observation

/// One huge text file opened read-only: maps and indexes it in the background, then serves its lines,
/// text search with next and previous, and going to a line.
@Observable
final class LargeTextSession {
    enum State: Equatable {
        case indexing(progress: Double)
        case ready
        case failed(String)
    }

    enum SearchState: Equatable {
        case idle
        case searching(progress: Double)
        /// Where each hit starts (bytes), how long each is, and whether there were more than `hitLimit`.
        case found(hits: [Int], length: Int, isCapped: Bool)
        case failed(String)
    }

    /// Asks the view to scroll to a line and, if `highlight` is set, mark those bytes. Each request is new.
    struct RevealRequest: Equatable {
        let id: UUID
        /// Counted from 0.
        let line: Int
        let highlight: Range<Int>?
    }

    /// A longer search text is refused: each chunk of the file is searched with a window as wide as it.
    static let maximumQueryBytes = 1_024

    let url: URL
    private(set) var state = State.indexing(progress: 0)
    private(set) var document: LargeTextDocument?

    var query = ""
    var isCaseSensitive = false
    private(set) var search = SearchState.idle
    /// Which hit (counted from 0) is current.
    private(set) var currentHit: Int?
    private(set) var revealRequest: RevealRequest?

    /// Running work; tests await them.
    @ObservationIgnored private(set) var indexTask: Task<Void, Never>?
    @ObservationIgnored private(set) var searchTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FileWatcher?

    init(url: URL) {
        self.url = url
    }

    var fileName: String { url.lastPathComponent }

    // MARK: Opening

    /// Maps and indexes the file. O(N) time in the background; the window shows progress.
    func open() {
        indexTask?.cancel()
        state = .indexing(progress: 0)
        let url = url
        indexTask = Task { [weak self] in
            let report: @Sendable (Double) -> Void = { [weak self] progress in
                Task { @MainActor [weak self] in self?.show(progress: progress) }
            }
            let result = await Self.load(url: url, progress: report)
            guard let self, !Task.isCancelled else { return }
            self.apply(result)
        }
    }

    private func show(progress: Double) {
        guard case .indexing = state else { return }
        state = .indexing(progress: progress)
    }

    private func apply(_ result: Result<LargeTextDocument, OpenFailure>) {
        switch result {
        case .success(let document):
            self.document = document
            state = .ready
            watchForChanges()
        case .failure(let failure):
            state = .failed(failure.message(for: url))
        }
    }

    /// Stops indexing and searching; the window shows that opening was cancelled.
    func cancel() {
        indexTask?.cancel()
        searchTask?.cancel()
        if case .indexing = state {
            state = .failed(OpenFailure.cancelled.message(for: url))
        }
    }

    // MARK: Outside changes

    /// Watches the file's folder; when the file itself changes, the mapping is let go.
    private func watchForChanges() {
        watcher = FileWatcher(url: url.deletingLastPathComponent()) { [weak self] in
            Task { @MainActor [weak self] in self?.checkForChanges() }
        }
    }

    /// Drops the mapped file if it changed on disk: reading a mapped file that was cut short crashes the app.
    func checkForChanges() {
        guard let document, document.file.hasChangedOnDisk else { return }
        searchTask?.cancel()
        watcher = nil
        self.document = nil
        search = .idle
        currentHit = nil
        state = .failed("“\(fileName)” changed on disk. Open it again to see the new contents.")
    }

    // MARK: Searching

    /// Searches the whole file for `query`. O(N) in the background, cancellable, and capped at `hitLimit` hits.
    func runSearch() {
        searchTask?.cancel()
        let needle = Array(query.utf8)
        guard !needle.isEmpty else { return clearSearch() }
        guard needle.count <= Self.maximumQueryBytes else {
            search = .failed("The search text is too long.")
            currentHit = nil
            return
        }
        guard let document else { return }
        search = .searching(progress: 0)
        currentHit = nil
        let isCaseSensitive = isCaseSensitive
        searchTask = Task { [weak self] in
            let report: @Sendable (Double) -> Void = { [weak self] progress in
                Task { @MainActor [weak self] in self?.show(searchProgress: progress) }
            }
            let result = await Self.find(needle, isCaseSensitive: isCaseSensitive, in: document, progress: report)
            guard let self, !Task.isCancelled else { return }
            self.apply(result, length: needle.count)
        }
    }

    private func show(searchProgress progress: Double) {
        guard case .searching = search else { return }
        search = .searching(progress: progress)
    }

    private func apply(_ result: LargeTextSearch.Result?, length: Int) {
        guard let result else { return }
        search = .found(hits: result.hits, length: length, isCapped: result.isCapped)
        currentHit = result.hits.isEmpty ? nil : 0
        revealCurrentHit()
    }

    func clearSearch() {
        searchTask?.cancel()
        search = .idle
        currentHit = nil
    }

    func nextHit() {
        moveToHit(by: 1)
    }

    func previousHit() {
        moveToHit(by: -1)
    }

    private func moveToHit(by step: Int) {
        guard case .found(let hits, _, _) = search, let current = currentHit, !hits.isEmpty else { return }
        currentHit = ((current + step) % hits.count + hits.count) % hits.count
        revealCurrentHit()
    }

    private func revealCurrentHit() {
        guard case .found(let hits, let length, _) = search, let currentHit, let document,
              let line = document.line(containing: hits[currentHit])
        else { return }
        revealRequest = RevealRequest(id: UUID(), line: line, highlight: hits[currentHit]..<(hits[currentHit] + length))
    }

    // MARK: Going to a line

    /// Scrolls to line `number` (counted from 1), or the nearest end of the file if there is no such line.
    func goToLine(_ number: Int) {
        guard let document, document.lineCount > 0 else { return }
        revealRequest = RevealRequest(id: UUID(), line: min(max(number, 1), document.lineCount) - 1, highlight: nil)
    }

    // MARK: Background work

    private enum OpenFailure: Error {
        case unreadable(AppError)
        case notText
        case cancelled

        func message(for url: URL) -> String {
            switch self {
            case .unreadable(let error): error.errorDescription ?? "“\(url.lastPathComponent)” could not be opened."
            case .notText: "“\(url.lastPathComponent)” isn’t a text file."
            case .cancelled: "Opening was cancelled."
            }
        }
    }

    @concurrent
    private static func load(url: URL, progress: @escaping @Sendable (Double) -> Void) async -> Result<LargeTextDocument, OpenFailure> {
        do throws(OpenFailure) {
            let probe: FileProbe.Result
            do throws(AppError) {
                probe = try FileProbe.probe(url)
            } catch {
                throw .unreadable(error)
            }
            guard probe.content == .text else { throw .notText }
            let file: MappedFile
            do throws(AppError) {
                file = try MappedFile(url: url)
            } catch {
                throw .unreadable(error)
            }
            let index: LargeTextIndex
            do throws(LargeTextError) {
                index = try file.withBytes { bytes throws(LargeTextError) in
                    try LargeTextIndex.build(bytes: bytes, isCancelled: { Task.isCancelled }, progress: progress)
                }
            } catch {
                throw .cancelled
            }
            return .success(LargeTextDocument(file: file, index: index))
        } catch {
            return .failure(error)
        }
    }

    /// `nil` when the search was cancelled.
    @concurrent
    private static func find(
        _ needle: [UInt8], isCaseSensitive: Bool, in document: LargeTextDocument, progress: @escaping @Sendable (Double) -> Void
    ) async -> LargeTextSearch.Result? {
        try? document.file.withBytes { bytes throws(LargeTextError) in
            try LargeTextSearch.run(
                needle: needle, isCaseSensitive: isCaseSensitive, in: bytes, isCancelled: { Task.isCancelled }, progress: progress
            )
        }
    }
}
