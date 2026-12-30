import XCTest
@testable import MoEKit

final class MarkdownTableTests: XCTestCase {
    func testParsesAlignedEscapedAndCodePipeTables() throws {
        let lines = [
            "| Name | Status | Value |",
            "| :--- | :---: | ---: |",
            "| Alpha \\| One | `a|b` | 10 |",
            "| Beta | Done |",
            "After paragraph",
        ]
        let parsed = try XCTUnwrap(MarkdownTable.parse(lines: lines, startingAt: 0))
        XCTAssertEqual(parsed.nextIndex, 4)
        XCTAssertEqual(parsed.table.headers, ["Name", "Status", "Value"])
        XCTAssertEqual(parsed.table.alignments, [.leading, .center, .trailing])
        XCTAssertEqual(parsed.table.rows, [
            ["Alpha | One", "`a|b`", "10"],
            ["Beta", "Done", ""],
        ])
        XCTAssertEqual(parsed.table.filteredRows(matching: "beta"), [["Beta", "Done", ""]])
        XCTAssertEqual(parsed.table.filteredRows(matching: "  ").count, 2)
    }

    func testParsesWithoutOuterPipesAndExportsCSVAndMarkdown() throws {
        let lines = [
            "Col A | Col B",
            "--- | ---: ",
            "\"quoted\", val | 2",
        ]
        let parsed = try XCTUnwrap(MarkdownTable.parse(lines: lines, startingAt: 0))
        XCTAssertEqual(parsed.table.headers, ["Col A", "Col B"])
        XCTAssertEqual(parsed.table.alignments, [.leading, .trailing])
        XCTAssertEqual(
            parsed.table.csv,
            "Col A,Col B\n\"\"\"quoted\"\", val\",2"
        )
        XCTAssertEqual(
            parsed.table.markdown,
            "| Col A | Col B |\n| --- | ---: |\n| \"quoted\", val | 2 |"
        )
    }

    func testSinglePipeLineIsNotATable() {
        XCTAssertNil(MarkdownTable.parse(lines: ["| just one line |"], startingAt: 0))
        XCTAssertNil(MarkdownTable.parse(lines: ["| a | b |", "| not | separator |"], startingAt: 0))
    }
}
