//
//  FileProbeTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

struct FileProbeTests {
    private static let megabyte = 1024 * 1024

    // MARK: Classifying a sample

    @Test func anEmptyFileIsText() {
        #expect(FileProbe.classify(sample: Data(), isTruncated: false) == .text)
    }

    @Test func asciiAndUTF8AreText() {
        #expect(FileProbe.classify(sample: Data("# Title\n\nhéllo ✓\n".utf8), isTruncated: false) == .text)
    }

    @Test func aNullByteMeansBinary() {
        let sample = Data("looks like text".utf8) + Data([0x00]) + Data("more".utf8)

        #expect(FileProbe.classify(sample: sample, isTruncated: false) == .binary)
    }

    @Test(arguments: [
        [UInt8]([0xFF, 0xFE, 0x41, 0x00]), // UTF-16 little endian "A"
        [UInt8]([0xFE, 0xFF, 0x00, 0x41]), // UTF-16 big endian "A"
    ])
    func utf16WithABomIsTextDespiteItsNullBytes(bytes: [UInt8]) {
        #expect(FileProbe.classify(sample: Data(bytes), isTruncated: false) == .text)
    }

    @Test func aMultiByteCharacterCutByTheSampleEndIsStillText() {
        let padding = Data(repeating: 0x61, count: 100)
        let euro = Data("€".utf8) // E2 82 AC
        let cut = padding + euro.prefix(2)

        #expect(FileProbe.classify(sample: cut, isTruncated: true) == .text)
    }

    @Test func aCutCharacterIsNotForgivenWhenTheSampleIsTheWholeFile() {
        let wholeFile = Data(repeating: 0x80, count: 20) + Data([0xE2, 0x82]) // nothing but stray high bytes

        #expect(FileProbe.classify(sample: wholeFile, isTruncated: false) == .binary)
    }

    @Test func mostlyHighBytesWithoutNullsIsBinary() {
        let sample = Data((0..<2_000).map { UInt8(0x80 + $0 % 0x80) })

        #expect(FileProbe.classify(sample: sample, isTruncated: true) == .binary)
    }

    @Test func manyControlCharactersMeanBinary() {
        let sample = Data((0..<1_000).map { UInt8(1 + $0 % 7) })

        #expect(FileProbe.classify(sample: sample, isTruncated: true) == .binary)
    }

    @Test func legacyEightBitTextWithAFewAccentsIsText() {
        let sample = Data("caf".utf8) + Data([0xE9]) + Data(repeating: 0x20, count: 100)

        #expect(FileProbe.classify(sample: sample, isTruncated: false) == .text)
    }

    @Test func tabsNewlinesAndEscapeAreNotCountedAsBinary() {
        let sample = Data("col1\tcol2\r\n\u{1B}[31mred\u{1B}[0m\n".utf8)

        #expect(FileProbe.classify(sample: sample, isTruncated: false) == .text)
    }

    // MARK: Probing a file

    @Test func probeReportsSizeAndContent() throws {
        let folder = try TemporaryDirectory()
        let file = try folder.makeFile("note.txt", contents: "hello")

        let result = try FileProbe.probe(file)

        #expect(result == FileProbe.Result(size: 5, content: .text))
    }

    @Test func probeOnlyLooksAtTheStartOfTheFile() throws {
        let folder = try TemporaryDirectory()
        let file = folder.url.appending(path: "late-null.dat", directoryHint: .notDirectory)
        let afterSample = Data(repeating: 0x00, count: 4)
        try (Data(repeating: 0x61, count: FileProbe.sampleSize * 2) + afterSample).write(to: file)

        let result = try FileProbe.probe(file)

        #expect(result.content == .text) // the NULs sit past the sampled bytes
        #expect(result.size == FileProbe.sampleSize * 2 + 4)
    }

    @Test func probeFlagsBinaryFiles() throws {
        let folder = try TemporaryDirectory()
        let file = folder.url.appending(path: "blob", directoryHint: .notDirectory)
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00]).write(to: file)

        #expect(try FileProbe.probe(file).content == .binary)
    }

    @Test func probeOfAMissingFileSaysSo() throws {
        let folder = try TemporaryDirectory()
        let missing = folder.url.appending(path: "gone.txt", directoryHint: .notDirectory)

        #expect(throws: AppError.fileNotFound(missing)) {
            try FileProbe.probe(missing)
        }
    }

    // MARK: Tiers

    private func tier(size: Int, content: FileProbe.Content = .text, threshold: Int = 100 * megabyte) -> FileProbe.Tier {
        FileProbe.Result(size: size, content: content).tier(largeThreshold: threshold)
    }

    @Test func tiersFollowTheFileSize() {
        #expect(tier(size: 0) == .normal)
        #expect(tier(size: 2 * Self.megabyte) == .normal)
        #expect(tier(size: 2 * Self.megabyte + 1) == .heavy)
        #expect(tier(size: 100 * Self.megabyte) == .heavy)
        #expect(tier(size: 100 * Self.megabyte + 1) == .huge)
    }

    @Test func binaryFilesAreBinaryAtAnySize() {
        #expect(tier(size: 10, content: .binary) == .binary)
        #expect(tier(size: 500 * Self.megabyte, content: .binary) == .binary)
    }

    @Test func aLowThresholdWinsOverTheHeavyLine() {
        #expect(tier(size: Self.megabyte, threshold: Self.megabyte / 2) == .huge)
    }
}
