//
//  CSVTableTests.swift
//  LF-PaperTests
//

import Foundation
import Testing
@testable import LF_Paper

/// A CSV file as a table to show, kept small however big the file is.
struct CSVTableTests {
    @Test func theFirstRowIsTheHeader() throws {
        let table = try CSVTable.parse("name,age\nAda,36\nGrace,45\n")

        #expect(table.header == ["name", "age"])
        #expect(table.rows == [["Ada", "36"], ["Grace", "45"]])
        #expect(table.totalRows == 2)
        #expect(!table.isTruncated)
    }

    @Test func quotedFieldsKeepTheirCommasAndLineBreaks() throws {
        let table = try CSVTable.parse("a,b\n\"x, y\",\"line\none\"\n")

        #expect(table.rows == [["x, y", "line\none"]])
    }

    @Test func shortRowsArePaddedAndLongRowsWidenTheTable() throws {
        let table = try CSVTable.parse("a,b\n1\n1,2,3\n")

        #expect(table.columnCount == 3)
        #expect(table.header == ["a", "b", ""])
        #expect(table.rows == [["1", "", ""], ["1", "2", "3"]])
    }

    @Test func anEmptyFileIsAnEmptyTable() throws {
        let table = try CSVTable.parse("")

        #expect(table.header.isEmpty)
        #expect(table.rows.isEmpty)
        #expect(table.columnCount == 0)
    }

    @Test func aHeaderOnlyFileHasNoRows() throws {
        let table = try CSVTable.parse("a,b\n")

        #expect(table.header == ["a", "b"])
        #expect(table.rows.isEmpty)
    }

    @Test func onlyTheFirstRowsAreKeptAndTheTotalIsReported() throws {
        let csv = "n\n" + (1...(CSVTable.maximumRows + 500)).map(String.init).joined(separator: "\n")

        let table = try CSVTable.parse(csv)

        #expect(table.rows.count == CSVTable.maximumRows)
        #expect(table.rows.last == ["\(CSVTable.maximumRows)"])
        #expect(table.totalRows == CSVTable.maximumRows + 500)
        #expect(table.isTruncated)
    }

    @Test func onlyTheFirstColumnsAreKept() throws {
        let wide = (1...(CSVTable.maximumColumns + 20)).map { "c\($0)" }.joined(separator: ",")

        let table = try CSVTable.parse(wide + "\n" + wide)

        #expect(table.columnCount == CSVTable.maximumColumns)
        #expect(table.rows[0].count == CSVTable.maximumColumns)
        #expect(table.totalColumns == CSVTable.maximumColumns + 20)
        #expect(table.isTruncated)
    }

    @Test func aFieldThatIsNeverClosedIsAnError() {
        #expect(throws: ConversionError.self) { try CSVTable.parse("a,b\n\"oops,1\n") }
    }
}
