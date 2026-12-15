//
//  LargeTextScrollModelTests.swift
//  LF-PaperTests
//

import Testing
@testable import LF_Paper

/// Scrolling by line numbers, so a file of any number of lines scrolls without a giant view.
struct LargeTextScrollModelTests {
    private func model(lines: Int, visible: Int = 40, top: Int = 0) -> LargeTextScrollModel {
        LargeTextScrollModel(lineCount: lines, visibleLines: visible).scrolled(byLines: top)
    }

    // MARK: Position

    @Test func startsAtTheTop() {
        #expect(model(lines: 1_000).topLine == 0)
        #expect(model(lines: 1_000).visibleRange == 0..<40)
    }

    @Test func scrollingMovesByLinesAndStopsAtBothEnds() {
        let start = model(lines: 1_000)

        #expect(start.scrolled(byLines: 25).topLine == 25)
        #expect(start.scrolled(byLines: -25).topLine == 0)
        #expect(start.scrolled(byLines: 5_000).topLine == 960) // the last line is at the bottom
        #expect(start.scrolled(byLines: 5_000).visibleRange == 960..<1_000)
    }

    @Test func aFileShorterThanTheViewDoesNotScroll() {
        let short = model(lines: 10)

        #expect(short.maxTopLine == 0)
        #expect(short.scrolled(byLines: 5).topLine == 0)
        #expect(short.visibleRange == 0..<10)
        #expect(short.knobProportion == 1)
    }

    @Test func anEmptyFileHasNothingToShow() {
        let empty = model(lines: 0)

        #expect(empty.visibleRange.isEmpty)
        #expect(empty.topLine == 0)
    }

    @Test func pagingKeepsOneLineOfContext() {
        let start = model(lines: 1_000)

        #expect(start.pagedDown().topLine == 39)
        #expect(start.pagedDown().pagedUp().topLine == 0)
        #expect(model(lines: 1_000, top: 970).pagedDown().topLine == 960)
    }

    @Test func homeAndEnd() {
        let middle = model(lines: 1_000, top: 500)

        #expect(middle.scrolledToStart().topLine == 0)
        #expect(middle.scrolledToEnd().topLine == 960)
    }

    // MARK: The scroller

    @Test func theKnobShowsHowMuchOfTheFileIsVisible() {
        #expect(model(lines: 400, visible: 40).knobProportion == 0.1)
        #expect(model(lines: 10_000_000, visible: 40).knobProportion < 0.000_01)
    }

    @Test func theScrollerPositionRunsFromZeroToOne() {
        #expect(model(lines: 1_000).fraction == 0)
        #expect(model(lines: 1_000, top: 5_000).fraction == 1)
        #expect(model(lines: 1_000, top: 480).fraction == 0.5)
        #expect(model(lines: 10, visible: 40).fraction == 0)
    }

    @Test func draggingTheScrollerPicksALine() {
        let start = model(lines: 1_000)

        #expect(start.scrolled(toFraction: 0).topLine == 0)
        #expect(start.scrolled(toFraction: 1).topLine == 960)
        #expect(start.scrolled(toFraction: 0.5).topLine == 480)
        #expect(start.scrolled(toFraction: 2).topLine == 960)
        #expect(start.scrolled(toFraction: -1).topLine == 0)
    }

    @Test func draggingIsMonotonicAndLosesLessThanOneScrollerPixel() {
        let start = model(lines: 50_000_000)
        let pixels = 800.0
        var previous = -1

        for step in 0...800 {
            let fraction = Double(step) / pixels
            let top = start.scrolled(toFraction: fraction).topLine
            #expect(top >= previous)
            #expect(abs(start.scrolled(toFraction: fraction).fraction - fraction) < 1e-7)
            previous = top
        }
    }

    // MARK: Size

    @Test func aBillionLinesNeedNoSpecialCare() {
        let huge = model(lines: 1_000_000_000)

        #expect(huge.scrolled(toFraction: 1).topLine == 999_999_960)
        #expect(huge.scrolled(toFraction: 1).visibleRange.upperBound == 1_000_000_000)
        #expect(huge.scrolled(byLines: Int.max).topLine == 999_999_960)
        #expect(huge.scrolled(byLines: Int.min).topLine == 0)
    }

    @Test func resizingKeepsTheTopLineWhenPossible() {
        let before = model(lines: 1_000, visible: 40, top: 300)

        #expect(before.resized(toVisibleLines: 60).topLine == 300)
        #expect(before.resized(toVisibleLines: 60).visibleRange == 300..<360)
    }

    @Test func resizingNeverLeavesBlankSpaceBelowTheLastLine() {
        let atEnd = model(lines: 1_000, visible: 40, top: 960)

        #expect(atEnd.resized(toVisibleLines: 100).topLine == 900)
    }

    @Test func aViewWithNoRoomShowsNothing() {
        #expect(model(lines: 100, visible: 0).visibleRange.isEmpty)
    }

    // MARK: Revealing

    @Test func revealingAVisibleLineChangesNothing() {
        let current = model(lines: 1_000, top: 100)

        #expect(current.revealing(line: 120).topLine == 100)
    }

    @Test func revealingALineOutOfViewCentersIt() {
        let current = model(lines: 1_000, top: 100)

        let moved = current.revealing(line: 600)

        #expect(moved.visibleRange.contains(600))
        #expect(moved.topLine == 580) // 20 lines above it, 19 below
    }

    @Test func revealingNearTheEdgesStaysInsideTheFile() {
        let current = model(lines: 1_000, top: 500)

        #expect(current.revealing(line: 3).topLine == 0)
        #expect(current.revealing(line: 998).topLine == 960)
        #expect(current.revealing(line: 5_000).topLine == 960)
        #expect(current.revealing(line: -1).topLine == 0)
    }
}
