//
//  LargeTextCanvasTests.swift
//  LF-PaperTests
//

import AppKit
import Testing
@testable import LF_Paper

/// The canvas that draws a huge file: it works on the lines in view, takes scrolling input, and draws hits.
@MainActor
struct LargeTextCanvasTests {
    private static let size = NSSize(width: 600, height: 300)

    // MARK: Helpers

    private func document(_ text: String) throws -> LargeTextDocument {
        let file = MappedFile(url: URL(filePath: "/tmp/big.log"), data: Data(text.utf8))
        let index = try file.withBytes { bytes throws(LargeTextError) in try LargeTextIndex.build(bytes: bytes) }
        return LargeTextDocument(file: file, index: index)
    }

    private func numberedDocument(lines: Int) throws -> LargeTextDocument {
        try document((0..<lines).map { "line \($0)\n" }.joined())
    }

    private func canvas(_ document: LargeTextDocument, size: NSSize = LargeTextCanvasTests.size) -> LargeTextCanvas {
        let canvas = LargeTextCanvas(frame: NSRect(origin: .zero, size: size))
        canvas.setDocument(document)
        canvas.needsLayout = true
        canvas.layoutSubtreeIfNeeded()
        return canvas
    }

    private func render(_ canvas: LargeTextCanvas, appearance: NSAppearance.Name) throws -> NSBitmapImageRep {
        canvas.appearance = NSAppearance(named: appearance)
        let bitmap = try #require(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        return bitmap
    }

