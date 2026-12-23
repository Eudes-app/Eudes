import XCTest
@testable import Eudes

/// Tests du contrat de partage (issue #167).
/// Le ShareStore lui-même vit dans la Share Extension (ios/EudesShareExtension/) ;
/// ces tests valident le contrat de sérialisation attendu par l'app principale.
final class ShareStoreTests: XCTestCase {

    /// Contrat attendu : un payload de partage est un JSON avec kind, content, createdAt.
    private struct SharedPayload: Codable {
        var kind: String
        var content: String
        var createdAt: Date
    }

    func testPayloadCodableRoundTrip() throws {
        let payload = SharedPayload(kind: "text", content: "Bonjour", createdAt: Date(timeIntervalSince1970: 1234567890))
        let encoded = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(SharedPayload.self, from: encoded)
        XCTAssertEqual(decoded.kind, "text")
        XCTAssertEqual(decoded.content, "Bonjour")
    }

    func testPayloadRejectsInvalidJSON() {
        let invalid = "not json".data(using: .utf8)!
        XCTAssertThrowsError(try JSONDecoder().decode(SharedPayload.self, from: invalid))
    }

    func testPayloadKinds() {
        // Deux kinds supportés par le MVP : text et url.
        let kinds = ["text", "url"]
        for kind in kinds {
            let payload = SharedPayload(kind: kind, content: "test", createdAt: Date())
            XCTAssertNoThrow(try JSONEncoder().encode(payload))
        }
    }
}
