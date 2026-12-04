//
//  LargeJSONView.swift
//  LF-Paper
//

import SwiftUI

/// The window for one large JSON file: read-only, opened instead of an editor tab when the file is
/// over the size set in Settings. Indexes the file, then shows the tree, search and statistics.
struct LargeJSONView: View {
    static let windowID = "large-json"

    @State private var session: LargeJSONSession

    init(url: URL) {
        _session = State(initialValue: LargeJSONSession(url: url))
    }

    /// For tests and previews: a session that is already open.
    init(session: LargeJSONSession) {
        _session = State(initialValue: session)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 460)
        .navigationTitle(session.fileName)
        .task {
            if session.document == nil, case .indexing = session.state {
                session.open()
            }
        }
        .onDisappear { session.cancel() }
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
                    Text("Indexing \(session.fileName)…")
                } currentValueLabel: {
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                }
                .frame(maxWidth: 360)
                Button("Cancel") { session.cancel() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            ContentUnavailableView {
                Label("Can’t Open This File", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { session.open() }
            }
        case .ready:
            HSplitView {
                LargeJSONBrowserView(session: session)
                    .frame(minWidth: 320, idealWidth: 460)
                LargeJSONInspectorView(session: session)
                    .frame(minWidth: 280, idealWidth: 360)
            }
        }
    }
}

/// The left side: a field that searches the text or goes to a `$` path, then results or the tree.
struct LargeJSONBrowserView: View {
    @Bindable var session: LargeJSONSession

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            ZStack {
                // The tree stays alive under the results, so its open rows survive a search.
                LargeJSONTreeView(session: session)
                if session.search != .idle {
                    searchContent
                        .background(Color(nsColor: .textBackgroundColor))
                }
            }
        }
    }

    @ViewBuilder
    private var searchContent: some View {
        switch session.search {
        case .idle:
            EmptyView()
        case .searching:
            ProgressView("Searching…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .found(let nodes, let total):
            results(nodes, total: total)
        case .failed(let message):
            ContentUnavailableView("No Results", systemImage: "magnifyingglass", description: Text(message))
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            TextField("Search text, or go to a path like $.items[3].name", text: $session.query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { session.runSearch() }
                .onExitCommand { session.clearSearch() }
                .accessibilityIdentifier("large-json-search")
            Toggle(isOn: $session.isCaseSensitive) {
                Text("Aa")
            }
            .toggleStyle(.button)
            .help("Match Case")
            if session.search != .idle {
                Button("Show Tree") { session.clearSearch() }
            }
        }
        .controlSize(.small)
        .padding(8)
    }

    private func results(_ nodes: [LargeJSONNode], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(summary(shown: nodes.count, total: total))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            List(nodes, id: \.path) { node in
                Button {
                    session.reveal(node)
                    session.clearSearch()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.path.description)
                            .font(.system(.callout, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(node.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
    }

    private func summary(shown: Int, total: Int) -> String {
        if total == 0 { return "No matches" }
        let matches = "\(total.formatted()) \(total == 1 ? "match" : "matches")"
        return total > LargeJSONSearch.hitLimit ? "\(matches) · showing values holding the first \(LargeJSONSearch.hitLimit)" : matches
    }
}
