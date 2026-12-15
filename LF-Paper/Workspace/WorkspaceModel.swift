//
//  WorkspaceModel.swift
//  LF-Paper
//

import AppKit
import Observation
import os

/// State for one workspace window: the open folder, its lazily loaded tree,
/// the selection, the open files (tabs) and the scratchpad.
///
/// Split by concern: the folder tree and file operations (`+Files`), the tab session
/// (`+TabSession`), the scratchpad (`+Scratchpad`) and the open document (`+Document`).
/// The pure logic lives in value types (`FolderTree`, `DocumentTabs`, `TabSession`,
/// `TabSelectionMemory`); the model coordinates them.
@Observable
final class WorkspaceModel {
    /// Something that would throw away unsaved changes and so waits for a decision first.
    enum PendingAction: Equatable {
        /// Closing these tabs, all or none: asked about once however many have unsaved changes.
        case closeTabs([UUID])
        case openFolder(URL)
    }

    enum UnsavedChangesDecision {
        case save
        case discard
        case cancel
    }

    static let logger = Logger(subsystem: "AppWork.LF-Paper", category: "Workspace")
    /// How many recently opened files Quick Open remembers.
    private static let recentFilesLimit = 50

    // Internal rather than private only so the model's extensions in other files can update
    // them; views and tests use the API below (`tabs`, `document`, `children(of:)`, …).

    /// The open folder and its loaded subfolders.
    var folderTree: FolderTree = .empty
    var openTabs: DocumentTabs = .empty {
        didSet {
            json.documentDidChange(document)
            // Typing also changes the tabs; only the list and the active tab are remembered.
            if !isSwitchingFolders,
               oldValue.documents.map(\.url) != openTabs.documents.map(\.url) || oldValue.active?.url != openTabs.active?.url {
                saveTabSession()
            }
        }
    }
    /// The latest editor selection of each open tab, for the tab session.
    @ObservationIgnored var selectionMemory: TabSelectionMemory = .empty
    /// How many times a file was searched for long lines: for tests, to show typing doesn't repeat it.
    @ObservationIgnored var longLineScanCount = 0
    /// Whether each document has a very long line, remembered with the text length it was checked at.
    @ObservationIgnored var longLineChecks: [UUID: (length: Int, hasLongLine: Bool)] = [:]
    /// Documents whose "Format this file?" offer was turned down.
    var declinedFormatOffers: Set<UUID> = []
    @ObservationIgnored let fileService: any FileService
    @ObservationIgnored let tabSessions: TabSessionStore

    let scratchpad = ScratchpadState()
    /// The JSON preview tab: pasted JSON and its tree, never saved.
    let jsonPreview = JSONPreviewState()
    /// Every file that could be text under the folder, for Quick Open and Search in Folder.
    private(set) var fileIndex: [IndexedFile] = []
    /// The indexing in progress; tests await it.
    @ObservationIgnored private(set) var indexTask: Task<Void, Never>?
    /// Files opened in this window, newest first.
    private(set) var recentFiles: [URL] = []
    var isQuickOpenPresented = false
    /// A JSON file too large for the editor, for the view to open in the large-file viewer.
    var largeJSONRequest: URL?
    /// Any other text file too large for the editor, for the view to open in the large-text viewer.
    var largeTextRequest: URL?
    /// The file chosen in the sidebar that holds data, not text: the editor shows a placeholder for it.
    private(set) var unopenableFile: URL?
    var sidebarMode: SidebarMode = .files
    /// Changes whenever Search in Folder should take keyboard focus.
    private(set) var searchFocusRequest: UUID?
    /// Changes whenever the sidebar should be shown (the path bar showed an item in it).
    private(set) var sidebarRevealRequest: UUID?
    let search = FolderSearchSession()
    /// Replace All over the search results.
    let replace = ReplaceSession()
    /// The Generate Swift Model sheet, while it's open.
    var swiftModelGenerator: SwiftModelSession?
    /// Where the editor and the Markdown preview scroll to follow each other.
    let scrollSync = ScrollSync()
    /// The headings of the Markdown file, for the Outline sidebar.
    let outline = OutlineSession()
    /// The open JSON file checked against its schema.
    let schema = SchemaSession()
    /// Validation and tree for the open document when it's JSON.
    let json = JSONSession()
    /// The latest request for the editor to select and show a range (a JSON error or tree value).
    private(set) var revealRequest: RevealRequest?
    private(set) var pendingAction: PendingAction?
    var selection: URL? {
        didSet {
            if selection != oldValue { selectionDidChange() }
        }
    }
    var showsHiddenFiles = false {
        didSet {
            if showsHiddenFiles != oldValue { reloadAll() }
        }
    }
    var isFolderPickerPresented = false
    var editorLayout: EditorLayout = .split
    var presentedError: AppError?

