//
//  LargeJSONSession.swift
//  LF-Paper
//

import Foundation
import Observation
import os

/// One large JSON file opened read-only: indexes it in the background, then serves the tree,
/// statistics, text search, going to a path, and the selected value's text.
@Observable
final class LargeJSONSession {
    enum State: Equatable {
        case indexing(progress: Double)
        case ready
        case failed(String)
    }

    enum SearchState: Equatable {
        case idle
        case searching
        /// The values holding the first hits (each once), and how many hits there were in all.
        case found([LargeJSONNode], total: Int)
        case failed(String)
    }

    /// The selected value's text: pretty-printed when small enough, otherwise its first part.
    struct ValueText: Equatable {
        let path: JSONPath
        let text: String
        let isTruncated: Bool
    }

    /// Values up to this size (bytes) are pretty-printed in the inspector.
    nonisolated static let prettyPrintLimit = 1 << 20
    /// Larger values show only this many bytes, as written.
    nonisolated static let rawPreviewLimit = 64 << 10
    /// How many of the largest arrays the statistics list.
    nonisolated static let largestArrayCount = 10
    private static let logger = Logger(subsystem: "AppWork.LF-Paper", category: "LargeJSON")

    let url: URL
    private(set) var state = State.indexing(progress: 0)
    private(set) var document: LargeJSONDocument?
    private(set) var largestArrays: [LargeJSONNode] = []
    private(set) var indexingDuration: Duration?

    var query = ""
    var isCaseSensitive = false
    private(set) var search = SearchState.idle

    private(set) var selection: LargeJSONNode?
    private(set) var valueText: ValueText?
    /// The steps to a value the tree should open and select; each request has a new id.
    private(set) var revealRequest: (id: UUID, steps: [LargeJSONStep])?

    /// Running work; tests await them.
    @ObservationIgnored private(set) var indexTask: Task<Void, Never>?
    @ObservationIgnored private(set) var searchTask: Task<Void, Never>?
    @ObservationIgnored private(set) var valueTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FileWatcher?

    init(url: URL) {
        self.url = url
    }

    var fileName: String { url.lastPathComponent }

    // MARK: Indexing

    /// Maps and indexes the file. O(N) time in the background; the UI shows progress.
    func open() {
        indexTask?.cancel()
        state = .indexing(progress: 0)
        let url = url
        let clock = ContinuousClock()
        let started = clock.now
        indexTask = Task { [weak self] in
            let report: @Sendable (Double) -> Void = { [weak self] progress in
                Task { @MainActor [weak self] in self?.show(progress: progress) }
            }
            let result = await Self.load(url: url, progress: report)
            guard let self, !Task.isCancelled else { return }
            self.apply(result, duration: clock.now - started)
        }
    }

    private func show(progress: Double) {
        guard case .indexing = state else { return }
        state = .indexing(progress: progress)
    }

    // MARK: Outside changes

    /// Watches the file's folder; when the file itself changes, the mapping is let go.
    private func watchForChanges() {
        watcher = FileWatcher(url: url.deletingLastPathComponent()) { [weak self] in
            Task { @MainActor [weak self] in self?.checkForChanges() }
        }
    }

    /// Drops the mapped file if it changed on disk, and asks to open it again.
    func checkForChanges() {
        guard let document, document.file.hasChangedOnDisk else { return }
        searchTask?.cancel()
        valueTask?.cancel()
        watcher = nil
        self.document = nil
        largestArrays = []
        selection = nil
        valueText = nil
        search = .idle
        state = .failed("“\(fileName)” changed on disk. Open it again to see the new contents.")
    }

    /// Stops indexing; the window shows that opening was cancelled.
    func cancel() {
        indexTask?.cancel()
        searchTask?.cancel()
        if case .indexing = state {
            state = .failed(LargeJSONError.cancelled.localizedDescription)
        }
    }

    @concurrent
    private static func load(url: URL, progress: @escaping @Sendable (Double) -> Void) async -> Result<(LargeJSONDocument, [LargeJSONNode]), LargeJSONError> {
        do throws(LargeJSONError) {
            let file: MappedFile
            do throws(AppError) {
                file = try MappedFile(url: url)
            } catch {
                throw .unreadable(error)
            }
            let index = try file.withBytes { bytes throws(LargeJSONError) in
                try JSONStructuralIndexer.index(bytes, isCancelled: { Task.isCancelled }, progress: progress)
            }
            let document = LargeJSONDocument(file: file, index: index)
            let largest = file.withBytes { index.largestArrays(in: $0, limit: largestArrayCount) }
                .map(document.node(forContainer:))
            return .success((document, largest))
        } catch {
            return .failure(error)
        }
    }

