//
//  PreviewFindSession.swift
//  LF-Paper
//

import AppKit
import Observation

/// Something that can search the rendered preview (the preview controller; a fake in tests).
protocol PreviewFinding: AnyObject {
    /// Called when the preview searches again by itself, after its content changed.
    var onFindResult: (PreviewFindResult) -> Void { get set }
    func find(_ query: PreviewFindQuery?) async -> PreviewFindResult
    func findNext() async -> PreviewFindResult
    func findPrevious() async -> PreviewFindResult
}

extension MarkdownPreviewController: PreviewFinding {}

/// The preview's find bar: what is typed, whether case matters, and what the preview found.
/// Typing waits briefly before searching, so each keystroke doesn't search the whole page.
@Observable
final class PreviewFindSession {
    private static let defaultDebounce: Duration = .milliseconds(150)

    private(set) var isShown = false
    var query = "" {
        didSet { if query != oldValue { scheduleSearch() } }
    }
    var isCaseSensitive = false {
        didSet { if isCaseSensitive != oldValue { scheduleSearch() } }
    }
    private(set) var result = PreviewFindResult.none
    /// Increases each time the field should take focus.
    private(set) var focusRequest = 0

    /// The running search; tests await it.
    @ObservationIgnored private(set) var searchTask: Task<Void, Never>?
    @ObservationIgnored private weak var finder: (any PreviewFinding)?
    @ObservationIgnored private let debounce: Duration

    init(debounce: Duration = PreviewFindSession.defaultDebounce) {
        self.debounce = debounce
    }

    /// Connects the session to the preview it searches.
    func attach(_ finder: any PreviewFinding) {
        guard finder !== self.finder else { return }
        self.finder = finder
        finder.onFindResult = { [weak self] in self?.result = $0 }
    }

    /// Edit › Find, Find Next, Find Previous and hiding the bar, sent while the preview has focus.
    func handle(_ action: NSTextFinder.Action) {
        switch action {
        case .showFindInterface:
            show()
        case .nextMatch:
            run { await self.next() }
        case .previousMatch:
            run { await self.previous() }
        case .hideFindInterface:
            hide()
        default:
            break
        }
    }

    func show() {
        focusRequest += 1
        guard !isShown else { return }
        isShown = true
        if !query.isEmpty {
            run { await self.search() }
        }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        run {
            self.result = await self.finder?.find(nil) ?? .none
        }
    }

    func next() async {
        guard let finder, result.count > 0 else { return }
        result = await finder.findNext()
    }

    func previous() async {
        guard let finder, result.count > 0 else { return }
        result = await finder.findPrevious()
    }

    private func scheduleSearch() {
        guard isShown else { return }
        let delay = debounce
        run {
            if delay > .zero {
                try? await Task.sleep(for: delay) // cancelled sleeps end early; checked below
            }
            guard !Task.isCancelled else { return }
            await self.search()
        }
    }

    private func search() async {
        guard let finder else { return }
        let request = query.isEmpty ? nil : PreviewFindQuery(text: query, isCaseSensitive: isCaseSensitive)
        result = await finder.find(request)
    }

    /// Runs `work` after cancelling whatever the session was doing.
    private func run(_ work: @escaping () async -> Void) {
        searchTask?.cancel()
        searchTask = Task { await work() }
    }
}
