//
//  FileProbe.swift
//  LF-Paper
//

import Foundation

/// Looks at a file before it is read, to decide how to open it. Reads only the first
/// `sampleSize` bytes and the size, so the cost is O(1) however big the file is.
nonisolated enum FileProbe {
    /// How many bytes at the start of a file decide whether it is text.
    static let sampleSize = 8 * 1024
    /// Above this the editor skips highlighting and wrapping, which are what slow typing down.
    static let heavyThreshold = 2 * 1024 * 1024

    /// Control bytes (other than tab, newline, carriage return, form feed and escape) above this
    /// share of the sample mean binary data.
    private static let controlByteLimit = 0.01
    /// Bytes of 0x80 or more above this share, in a sample that isn't valid UTF-8, mean binary data
    /// rather than accented text in a legacy encoding.
    private static let highByteLimit = 0.30
    private static let nullByte: UInt8 = 0x00
    private static let allowedControlBytes: Set<UInt8> = [0x09, 0x0A, 0x0C, 0x0D, 0x1B]
    private static let longestUTF8Sequence = 4

    enum Content: Equatable, Sendable {
        case text
        case binary
    }

    /// How a file is opened.
    enum Tier: Equatable, Sendable {
        /// Editable, with highlighting.
        case normal
        /// Editable as plain text: no highlighting, no wrapping.
        case heavy
        /// Too big to edit: opens read-only in the windowed viewer.
        case huge
        /// Not text: nothing is read.
        case binary
    }

    struct Result: Equatable, Sendable {
        let size: Int
        let content: Content

        /// `largeThreshold` is the size over which a file opens read-only.
        func tier(largeThreshold: Int) -> Tier {
            guard content == .text else { return .binary }
            if size > largeThreshold { return .huge }
            return size > FileProbe.heavyThreshold ? .heavy : .normal
        }
    }

    static func probe(_ url: URL) throws(AppError) -> Result {
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let size = Int(try handle.seekToEnd())
            try handle.seek(toOffset: 0)
            let sample = try handle.read(upToCount: sampleSize) ?? Data()
            return Result(size: size, content: classify(sample: sample, isTruncated: size > sample.count))
        } catch {
            throw AppError.from(error, url: url, fallback: AppError.readFailed)
        }
    }

    /// Whether the start of a file is text. `isTruncated` says the sample stops before the file does,
    /// so a character cut off at its end isn't a sign of binary data.
    static func classify(sample: Data, isTruncated: Bool) -> Content {
        guard !sample.isEmpty else { return .text }
        if TextEncodingDetector.kindMarked(by: sample) != nil { return .text } // UTF-16 holds NUL bytes
        if sample.contains(nullByte) { return .binary }
        if controlByteShare(in: sample) > controlByteLimit { return .binary }
        if isValidUTF8(sample, allowingCutTail: isTruncated) { return .text }
        return highByteShare(in: sample) > highByteLimit ? .binary : .text
    }

    private static func controlByteShare(in sample: Data) -> Double {
        let controls = sample.count { $0 < 0x20 && !allowedControlBytes.contains($0) }
        return Double(controls) / Double(sample.count)
    }

    private static func highByteShare(in sample: Data) -> Double {
        Double(sample.count { $0 >= 0x80 }) / Double(sample.count)
    }

    private static func isValidUTF8(_ sample: Data, allowingCutTail: Bool) -> Bool {
        let cut = allowingCutTail ? incompleteTailLength(of: sample) : 0
        return String(data: sample.dropLast(cut), encoding: .utf8) != nil
    }

    /// How many bytes at the end are the start of a character whose remaining bytes were cut off.
    private static func incompleteTailLength(of sample: Data) -> Int {
        for back in 1...min(longestUTF8Sequence - 1, sample.count) {
            let byte = sample[sample.endIndex - back]
            if byte & 0xC0 == 0x80 { continue } // a continuation byte: look further back for the start
            let expected = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            return expected > back ? back : 0
        }
        return 0
    }
}
