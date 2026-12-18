import XCTest
@testable import Eudes

@MainActor
final class QuickControlIntentsTests: XCTestCase {
    func testControlIdentifiersAreDistinctAndStable() {
        let kinds = [
            QuickControlKind.voice,
            QuickControlKind.newConversation,
            QuickControlKind.persona
        ]
        XCTAssertEqual(Set(kinds).count, 3)
        XCTAssertEqual(QuickControlKind.voice, "fr.eudes.control.voice")
        XCTAssertEqual(QuickControlKind.newConversation, "fr.eudes.control.new-conversation")
        XCTAssertEqual(QuickControlKind.persona, "fr.eudes.control.persona")
    }

    func testIntentExecutionPoliciesMatchPrivacyRules() {
        XCTAssertFalse(ToggleEudesVoiceControlIntent.openAppWhenRun)
        XCTAssertEqual(ToggleEudesVoiceControlIntent.authenticationPolicy, .alwaysAllowed)
        XCTAssertTrue(OpenNewConversationIntent.openAppWhenRun)
        XCTAssertTrue(OpenPersonaConversationIntent.openAppWhenRun)
    }

    func testOpenFromQuickControlStartsNewConversationAndSelectsPersonaCaseInsensitively() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes.qc.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "eudes.qc.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppStore(storageDirectory: dir, defaults: defaults)
        let persona = Persona(name: "Rédacteur", instruction: "Réponds avec clarté.")
        XCTAssertTrue(store.savePersona(persona, activate: false))

        store.openFromQuickControl(personaName: "  redacteur  ", preloadLocalModel: false)

        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.activePersona?.id, persona.id)
        XCTAssertNil(store.quickControlLoadingModelName)
    }

    func testOpenFromQuickControlIgnoresUnknownPersonaGracefully() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes.qc.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "eudes.qc.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppStore(storageDirectory: dir, defaults: defaults)
        store.openFromQuickControl(personaName: "Inconnu", preloadLocalModel: false)

        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertNil(store.quickControlLoadingModelName)
    }
}