    @ObservationIgnored private let autosave = AutosaveScheduler()
    @ObservationIgnored private let bookmarkStore: BookmarkStore
    @ObservationIgnored private let recentFolders: RecentFolders
    @ObservationIgnored private let watchesFileSystem: Bool
    @ObservationIgnored private var rootAccess: SecurityScopedAccess?
    @ObservationIgnored private var watcher: FileWatcher?
    /// Set while one folder's tabs are swapped for another's, so neither session is overwritten.
    @ObservationIgnored private var isSwitchingFolders = false

    init(
        fileService: any FileService = LocalFileService(),
        bookmarkStore: BookmarkStore = BookmarkStore(),
        recentFolders: RecentFolders = .shared,
        tabSessions: TabSessionStore? = nil,
        watchesFileSystem: Bool = true
    ) {
        self.fileService = fileService
        self.bookmarkStore = bookmarkStore
        self.recentFolders = recentFolders
        // Next to the folder bookmarks by default, so tests with their own settings keep sessions there too.
        self.tabSessions = tabSessions ?? TabSessionStore(defaults: bookmarkStore.defaults)
        self.watchesFileSystem = watchesFileSystem
    }

    var rootURL: URL? { folderTree.root }

    /// JSON files bigger than this (in bytes) open in the large-file viewer instead of a tab.
    var largeFileThreshold: Int { AppSettings.largeFileThreshold(in: bookmarkStore.defaults) }

    /// The open files, in tab order.
    var tabs: [OpenDocument] { openTabs.documents }

    /// The file in the active tab; `nil` while the scratchpad or the JSON preview is showing.
    var document: OpenDocument? { isScratchpadActive || isJSONPreviewActive ? nil : openTabs.active }

    /// Everything the editor keeps an undo history for: the open files, the scratchpad and the JSON preview.
    var editorDocumentIDs: Set<UUID> { Set(tabs.map(\.id)).union([scratchpadID, jsonPreview.id]) }

    /// Whether any tab has unsaved changes.
    var hasUnsavedChanges: Bool { openTabs.hasUnsavedChanges }

    var activeTabHasUnsavedChanges: Bool {
        document.map { openTabs.hasUnsavedChanges($0.id) } ?? false
    }

    /// The active file was deleted on disk while it had unsaved changes. Saving recreates it.
    var isDocumentMissingOnDisk: Bool {
        document.map { openTabs.missingOnDisk.contains($0.id) } ?? false
    }

    func hasUnsavedChanges(inTab id: UUID) -> Bool {
        openTabs.hasUnsavedChanges(id)
    }

    /// Open files with unsaved changes, in tab order.
    var unsavedDocuments: [OpenDocument] {
        tabs.filter { openTabs.hasUnsavedChanges($0.id) }
    }

    /// The files the pending prompt is about.
    var pendingActionDocuments: [OpenDocument] {
        switch pendingAction {
        case .closeTabs(let ids): openTabs.unsavedDocuments(among: Set(ids))
        case .openFolder: unsavedDocuments
        case nil: []
        }
    }

    /// How long to wait after typing stops before saving automatically; `nil` turns autosave off.
    var autosaveDelay: Duration? {
        get { autosave.delay }
        set { autosave.delay = newValue }
    }

    /// The pending autosave; tests await it.
    var autosaveTask: Task<Void, Never>? { autosave.task }

    // MARK: Opening

    func openFolder(_ url: URL) {
        guard !hasUnsavedChanges else {
            pendingAction = .openFolder(url)
            return
        }
        performOpenFolder(url)
    }

