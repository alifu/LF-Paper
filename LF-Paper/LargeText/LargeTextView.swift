//
//  LargeTextView.swift
//  LF-Paper
//

import SwiftUI

/// The window for one huge text file: read-only, opened instead of an editor tab when the file is over the
/// size set in Settings. Indexes the file, then shows its lines with search and go-to-line.
struct LargeTextView: View {
    static let windowID = "large-text"

    @State private var session: LargeTextSession
    @State private var window: NSWindow?

    init(url: URL) {
        _session = State(initialValue: LargeTextSession(url: url))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 640, minHeight: 400)
        .navigationTitle(session.fileName)
        .task {
            if session.document == nil, case .indexing = session.state {
                session.open()
            }
        }
        .background(WindowReader { window = $0 })
        // Closing the window stops indexing and searching, which would otherwise run on to the end of a huge file.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard let window, (notification.object as? NSWindow) === window else { return }
            session.cancel()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .foregroundStyle(.secondary)
            Text(session.fileName)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            if let size = MappedFile.size(of: session.url) {
                Text(size.formatted(.byteCount(style: .file)))
                    .foregroundStyle(.secondary)
            }
            if let document = session.document {
                Text("\(document.lineCount.formatted()) lines")
                    .foregroundStyle(.secondary)
            }
            Text("Read-only")
                .font(.caption)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
                .help("Files this large open in a viewer, not the editor.")
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .indexing(let progress):
            VStack(spacing: 12) {
                ProgressView(value: progress) {
                    Text("Reading \(session.fileName)…")
                } currentValueLabel: {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                }
                .frame(maxWidth: 360)
                Button("Cancel") { session.cancel() }
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Can’t Open This File", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { session.open() }
            }
        case .ready:
            ready
        }
    }

    @ViewBuilder
    private var ready: some View {
        if let document = session.document {
            VStack(spacing: 0) {
                LargeTextToolbar(session: session)
                Divider()
                if document.lineCount == 0 {
                    ContentUnavailableView("Empty File", systemImage: "doc")
                } else {
                    LargeTextLinesView(
                        document: document,
                        hits: hits.positions,
                        hitLength: hits.length,
                        currentHit: session.currentHit,
                        revealRequest: session.revealRequest
                    )
                }
            }
        }
    }

    private var hits: (positions: [Int], length: Int) {
        if case .found(let positions, let length, _) = session.search { return (positions, length) }
        return ([], 0)
    }
}

/// Search with next and previous, and go to a line.
private struct LargeTextToolbar: View {
    @Bindable var session: LargeTextSession
    @State private var lineText = ""
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isLineFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Search", text: $session.query)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 180, maxWidth: 320)
                .focused($isSearchFocused)
                .onSubmit { session.runSearch() }
                .onExitCommand { session.clearSearch() }
                .accessibilityIdentifier("large-text-search")
            Toggle(isOn: $session.isCaseSensitive) {
                Text("Aa")
            }
            .toggleStyle(.button)
            .help("Match Case")
            .onChange(of: session.isCaseSensitive) {
                if session.search != .idle { session.runSearch() }
            }
            Button("Previous Match", systemImage: "chevron.up") { session.previousHit() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(!hasHits)
            Button("Next Match", systemImage: "chevron.down") { session.nextHit() }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(!hasHits)
            status
            Spacer()
            TextField("Line", text: $lineText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
                .focused($isLineFocused)
                .onSubmit { Int(lineText).map(session.goToLine) }
                .help("Go to line (⌘L)")
                .accessibilityIdentifier("large-text-goto")
            // Hidden buttons for the shortcuts that move focus to the two fields.
            Button("Find") { isSearchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
            Button("Go to Line") { isLineFocused = true }
                .keyboardShortcut("l", modifiers: .command)
                .hidden()
        }
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .padding(8)
    }

    private var hasHits: Bool {
        if case .found(let hits, _, _) = session.search { return !hits.isEmpty }
        return false
    }

    @ViewBuilder
    private var status: some View {
        switch session.search {
        case .idle:
            EmptyView()
        case .searching:
            ProgressView().controlSize(.small)
        case .found(let hits, _, let isCapped):
            Text(foundSummary(count: hits.count, isCapped: isCapped))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private func foundSummary(count: Int, isCapped: Bool) -> String {
        guard count > 0 else { return "No matches" }
        let total = count.formatted() + (isCapped ? "+" : "")
        guard let current = session.currentHit else { return total }
        return "\(current + 1) of \(total)"
    }
}
