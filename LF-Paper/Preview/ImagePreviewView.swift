//
//  ImagePreviewView.swift
//  LF-Paper
//

import SwiftUI

/// An image file, shown to fit the column with its size underneath.
struct ImagePreviewView: View {
    let name: String
    let image: ImagePreview.Loaded
    let fileSize: Int?

    var body: some View {
        VStack(spacing: 8) {
            Image(decorative: image.cgImage, scale: 1)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(name)
                .accessibilityAddTraits(.isImage)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
    }

    private var caption: String {
        var parts = ["\(Int(image.pixelSize.width)) × \(Int(image.pixelSize.height)) px"]
        if let fileSize { parts.append(fileSize.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }
}

/// Loads the image off the main thread, then shows it.
struct ImagePreviewPane: View {
    let url: URL
    @State private var loaded: ImagePreview.Loaded?
    @State private var failed = false

    var body: some View {
        Group {
            if let loaded {
                ImagePreviewView(name: url.lastPathComponent, image: loaded, fileSize: MappedFile.size(of: url))
            } else if failed {
                ContentUnavailableView("Can’t Preview", systemImage: "photo", description: Text("“\(url.lastPathComponent)” couldn’t be read as an image."))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            loaded = nil
            failed = false
            let result = await Self.load(url)
            guard !Task.isCancelled else { return }
            loaded = result
            failed = result == nil
        }
    }

    @concurrent
    private static func load(_ url: URL) async -> ImagePreview.Loaded? {
        ImagePreview.load(url)
    }
}