    private func key(_ special: Int, command: Bool = false) throws -> NSEvent {
        let character = String(UnicodeScalar(special).map(Character.init) ?? " ")
        return try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: command ? [.command] : [], timestamp: 0, windowNumber: 0,
            context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: 0
        ))
    }

    private func wheel(pixels: Int32, horizontal: Int32 = 0) throws -> NSEvent {
        let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: pixels, wheel2: horizontal, wheel3: 0))
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        return try #require(NSEvent(cgEvent: event))
    }

    // MARK: Only what is in view

    @Test func aMillionLinesDecodeOnlyTheLinesInView() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000_000))

        #expect(canvas.lines.count == canvas.scroll.visibleLines)
        #expect(canvas.lines.count > 10 && canvas.lines.count < 60)
        #expect(canvas.lines.first?.number == 1)
        #expect(canvas.lines.first?.text == "line 0")
    }

    @Test func scrollingByLinesShowsThoseLines() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000_000))

        canvas.scroll(byLines: 1_000)

        #expect(canvas.lines.first?.number == 1_001)
        #expect(canvas.lines.first?.text == "line 1000")
        #expect(canvas.lines.count == canvas.scroll.visibleLines)
    }

    @Test func theScrollerFractionPicksTheMiddleOfTheFile() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000_000))

        canvas.scroll(toFraction: 0.5)

        let top = try #require(canvas.lines.first?.number)
        #expect(abs(top - 500_000) < 100)
    }

    @Test func theEndShowsTheLastLineAtTheBottom() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000_000))

        canvas.scrollToEnd()

        #expect(canvas.lines.last?.number == 1_000_000)
        #expect(canvas.lines.last?.text == "line 999999")
    }

    @Test func aShortFileFitsAndDoesNotScroll() throws {
        let canvas = canvas(try numberedDocument(lines: 3))

        canvas.scroll(byLines: 10)

        #expect(canvas.lines.map(\.number) == [1, 2, 3])
    }

    @Test func aTallerViewShowsMoreLinesFromTheSameTop() throws {
        let canvas = canvas(try numberedDocument(lines: 10_000))
        canvas.scroll(byLines: 500)
        let before = canvas.lines.count

        canvas.frame.size.height = 600
        canvas.layoutSubtreeIfNeeded()

        #expect(canvas.lines.count > before)
        #expect(canvas.lines.first?.number == 501)
    }

    @Test func anEmptyFileDrawsNothing() throws {
        let canvas = canvas(try document(""))

        #expect(canvas.lines.isEmpty)
    }

    @Test func theVisibleTextIsGivenToVoiceOver() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000))

        #expect((canvas.accessibilityValue() as? String)?.hasPrefix("line 0\nline 1\nline 2") == true)

        canvas.scroll(byLines: 500)
        #expect((canvas.accessibilityValue() as? String)?.hasPrefix("line 500\nline 501") == true)
    }

    @Test func changesAreReportedSoTheScrollersCanFollow() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000))
        var reports = 0
        canvas.onChange = { reports += 1 }

        canvas.scroll(byLines: 10)

        #expect(reports == 1)
    }

    // MARK: Input

    @Test func theArrowKeysMoveByOneLineAndPagesKeepOneLineOfContext() throws {
        let canvas = canvas(try numberedDocument(lines: 10_000))

        canvas.keyDown(with: try key(NSDownArrowFunctionKey))
        #expect(canvas.scroll.topLine == 1)

        canvas.keyDown(with: try key(NSPageDownFunctionKey))
        #expect(canvas.scroll.topLine == 1 + canvas.scroll.visibleLines - 1)

        canvas.keyDown(with: try key(NSPageUpFunctionKey))
        #expect(canvas.scroll.topLine == 1)

        canvas.keyDown(with: try key(NSUpArrowFunctionKey))
        #expect(canvas.scroll.topLine == 0)
    }

    @Test func commandArrowsAndHomeEndJumpToTheEnds() throws {
        let canvas = canvas(try numberedDocument(lines: 10_000))

        canvas.keyDown(with: try key(NSDownArrowFunctionKey, command: true))
        #expect(canvas.scroll.topLine == canvas.scroll.maxTopLine)

        canvas.keyDown(with: try key(NSHomeFunctionKey))
        #expect(canvas.scroll.topLine == 0)

        canvas.keyDown(with: try key(NSEndFunctionKey))
        #expect(canvas.scroll.topLine == canvas.scroll.maxTopLine)
    }

    @Test func theTrackpadScrollsByWholeLinesAndKeepsTheRemainder() throws {
        let canvas = canvas(try numberedDocument(lines: 10_000))
        canvas.scroll(byLines: 100)
        let row = Int32(canvas.rowHeight)

        canvas.scrollWheel(with: try wheel(pixels: row * 3)) // fingers down: earlier lines
        #expect(canvas.scroll.topLine == 97)

        canvas.scrollWheel(with: try wheel(pixels: -row / 2))
        #expect(canvas.scroll.topLine == 97) // half a line is remembered, not lost
        canvas.scrollWheel(with: try wheel(pixels: -(row - row / 2)))
        #expect(canvas.scroll.topLine == 98)
    }

    // MARK: Long lines

    @Test func aHugeLineIsCutAndScrollsSideways() throws {
        let canvas = canvas(try document(String(repeating: "y", count: 5_000_000)))

        let line = try #require(canvas.lines.first)
        #expect(line.text.utf8.count == LargeTextDocument.maximumDisplayedBytes)
        #expect(canvas.contentWidth > canvas.textAreaWidth)
        #expect(canvas.contentWidth < 100_000) // sized by the cut text, not by 5 MB

        canvas.scrollSideways(byPoints: 1_000_000)
        #expect(canvas.leftOffset == canvas.maximumLeftOffset)

        canvas.scrollSideways(toFraction: 0)
        #expect(canvas.leftOffset == 0)
        canvas.scrollSideways(byPoints: -50)
        #expect(canvas.leftOffset == 0)
    }

    @Test func shortLinesDoNotScrollSideways() throws {
        let canvas = canvas(try numberedDocument(lines: 100))

        canvas.scrollSideways(byPoints: 500)

        #expect(canvas.leftOffset == 0)
        #expect(canvas.maximumLeftOffset == 0)
    }

    // MARK: Revealing

    @Test func revealingALineFarAwayBringsItIntoView() throws {
        let canvas = canvas(try numberedDocument(lines: 1_000_000))

        canvas.reveal(line: 500_000, highlight: nil)

        #expect(canvas.lines.contains { $0.number == 500_001 })
    }

    @Test func revealingAHitFarToTheRightScrollsSidewaysToIt() throws {
        let canvas = canvas(try document(String(repeating: "x", count: 600) + "NEEDLE\nsecond"))
        #expect(canvas.leftOffset == 0)

        canvas.reveal(line: 0, highlight: 600..<606)

        #expect(canvas.leftOffset > 0)
        #expect(canvas.leftOffset <= 600 * canvas.characterWidth)
    }

    @Test func revealingAHitAlreadyInViewLeavesTheSidewaysPositionAlone() throws {
        let canvas = canvas(try document("a NEEDLE here\n"))

        canvas.reveal(line: 0, highlight: 2..<8)

        #expect(canvas.leftOffset == 0)
    }

    // MARK: Hits

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func hitsAreDrawnOnTheLinesTheyAreIn(appearance: NSAppearance.Name) throws {
        let canvas = canvas(try document("alpha\nneedle one\nbeta\nneedle two\n"))
        let plain = try render(canvas, appearance: appearance)
        canvas.setHits([6, 22], length: 6, current: 0)

        let marked = try render(canvas, appearance: appearance)

        #expect(Self.hitPixels(in: marked) > 100)
        #expect(Self.hitPixels(in: plain) == 0)
    }

    @Test func hitsOutsideTheLinesInViewAreNotDrawn() throws {
        let canvas = canvas(try numberedDocument(lines: 100_000))
        let farAway = try #require(canvas.document).file.count - 10
        canvas.setHits([farAway], length: 4, current: 0)

        let bitmap = try render(canvas, appearance: .aqua)

        #expect(Self.hitPixels(in: bitmap) == 0)
    }

    // MARK: Drawing

    @Test(arguments: [NSAppearance.Name.darkAqua, .aqua])
    func linesAndTheirNumbersAreDrawnInBothAppearances(appearance: NSAppearance.Name) throws {
        let canvas = canvas(try numberedDocument(lines: 1_000))
        let empty = LargeTextCanvas(frame: NSRect(origin: .zero, size: Self.size))

        let drawn = try render(canvas, appearance: appearance)
        let blank = try render(empty, appearance: appearance)
        try OffscreenRenderer.attach(drawn, named: "large-text-\(appearance.rawValue)")

        let isDark = appearance == .darkAqua
        func contentPixels(_ bitmap: NSBitmapImageRep) -> Int {
            PixelCounter.count(in: bitmap) { isDark ? $0 > 0.5 : $0 < 0.5 }
        }
        #expect(contentPixels(drawn) > contentPixels(blank) + 200)
    }

    /// Orange-ish pixels: the colour hits are marked with, which nothing else in the canvas uses.
    private static func hitPixels(in bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if color.redComponent - color.blueComponent > 0.25, color.greenComponent - color.blueComponent > 0.1 { count += 1 }
            }
        }
        return count
    }
}

