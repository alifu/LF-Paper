//
//  LargeJSONInspectorView.swift
//  LF-Paper
//

import AppKit
import SwiftUI

/// The right side of the large-file window: the selected value, or statistics about the file.
struct LargeJSONInspectorView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case value = "Value"
        case statistics = "Statistics"

        var id: Self { self }
    }

    let session: LargeJSONSession
    @State private var tab = Tab.statistics

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            Divider()
            switch tab {
            case .value: LargeJSONValueView(session: session)
            case .statistics: LargeJSONStatsView(session: session)
            }
        }
        .onChange(of: session.selection?.path, initial: true) { _, path in
            if path != nil { tab = .value }
        }
    }
}

/// The selected value: its path, type and size, and its text.
struct LargeJSONValueView: View {
    let session: LargeJSONSession

    var body: some View {
        if let node = session.selection {
            VStack(alignment: .leading, spacing: 0) {
                details(of: node)
                Divider()
                if let value = session.valueText, value.path == node.path {
                    ReadOnlyTextView(text: value.isTruncated ? value.text + "\n…" : value.text)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "cursorarrow.click", description: Text("Select a value in the tree to see it here."))
        }
    }

    private func details(of node: LargeJSONNode) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(node.path.description)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer()
                Button("Copy Path") { copy(node.path.description) }
                if let value = session.valueText, value.path == node.path, !value.isTruncated {
                    Button("Copy Value") { copy(value.text) }
                }
            }
            Text(caption(for: node))
                .font(.caption)
                .foregroundStyle(.secondary)
            if let value = session.valueText, value.path == node.path, value.isTruncated {
                Text("Too large to show in full: showing the first \(LargeJSONSession.rawPreviewLimit.formatted(.byteCount(style: .file))).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .padding(10)
    }

    private func caption(for node: LargeJSONNode) -> String {
        let size = node.valueRange.count.formatted(.byteCount(style: .file))
        switch node.kind {
        case .object, .array: return "\(node.kind) · \(node.summary) · \(size)"
        case .string, .number, .bool, .null: return "\(node.kind) · \(size)"
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// What the indexing pass counted: values by type, depth, frequent keys and the biggest arrays.
struct LargeJSONStatsView: View {
    /// Keys listed; the rest are summed up in one line.
    static let keyRows = 25

    let session: LargeJSONSession

    var body: some View {
        if let document = session.document {
            let stats = document.index.stats
            Form {
                Section("File") {
                    row("Size", document.file.count.formatted(.byteCount(style: .file)))
                    if let duration = session.indexingDuration {
                        row("Indexed in", duration.formatted(.units(allowed: [.seconds, .milliseconds], width: .abbreviated)))
                    }
                    row("Values", stats.values.formatted())
                    row("Deepest nesting", stats.maximumDepth.formatted())
                }
                Section("Values by type") {
                    row("Objects", stats.objects.formatted())
                    row("Arrays", stats.arrays.formatted())
                    row("Strings", stats.strings.formatted())
                    row("Numbers", stats.numbers.formatted())
                    row("Booleans", stats.booleans.formatted())
                    row("Nulls", stats.nulls.formatted())
                }
                if !session.largestArrays.isEmpty {
                    Section("Largest arrays") {
                        ForEach(session.largestArrays, id: \.path) { node in
                            Button {
                                session.reveal(node)
                            } label: {
                                row(node.path.description, node.summary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !stats.keys.isEmpty {
                    Section(stats.hasMoreKeys ? "Most common keys (first 10,000 distinct)" : "Most common keys") {
                        ForEach(stats.keys.prefix(Self.keyRows), id: \.key) { key in
                            row(key.key, key.count.formatted())
                        }
                        if stats.keys.count > Self.keyRows {
                            Text("\((stats.keys.count - Self.keyRows).formatted()) more distinct keys")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).monospacedDigit()
        } label: {
            Text(title).lineLimit(1).truncationMode(.middle)
        }
    }
}
