//
//  PreviewSearch.swift
//  LF-Paper
//

import Foundation

/// What to look for in the preview.
nonisolated struct PreviewFindQuery: Equatable, Sendable {
    let text: String
    let isCaseSensitive: Bool
}

/// How many matches the preview shows, and which one is current (0-based).
nonisolated struct PreviewFindResult: Equatable, Sendable {
    let count: Int
    let current: Int?

    static let none = PreviewFindResult(count: 0, current: nil)

    /// "3 of 17", "3 of 10,000+" when the search stopped at the limit, or "No matches".
    var label: String {
        guard count > 0, let current else { return "No matches" }
        let total = count >= PreviewSearch.matchLimit ? "\(count.formatted())+" : "\(count)"
        return "\(current + 1) of \(total)"
    }
}

/// The find script, installed in the app's own script world (the page can't see or call it).
///
/// A search joins the text of every text node under `#content` (so a match may span inline tags
/// like `**bold**`), with a separator between blocks (paragraphs, list items, cells…) so no match
/// runs from one block into the next. It finds matches with a literal regular expression, then wraps
/// each piece of a match in `<mark class="lf-find">`. Matches are wrapped from last to first while
/// one cursor walks back through the text nodes, so splitting a node never moves the offsets of
/// matches still to be wrapped, and each node is visited a bounded number of times.
///
/// Cost for T characters in K text nodes and M matches: search O(T + K + M), next/previous O(1),
/// clear O(M).
nonisolated enum PreviewSearch {
    /// More matches than this aren't highlighted; the count stops here too.
    static let matchLimit = 10_000

    static let script = """
        window.lfFind = (() => {
            const limit = \(matchLimit);
            const separator = '\\u0000';
            const blocks = new Set(['P', 'LI', 'TD', 'TH', 'H1', 'H2', 'H3', 'H4', 'H5', 'H6', 'PRE',
                'BLOCKQUOTE', 'DT', 'DD', 'DIV', 'ARTICLE', 'TABLE', 'TR', 'UL', 'OL', 'FIGCAPTION']);
            let matches = [];
            let current = -1;

            const state = () => ({ count: matches.length, current: current });

            function clear() {
                const parents = new Set();
                for (const pieces of matches) {
                    for (const mark of pieces) {
                        const parent = mark.parentNode;
                        if (!parent) { continue; }
                        mark.replaceWith(...mark.childNodes);
                        parents.add(parent);
                    }
                }
                parents.forEach(parent => parent.normalize());
                matches = [];
                current = -1;
            }

            function textNodes(root) {
                const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
                    acceptNode: node => {
                        const tag = node.parentNode && node.parentNode.nodeName;
                        return tag === 'SCRIPT' || tag === 'STYLE'
                            ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
                    }
                });
                const nodes = [];
                for (let node = walker.nextNode(); node; node = walker.nextNode()) { nodes.push(node); }
                return nodes;
            }

            function ranges(text, query, caseSensitive) {
                const escaped = query.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
                const expression = new RegExp(escaped, caseSensitive ? 'g' : 'gi');
                const found = [];
                let match;
                while (found.length < limit && (match = expression.exec(text)) !== null) {
                    found.push([match.index, match.index + match[0].length]);
                }
                return found;
            }

            function blockOf(node, root) {
                let element = node.parentNode;
                while (element && element !== root && !blocks.has(element.nodeName)) { element = element.parentNode; }
                return element;
            }

            /// Wraps the match `start..<end`, looking back from node `last` (the last one it can touch).
            function wrap(nodes, starts, last, start, end) {
                const pieces = [];
                for (let index = last; index >= 0; index--) {
                    const nodeStart = starts[index];
                    const node = nodes[index];
                    const nodeEnd = nodeStart + node.data.length;
                    if (nodeEnd <= start) { break; }
                    if (nodeStart >= end) { continue; }
                    const from = Math.max(start, nodeStart) - nodeStart;
                    const to = Math.min(end, nodeEnd) - nodeStart;
                    if (to < node.data.length) { node.splitText(to); }
                    const middle = from > 0 ? node.splitText(from) : node;
                    const mark = document.createElement('mark');
                    mark.className = 'lf-find';
                    middle.replaceWith(mark);
                    mark.appendChild(middle);
                    pieces.unshift(mark);
                }
                return pieces;
            }

            function select(index, reveal) {
                if (current >= 0 && current < matches.length) {
                    matches[current].forEach(mark => mark.classList.remove('lf-find-current'));
                }
                current = matches.length === 0 ? -1 : index;
                if (current < 0) { return state(); }
                matches[current].forEach(mark => mark.classList.add('lf-find-current'));
                if (reveal) { matches[current][0].scrollIntoView({ block: 'center' }); }
                return state();
            }

            function search(query, caseSensitive, preferred, reveal) {
                clear();
                const root = document.getElementById('content');
                if (!root || !query) { return state(); }
                const nodes = textNodes(root);
                const starts = [];
                const parts = [];
                let length = 0;
                let lastBlock;
                for (const node of nodes) {
                    const block = blockOf(node, root);
                    if (parts.length > 0 && block !== lastBlock) { parts.push(separator); length += 1; }
                    lastBlock = block;
                    starts.push(length);
                    parts.push(node.data);
                    length += node.data.length;
                }
                const found = ranges(parts.join(''), query.split(separator).join(''), caseSensitive);
                const wrapped = [];
                let last = nodes.length - 1;
                for (let index = found.length - 1; index >= 0; index--) {
                    const [start, end] = found[index];
                    while (last > 0 && starts[last] >= end) { last--; }
                    wrapped.push(wrap(nodes, starts, last, start, end));
                }
                matches = wrapped.reverse();
                return select(Math.min(Math.max(preferred, 0), matches.length - 1), reveal);
            }

            function step(delta) {
                if (matches.length === 0) { return state(); }
                return select((current + delta + matches.length) % matches.length, true);
            }

            return { search, clear: () => { clear(); return state(); }, step };
        })();
        """

    /// Reads the `{count, current}` object the script returns.
    static func result(from value: Any?) -> PreviewFindResult {
        guard let fields = value as? [String: Any],
              let count = (fields["count"] as? NSNumber)?.intValue,
              count > 0,
              let current = (fields["current"] as? NSNumber)?.intValue,
              current >= 0, current < count
        else { return .none }
        return PreviewFindResult(count: count, current: current)
    }
}