    private func apply(_ result: Result<(LargeJSONDocument, [LargeJSONNode]), LargeJSONError>, duration: Duration) {
        switch result {
        case .success(let (document, largest)):
            self.document = document
            largestArrays = largest
            indexingDuration = duration
            state = .ready
            watchForChanges()
            Self.logger.info("Indexed \(document.file.count) bytes in \(duration)")
        case .failure(let error):
            state = .failed(error.localizedDescription)
            Self.logger.error("Could not open a large JSON file: \(error.localizedDescription)")
        }
    }

    // MARK: Selection

    /// Shows `node` in the inspector, reading its text in the background.
    func select(_ node: LargeJSONNode?) {
        selection = node
        valueText = nil
        valueTask?.cancel()
        guard let node, let document else {
            valueText = nil
            return
        }
        valueTask = Task { [weak self] in
            let text = await Self.readText(of: node, in: document)
            guard let self, !Task.isCancelled else { return }
            self.valueText = text
        }
    }

    /// Opens the tree down to `node` and selects it.
    func reveal(_ node: LargeJSONNode) {
        guard let document else { return }
        let steps = node.path == .root ? [] : document.steps(to: node)
        revealRequest = (UUID(), steps)
        select(node)
    }

    @concurrent
    private static func readText(of node: LargeJSONNode, in document: LargeJSONDocument) async -> ValueText {
        let range = node.valueRange
        if range.count <= prettyPrintLimit {
            let (raw, _) = document.text(in: range, limit: prettyPrintLimit)
            if let value = try? JSONParser.parse(raw).value {
                let text = switch value {
                case .string(let string): string
                default: JSONFormatter.pretty(value)
                }
                return ValueText(path: node.path, text: text, isTruncated: false)
            }
        }
        let (raw, isTruncated) = document.text(in: range, limit: rawPreviewLimit)
        return ValueText(path: node.path, text: raw, isTruncated: isTruncated)
    }

    // MARK: Search

    /// Text starting with `$` goes to that path; anything else is searched for in the whole file.
    func runSearch() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let document, !text.isEmpty else {
            search = .idle
            return
        }
        if text.hasPrefix("$") {
            goTo(path: text, in: document)
            return
        }
        search = .searching
        let isCaseSensitive = isCaseSensitive
        searchTask = Task { [weak self] in
            let result = await Self.find(text, isCaseSensitive: isCaseSensitive, in: document)
            guard let self, !Task.isCancelled else { return }
            self.search = result
        }
    }

    func clearSearch() {
        searchTask?.cancel()
        query = ""
        search = .idle
    }

    /// Looks the path up in the background: on an object with millions of keys it reads them all.
    private func goTo(path text: String, in document: LargeJSONDocument) {
        search = .searching
        searchTask = Task { [weak self] in
            let result = await Self.locate(text, in: document)
            guard let self, !Task.isCancelled else { return }
            switch result {
            case .success(let node):
                self.search = .idle
                self.reveal(node)
            case .failure(let failure):
                self.search = .failed(failure.message)
            }
        }
    }

    private struct LookupFailure: Error {
        let message: String
    }

    @concurrent
    private static func locate(_ text: String, in document: LargeJSONDocument) async -> Result<LargeJSONNode, LookupFailure> {
        do throws(JSONPathQueryError) {
            let path = try LargeJSONSearch.path(from: text)
            guard let node = document.node(at: path) else {
                return .failure(LookupFailure(message: "Nothing at \(path.description)."))
            }
            return .success(node)
        } catch {
            return .failure(LookupFailure(message: error.localizedDescription))
        }
    }

    @concurrent
    private static func find(_ query: String, isCaseSensitive: Bool, in document: LargeJSONDocument) async -> SearchState {
        do throws(LargeJSONError) {
            let hits = try document.file.withBytes { bytes throws(LargeJSONError) in
                try LargeJSONSearch.find(query, isCaseSensitive: isCaseSensitive, in: bytes, isCancelled: { Task.isCancelled })
            }
            return .found(LargeJSONSearch.nodes(holding: hits, in: document), total: hits.total)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
