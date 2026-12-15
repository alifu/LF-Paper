//
//  TextPreview.swift
//  LF-Paper
//

import SwiftUI

/// Turns the editor's text into something to show, off the main thread and after a pause in typing, so
/// editing a big file stays quick. A text over the limit isn't read at all.
struct TextPreview<Output: Sendable, Content: View>: View {
    private enum Phase {
        case loading
        case ready(Output)
        case failed(String)
        case tooLarge
    }

    static var sizeLimit: Int { TooLargeToPreviewView.sizeLimit }
    private static var typingPause: Duration { .milliseconds(250) }

    let text: String
    let parse: @Sendable (String) throws(ConversionError) -> Output
    /// The parsed value, and a number that changes with every new one (for views that reload on change).
    @ViewBuilder let content: (Output, Int) -> Content

    @State private var phase = Phase.loading
    @State private var version = 0

    var body: some View {
        view
            .task(id: text) { await reload() }
    }

    @ViewBuilder
    private var view: some View {
        switch phase {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready(let output):
            content(output, version)
        case .failed(let message):
            ContentUnavailableView("Can’t Preview", systemImage: "exclamationmark.triangle", description: Text(message))
        case .tooLarge:
            TooLargeToPreviewView()
        }
    }

    private func reload() async {
        guard text.utf16.count <= Self.sizeLimit else {
            phase = .tooLarge
            return
        }
        // The first picture comes at once; later ones wait for a pause in typing (cancelled by the next keystroke).
        if case .ready = phase {
            guard (try? await Task.sleep(for: Self.typingPause)) != nil else { return }
        }
        let result = await Self.run(parse, on: text)
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let output):
            version += 1
            phase = .ready(output)
        case .failure(let error):
            phase = .failed(error.message)
        }
    }

    @concurrent
    private static func run(_ parse: @Sendable (String) throws(ConversionError) -> Output, on text: String) async -> Result<Output, ConversionError> {
        do throws(ConversionError) {
            return .success(try parse(text))
        } catch {
            return .failure(error)
        }
    }
}

/// Shown instead of a preview of text over the size limit.
struct TooLargeToPreviewView: View {
    /// Past this a preview says so instead of reading the text (the editor stops highlighting here too).
    static var sizeLimit: Int { FileProbe.heavyThreshold }

    var body: some View {
        ContentUnavailableView(
            "Too Large to Preview",
            systemImage: "doc.text.magnifyingglass",
            description: Text("Previews are shown for files up to \(Self.sizeLimit / 1_048_576) MB.")
        )
    }
}
