import XCTest
@testable import Eudes

/// Confirmation lors d'un changement de serveur dans une conversation (issue #231).
@MainActor
final class ServerSwitchConfirmationTests: XCTestCase {

    private struct Fixture {
        let directory: URL
        let suiteName: String
        let defaults: UserDefaults
        let server: ServerProfile
        let conversation: Conversation
        let store: AppStore

        func cleanUp() {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func messages() -> [ChatMessage] {
        [
            ChatMessage(role: .user, text: "Tu as une idée de tarte aux pommes simple ?"),
            ChatMessage(role: .assistant, text: "Oui : une tarte fine avec quatre pommes et une pâte feuilletée."),
            ChatMessage(role: .user, text: "Je peux la préparer la veille ?"),
            ChatMessage(role: .assistant, text: "Oui, garde-la au frais couverte et réchauffe-la dix minutes.")
        ]
    }

    @MainActor
    private func makeFixture(messages conversationMessages: [ChatMessage]?,
                             selected: Bool = true) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("eudes-server-switch-\(UUID().uuidString)")
        let suiteName = "eudes.server-switch.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let server = ServerProfile(name: "Serveur de l’atelier",
                                   baseURL: "http://192.168.1.20:11434/v1",
                                   model: "qwen3.5-27b",
                                   allowsHTTP: true)
        let conversation = Conversation(title: "Recette de tarte aux pommes",
                                        serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.qwen35_4b.id,
                                        messages: conversationMessages ?? messages())
        var data = AppData()
        data.servers = [server]
        data.conversations = [conversation]
        data.selectedConversationID = selected ? conversation.id : nil
        data.selectedServerID = ServerProfile.lfmTextID
        data.localModelID = LocalModelCatalog.qwen35_4b.id
        try PrivateStorage(directory: directory).save(data)
        let store = AppStore(
            storageDirectory: directory,
            defaults: defaults,
            appleAvailability: { .unsupportedOS },
            readKey: { _ in "" },
            isLocalModelInstalled: { model in
                model.id == LocalModelCatalog.qwen35_4b.id
                    || model.id == LocalModelCatalog.qwen35_08b.id
            }
        )
        return Fixture(directory: directory, suiteName: suiteName, defaults: defaults,
                       server: server, conversation: conversation, store: store)
    }