    func handleFolderPickerResult(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url):
            openFolder(url)
        case .failure(let error):
            Self.logger.error("Folder picker failed: \(error.localizedDescription)")
        }
    }

    /// Reopens the folder from the last launch, if it still exists.
    func restoreLastFolder() {
        guard rootURL == nil, let url = bookmarkStore.restore() else { return }
        performOpenFolder(url)
        if rootURL == nil {
            bookmarkStore.clear()
        }
    }

    // MARK: Unsaved changes

    func resolvePendingAction(_ decision: UnsavedChangesDecision) {
        guard let action = pendingAction else { return }
        pendingAction = nil
        switch (decision, action) {
        case (.save, .closeTabs(let ids)):
            let unsaved = openTabs.unsavedDocuments(among: Set(ids))
            // Stops at the first file that can't be saved, and then closes nothing.
            if unsaved.allSatisfy({ save($0.id) }) { removeTabs(Set(ids)) }
        case (.save, .openFolder(let url)):
            if saveAll() { performOpenFolder(url) }
        case (.discard, .closeTabs(let ids)):
            removeTabs(Set(ids))
        case (.discard, .openFolder(let url)):
            discardUnsavedChanges()
            performOpenFolder(url)
        case (.cancel, _):
            break
        }
    }

    /// Reverts every tab to its saved text; tabs whose file is gone, or was never saved, are closed.
    func discardUnsavedChanges() {
        for id in openTabs.missingOnDisk.union(tabs.filter(\.isNew).map(\.id)) {
            openTabs = openTabs.closing(id)
        }
        for document in tabs where document.isDirty {
            openTabs = openTabs.replacing(document.reverted())
        }
    }

    // MARK: Tabs

    func activateTab(_ id: UUID) {
        setScratchpadActive(false)
        openTabs = openTabs.activating(id)
        document.map { noteOpened($0.url) }
        syncSelectionWithActiveTab()
        revealPendingSelection()
    }

    func activateNextTab() {
        openTabs.neighbour(offset: 1).map(activateTab)
    }

    func activatePreviousTab() {
        openTabs.neighbour(offset: -1).map(activateTab)
    }

    /// Closes a tab, first asking about unsaved changes.
    func closeTab(_ id: UUID) {
        closeTabs([id])
    }

    /// Closes several tabs, first asking once about the ones with unsaved changes. Ids that aren't open
    /// are ignored; nothing happens if none is.
    func closeTabs(_ ids: [UUID]) {
        let requested = Set(ids)
        let open = openTabs.documents.filter { requested.contains($0.id) }
        guard !open.isEmpty else { return }
        guard openTabs.unsavedDocuments(among: requested).isEmpty else {
            pendingAction = .closeTabs(open.map(\.id))
            return
        }
        removeTabs(requested)
    }

    func closeActiveTab() {
        document.map { closeTab($0.id) }
    }

    /// Opens `text` in a new, unsaved tab next to `source`, named `baseName` (or like `source`)
    /// with another extension.
    func openNewFile(_ text: String, fileExtension: String, nextTo source: URL, baseName: String? = nil) {
        let folder = source.deletingLastPathComponent()
        let taken = Set(children(of: folder).map(\.name) + tabs.filter { $0.url.deletingLastPathComponent().refersToSameFile(as: folder) }.map(\.url.lastPathComponent))
        let base = baseName ?? source.deletingPathExtension().lastPathComponent
        let name = FileNaming.uniqueName(base: base, fileExtension: fileExtension, existing: taken)
        setScratchpadActive(false)
        openTabs = openTabs.opening(.newFile(at: folder.appending(path: name, directoryHint: .notDirectory), text: text))
        syncSelectionWithActiveTab() // so choosing the source file in the sidebar switches back to it
    }

    /// Asks the window to show the sidebar if it's hidden.
    func requestSidebar() {
        sidebarRevealRequest = UUID()
    }

    /// Edit › Find in Folder (⇧⌘F): shows the search in the sidebar and focuses its field.
    func showFolderSearch() {
        sidebarMode = .search
        searchFocusRequest = UUID()
    }

    /// Re-lists every supported file under the folder in the background.
    func refreshFileIndex() {
        indexTask?.cancel()
        guard let rootURL else {
            fileIndex = []
            return
        }
        let includeHidden = showsHiddenFiles
        indexTask = Task { [weak self] in
            let files = await Self.index(rootURL, includeHidden: includeHidden)
            guard let self, !Task.isCancelled, self.rootURL == rootURL else { return }
            self.fileIndex = files
        }
    }

    @concurrent
    private static func index(_ root: URL, includeHidden: Bool) async -> [IndexedFile] {
        FileIndexer.index(root: root, includeHidden: includeHidden)
    }

    // MARK: Editing and saving

    func updateDocumentText(_ text: String) {
        guard let document else { return }
        updateText(ofTab: document.id, to: text)
    }

    /// Edits any tab's text, as typing in it would (Replace All edits tabs that aren't showing).
    func updateText(ofTab id: UUID, to text: String) {
        guard let document = openTabs.document(withID: id) else { return }
        openTabs = openTabs.replacing(document.editing(text))
        autosave.schedule { [weak self] in self?.autosaveEditedTabs() }
    }

    /// Asks the editor to select `range` and scroll to it. Each call is a new request.
    func reveal(_ range: NSRange, focusesEditor: Bool, highlights: Bool = true) {
        revealRequest = RevealRequest(range: range, focusesEditor: focusesEditor, highlights: highlights)
    }

    /// Writes the active tab's unsaved changes. Returns `false` (and presents the error) if the write failed.
    @discardableResult
    func save() -> Bool {
        document.map { save($0.id) } ?? true
    }

    /// Writes every tab with unsaved changes, stopping at the first failure.
    @discardableResult
    func saveAll() -> Bool {
        unsavedDocuments.allSatisfy { save($0.id) }
    }

    private func save(_ id: UUID) -> Bool {
        guard let document = openTabs.document(withID: id), openTabs.hasUnsavedChanges(id) else { return true }
        do throws(AppError) {
            try fileService.write(document.text, encoding: document.encoding, to: document.url)
            openTabs = openTabs.replacing(document.markingSaved()).marking(id, missingOnDisk: false)
            if document.isNew { reloadAll() } // show the new file in the sidebar
            return true
        } catch {
            present(error)
            return false
        }
    }

    // MARK: Shared with the extensions

    /// Highlights the active tab's file in the sidebar (or nothing when no tab is open).
    func syncSelectionWithActiveTab() {
        let url = document.map { item(at: $0.url)?.url ?? $0.url }
        if selection != url { selection = url }
    }

    /// Shows or hides the scratchpad, telling the JSON session the visible document changed.
    func setScratchpadActive(_ isActive: Bool) {
        setPinnedTabs(scratchpad: isActive, jsonPreview: false)
    }

    /// Shows or hides the JSON preview tab; like the scratchpad it replaces the file tab on screen.
    func setJSONPreviewActive(_ isActive: Bool) {
        setPinnedTabs(scratchpad: false, jsonPreview: isActive)
    }

    private func setPinnedTabs(scratchpad isScratchpadActive: Bool, jsonPreview isJSONPreviewActive: Bool) {
        guard scratchpad.isActive != isScratchpadActive || jsonPreview.isActive != isJSONPreviewActive else { return }
        scratchpad.isActive = isScratchpadActive
        jsonPreview.isActive = isJSONPreviewActive
        json.documentDidChange(document)
    }

    func present(_ error: AppError) {
        Self.logger.error("Workspace operation failed: \(String(describing: error))")
        presentedError = error
    }

    // MARK: Private

    private func performOpenFolder(_ url: URL) {
        saveTabSession() // the folder being left, with its latest selections
        let access = SecurityScopedAccess(url: url)
        let items: [FileItem]
        do throws(AppError) {
            items = try fileService.contents(of: url, includeHidden: showsHiddenFiles)
        } catch {
            present(error)
            return
        }
        rootAccess = access
        isSwitchingFolders = true
        folderTree = .opening(url, items: items)
        openTabs = .empty
        selectionMemory = .empty
        selection = nil
        restoreTabSession(for: url)
        isSwitchingFolders = false
        fileIndex = []
        recentFiles = []
        search.reset()
        replace.reset()
        refreshFileIndex()
        remember(url)
        startWatching(url)
    }

    /// Saves every edited tab autosave may write, once typing has paused.
    private func autosaveEditedTabs() {
        for id in AutosaveScheduler.documentsToSave(in: openTabs) {
            _ = save(id)
        }
    }

    private func removeTabs(_ ids: Set<UUID>) {
        openTabs = openTabs.closing(ids)
        syncSelectionWithActiveTab()
    }

    /// Opening a file shows its tab, adding one if it isn't open yet.
    private func selectionDidChange() {
        unopenableFile = nil
        guard let selection,
              let item = item(at: selection),
              !item.isFolder
        else { return }
        if let viewer = largeFileViewer(for: item.url) {
            switch viewer {
            case .json: largeJSONRequest = item.url
            case .text: largeTextRequest = item.url
            }
            // Point the sidebar back at the open tab, so choosing this file again opens the viewer again.
            syncSelectionWithActiveTab()
            return
        }
        if let probe = try? FileProbe.probe(item.url), probe.content == .binary {
            unopenableFile = item.url
            return
        }
        setScratchpadActive(false)
        if let open = openTabs.document(at: item.url) {
            openTabs = openTabs.activating(open.id)
        } else {
            openFile(at: item.url)
        }
        document.map { noteOpened($0.url) }
        revealPendingSelection()
    }

    private func noteOpened(_ url: URL) {
        let others = recentFiles.filter { !$0.refersToSameFile(as: url) }
        recentFiles = Array(([url] + others).prefix(Self.recentFilesLimit))
    }

    private func openFile(at url: URL) {
        do throws(AppError) {
            let decoded = try fileService.readDocument(url)
            openTabs = openTabs.opening(OpenDocument(url: url, text: decoded.text, encoding: decoded.encoding))
        } catch {
            present(error)
        }
    }

    private func remember(_ folder: URL) {
        recentFolders.add(folder)
        do throws(AppError) {
            try bookmarkStore.save(folder)
        } catch {
            Self.logger.error("Could not remember folder for next launch: \(String(describing: error))")
        }
    }

    private func startWatching(_ folder: URL) {
        guard watchesFileSystem else { return }
        watcher = FileWatcher(url: folder) { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.reloadAll() }
        }
        if watcher == nil {
            Self.logger.error("Could not watch the folder for outside changes")
        }
    }
}
