//
//  LargeTextScrollModel.swift
//  LF-Paper
//

import Foundation

/// Which lines a viewer shows, counted in lines rather than points.
///
/// A scroll view sized by points breaks down on a big file: a million lines at 16 points is 16 million
/// points, past where the coordinates stay exact. Here the position is a line number, the scroller maps
/// its 0…1 position onto lines, and nothing is ever as tall as the file. Every operation is O(1), and the
/// arithmetic cannot overflow however large the request.
///
/// Immutable: each change returns a new value.
nonisolated struct LargeTextScrollModel: Equatable, Sendable {
    let lineCount: Int
    /// How many whole lines fit in the view.
    let visibleLines: Int
    /// The first line shown, counted from 0.
    let topLine: Int

    init(lineCount: Int, visibleLines: Int) {
        self.init(lineCount: max(0, lineCount), visibleLines: max(0, visibleLines), topLine: 0)
    }

    private init(lineCount: Int, visibleLines: Int, topLine: Int) {
        self.lineCount = lineCount
        self.visibleLines = visibleLines
        self.topLine = min(max(0, topLine), max(0, lineCount - visibleLines))
    }

    /// The highest line that can be at the top: the last line is then at the bottom, with no blank space.
    var maxTopLine: Int { max(0, lineCount - visibleLines) }

    var visibleRange: Range<Int> {
        topLine..<max(topLine, min(lineCount, topLine + visibleLines))
    }

    // MARK: The scroller

    /// How much of the file the knob should cover, 1 when everything fits.
    var knobProportion: Double {
        lineCount == 0 ? 1 : min(1, Double(visibleLines) / Double(lineCount))
    }

    /// The scroller position, 0 at the top and 1 at the bottom.
    var fraction: Double {
        maxTopLine == 0 ? 0 : Double(topLine) / Double(maxTopLine)
    }

    func scrolled(toFraction fraction: Double) -> LargeTextScrollModel {
        let clamped = min(max(0, fraction), 1)
        return at(topLine: Int((clamped * Double(maxTopLine)).rounded()))
    }

    // MARK: Moving

    func scrolled(byLines delta: Int) -> LargeTextScrollModel {
        let (sum, overflowed) = topLine.addingReportingOverflow(delta)
        return at(topLine: overflowed ? (delta > 0 ? Int.max : 0) : sum)
    }

    /// A page down keeps one line of context, like most viewers.
    func pagedDown() -> LargeTextScrollModel {
        scrolled(byLines: max(1, visibleLines - 1))
    }

    func pagedUp() -> LargeTextScrollModel {
        scrolled(byLines: -max(1, visibleLines - 1))
    }

    func scrolledToStart() -> LargeTextScrollModel {
        at(topLine: 0)
    }

    func scrolledToEnd() -> LargeTextScrollModel {
        at(topLine: maxTopLine)
    }

    /// The same position in a view that fits `visibleLines` lines.
    func resized(toVisibleLines visibleLines: Int) -> LargeTextScrollModel {
        LargeTextScrollModel(lineCount: lineCount, visibleLines: visibleLines, topLine: topLine)
    }

    /// Makes `line` visible: unchanged if it already is, otherwise centered (as far as the file's ends allow).
    func revealing(line: Int) -> LargeTextScrollModel {
        guard lineCount > 0 else { return self }
        let target = min(max(0, line), lineCount - 1)
        guard !visibleRange.contains(target) else { return self }
        return at(topLine: target - visibleLines / 2)
    }

    private func at(topLine: Int) -> LargeTextScrollModel {
        LargeTextScrollModel(lineCount: lineCount, visibleLines: visibleLines, topLine: topLine)
    }
}
