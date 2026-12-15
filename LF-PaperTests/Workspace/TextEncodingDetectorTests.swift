//
//  TextEncodingDetectorTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

struct TextEncodingDetectorTests {
    private static let latin1Bytes = Data([0x63, 0x61, 0x66, 0xE9]) // "café" in Latin-1 / Windows-1252

    @Test func emptyDataIsEmptyUTF8() {
        let decoded = TextEncodingDetector.decode(Data())

        #expect(decoded?.text == "")
        #expect(decoded?.encoding == .utf8)
    }

    @Test func plainUTF8() {
        let decoded = TextEncodingDetector.decode(Data("héllo ✓".utf8))

        #expect(decoded?.text == "héllo ✓")
        #expect(decoded?.encoding == .utf8)
    }

    @Test func utf8ByteOrderMarkIsRemovedFromTheTextAndRemembered() throws {
        let original = Data([0xEF, 0xBB, 0xBF]) + Data("hi".utf8)

        let decoded = try #require(TextEncodingDetector.decode(original))

        #expect(decoded.text == "hi")
        #expect(decoded.encoding == TextEncoding(kind: .utf8, hasBOM: true))
        #expect(decoded.encoding.data(for: decoded.text) == original)
    }

    @Test(arguments: [TextEncoding.Kind.utf16LittleEndian, .utf16BigEndian])
    func utf16WithByteOrderMarkRoundTrips(kind: TextEncoding.Kind) throws {
        let encoding = TextEncoding(kind: kind, hasBOM: true)
        let original = try #require(encoding.data(for: "line 1\r\nline 2 ✓"))

        let decoded = try #require(TextEncodingDetector.decode(original))

        #expect(decoded.text == "line 1\r\nline 2 ✓")
        #expect(decoded.encoding == encoding)
        #expect(decoded.encoding.data(for: decoded.text) == original)
    }

    @Test func utf16WithAnOddNumberOfBytesIsNotText() {
        #expect(TextEncodingDetector.decode(Data([0xFF, 0xFE, 0x41])) == nil)
    }

    @Test func invalidUTF8FallsBackToWindows1252AndRoundTripsByteForByte() throws {
        let decoded = try #require(TextEncodingDetector.decode(Self.latin1Bytes))

        #expect(decoded.text == "café")
        #expect(decoded.encoding == TextEncoding(kind: .windows1252, hasBOM: false))
        #expect(decoded.encoding.data(for: decoded.text) == Self.latin1Bytes)
    }

    @Test func windows1252SmartQuotesRoundTrip() throws {
        let original = Data([0x93, 0x68, 0x69, 0x94]) // “hi”

        let decoded = try #require(TextEncodingDetector.decode(original))

        #expect(decoded.text == "“hi”")
        #expect(decoded.encoding.data(for: decoded.text) == original)
    }

    @Test func bytesUndefinedInWindows1252FallBackToLatin1AndRoundTrip() throws {
        let original = Data([0x61, 0x81, 0x62]) // 0x81 has no Windows-1252 character

        let decoded = try #require(TextEncodingDetector.decode(original))

        #expect(decoded.encoding.kind == .isoLatin1)
        #expect(decoded.encoding.data(for: decoded.text) == original)
    }

    @Test func lineEndingsSurviveARoundTrip() throws {
        let original = Data("a\r\nb\nc\r".utf8)

        let decoded = try #require(TextEncodingDetector.decode(original))

        #expect(decoded.encoding.data(for: decoded.text) == original)
    }

    @Test func textThatTheEncodingCannotHoldIsNotSilentlyChanged() {
        let latin1 = TextEncoding(kind: .windows1252, hasBOM: false)

        #expect(latin1.data(for: "日本語") == nil)
    }
}
