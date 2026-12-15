//
//  TextEncoding.swift
//  LF-Paper
//

import Foundation

/// How a text file's bytes were written, so saving it writes the same bytes back.
nonisolated struct TextEncoding: Equatable, Sendable {
    enum Kind: Sendable {
        case utf8
        case utf16LittleEndian
        case utf16BigEndian
        case windows1252
        /// Every byte is a character, so any bytes decode and encode without loss.
        case isoLatin1
    }

    static let utf8 = TextEncoding(kind: .utf8, hasBOM: false)

    let kind: Kind
    /// Whether the file started with a byte order mark; it isn't part of the text, but is written back.
    let hasBOM: Bool

    /// The bytes for `text`, or `nil` when this encoding can't represent it (such as Japanese text in a
    /// Windows-1252 file). The caller decides what to do; the text is never changed silently.
    func data(for text: String) -> Data? {
        let body: Data? = switch kind {
        case .utf8: Data(text.utf8)
        case .utf16LittleEndian: text.data(using: .utf16LittleEndian)
        case .utf16BigEndian: text.data(using: .utf16BigEndian)
        case .windows1252: text.data(using: .windowsCP1252)
        case .isoLatin1: text.data(using: .isoLatin1)
        }
        guard let body else { return nil }
        return hasBOM ? Self.byteOrderMark(for: kind) + body : body
    }

    fileprivate static func byteOrderMark(for kind: Kind) -> Data {
        switch kind {
        case .utf8: Data([0xEF, 0xBB, 0xBF])
        case .utf16LittleEndian: Data([0xFF, 0xFE])
        case .utf16BigEndian: Data([0xFE, 0xFF])
        case .windows1252, .isoLatin1: Data()
        }
    }
}

/// A file's text and the encoding it was read with.
nonisolated struct DecodedText: Equatable, Sendable {
    let text: String
    let encoding: TextEncoding
}

/// Works out how a file's bytes encode text: a byte order mark first, then UTF-8, then the
/// single-byte encodings that older files use. Time O(N), one pass per attempt.
nonisolated enum TextEncodingDetector {
    /// `nil` when the bytes aren't text in any supported encoding (UTF-16 cut in half).
    static func decode(_ data: Data) -> DecodedText? {
        if let kind = kindMarked(by: data) {
            // A byte order mark is a promise: if the rest doesn't decode, it isn't text.
            return decodeAfterByteOrderMark(of: kind, in: data)
        }
        if let text = String(data: data, encoding: .utf8) {
            return DecodedText(text: text, encoding: .utf8)
        }
        // Windows-1252 leaves a few bytes undefined, so Latin-1 (which defines all 256) is the last resort.
        if let text = String(data: data, encoding: .windowsCP1252) {
            return DecodedText(text: text, encoding: TextEncoding(kind: .windows1252, hasBOM: false))
        }
        return String(data: data, encoding: .isoLatin1).map {
            DecodedText(text: $0, encoding: TextEncoding(kind: .isoLatin1, hasBOM: false))
        }
    }

    /// The kind a byte order mark announces, if the data starts with one.
    static func kindMarked(by data: Data) -> TextEncoding.Kind? {
        let candidates: [TextEncoding.Kind] = [.utf8, .utf16LittleEndian, .utf16BigEndian]
        return candidates.first { data.starts(with: TextEncoding.byteOrderMark(for: $0)) }
    }

    private static func decodeAfterByteOrderMark(of kind: TextEncoding.Kind, in data: Data) -> DecodedText? {
        let encoding = TextEncoding(kind: kind, hasBOM: true)
        let body = Data(data.dropFirst(TextEncoding.byteOrderMark(for: kind).count))
        let foundationEncoding: String.Encoding = switch kind {
        case .utf8: .utf8
        case .utf16LittleEndian: .utf16LittleEndian
        case .utf16BigEndian: .utf16BigEndian
        case .windows1252, .isoLatin1: .utf8 // unreachable: no byte order mark
        }
        let isUTF16 = kind == .utf16LittleEndian || kind == .utf16BigEndian
        // Foundation quietly drops a trailing odd byte, which would change the file on save.
        guard !isUTF16 || body.count.isMultiple(of: 2),
              let text = String(data: body, encoding: foundationEncoding)
        else { return nil }
        return DecodedText(text: text, encoding: encoding)
    }
}
