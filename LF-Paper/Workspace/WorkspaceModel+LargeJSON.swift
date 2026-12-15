//
//  WorkspaceModel+LargeJSON.swift
//  LF-Paper
//

import Foundation

/// The read-only viewers for files too big for the editor.
extension WorkspaceModel {
    /// Which viewer opens `url`, or nil when it opens in the editor (or isn't text at all).
    /// Decided from the size and the first 8 KB only, so it costs the same for any file.
    func largeFileViewer(for url: URL) -> LargeFileViewer? {
        guard let size = MappedFile.size(of: url), size > largeFileThreshold else { return nil }
        if FileKind(fileExtension: url.pathExtension) == .json { return .json }
        guard let probe = try? FileProbe.probe(url), probe.content == .text else { return nil }
        return .text
    }

    /// Whether `url` is over the large-file threshold, so reading it into the editor would take many
    /// times its size in memory and it opens in a read-only viewer instead.
    func opensInLargeFileViewer(_ url: URL) -> Bool {
        largeFileViewer(for: url) != nil
    }

    /// The view opened the viewer window for the request.
    func didOpenLargeJSONViewer() {
        largeJSONRequest = nil
    }

    func didOpenLargeTextViewer() {
        largeTextRequest = nil
    }
}

enum LargeFileViewer: Equatable {
    case json
    case text
}
