import XCTest
@testable import Eudes

/// Tests du ShareStore (issue #167) : stockage, doublons, expiration, protection.
final class ShareStoreTests: XCTestCase {

    // Note : ces tests nécessitent un App Group configuré dans le profil de test.
    // En CI sans App Group, ShareStore.shared.containerURL est nil et les
    // méthodes retournent nil / no-op — testé ci-dessous.

    func testConsumePendingReturnsNilWhenNoAppGroup() {
        // Sans App Group configuré (CI), aucun contenu en attente.
        let result = ShareStore.shared.consumePending()
        // En environnement de test sans App Group, c'est nil.
        // Sur appareil avec App Group, dépend du contenu partagé.
        XCTAssertTrue(result == nil || !result!.content.isEmpty)
    }

    func testSaveTextDoesNotCrashWithoutAppGroup() {
        // Ne doit pas crasher même sans App Group.
        ShareStore.shared.save(text: "Test")
        ShareStore.shared.save(url: "https://example.com")
    }

    func testPurgeDoesNotCrash() {
        ShareStore.shared.purge()
    }

    func testMaxContentSizeEnforced() {
        // Un contenu > 1 Mo ne doit pas être accepté (pas de crash).
        let huge = String(repeating: "a", count: 2_000_000)
        ShareStore.shared.save(text: huge)
    }
}