    @MainActor
    func testSelectingAnotherServerOnNonEmptyConversationOnlyOpensConfirmation() throws {
        let fixture = try makeFixture(messages: nil)
        defer { fixture.cleanUp() }
        let store = fixture.store
        let original = try XCTUnwrap(store.current)

        XCTAssertTrue(store.requestServerSelection(fixture.server.id))

        let pending = try XCTUnwrap(store.pendingServerChange)
        XCTAssertEqual(pending.target, .server(fixture.server.id))
        XCTAssertEqual(pending.messageCount, 4)
        XCTAssertEqual(pending.targetDescription, "Serveur de l’atelier (qwen3.5-27b)")
        XCTAssertEqual(pending.currentDescription, "Qwen3.5 4B (sur l’iPhone)")
        XCTAssertTrue(pending.message.contains("4 messages"))
        XCTAssertTrue(pending.message.contains("Serveur de l’atelier"))
        XCTAssertTrue(pending.message.contains("qwen3.5-27b"))
        XCTAssertTrue(pending.message.contains("tout son historique"))
        XCTAssertTrue(pending.message.contains("Nouvelle conversation"))

        // Aucun changement n'est appliqué avant la confirmation.
        XCTAssertEqual(store.current?.id, original.id)
        XCTAssertEqual(store.current?.serverID, ServerProfile.lfmTextID)
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_4b.id)
        XCTAssertEqual(store.current?.messages, original.messages)
        XCTAssertEqual(store.selectedServer?.id, ServerProfile.lfmTextID)
        XCTAssertEqual(store.data.selectedServerID, ServerProfile.lfmTextID)
        XCTAssertNil(store.serverSwitchNotice)
    }

    @MainActor
    func testNewConversationKeepsOldThreadOnOldServerAndStartsNewThreadWithNewServer() throws {
        let fixture = try makeFixture(messages: nil)
        defer { fixture.cleanUp() }
        let store = fixture.store
        let oldID = fixture.conversation.id

        XCTAssertTrue(store.requestServerSelection(fixture.server.id))
        XCTAssertTrue(store.confirmPendingServerChange(.newConversation))

        XCTAssertNil(store.pendingServerChange)
        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.selectedServer?.id, fixture.server.id)
        XCTAssertEqual(store.currentModel, "qwen3.5-27b")
        XCTAssertEqual(store.currentServerDisplayName, "Serveur de l’atelier")
        XCTAssertEqual(store.serverSummary(serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.qwen35_4b.id),
                       "Qwen3.5 4B · sur l’iPhone")
        XCTAssertEqual(store.serverSummary(serverID: fixture.server.id, model: "qwen3.5-27b"),
                       "Serveur de l’atelier · qwen3.5-27b")

        let notice = try XCTUnwrap(store.serverSwitchNotice)
        XCTAssertEqual(notice.kind, .newConversation)
        XCTAssertTrue(notice.message.contains("Nouveau fil"))
        XCTAssertTrue(notice.message.contains("Serveur de l’atelier (qwen3.5-27b)"))
        XCTAssertTrue(notice.message.contains("L’ancien fil reste dans l’historique avec Qwen3.5 4B"))

        let kept = try XCTUnwrap(store.data.conversations.first { $0.id == oldID })
        XCTAssertEqual(kept.serverID, ServerProfile.lfmTextID)
        XCTAssertEqual(kept.model, LocalModelCatalog.qwen35_4b.id)
        XCTAssertEqual(kept.messages.count, 4)
        XCTAssertEqual(kept.title, "Recette de tarte aux pommes")

        // Le lien de l'ancien fil avec l'ancien serveur survit au rechargement.
        let reopened = AppStore(storageDirectory: fixture.directory, defaults: fixture.defaults,
                                appleAvailability: { .unsupportedOS }, readKey: { _ in "" })
        let reloaded = try XCTUnwrap(reopened.data.conversations.first { $0.id == oldID })
        XCTAssertEqual(reloaded.serverID, ServerProfile.lfmTextID)
        XCTAssertEqual(reloaded.model, LocalModelCatalog.qwen35_4b.id)
        XCTAssertEqual(reloaded.messages.count, 4)
        XCTAssertEqual(reopened.data.selectedServerID, fixture.server.id)
        XCTAssertNil(reopened.data.selectedConversationID)
    }

    @MainActor
    func testContinueInThreadAppliesChangeAndExplainsHistoryTransfer() throws {
        let fixture = try makeFixture(messages: nil)
        defer { fixture.cleanUp() }
        let store = fixture.store
        let original = try XCTUnwrap(store.current)
        let originalMessages = original.messages

        XCTAssertTrue(store.requestServerSelection(fixture.server.id))
        XCTAssertTrue(store.confirmPendingServerChange(.continueInConversation))

        XCTAssertNil(store.pendingServerChange)
        let continued = try XCTUnwrap(store.current)
        XCTAssertEqual(continued.id, original.id)
        XCTAssertEqual(continued.serverID, fixture.server.id)
        XCTAssertEqual(continued.model, "qwen3.5-27b")
        XCTAssertEqual(continued.messages, originalMessages)
        XCTAssertEqual(store.selectedServer?.id, fixture.server.id)
        XCTAssertEqual(store.data.selectedServerID, fixture.server.id)

        let notice = try XCTUnwrap(store.serverSwitchNotice)
        XCTAssertEqual(notice.kind, .continuedHistory)
        XCTAssertEqual(notice.message,
                       "L’historique de cette conversation sera envoyé à Serveur de l’atelier (qwen3.5-27b) avec le prochain message.")
        XCTAssertTrue(notice.message.contains("historique"))
        XCTAssertTrue(notice.message.contains("envoyé"))

        let reopened = AppStore(storageDirectory: fixture.directory, defaults: fixture.defaults,
                                appleAvailability: { .unsupportedOS }, readKey: { _ in "" })
        let saved = try XCTUnwrap(reopened.data.conversations.first { $0.id == original.id })
        XCTAssertEqual(saved.serverID, fixture.server.id)
        XCTAssertEqual(saved.model, "qwen3.5-27b")
        XCTAssertEqual(saved.messages.count, 4)
    }

    @MainActor
    func testCancelLeavesConversationAndServerUnchanged() throws {
        let fixture = try makeFixture(messages: nil)
        defer { fixture.cleanUp() }
        let store = fixture.store
        let original = try XCTUnwrap(store.current)

        XCTAssertTrue(store.requestServerSelection(fixture.server.id))
        XCTAssertNotNil(store.pendingServerChange)
        store.cancelPendingServerChange()

        XCTAssertNil(store.pendingServerChange)
        XCTAssertEqual(store.current?.id, original.id)
        XCTAssertEqual(store.current?.serverID, ServerProfile.lfmTextID)
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_4b.id)
        XCTAssertEqual(store.current?.messages, original.messages)
        XCTAssertEqual(store.selectedServer?.id, ServerProfile.lfmTextID)
        XCTAssertNil(store.serverSwitchNotice)
    }

    @MainActor
    func testEmptyConversationChangesServerImmediatelyWithoutConfirmation() throws {
        let fixture = try makeFixture(messages: [])
        defer { fixture.cleanUp() }
        let store = fixture.store

        XCTAssertFalse(store.requestServerSelection(fixture.server.id))

        XCTAssertNil(store.pendingServerChange)
        XCTAssertNil(store.serverSwitchNotice)
        XCTAssertEqual(store.current?.serverID, fixture.server.id)
        XCTAssertEqual(store.current?.model, "qwen3.5-27b")
        XCTAssertEqual(store.selectedServer?.id, fixture.server.id)
        XCTAssertEqual(store.data.selectedServerID, fixture.server.id)
    }

    @MainActor
    func testBlankConversationChangesServerImmediatelyWithoutConfirmation() throws {
        let fixture = try makeFixture(messages: nil, selected: false)
        defer { fixture.cleanUp() }
        let store = fixture.store

        XCTAssertFalse(store.requestServerSelection(fixture.server.id))

        XCTAssertNil(store.pendingServerChange)
        XCTAssertNil(store.serverSwitchNotice)
        XCTAssertNil(store.current)
        XCTAssertEqual(store.selectedServer?.id, fixture.server.id)
        XCTAssertEqual(store.currentModel, "qwen3.5-27b")
        XCTAssertEqual(store.currentServerDisplayName, "Serveur de l’atelier")
        // L'ancien fil non sélectionné n'est pas modifié par le changement immédiat.
        let kept = try XCTUnwrap(store.data.conversations.first { $0.id == fixture.conversation.id })
        XCTAssertEqual(kept.serverID, ServerProfile.lfmTextID)
    }

    @MainActor
    func testLocalModelFromAnotherServerAsksConfirmation() throws {
        let fixture = try makeFixture(messages: nil)
        defer { fixture.cleanUp() }
        var data = fixture.store.data
        data.conversations[0].serverID = fixture.server.id
        data.conversations[0].model = "qwen3.5-27b"
        data.selectedServerID = fixture.server.id
        try PrivateStorage(directory: fixture.directory).save(data)
        let store = AppStore(
            storageDirectory: fixture.directory,
            defaults: fixture.defaults,
            appleAvailability: { .unsupportedOS },
            readKey: { _ in "" },
            isLocalModelInstalled: { model in
                model.id == LocalModelCatalog.qwen35_08b.id
                    || model.id == LocalModelCatalog.qwen35_4b.id
            }
        )

        XCTAssertTrue(store.requestLocalModelSelection(LocalModelCatalog.qwen35_08b.id))
        let pending = try XCTUnwrap(store.pendingServerChange)
        XCTAssertEqual(pending.target, .localModel(LocalModelCatalog.qwen35_08b.id))
        XCTAssertEqual(pending.targetDescription, "Qwen3.5 0,8B (sur l’iPhone)")
        XCTAssertEqual(pending.currentDescription, "Serveur de l’atelier (qwen3.5-27b)")
        XCTAssertEqual(store.current?.serverID, fixture.server.id)
        XCTAssertEqual(store.current?.model, "qwen3.5-27b")

        XCTAssertTrue(store.confirmPendingServerChange(.continueInConversation))
        XCTAssertNil(store.pendingServerChange)
        XCTAssertEqual(store.current?.serverID, ServerProfile.lfmTextID)
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_08b.id)
        XCTAssertEqual(store.selectedServer?.isLocalLFM, true)
        XCTAssertTrue(try XCTUnwrap(store.serverSwitchNotice).message.contains("Qwen3.5 0,8B (sur l’iPhone)"))
    }

    @MainActor
    func testAnotherLocalModelOnSameDeviceAppliesImmediately() throws {
        let fixture = try makeFixture(messages: nil)
        defer { fixture.cleanUp() }
        let store = fixture.store

        XCTAssertFalse(store.requestLocalModelSelection(LocalModelCatalog.qwen35_08b.id))

        XCTAssertNil(store.pendingServerChange)
        XCTAssertEqual(store.current?.serverID, ServerProfile.lfmTextID)
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_08b.id)
        XCTAssertEqual(store.selectedServer?.isLocalLFM, true)
        XCTAssertNil(store.serverSwitchNotice)
    }

    @MainActor
    func testConfirmationUsesSingularMessageCount() throws {
        let fixture = try makeFixture(messages: [ChatMessage(role: .user, text: "Bonjour")])
        defer { fixture.cleanUp() }
        let store = fixture.store

        XCTAssertTrue(store.requestServerSelection(fixture.server.id))
        let pending = try XCTUnwrap(store.pendingServerChange)
        XCTAssertEqual(pending.messageCount, 1)
        XCTAssertTrue(pending.message.contains("Cette conversation contient 1 message."))
    }
}
