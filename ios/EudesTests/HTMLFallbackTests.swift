import XCTest
@testable import Eudes

final class HTMLFallbackTests: XCTestCase {

    // MARK: - Conversion tableaux HTML → Markdown

    func testConvertSimpleTable() {
        let html = "<table><tr><th>Nom</th><th>Âge</th></tr><tr><td>Alice</td><td>30</td></tr></table>"
        let result = HTMLFallback.convertTablesToMarkdown(html)
        XCTAssertNotNil(result)
        XCTAssertTrue(result!.contains("| Nom | Âge |"))
        XCTAssertTrue(result!.contains("| --- | --- |"))
        XCTAssertTrue(result!.contains("| Alice | 30 |"))
    }

    func testConvertTableWithTheadTbody() {
        let html = "<table><thead><tr><th>A</th></tr></thead><tbody><tr><td>1</td></tr></tbody></table>"
        let result = HTMLFallback.convertTablesToMarkdown(html)
        XCTAssertNotNil(result)
        XCTAssertTrue(result!.contains("| A |"))
        XCTAssertTrue(result!.contains("| 1 |"))
    }

    func testNoTableReturnsNil() {
        XCTAssertNil(HTMLFallback.convertTablesToMarkdown("<div>hello</div>"))
        XCTAssertNil(HTMLFallback.convertTablesToMarkdown("plain text"))
    }

    func testTableStripsInnerTags() {
        let html = "<table><tr><td><strong>gras</strong></td></tr></table>"
        let result = HTMLFallback.convertTablesToMarkdown(html)
        XCTAssertNotNil(result)
        XCTAssertTrue(result!.contains("| gras |"))
        XCTAssertFalse(result!.contains("<strong>"))
    }

    func testTableDecodesEntities() {
        let html = "<table><tr><td>A &amp; B &lt; C</td></tr></table>"
        let result = HTMLFallback.convertTablesToMarkdown(html)
        XCTAssertNotNil(result)
        XCTAssertTrue(result!.contains("A & B < C"))
    }

    func testMalformedTableReturnsNil() {
        // table sans fermeture
        XCTAssertNil(HTMLFallback.convertTablesToMarkdown("<table><tr><td>incomplet"))
    }

    func testMultipleTables() {
        let html = "<table><tr><td>1</td></tr></table> texte <table><tr><td>2</td></tr></table>"
        let result = HTMLFallback.convertTablesToMarkdown(html)
        XCTAssertNotNil(result)
        // Au moins une conversion (la première table trouvée)
        XCTAssertTrue(result!.contains("| 1 |") || result!.contains("| 2 |"))
    }

    // MARK: - Parsing brut

    func testParseHTMLTableDirectly() {
        let html = "<table><tr><th>H1</th><th>H2</th></tr><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table>"
        let md = HTMLFallback.parseHTMLTable(html)
        XCTAssertNotNil(md)
        let lines = md!.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 4) // header + separator + 2 rows
        XCTAssertTrue(lines[0].contains("| H1 | H2 |"))
        XCTAssertTrue(lines[1].contains("---"))
        XCTAssertTrue(lines[2].contains("| a | b |"))
        XCTAssertTrue(lines[3].contains("| c | d |"))
    }
}
