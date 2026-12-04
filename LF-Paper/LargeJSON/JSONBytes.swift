//
//  JSONBytes.swift
//  LF-Paper
//

import Foundation

/// UTF-8 bytes the JSON grammar cares about.
nonisolated enum Byte {
    static let tab: UInt8 = 0x09
    static let lineFeed: UInt8 = 0x0A
    static let carriageReturn: UInt8 = 0x0D
    static let space: UInt8 = 0x20
    static let quote: UInt8 = 0x22
    static let plus: UInt8 = 0x2B
    static let comma: UInt8 = 0x2C
    static let minus: UInt8 = 0x2D
    static let dot: UInt8 = 0x2E
    static let slash: UInt8 = 0x2F
    static let zero: UInt8 = 0x30
    static let nine: UInt8 = 0x39
    static let colon: UInt8 = 0x3A
    static let upperA: UInt8 = 0x41
    static let upperE: UInt8 = 0x45
    static let upperF: UInt8 = 0x46
    static let openBracket: UInt8 = 0x5B
    static let backslash: UInt8 = 0x5C
    static let closeBracket: UInt8 = 0x5D
    static let lowerA: UInt8 = 0x61
    static let lowerB: UInt8 = 0x62
    static let lowerE: UInt8 = 0x65
    static let lowerF: UInt8 = 0x66
    static let lowerN: UInt8 = 0x6E
    static let lowerR: UInt8 = 0x72
    static let lowerT: UInt8 = 0x74
    static let lowerU: UInt8 = 0x75
    static let openBrace: UInt8 = 0x7B
    static let closeBrace: UInt8 = 0x7D
    static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == space || byte == lineFeed || byte == carriageReturn || byte == tab
    }

    static func isDigit(_ byte: UInt8) -> Bool {
        byte >= zero && byte <= nine
    }

    static func hexValue(_ byte: UInt8) -> UInt16? {
        switch byte {
        case zero...nine: UInt16(byte - zero)
        case lowerA...lowerF: UInt16(byte - lowerA + 10)
        case upperA...upperF: UInt16(byte - upperA + 10)
        default: nil
        }
    }
}

/// Moving around JSON that is already known to be valid, and decoding small parts of it.
/// Everything works on byte offsets into the whole file.
nonisolated enum JSONBytes {
    static func skipWhitespace(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var index = start
        while index < bytes.count, Byte.isWhitespace(bytes[index]) {
            index += 1
        }
        return index
    }

    /// The offset just past the string that starts (with its quote) at `start`.
    static func endOfString(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> Int {
        var index = start + 1
        while index < bytes.count {
            switch bytes[index] {
            case Byte.quote: return index + 1
            case Byte.backslash: index += 2
            default: index += 1
            }
        }
        return bytes.count
    }

    /// The offset just past the number, `true`, `false` or `null` starting at `start`.
    static func endOfLiteral(_ bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> Int {
        var index = start
        while index < bytes.count {
            let byte = bytes[index]
            if byte == Byte.comma || byte == Byte.closeBrace || byte == Byte.closeBracket || Byte.isWhitespace(byte) {
                break
            }
            index += 1
        }
        return index
    }

    /// Decodes the string literal in `range` (quotes included), stopping after `limit` characters.
    /// Returns the text and whether it was cut short.
    static func decodeString(_ bytes: UnsafeBufferPointer<UInt8>, in range: Range<Int>, limit: Int = .max) -> (text: String, isTruncated: Bool) {
        var units: [UInt16] = []
        var index = range.lowerBound + 1
        let end = max(index, range.upperBound - 1) // before the closing quote
        var characters = 0
        var runStart = index
        func flushRun(to runEnd: Int) {
            guard runEnd > runStart else { return }
            units.append(contentsOf: String(decoding: UnsafeBufferPointer(rebasing: bytes[runStart..<runEnd]), as: UTF8.self).utf16)
        }
        while index < end {
            let byte = bytes[index]
            if byte & 0xC0 != 0x80 { // the first byte of a character: stop here once enough were read
                if characters >= limit {
                    flushRun(to: index)
                    return (String(decoding: units, as: UTF16.self), true)
                }
                characters += 1
            }
            if byte == Byte.backslash {
                flushRun(to: index)
                let (unit, length) = escape(bytes, at: index, end: end)
                units.append(unit)
                index += length
                runStart = index
            } else {
                index += 1
            }
        }
        flushRun(to: index)
        return (String(decoding: units, as: UTF16.self), false)
    }

    /// One escape sequence at `index` (the backslash): its UTF-16 unit and length in bytes.
    private static func escape(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int, end: Int) -> (UInt16, Int) {
        guard index + 1 < end else { return (UInt16(Byte.backslash), 1) }
        switch bytes[index + 1] {
        case Byte.lowerB: return (0x08, 2)
        case Byte.lowerF: return (0x0C, 2)
        case Byte.lowerN: return (0x0A, 2)
        case Byte.lowerR: return (0x0D, 2)
        case Byte.lowerT: return (0x09, 2)
        case Byte.lowerU:
            guard index + 6 <= end else { return (0xFFFD, end - index) }
            var value: UInt16 = 0
            for offset in 2..<6 {
                guard let digit = Byte.hexValue(bytes[index + offset]) else { return (0xFFFD, 6) }
                value = value << 4 | digit
            }
            return (value, 6) // surrogate pairs come out right because the result is UTF-16
        case let other:
            return (UInt16(other), 2)
        }
    }

    /// 1-based line and column (in characters) of a byte offset. O(offset): used once, for errors.
    static func lineAndColumn(_ bytes: UnsafeBufferPointer<UInt8>, of offset: Int) -> (line: Int, column: Int) {
        let clamped = min(offset, bytes.count)
        var line = 1
        var lineStart = 0
        for index in 0..<clamped where bytes[index] == Byte.lineFeed {
            line += 1
            lineStart = index + 1
        }
        var column = 1
        for index in lineStart..<clamped where bytes[index] & 0xC0 != 0x80 {
            column += 1
        }
        return (line, column)
    }
}
