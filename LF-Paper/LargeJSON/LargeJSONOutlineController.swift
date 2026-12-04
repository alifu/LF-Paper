//
//  LargeJSONOutlineController.swift
//  LF-Paper
//

import AppKit

/// One row of the large-file tree: a value, or a group of up to 1,000 of a big container's children.
///
/// `NSOutlineView` reads every child of an item when it expands it, so a container with more than
/// 1,000 children shows one group row per 1,000 instead (`[0 … 999]`, `[1000 … 1999]`, …). Expanding
/// a 10-million-item array then makes 10,000 cheap rows, and each group reads its 1,000 values only
/// when it is expanded.
final class LargeJSONOutlineItem: NSObject {
    static let pageSize = LargeJSONIndex.checkpointInterval

    /// The value, or for a group, the container it belongs to.
    let node: LargeJSONNode
    /// For a group: which children of `node` it holds.
    let group: Range<Int>?
    private let document: LargeJSONDocument
    private let owner: LargeJSONOutlineItem?
    /// Pages of children read so far, by page number. The outline needs each item to stay alive.
    private var pages: [Int: [LargeJSONOutlineItem]] = [:]
    private var groups: [Int: LargeJSONOutlineItem] = [:]

    init(node: LargeJSONNode, document: LargeJSONDocument) {
        self.node = node
        self.document = document
        group = nil
        owner = nil
    }

    private init(group: Range<Int>, of owner: LargeJSONOutlineItem) {
        node = owner.node
        document = owner.document
        self.group = group
        self.owner = owner
    }

    var isGroup: Bool { group != nil }

    /// Whether the children come in groups of 1,000.
    private var isGrouped: Bool { group == nil && node.childCount > Self.pageSize }

    var isExpandable: Bool { isGroup || node.isExpandable }

    var numberOfChildren: Int {
        if let group { return group.count }
        return isGrouped ? (node.childCount + Self.pageSize - 1) / Self.pageSize : node.childCount
    }

    /// The row shown at `index` under this one.
    func child(at index: Int) -> LargeJSONOutlineItem {
        if let group, let owner {
            return owner.value(at: group.lowerBound + index)
        }
        guard isGrouped else { return value(at: index) }
        if let existing = groups[index] { return existing }
        let start = index * Self.pageSize
        let item = LargeJSONOutlineItem(group: start..<min(start + Self.pageSize, node.childCount), of: self)
        groups[index] = item
        return item
    }

    /// The path of rows from this item down to child `ordinal` (through its group, if any).
    func rows(toChild ordinal: Int) -> [LargeJSONOutlineItem] {
        guard isGrouped else { return [value(at: ordinal)] }
        let group = child(at: ordinal / Self.pageSize)
        return [group, value(at: ordinal)]
    }

    /// Child `ordinal` of the container, reading its page of 1,000 the first time. O(1,000) then O(1).
    private func value(at ordinal: Int) -> LargeJSONOutlineItem {
        let page = ordinal / Self.pageSize
        if let items = pages[page] {
            return items[ordinal % Self.pageSize]
        }
        let start = page * Self.pageSize
        let items = document.children(of: node, in: start..<(start + Self.pageSize))
            .map { LargeJSONOutlineItem(node: $0, document: document) }
        pages[page] = items
        return items[ordinal % Self.pageSize]
    }

    /// "[1000 … 1999]" for a group, else the node's own title.
    var title: String {
        guard let group else { return node.title }
        return "[\(group.lowerBound) … \(group.upperBound - 1)]"
    }

    var summary: String {
        guard let group else { return node.summary }
        return "\(group.count) \(node.kind == .object ? "keys" : "items")"
    }
}

/// The large-file tree: an `NSOutlineView` whose rows come straight from the index. Expanding
/// a value reads at most 1,000 children (big containers are grouped), so it stays O(1,000).
final class LargeJSONOutlineController: NSObject {
    private static let columnID = NSUserInterfaceItemIdentifier("LargeJSONTreeColumn")
    private static let cellID = NSUserInterfaceItemIdentifier("LargeJSONTreeCell")
    private static let rowHeight: CGFloat = 22

    let scrollView = NSScrollView()
    let outlineView = NSOutlineView()
    var onSelect: (LargeJSONNode) -> Void = { _ in }
    var pasteboard = NSPasteboard.general

    private var root: LargeJSONOutlineItem?
    private weak var shownDocument: LargeJSONDocument?
    private var lastRevealID: UUID?
    private var isRevealing = false

    override init() {
        super.init()
        let column = NSTableColumn(identifier: Self.columnID)
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.setAccessibilityIdentifier("large-json-tree")
        outlineView.style = .plain
        outlineView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outlineView.rowHeight = Self.rowHeight
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.menu = makeMenu()

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
    }

    /// Shows a document's tree with its top level open. Does nothing for the document already shown.
    func show(_ document: LargeJSONDocument?) {
        guard document !== shownDocument else { return }
        shownDocument = document
        root = document.map { LargeJSONOutlineItem(node: $0.root, document: $0) }
        outlineView.reloadData()
        if let root {
            outlineView.expandItem(root)
        }
    }

    /// Opens the rows along `steps` and selects the last one, once per request id.
    func reveal(_ steps: [LargeJSONStep], id: UUID) {
        guard id != lastRevealID, let root else { return }
        lastRevealID = id
        isRevealing = true
        defer { isRevealing = false }
        var item = root
        for step in steps {
            guard step.ordinal < item.node.childCount else { break }
            for row in item.rows(toChild: step.ordinal) {
                outlineView.expandItem(item)
                item = row
            }
        }
        let row = outlineView.row(forItem: item)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes([row], byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
    }

    func copyPath(row: Int) {
        copy(row: row) { $0.path.description }
    }

    func copyKey(row: Int) {
        copy(row: row) { $0.title }
    }

    private func copy(row: Int, _ text: (LargeJSONNode) -> String) {
        guard let item = outlineView.item(atRow: row) as? LargeJSONOutlineItem, !item.isGroup else { return }
        let node = item.node
        pasteboard.clearContents()
        pasteboard.setString(text(node), forType: .string)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let path = NSMenuItem(title: "Copy Path", action: #selector(copyPathFromMenu), keyEquivalent: "")
        let key = NSMenuItem(title: "Copy Key", action: #selector(copyKeyFromMenu), keyEquivalent: "")
        for item in [path, key] {
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    @objc private func copyPathFromMenu() {
        copyPath(row: outlineView.clickedRow)
    }

    @objc private func copyKeyFromMenu() {
        copyKey(row: outlineView.clickedRow)
    }
}

extension LargeJSONOutlineController: NSOutlineViewDataSource {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let item = item as? LargeJSONOutlineItem else { return root == nil ? 0 : 1 }
        return item.numberOfChildren
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let item = item as? LargeJSONOutlineItem {
            return item.child(at: index)
        }
        guard let root else { preconditionFailure("The outline asked for a root row while none is shown") }
        return root
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? LargeJSONOutlineItem)?.isExpandable ?? false
    }
}

extension LargeJSONOutlineController: NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? LargeJSONOutlineItem else { return nil }
        let cell = outlineView.makeView(withIdentifier: Self.cellID, owner: self) as? JSONOutlineCellView
            ?? JSONOutlineCellView(identifier: Self.cellID)
        cell.configure(title: item.title, kind: item.node.kind, summary: item.summary)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isRevealing,
              let item = outlineView.item(atRow: outlineView.selectedRow) as? LargeJSONOutlineItem,
              !item.isGroup
        else { return }
        onSelect(item.node)
    }
}
