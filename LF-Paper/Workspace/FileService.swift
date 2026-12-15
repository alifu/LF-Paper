//
//  FileService.swift
//  LF-Paper
//

import Foundation

/// File-system operations used by the workspace. Every failure is reported as an `AppError`.
nonisolated protocol FileService: Sendable {
    /// Folders first, then every file, each group in Finder order.
    func contents(of folder: URL, includeHidden: Bool) throws(AppError) -> [FileItem]
    /// The file's text, in whatever encoding it was written. Refuses binary files.
    func read(_ file: URL) throws(AppError) -> String
    /// The file's text and the encoding to save it back in. Refuses binary files.
    func readDocument(_ file: URL) throws(AppError) -> DecodedText
    /// Writes `text` as UTF-8: for files the app creates.
    func write(_ text: String, to file: URL) throws(AppError)
    /// Writes `text` in `encoding`, so a file keeps the bytes it had. Throws `unrepresentableText`
    /// (and leaves the file alone) if the encoding can't hold the text.
    func write(_ text: String, encoding: TextEncoding, to file: URL) throws(AppError)
    func createFile(named name: String, in folder: URL) throws(AppError) -> URL
    func createFolder(named name: String, in folder: URL) throws(AppError) -> URL
    /// Returns the item's new URL.
    func rename(_ item: URL, to newName: String) throws(AppError) -> URL
    func moveToTrash(_ item: URL) throws(AppError)
    func exists(_ item: URL) -> Bool
}
