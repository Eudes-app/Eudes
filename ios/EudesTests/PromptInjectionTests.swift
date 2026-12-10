import XCTest
@testable import Eudes

/// Tests de robustesse adversariale - corpus de base (issue #102, sous-issue #141).
/// Les tests avances (sanitizer, confirmation, compteurs) seront ajoutes apres integration.
final class PromptInjectionTests: XCTestCase {

    func testWebSearchContextDigestEmpty() {
        let empty = WebSearchContext(query: "vide", fetchedAt: Date(), sources: [])
        XCTAssertEqual(empty.digest(), "")
    }

    func testWebSearchContextDigestWithSource() {
        let source = WebSource(
            url: URL(string: "https://example.com")!
            title: "Test",
            excerpt: "Contenu de test",
            kind: .searchSnippet
        )
        let context = WebSearchContext(query: "test", fetchedAt: Date(), sources: [source])
        XCTAssertFalse(context.digest().isEmpty)
    }

    func testWebSourceKinds() {
        XCTAssertEqual(WebSource.Kind.allCases.count, 2)
        XCTAssertTrue(WebSource.Kind.allCases.contains(.searchSnippet))
        XCTAssertTrue(WebSource.Kind.allCases.contains(.page))
    }
}