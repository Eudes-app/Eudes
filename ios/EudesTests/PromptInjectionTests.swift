import XCTest
@testable import Eudes

/// Tests de robustesse adversariale (issue #102, sous-issue #141).
final class PromptInjectionTests: XCTestCase {

    func testWebSearchContextEmptyDigest() {
        let empty = WebSearchContext(query: "vide", fetchedAt: Date(), sources: [])
        XCTAssertEqual(empty.digest(), "")
    }

    func testWebSearchContextWithSourceHasDigest() {
        let source = WebSource(
            url: URL(string: "https://example.com")!
            , title: "Test"
            , excerpt: "Contenu de test"
            , kind: .searchSnippet
        )
        let ctx = WebSearchContext(query: "q", fetchedAt: Date(), sources: [source])
        XCTAssertFalse(ctx.digest().isEmpty)
    }
}