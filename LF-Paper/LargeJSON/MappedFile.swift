//
//  MappedFile.swift
//  LF-Paper
//

import Foundation

/// A file mapped into memory: opening costs O(1), and the system reads pages from disk only when
/// they're touched (and can drop them again under memory pressure). Used for huge JSON files,
/// which would otherwise need several times their size in RAM.
nonisolated struct MappedFile: Sendable {
    /// What identifies one version of a file on disk.
    nonisolated struct Signature: Equatable, Sendable {
        let size: Int
        let modified: Date
    }

    let url: URL
    let data: Data
    /// The file as it was when mapped; `nil` for in-memory data.
    let signature: Signature?

    init(url: URL) throws(AppError) {
        let signature = Self.signature(of: url)
        do {
            data = try Data(contentsOf: url, options: .alwaysMapped)
        } catch {
            throw AppError.from(error, url: url, fallback: AppError.readFailed)
        }
        self.url = url
        self.signature = signature
    }

    /// For tests: bytes already in memory.
    init(url: URL, data: Data) {
        self.url = url
        self.data = data
        signature = nil
    }

    /// Whether the file on disk is no longer the one that was mapped. Callers stop using the mapping when
    /// this turns true, so the viewer never shows stale text. (POSIX says touching a mapped page past the
    /// end of a file cut short raises SIGBUS; on macOS 26 with APFS that was not reproduced, see below.)
    var hasChangedOnDisk: Bool {
        guard let signature else { return false }
        return Self.signature(of: url) != signature
    }

    static func signature(of url: URL) -> Signature? {
        var url = url
        url.removeAllCachedResourceValues() // URLs cache resource values; this must ask the disk
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize,
              let modified = values.contentModificationDate
        else { return nil }
        return Signature(size: size, modified: modified)
    }

    var count: Int { data.count }

    /// Runs `body` on the bytes; it keeps the error type `body` throws.
    func withBytes<Value, Failure: Error>(_ body: (UnsafeBufferPointer<UInt8>) throws(Failure) -> Value) throws(Failure) -> Value {
        let outcome = data.withUnsafeBytes { raw in
            Result { () throws(Failure) -> Value in try body(raw.bindMemory(to: UInt8.self)) }
        }
        return try outcome.get()
    }

    /// Bytes in `range`, clamped to the file.
    func bytes(in range: Range<Int>) -> Data {
        let clamped = range.clamped(to: 0..<count)
        return data.subdata(in: clamped)
    }

    /// The size of a file in bytes, or `nil` when it can't be read.
    static func size(of url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }
}
