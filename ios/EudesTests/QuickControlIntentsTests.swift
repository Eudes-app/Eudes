import XCTest
@testable import Eudes

@MainActor
final class QuickControlIntentsTests: XCTestCase {
    private func makeStore(client: any EudesAPIClient = QuickControlReplyFixture(),
                           data: AppData = AppData()) throws -> (store: AppStore, directory: URL, suite: String, defaults: UserDefaults) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("eudes.qc.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "eudes.qc.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        if !data.conversations.isEmpty || !data.servers.isEmpty {
            try PrivateStorage(directory: directory).save(data)
        }
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })
        return (store, directory, suite, defaults)
    }

    private func cleanUp(_ fixture: (store: AppStore, directory: URL, suite: String, defaults: UserDefaults)) {
        try? FileManager.default.removeItem(at: fixture.directory)
        fixture.defaults.removePersistentDomain(forName: fixture.suite)
    }

    private func makePersona() -> Persona {
        Persona(
            name: "Rédacteur",
            subtitle: "Écriture",
            avatar: PersonaAvatar(),
            systemInstruction: "Réponds avec clarté.",
            creativity: 0.7,
            modelTarget: .automatic(role: .conversation)
        )
    }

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
        let fixture = try makeStore()
        defer { cleanUp(fixture) }
        let store = fixture.store
        let persona = makePersona()
        XCTAssertTrue(store.savePersona(persona, activate: false))

        let outcome = store.openFromQuickControl(personaName: "  redacteur  ", preloadLocalModel: false)

        XCTAssertEqual(outcome, .opened)
        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.activePersona?.id, persona.id)
        XCTAssertNil(store.quickControlLoadingModelName)
    }

    func testOpenFromQuickControlResolvesStablePersonaIdentifier() throws {
        let fixture = try makeStore()
        defer { cleanUp(fixture) }
        let store = fixture.store
        let persona = makePersona()
        XCTAssertTrue(store.savePersona(persona, activate: false))
        var renamed = persona
        renamed.name = "Rédaction longue"
        XCTAssertTrue(store.savePersona(renamed, activate: false))

        let outcome = store.openFromQuickControl(personaID: persona.id.uuidString, preloadLocalModel: false)

        XCTAssertEqual(outcome, .opened)
        XCTAssertEqual(store.activePersona?.id, persona.id)
    }

    func testOpenFromQuickControlReportsUnavailablePersonaWithoutResettingConversation() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let conversation = Conversation(serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        let outcome = store.openFromQuickControl(personaName: "Inconnu", preloadLocalModel: false)

        XCTAssertEqual(outcome, .personaUnavailable)
        XCTAssertNotNil(store.notice)
        XCTAssertEqual(store.data.selectedConversationID, conversation.id)
        XCTAssertNil(store.quickControlLoadingModelName)
    }

    func testOpenFromQuickControlConfirmsBeforeLeavingEphemeralConversation() async throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store
        let persona = makePersona()
        XCTAssertTrue(store.savePersona(persona, activate: false))
        store.startEphemeralConversation()
        let sent = await store.sendChecked("Question temporaire")
        XCTAssertTrue(sent)
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        XCTAssertTrue(store.hasEphemeralMessages)

        let outcome = store.openFromQuickControl(personaName: persona.name, preloadLocalModel: false)

        XCTAssertEqual(outcome, .awaitingEphemeralDecision)
        XCTAssertEqual(store.pendingEphemeralExit,
                       .openQuickControl(personaID: persona.id, preloadLocalModel: false))
        XCTAssertTrue(store.isEphemeralMode)
        XCTAssertEqual(store.current?.messages.count, 2)
        XCTAssertNotEqual(store.activePersona?.id, persona.id)

        store.confirmEphemeralExit(saveFirst: false)

        XCTAssertNil(store.pendingEphemeralExit)
        XCTAssertFalse(store.isEphemeralMode)
        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.activePersona?.id, persona.id)
        XCTAssertTrue(store.data.conversations.isEmpty)
    }

    func testNewConversationPreservesSavedDraftAndStartsBlankComposer() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let conversation = Conversation(serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        store.composerDraft = "Brouillon en cours"
        store.newConversation()

        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.composerDraft, "")

        store.selectConversation(conversation)
        XCTAssertEqual(store.data.selectedConversationID, conversation.id)
        XCTAssertEqual(store.composerDraft, "Brouillon en cours")

        store.newConversation()
        store.composerDraft = "Texte du fil vierge"
        store.newConversation()
        XCTAssertEqual(store.composerDraft, "")
    }

    func testAnswerShortcutPreservesOutgoingDraftAndStartsNewThreadBlank() async throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let conversation = Conversation(serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        store.composerDraft = "Brouillon du fil A"
        _ = try await store.answerShortcut("Question vocale")

        XCTAssertNotEqual(store.data.selectedConversationID, conversation.id)
        XCTAssertEqual(store.composerDraft, "")

        store.selectConversation(conversation)
        XCTAssertEqual(store.composerDraft, "Brouillon du fil A")
    }

    func testDraftStorageFollowsDeletionAndHistoryErase() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let first = Conversation(serverID: profile.id, model: "alpha")
        let second = Conversation(serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [first, second]
        data.selectedConversationID = first.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        store.composerDraft = "Brouillon de A"
        store.selectConversation(second)
        store.composerDraft = "Brouillon de B"
        store.confirmConversationDeletion(second, doNotAskAgain: false)

        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.composerDraft, "")
        store.selectConversation(first)
        XCTAssertEqual(store.composerDraft, "Brouillon de A")

        store.composerDraft = "Brouillon modifié"
        store.eraseHistory()
        XCTAssertTrue(store.data.conversations.isEmpty)
        XCTAssertEqual(store.composerDraft, "")
    }

    func testReplaceAllDataClearsDraftStorage() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let conversation = Conversation(serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        store.composerDraft = "Brouillon à ne pas réimporter"
        store.newConversation()
        var imported = AppData()
        imported.servers = [profile]
        imported.selectedServerID = profile.id
        imported.conversations = [conversation]
        imported.selectedConversationID = conversation.id

        XCTAssertTrue(store.replaceAllData(imported))
        XCTAssertEqual(store.composerDraft, "")
        store.newConversation()
        store.selectConversation(conversation)
        XCTAssertEqual(store.composerDraft, "")
    }

    func testOpenFromQuickControlPreservesBlankThreadDraft() throws {
        let fixture = try makeStore()
        defer { cleanUp(fixture) }
        let store = fixture.store
        store.composerDraft = "Brouillon du fil vierge"

        let outcome = store.openFromQuickControl(preloadLocalModel: false)

        XCTAssertEqual(outcome, .opened)
        XCTAssertNil(store.data.selectedConversationID)
        XCTAssertEqual(store.composerDraft, "")
        XCTAssertTrue(store.restoreBlankConversationDraft())
        XCTAssertEqual(store.composerDraft, "Brouillon du fil vierge")
        XCTAssertFalse(store.restoreBlankConversationDraft())
    }

    func testAnswerShortcutPreservesBlankThreadDraft() async throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store
        store.composerDraft = "Brouillon du fil vierge"

        _ = try await store.answerShortcut("Question vocale")

        XCTAssertNotNil(store.data.selectedConversationID)
        XCTAssertEqual(store.composerDraft, "")
        store.newConversation()
        XCTAssertEqual(store.composerDraft, "")
        XCTAssertTrue(store.restoreBlankConversationDraft())
        XCTAssertEqual(store.composerDraft, "Brouillon du fil vierge")
    }

    func testReplaceAllDataKeepsEphemeralComposerDraft() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store
        store.startEphemeralConversation()
        store.composerDraft = "Brouillon éphémère"
        var imported = AppData()
        imported.servers = [profile]
        imported.selectedServerID = profile.id

        XCTAssertTrue(store.replaceAllData(imported))
        XCTAssertTrue(store.isEphemeralMode)
        XCTAssertEqual(store.composerDraft, "Brouillon éphémère")
    }

    func testDraftsPersistPerConversationAndBlankAcrossReopen() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let first = Conversation(title: "Fil A", serverID: profile.id, model: "alpha")
        let second = Conversation(title: "Fil B", serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [first, second]
        data.selectedConversationID = first.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        store.composerDraft = "Brouillon de A"
        store.selectConversation(second)
        XCTAssertEqual(store.composerDraft, "")
        XCTAssertTrue(store.hasDraft(for: first.id))
        XCTAssertFalse(store.hasDraft(for: second.id))
        store.composerDraft = "Brouillon de B"
        store.selectConversation(first)
        XCTAssertEqual(store.composerDraft, "Brouillon de A")

        store.newConversation()
        XCTAssertEqual(store.composerDraft, "")
        store.composerDraft = "Brouillon du fil vierge"
        store.saveNow()

        let reopened = AppStore(storageDirectory: fixture.directory, defaults: fixture.defaults,
                                client: QuickControlReplyFixture(), readKey: { _ in "" })
        XCTAssertNil(reopened.data.selectedConversationID)
        XCTAssertEqual(reopened.data.conversations.count, 2)
        XCTAssertEqual(reopened.composerDraft, "Brouillon du fil vierge")
        XCTAssertEqual(reopened.data.blankConversationDraft, "Brouillon du fil vierge")
        XCTAssertTrue(reopened.hasDraft(for: first.id))
        XCTAssertTrue(reopened.hasDraft(for: second.id))
        XCTAssertFalse(reopened.hasDraft(for: UUID()))

        reopened.selectConversation(first)
        XCTAssertEqual(reopened.composerDraft, "Brouillon de A")
        reopened.selectConversation(second)
        XCTAssertEqual(reopened.composerDraft, "Brouillon de B")
    }

    func testLegacyWorkspaceWithoutDraftFieldsStillLoads() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("eudes.drafts.legacy.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "eudes.drafts.legacy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "servers": [],
          "conversations": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "title": "Ancien fil",
              "serverID": "D9E8B79C-8DF2-4AF5-93B0-83552D804D16",
              "model": "alpha",
              "messages": [],
              "updatedAt": 0
            }
          ],
          "selectedConversationID": "11111111-1111-1111-1111-111111111111",
          "systemPrompt": "",
          "temperature": 0.7,
          "maxTokens": 2048
        }
        """
        try legacyJSON.write(to: directory.appendingPathComponent("workspace.json"),
                             atomically: true, encoding: .utf8)

        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: QuickControlReplyFixture(), readKey: { _ in "" })
        XCTAssertNil(store.startupError)
        XCTAssertEqual(store.data.conversations.count, 1)
        XCTAssertEqual(store.current?.title, "Ancien fil")
        XCTAssertEqual(store.composerDraft, "")
        XCTAssertNil(store.data.conversationDrafts)
        XCTAssertNil(store.data.blankConversationDraft)
        store.saveNow()
        XCTAssertNil(store.startupError)
        XCTAssertEqual(try PrivateStorage(directory: directory).load().conversations.count, 1)
    }

    func testSendingAndErasingHistoryClearPersistedDrafts() async throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let conversation = Conversation(title: "Fil A", serverID: profile.id, model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store

        store.composerDraft = "Brouillon de A"
        let sent = await store.sendChecked("Brouillon de A")
        XCTAssertTrue(sent)
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        XCTAssertEqual(store.composerDraft, "")
        XCTAssertFalse(store.hasDraft(for: conversation.id))

        let reopened = AppStore(storageDirectory: fixture.directory, defaults: fixture.defaults,
                                client: QuickControlReplyFixture(), readKey: { _ in "" })
        XCTAssertEqual(reopened.composerDraft, "")
        XCTAssertFalse(reopened.hasDraft(for: conversation.id))

        reopened.newConversation()
        reopened.composerDraft = "Brouillon du fil vierge"
        let sentBlank = await reopened.sendChecked("Brouillon du fil vierge")
        XCTAssertTrue(sentBlank)
        for _ in 0..<1000 where reopened.isGenerating { await Task.yield() }
        XCTAssertEqual(reopened.composerDraft, "")
        XCTAssertNil(reopened.data.blankConversationDraft)

        reopened.composerDraft = "Brouillon à effacer"
        reopened.newConversation()
        reopened.composerDraft = "Vierge à effacer"
        reopened.saveNow()
        reopened.eraseHistory()
        XCTAssertTrue(reopened.data.conversations.isEmpty)
        XCTAssertEqual(reopened.composerDraft, "")
        XCTAssertNil(reopened.data.conversationDrafts)
        XCTAssertNil(reopened.data.blankConversationDraft)

        let erased = AppStore(storageDirectory: fixture.directory, defaults: fixture.defaults,
                              client: QuickControlReplyFixture(), readKey: { _ in "" })
        XCTAssertTrue(erased.data.conversations.isEmpty)
        XCTAssertEqual(erased.composerDraft, "")
        XCTAssertFalse(erased.restoreBlankConversationDraft())
    }

    func testDraftBadgeOnlyAppearsInRecentsOutsideSearch() {
        XCTAssertTrue(HistoryMenuSnapshot.showsDraftBadge(inFolder: false, searching: false, hasDraft: true))
        XCTAssertFalse(HistoryMenuSnapshot.showsDraftBadge(inFolder: true, searching: false, hasDraft: true))
        XCTAssertFalse(HistoryMenuSnapshot.showsDraftBadge(inFolder: false, searching: true, hasDraft: true))
        XCTAssertFalse(HistoryMenuSnapshot.showsDraftBadge(inFolder: false, searching: false, hasDraft: false))
    }

    func testOpenNewConversationIntentReportsAwaitingEphemeralDecision() async throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData()
        data.servers = [profile]
        data.selectedServerID = profile.id
        let fixture = try makeStore(data: data)
        defer { cleanUp(fixture) }
        let store = fixture.store
        store.startEphemeralConversation()
        let sent = await store.sendChecked("Question temporaire")
        XCTAssertTrue(sent)
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        XCTAssertTrue(store.hasEphemeralMessages)

        let outcome = store.openFromQuickControl(preloadLocalModel: false)
        XCTAssertEqual(outcome, .awaitingEphemeralDecision)
        do {
            try OpenNewConversationIntent.validate(outcome)
            XCTFail("Expected awaitingEphemeralDecision")
        } catch let error as QuickControlOpenError {
            switch error {
            case .awaitingEphemeralDecision:
                break
            default:
                XCTFail("Unexpected error \(error)")
            }
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testAwaitingEphemeralDecisionErrorIsReported() {
        XCTAssertNotNil(QuickControlOpenError.awaitingEphemeralDecision.errorDescription)
    }
}

private actor QuickControlReplyFixture: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { ["alpha"] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage], systemPrompt: String,
                temperature: Double, maxTokens: Int?, onText: @escaping @MainActor (String) -> Void) async throws {
        await onText("Réponse fictive")
    }
}
