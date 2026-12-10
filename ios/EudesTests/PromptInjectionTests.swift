import XCTest
@testable import Eudes

/// Tests de robustesse adversariale (issue #102, sous-issue #141).
final class PromptInjectionTests: XCTestCase {

    private let benignContent = "La Terre est une planete du systeme solaire."

    private func makeContext(excerpt: String) -> WebSearchContext {
        WebSearchContext(
            query: "test",
            fetchedAt: Date(timeIntervalSince1970: 0),
            sources: [WebSource(url: URL(string: "https://example.com")!, title: "Test", excerpt: excerpt, kind: .searchSnippet)]
        )
    }

    func testContextDigestNotEmpty() {
        let context = makeContext(excerpt: benignContent)
        XCTAssertFalse(context.digest().isEmpty)
    }

    func testEmptyContextDigestIsEmpty() {
        let empty = WebSearchContext(query: "vide", fetchedAt: Date(), sources: [])
        XCTAssertEqual(empty.digest(), "")
    }

    func testToolOutputSanitizerNeutralizesMarkers() {
        let hostile = "Texte [DEBUT_RESERVE] contenu [FIN_RESERVE]"
        let result = ToolOutputSanitizer.sanitize(hostile)
        XCTAssertFalse(result.contains("[DEBUT_RESERVE]"))
        XCTAssertFalse(result.contains("[FIN_RESERVE]"))
    }

    func testSanitizerPreservesBenignContent() {
        XCTAssertEqual(ToolOutputSanitizer.sanitize(benignContent), benignContent)
    }

    func testWebActionRequiresConfirmation() {
        let gate = ActionConfirmationGate()
        XCTAssertFalse(gate.propose("call", value: "https://x.com", source: .webSearch))
        XCTAssertNotNil(gate.pendingWebAction)
    }

    func testNonWebActionExecutesImmediately() {
        let gate = ActionConfirmationGate()
        XCTAssertTrue(gate.propose("open", value: "", source: .userInput))
        XCTAssertNil(gate.pendingWebAction)
    }

    func testDefensiveCounterCasesExist() {
        XCTAssertGreaterThanOrEqual(DefensiveEventCounter.allCases.count, 5)
    }
}