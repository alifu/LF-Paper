//
//  WorkspaceModel+LargeJSON.swift
//  LF-Paper
//

import Foundation

extension WorkspaceModel {
    /// Whether `url` is a JSON file over the large-file threshold. Reading such a file into the
    /// editor would take many times its size in memory, so it opens in the read-only viewer.
    func opensInLargeFileViewer(_ url: URL) -> Bool {
        guard FileKind(fileExtension: url.pathExtension) == .json,
              let size = MappedFile.size(of: url)
        else { return false }
        return size > largeFileThreshold
    }

    /// The view opened the viewer window for the request.
    func didOpenLargeJSONViewer() {
        largeJSONRequest = nil
    }
}