// MARK: - The scrollers

@MainActor
struct LargeTextLinesContainerTests {
    private func container(lines: Int) throws -> LargeTextLinesContainer {
        let text = (0..<lines).map { "line \($0)\n" }.joined()
        let file = MappedFile(url: URL(filePath: "/tmp/big.log"), data: Data(text.utf8))
        let index = try file.withBytes { bytes throws(LargeTextError) in try LargeTextIndex.build(bytes: bytes) }
        let container = LargeTextLinesContainer(frame: NSRect(x: 0, y: 0, width: 615, height: 315))
        container.canvas.setDocument(LargeTextDocument(file: file, index: index))
        container.needsLayout = true
        container.layoutSubtreeIfNeeded()
        return container
    }

    @Test func theVerticalKnobShowsHowMuchOfTheFileIsInView() throws {
        let container = try container(lines: 1_000_000)

        #expect(container.verticalScroller.isEnabled)
        #expect(container.verticalScroller.knobProportion < 0.001)
        #expect(container.verticalScroller.doubleValue == 0)
    }

    @Test func theKnobFollowsScrolling() throws {
        let container = try container(lines: 1_000_000)

        container.canvas.scroll(toFraction: 0.25)

        #expect(abs(container.verticalScroller.doubleValue - 0.25) < 0.001)
        container.canvas.scrollToEnd()
        #expect(container.verticalScroller.doubleValue == 1)
    }

    @Test func aShortFileHasNothingToScroll() throws {
        let container = try container(lines: 3)

        #expect(!container.verticalScroller.isEnabled)
        #expect(container.verticalScroller.knobProportion == 1)
        #expect(!container.horizontalScroller.isEnabled)
    }

    @Test func theCanvasLeavesRoomForTheScrollers() throws {
        let container = try container(lines: 100)

        #expect(container.canvas.frame.maxX < container.bounds.width)
        #expect(container.canvas.frame.maxY < container.bounds.height)
        #expect(container.verticalScroller.frame.minX >= container.canvas.frame.maxX)
        #expect(container.horizontalScroller.frame.minY >= container.canvas.frame.maxY)
    }
}
