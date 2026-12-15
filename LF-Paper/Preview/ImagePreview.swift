//
//  ImagePreview.swift
//  LF-Paper
//

import CoreGraphics
import Foundation
import ImageIO

/// Reads an image for the preview without decoding more than the screen can use: a 100-megapixel photo
/// is decoded straight to a smaller picture, so memory stays bounded.
nonisolated enum ImagePreview {
    /// Large enough for a big display at 2x, small enough to decode in a moment.
    static let defaultMaximumPixelSize = 4_096

    struct Loaded: @unchecked Sendable {
        /// The picture to draw, no larger than the limit.
        let cgImage: CGImage
        /// The image's real size in pixels.
        let pixelSize: CGSize
    }

    /// `nil` when the file isn't an image ImageIO can read.
    static func load(_ url: URL, maximumPixelSize: Int = defaultMaximumPixelSize) -> Loaded? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        // Never ask for more pixels than the image has: the thumbnail call would enlarge it.
        let limit = min(maximumPixelSize, max(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // upright, as the camera meant
            kCGImageSourceThumbnailMaxPixelSize: limit,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Loaded(cgImage: image, pixelSize: CGSize(width: width, height: height))
    }
}
