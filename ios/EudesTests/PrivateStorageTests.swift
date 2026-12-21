import XCTest
import UIKit
import SwiftUI
@testable import Eudes

/// Holds an authorized provider response so tests can dismiss while no thumbnail exists.
private final class DeferredClipboardProvider: @unchecked Sendable {
    let provider = NSItemProvider()
    private let lock = NSLock()
    private var completion: ((Data?, Error?) -> Void)?

    init() {
        provider.registerDataRepresentation(forTypeIdentifier: "public.png", visibility: .all) { [weak self] completion in
            guard let self else { return nil }
            self.lock.lock()
            self.completion = completion
            self.lock.unlock()
            return nil
        }
    }

    private var hasRequest: Bool {
        lock.lock(); defer { lock.unlock() }
        return completion != nil
    }

    @MainActor
    func waitForRequest() async throws {
        for _ in 0..<100 {
            if hasRequest { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The preview did not begin loading the supplied image provider")
    }

    func finish(data: Data? = nil, error: Error? = nil) {
        lock.lock()
        let callback = completion
        completion = nil
        lock.unlock()
        callback?(data, error)
    }
}

final class PrivateStorageTests: XCTestCase {

    func testWebCitationPresentationHidesValidProseReferencesWithoutChangingSavedText() throws {
        let raw = "Le départ est confirmé. [1]\nDeux sources concordent. [1][2]\nUne autre précision est disponible. [2, 3]\nLa synthèse est terminée. [3]"
        let message = webCitationMessage(raw)
        XCTAssertEqual(message.presentationText,
                       "Le départ est confirmé.\nDeux sources concordent.\nUne autre précision est disponible.\nLa synthèse est terminée.")
        XCTAssertEqual(message.text, raw)
        let encoded = try JSONEncoder().encode(message)
        let restored = try JSONDecoder().decode(ChatMessage.self, from: encoded)
        XCTAssertEqual(restored.text, raw)
        XCTAssertEqual(restored.presentationText, message.presentationText)
        let conversation = Conversation(serverID: UUID(), model: "fixture", messages: [message])
        XCTAssertEqual(conversation.modelMessages.first?.text, raw)
    }

    func testWebCitationPresentationRequiresAssistantEvidenceAndValidSourceIdentifiers() {
        let raw = "Cette phrase est sourcée. [1]\nL’année reste [2026]. Cette référence est inconnue. [4]"
        var message = webCitationMessage(raw)
        XCTAssertEqual(message.presentationText,
                       "Cette phrase est sourcée.\nL’année reste [2026]. Cette référence est inconnue. [4]")
        message.role = .user
        XCTAssertEqual(message.presentationText, raw)
        message.role = .assistant
        message.webContext = nil
        XCTAssertEqual(message.presentationText, raw)
        message.webContext = WebSearchContext(query: "fixture", fetchedAt: Date(), sources: [])
        XCTAssertEqual(message.presentationText, raw)
    }

    func testWebCitationPresentationPreservesFencedInlineAndIndentedCode() {
        let raw = """
        Une phrase sourcée. [1]
        ````swift
        let exemple = "Une phrase sourcée. [1]"
        ```
        let autre = "Une phrase sourcée. [2]"
        ````
        Du code `une phrase. [1]` et ``une phrase. [2]``.
            Du code indenté. [1]
        ~~~text
        Une phrase sourcée. [1]
        ~~~
        Cette phrase termine. [2]
        """
        let expected = "Une phrase sourcée.\n" + raw.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            .replacingOccurrences(of: "Cette phrase termine. [2]", with: "Cette phrase termine.")
        XCTAssertEqual(webCitationMessage(raw).presentationText, expected)
        let unfinished = "Début du code `plusieurs mots. [1]\nEncore du code. [2]"
        XCTAssertEqual(webCitationMessage(unfinished).presentationText, unfinished)
    }

    func testWebCitationPresentationPreservesMathArraysEscapesAndLinks() {
        let raw = #"""
        Une valeur réelle vaut 12 et une année vaut 2026.
        La valeur x[1] reste un indice.
        Voici un vecteur [1, 2].
        Les valeurs sont x = [1].
        Une formule $x = [1]$ et une formule \(x = [2]\).
        $$
        Le vecteur vaut [1, 2]
        $$
        Une référence échappée \[1].
        Une référence liée [1](https://example.org/source).
        [Une référence [1]](https://example.org/source)
        Une phrase sourcée. [3]
        """#
        XCTAssertEqual(webCitationMessage(raw).presentationText,
                       raw.replacingOccurrences(of: "Une phrase sourcée. [3]", with: "Une phrase sourcée."))
    }

    func testWebCitationPresentationPreservesMarkdownReferenceLinksAndAmbiguousLabels() {
        let raw = "Une référence Markdown. [1][2]\n\n[2]: https://example.org/source\n\nRéponse [3]\n[1]\nUne phrase cite. [3]"
        XCTAssertEqual(webCitationMessage(raw).presentationText,
                       "Une référence Markdown. [1][2]\n\n[2]: https://example.org/source\n\nRéponse [3]\n[1]\nUne phrase cite.")
    }

    func testWebCitationPresentationPreservesAmbiguousBracketedValues() {
        let raw = "Les valeurs retenues sont [1, 2].\nLa solution est [1].\nUne précision ambiguë [3]."
        XCTAssertEqual(webCitationMessage(raw).presentationText, raw)
    }

    private func webCitationMessage(_ text: String) -> ChatMessage {
        ChatMessage(role: .assistant, text: text, webContext: WebSearchContext(query: "fixture", fetchedAt: Date(),
            sources: (1...3).map { WebSource(url: URL(string: "https://example.org/\($0)")!,
                                           title: "Source \($0)", excerpt: "Extrait", kind: .searchSnippet) }))
    }

    func testCollapsedHistoryKeepsCountsButExcludesHiddenChatsFromBulkSelection() {
        let folder = ConversationFolder(name: "Travail")
        let recent = Conversation(title: "Récent", serverID: UUID(), model: "test")
        var filed = Conversation(title: "Classé", serverID: UUID(), model: "test")
        filed.folderID = folder.id
        let snapshot = HistoryMenuSnapshot(folders: [folder], conversations: [recent, filed],
                                           recentsExpanded: false)
        XCTAssertEqual(snapshot.recentConversations.map(\.id), [recent.id])
        XCTAssertEqual(snapshot.matchingCount, 2)
        XCTAssertTrue(snapshot.visibleConversationIDs.isEmpty)
        XCTAssertFalse(snapshot.recentsExpanded)
        guard case .folder(_, let count, let expanded) = snapshot.folderEntries.first else {
            return XCTFail("The closed folder must remain visible")
        }
        XCTAssertEqual(count, 1)
        XCTAssertFalse(expanded)
    }

    func testHistorySearchFindsMessageContentsInsideBothCollapsedGroups() {
        let folder = ConversationFolder(name: "Travail")
        let other = ConversationFolder(name: "Autre")
        let serverID = UUID()
        let recent = Conversation(title: "Voyage", serverID: serverID, model: "test",
                                  messages: [ChatMessage(role: .assistant, text: "Un passage secret")])
        var filed = Conversation(title: "Secret classé", serverID: serverID, model: "test")
        filed.folderID = folder.id
        let unrelated = Conversation(title: "Sans rapport", serverID: serverID, model: "test")
        let snapshot = HistoryMenuSnapshot(folders: [folder, other],
                                           conversations: [recent, filed, unrelated],
                                           search: " secret ", recentsExpanded: false)
        XCTAssertTrue(snapshot.isSearching)
        XCTAssertTrue(snapshot.recentsExpanded)
        XCTAssertEqual(snapshot.visibleConversationIDs, [recent.id, filed.id])
        XCTAssertEqual(snapshot.folderEntries.count, 2) // matching folder + its chat
        XCTAssertEqual(snapshot.recentConversations.map(\.id), [recent.id])
        let cleared = HistoryMenuSnapshot(folders: [folder, other], conversations: [recent, filed],
                                          search: "", recentsExpanded: false)
        XCTAssertFalse(cleared.recentsExpanded)
        XCTAssertTrue(cleared.visibleConversationIDs.isEmpty)
    }

    func testHistoryRecentsKeepOrphansAndOlderChatsWithoutDuplicatingFiledConversations() {
        let folder = ConversationFolder(name: "Travail")
        let serverID = UUID()
        var orphan = Conversation(title: "Dossier absent", serverID: serverID, model: "test")
        orphan.folderID = UUID()
        orphan.updatedAt = Date(timeIntervalSince1970: 1)
        var filed = Conversation(title: "Classé", serverID: serverID, model: "test")
        filed.folderID = folder.id
        let recents = (1...200).map { index in
            var chat = Conversation(title: "Chat \(index)", serverID: serverID, model: "test")
            chat.updatedAt = Date(timeIntervalSince1970: Double(index + 1))
            return chat
        }
        let snapshot = HistoryMenuSnapshot(folders: [folder], conversations: recents + [orphan, filed],
                                           expandedFolderIDs: [folder.id])
        XCTAssertEqual(snapshot.recentConversations.count, 201)
        XCTAssertEqual(snapshot.recentConversations.first?.title, "Chat 200")
        XCTAssertEqual(snapshot.recentConversations.last?.id, orphan.id)
        XCTAssertFalse(snapshot.recentConversations.contains { $0.id == filed.id })
        XCTAssertEqual(snapshot.visibleConversationIDs.count, 202)
    }

    func testHistoryEmptySearchResultsDoNotShowUnrelatedFoldersOrChats() {
        let snapshot = HistoryMenuSnapshot(folders: [ConversationFolder(name: "Travail")],
            conversations: [Conversation(title: "Voyage", serverID: UUID(), model: "test")],
            search: "introuvable", recentsExpanded: false)
        XCTAssertTrue(snapshot.isSearching)
        XCTAssertEqual(snapshot.matchingCount, 0)
        XCTAssertTrue(snapshot.folderEntries.isEmpty)
        XCTAssertTrue(snapshot.recentConversations.isEmpty)
        XCTAssertTrue(snapshot.visibleConversationIDs.isEmpty)
    }

    @MainActor
    func testRecentDisclosurePreferencePersistsWithoutAffectingConversationData() throws {
        let suite = "EudesHistoryDisclosure." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let original = AppStore(storageDirectory: directory, defaults: defaults, readKey: { _ in "" })
        XCTAssertTrue(original.recentConversationsExpanded)
        original.setRecentConversationsExpanded(false)
        let reopened = AppStore(storageDirectory: directory, defaults: defaults, readKey: { _ in "" })
        XCTAssertFalse(reopened.recentConversationsExpanded)
        XCTAssertEqual(reopened.data.conversations, original.data.conversations)
        reopened.setRecentConversationsExpanded(true)
        XCTAssertEqual(defaults.object(forKey: "recentConversationsExpanded") as? Bool, true)
    }

    @MainActor
    func testFolderMigrationAndBulkOperationsPreserveConversations() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesFolders." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }

        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let first = Conversation(serverID: profile.id, model: "alpha", messages: [ChatMessage(role: .user, text: "Un")])
        let second = Conversation(serverID: profile.id, model: "alpha", messages: [ChatMessage(role: .user, text: "Deux")])
        let third = Conversation(serverID: profile.id, model: "alpha", messages: [ChatMessage(role: .user, text: "Trois")])
        var legacy = AppData()
        legacy.servers = [profile]
        legacy.conversations = [first, second, third]
        legacy.selectedConversationID = first.id
        let encoded = try JSONEncoder().encode(legacy)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "folders")
        var conversations = try XCTUnwrap(object["conversations"] as? [[String: Any]])
        for index in conversations.indices { conversations[index].removeValue(forKey: "folderID") }
        object["conversations"] = conversations
        let oldData = try JSONDecoder().decode(AppData.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(oldData.folders)
        XCTAssertTrue(oldData.conversations.allSatisfy { $0.folderID == nil })

        let storage = try PrivateStorage(directory: directory)
        try storage.save(oldData)
        let store = AppStore(storageDirectory: directory, defaults: defaults)
        XCTAssertNil(store.createFolder(name: "  \n"))
        let work = try XCTUnwrap(store.createFolder(name: "  Travail  "))
        let personal = try XCTUnwrap(store.createFolder(name: "Personnel"))
        XCTAssertTrue(store.moveConversations(ids: [first.id, second.id], to: work))
        XCTAssertFalse(store.moveConversations(ids: [third.id], to: UUID()))
        XCTAssertTrue(store.renameFolder(personal, name: "  Maison  "))

        let reopened = AppStore(storageDirectory: directory, defaults: defaults)
        XCTAssertEqual(reopened.data.folders?.map(\.name), ["Travail", "Maison"])
        XCTAssertEqual(reopened.data.conversations.map(\.folderID), [work, work, nil])
        XCTAssertEqual(reopened.current?.id, first.id)
        XCTAssertEqual(reopened.data.conversations.map(\.messages), [first.messages, second.messages, third.messages])
        XCTAssertTrue(reopened.moveConversations(ids: [second.id], to: nil))
        XCTAssertTrue(reopened.deleteFolder(work))
        let afterDelete = try storage.load()
        XCTAssertEqual(afterDelete.folders?.map(\.name), ["Maison"])
        XCTAssertEqual(afterDelete.conversations.count, 3)
        XCTAssertTrue(afterDelete.conversations.allSatisfy { $0.folderID == nil })
        XCTAssertEqual(afterDelete.conversations.map(\.messages), [first.messages, second.messages, third.messages])
    }

    @MainActor
    func testFolderSaveFailureRollsBackChanges() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesFolderWriteFailure." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let storage = try PrivateStorage(directory: directory)
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        let conversation = Conversation(serverID: profile.id, model: "alpha")
        var data = AppData(); data.servers = [profile]; data.conversations = [conversation]
        try storage.save(data)
        let store = AppStore(storageDirectory: directory, defaults: defaults)
        let folder = try XCTUnwrap(store.createFolder(name: "Travail"))

        let file = directory.appendingPathComponent("workspace.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertFalse(store.moveConversations(ids: [conversation.id], to: folder))
        XCTAssertNil(store.data.conversations.first?.folderID)
        XCTAssertFalse(store.renameFolder(folder, name: "Autre"))
        XCTAssertEqual(store.data.folders?.first?.name, "Travail")
        XCTAssertFalse(store.deleteFolder(folder))
        XCTAssertEqual(store.data.folders?.first?.id, folder)
        XCTAssertNil(store.createFolder(name: "Autre"))
        XCTAssertEqual(store.data.folders?.count, 1)
        XCTAssertTrue(try XCTUnwrap(store.notice).contains("n’a pas pu être confirmé"))
    }

    @MainActor
    func testInterruptedResponseKeepsKnownOrUnknownCause() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesInterruption." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)

        let client = BackgroundFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })
        let sent = await store.sendChecked("Fictif")
        XCTAssertTrue(sent)
        for _ in 0..<1000 { if store.current?.messages.last?.text == "Partiel" { break }; await Task.yield() }
        store.stop(reason: .user)
        XCTAssertEqual(store.current?.messages.last?.state, .interrupted)
        XCTAssertEqual(store.current?.messages.last?.failureDetail, "La génération a été arrêtée avec le bouton Arrêter.")
        XCTAssertEqual(try storage.load().conversations.first?.messages.last?.failureDetail, store.current?.messages.last?.failureDetail)
        await client.complete()

        let cancelled = AppStore(storageDirectory: directory, defaults: defaults, client: CancelledGenerationFixture(), readKey: { _ in "" })
        cancelled.newConversation()
        let sentAgain = await cancelled.sendChecked("Autre question")
        XCTAssertTrue(sentAgain)
        for _ in 0..<1000 where cancelled.isGenerating { await Task.yield() }
        XCTAssertEqual(cancelled.current?.messages.last?.state, .interrupted)
        XCTAssertEqual(cancelled.current?.messages.last?.failureDetail, "La génération a été annulée. La cause exacte n’a pas été communiquée à Eudes.")

        var recovered = try storage.load()
        recovered.conversations[0].messages.append(ChatMessage(role: .assistant, text: "Partiel", state: .streaming))
        recovered.selectedConversationID = recovered.conversations[0].id
        try storage.save(recovered)
        let restarted = AppStore(storageDirectory: directory, defaults: defaults, client: CancelledGenerationFixture(), readKey: { _ in "" })
        XCTAssertEqual(restarted.current?.messages.last?.state, .interrupted)
        XCTAssertEqual(restarted.current?.messages.last?.failureDetail, "La génération précédente s’est arrêtée avant la fin. La cause exacte n’a pas été enregistrée.")
    }

    @MainActor
    func testStreamingFinishFlushesLatestTextAndReasoning() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesStreamingFinish." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let client = BurstStreamingFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client,
                             readKey: { _ in "" }, streamingDisplayInterval: 60)
        let sent = await store.sendChecked("Fictif")
        XCTAssertTrue(sent)
        for _ in 0..<1000 { if await client.isWaiting { break }; await Task.yield() }
        let waiting = await client.isWaiting
        XCTAssertTrue(waiting)
        await client.complete()
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        let message = try XCTUnwrap(store.current?.messages.last)
        XCTAssertEqual(message.state, .complete)
        XCTAssertEqual(message.text, "Texte final")
        XCTAssertEqual(message.reasoning, "Raisonnement final")
        let persisted = try storage.load().conversations.first?.messages.last
        XCTAssertEqual(persisted?.state, .complete)
        XCTAssertEqual(persisted?.text, "Texte final")
        XCTAssertEqual(persisted?.reasoning, "Raisonnement final")
    }

    @MainActor
    func testStreamingStopFlushesLatestTextAndReasoning() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesStreamingStop." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let client = BurstStreamingFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client,
                             readKey: { _ in "" }, streamingDisplayInterval: 60)
        let sent = await store.sendChecked("Fictif")
        XCTAssertTrue(sent)
        for _ in 0..<1000 { if await client.isWaiting { break }; await Task.yield() }
        let waiting = await client.isWaiting
        XCTAssertTrue(waiting)
        store.stop(reason: .user)
        await client.complete()
        for _ in 0..<100 { await Task.yield() }
        let message = try XCTUnwrap(store.current?.messages.last)
        XCTAssertEqual(message.state, .interrupted)
        XCTAssertEqual(message.text, "Texte final")
        XCTAssertEqual(message.reasoning, "Raisonnement final")
        let persisted = try storage.load().conversations.first?.messages.last
        XCTAssertEqual(persisted?.state, .interrupted)
        XCTAssertEqual(persisted?.text, "Texte final")
        XCTAssertEqual(persisted?.reasoning, "Raisonnement final")
    }

    @MainActor
    func testFailureDetailStaysWithFailedResponseAndIsPrivate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesFailureDetail." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let server = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [server]; data.selectedServerID = server.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: FailingShortcutFixture(), readKey: { _ in "" })
        let sent = await store.sendChecked("Question fictive"); XCTAssertTrue(sent)
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        XCTAssertFalse(store.isGenerating)
        let first = try XCTUnwrap(store.current?.messages.last)
        XCTAssertEqual(first.state, .failed)
        XCTAssertTrue(try XCTUnwrap(first.failureDetail).contains("code réseau"))
        XCTAssertEqual(try storage.load().conversations.first?.messages.last?.failureDetail, first.failureDetail)
        let request = try LocalAPIClient.completionRequest(profile: server, key: "", model: "alpha",
            messages: store.current?.messages ?? [], systemPrompt: "", temperature: 0.7, maxTokens: nil)
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertFalse(body.contains("code réseau"))
        XCTAssertFalse(body.contains("failureDetail"))
        XCTAssertEqual(generationFailureDetail(EudesError.server(422)), "Le serveur a refusé la requête (HTTP 422). Vérifie les paramètres et le modèle choisis.")
        XCTAssertFalse(generationFailureDetail(EudesError.storage("secret-test" )).contains("secret-test"))
        XCTAssertFalse(generationFailureDetail(NSError(domain: "secret-test", code: 1)).contains("secret-test"))
        let encoded = try JSONEncoder().encode(first)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        old.removeValue(forKey: "failureDetail")
        XCTAssertNil(try JSONDecoder().decode(ChatMessage.self, from: JSONSerialization.data(withJSONObject: old)).failureDetail)
        await store.retryChecked()
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        let retried = try XCTUnwrap(store.current?.messages.last)
        XCTAssertNotEqual(retried.id, first.id)
        XCTAssertEqual(retried.state, .failed)
        XCTAssertNotNil(retried.failureDetail)
    }

    @MainActor
    func testSavingServerSelectsItsModelWithoutLosingConversation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesServerSelection." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let first = ServerProfile(name: "Premier", baseURL: "https://example.invalid/v1", model: "alpha")
        var second = ServerProfile(name: "Second", baseURL: "https://example.org/v1", model: "beta")
        let messages = [ChatMessage(role: .user, text: "Contexte conservé"), ChatMessage(role: .assistant, text: "Réponse précédente")]
        let conversation = Conversation(serverID: first.id, model: "alpha", messages: messages)
        let other = Conversation(serverID: first.id, model: "alpha", messages: messages)
        var data = AppData(); data.servers = [first, second]; data.selectedServerID = first.id
        data.selectedConversationID = conversation.id; data.conversations = [conversation, other]
        data.draftModels = [second.id.uuidString: "ancien"]
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let store = AppStore(storageDirectory: directory, defaults: defaults)
        second.model = "nouveau"
        try store.saveServer(second, key: "")
        XCTAssertEqual(store.current?.id, conversation.id)
        XCTAssertEqual(store.current?.serverID, second.id)
        XCTAssertEqual(store.currentModel, "nouveau")
        XCTAssertEqual(store.current?.messages, messages)
        XCTAssertEqual(store.data.conversations.first(where: { $0.id == other.id }), other)
        let reopened = AppStore(storageDirectory: directory, defaults: defaults)
        XCTAssertEqual(reopened.current?.serverID, second.id)
        XCTAssertEqual(reopened.currentModel, "nouveau")
        XCTAssertEqual(reopened.current?.messages, messages)
        reopened.newConversation()
        XCTAssertEqual(reopened.currentModel, "nouveau")
    }

    @MainActor
    func testVoiceInstructionReachesBothRemoteProtocolsAndNeverLeaksIntoFollowingChat() async throws {
        for protocolKind in APIProtocol.allCases {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let suite = "EudesVoiceInstructionRouting." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
            var profile = ServerProfile(name: "Fixture", baseURL: "https://example.invalid/v1", model: "alpha")
            profile.protocolKind = protocolKind
            profile.systemInstruction = "Keep the server's domain expertise."
            var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
            data.maxTokens = 512
            try PrivateStorage(directory: directory).save(data)
            let fixture = ShortcutFixture()
            let store = AppStore(storageDirectory: directory, defaults: defaults, client: fixture,
                                 readKey: { _ in "" }, responseContinuation: NoResponseContinuation())
            _ = try await store.answerShortcut("Bonjour")
            let defaultPrompts = await fixture.prompts
            XCTAssertEqual(defaultPrompts.last, profile.effectiveInstruction + "\n\n" + VoiceResponseInstruction.defaultText)

            store.setVoiceResponseInstruction("  Answer briefly in my language.  ")
            _ = try await store.answerShortcut("Explique en détail, s’il te plaît")
            let voicePrompts = await fixture.prompts
            XCTAssertEqual(voicePrompts.last, profile.effectiveInstruction + "\n\nAnswer briefly in my language.")
            XCTAssertEqual(store.selectedServer?.effectiveInstruction, profile.effectiveInstruction)
            let limits = await fixture.outputLimits
            XCTAssertTrue(limits.allSatisfy { $0 == 512 }, "The global output setting must remain unchanged")

            let sent = await store.sendChecked("Cette demande est écrite")
            XCTAssertTrue(sent)
            for _ in 0..<1000 { if !store.isGenerating { break }; await Task.yield() }
            let finalPrompts = await fixture.prompts
            XCTAssertEqual(finalPrompts.last, profile.effectiveInstruction,
                           "A text follow-up in a voice conversation must not inherit the voice policy")
            XCTAssertEqual(store.current?.messages.last?.state, .complete)
            let requests = await fixture.requests
            XCTAssertEqual(requests.last?.map(\.text),
                           ["Explique en détail, s’il te plaît", "Réponse fictive", "Cette demande est écrite"])
        }
    }

    @MainActor
    func testAppleVoiceReplyReceivesCustomInstructionAndResetUsesDefault() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesAppleVoiceInstruction." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let fixture = ShortcutFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: ForbiddenAppleNetwork(),
                             appleClient: fixture, appleAvailability: { .available },
                             readKey: { _ in XCTFail("Apple must not read API credentials"); return "" })
        store.selectServer(ServerProfile.appleID)
        store.setVoiceResponseInstruction("Speak one short sentence.")
        _ = try await store.answerShortcut("Bonjour")
        let customPrompts = await fixture.prompts
        XCTAssertEqual(customPrompts.last, "Speak one short sentence.")
        store.setVoiceResponseInstruction(VoiceResponseInstruction.defaultText)
        XCTAssertNil(defaults.object(forKey: VoiceResponseInstruction.preferenceKey))
        _ = try await store.answerShortcut("Bonjour encore")
        let resetPrompts = await fixture.prompts
        XCTAssertEqual(resetPrompts.last, VoiceResponseInstruction.defaultText)
    }

    @MainActor
    func testShortcutCreatesSeparatePersistedConversationsAndPreservesDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesShortcutTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        let existing = Conversation(title: "Ancienne conversation", serverID: profile.id, model: "alpha", messages: [ChatMessage(role: .user, text: "Ancien message")])
        let attachment = ImageAttachment(data: Data([1, 2, 3]))
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        data.conversations = [existing]; data.selectedConversationID = existing.id; data.imageDraft = [attachment]
        try PrivateStorage(directory: directory).save(data)
        let fixture = ShortcutFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: fixture, readKey: { _ in "" })
        let firstAnswer = try await store.answerShortcut("Question Siri")
        XCTAssertEqual(firstAnswer, "Réponse fictive")
        let first = try XCTUnwrap(store.current)
        XCTAssertNotEqual(first.id, existing.id)
        XCTAssertEqual(first.messages.map(\.text), ["Question Siri", "Réponse fictive"])
        XCTAssertEqual(store.draftImages, [attachment])
        XCTAssertEqual(store.data.conversations.first(where: { $0.id == existing.id }), existing)
        let secondAnswer = try await store.answerShortcut("Deuxième question")
        XCTAssertEqual(secondAnswer, "Réponse fictive")
        XCTAssertEqual(store.data.conversations.count, 3)
        let sent = await fixture.requests
        XCTAssertEqual(sent.map { $0.map(\.text) }, [["Question Siri"], ["Deuxième question"]])
        XCTAssertEqual(try PrivateStorage(directory: directory).load().conversations.count, 3)
    }

    @MainActor
    func testShortcutFailurePreservesQuestionAndDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesShortcutFailure." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        let attachment = ImageAttachment(data: Data([1, 2, 3]))
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id; data.imageDraft = [attachment]
        try PrivateStorage(directory: directory).save(data)
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: FailingShortcutFixture(), readKey: { _ in "" })
        do { _ = try await store.answerShortcut("Question fictive"); XCTFail("Expected failure") }
        catch EudesShortcutError.sendFailed { }
        XCTAssertEqual(store.current?.messages.first?.text, "Question fictive")
        XCTAssertEqual(store.current?.messages.last?.state, .failed)
        XCTAssertEqual(store.draftImages, [attachment])
        XCTAssertEqual(try PrivateStorage(directory: directory).load().conversations.count, 1)
    }

    @MainActor
    func testShortcutDoesNotInterruptActiveGeneration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesShortcutBusy." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        try PrivateStorage(directory: directory).save(data)
        let fixture = BackgroundFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: fixture, readKey: { _ in "" })
        let first = Task { try await store.answerShortcut("Première question") }
        for _ in 0..<1000 { if await fixture.sends > 0 { break }; await Task.yield() }
        do { _ = try await store.answerShortcut("Question concurrente"); XCTFail("Expected busy") }
        catch EudesShortcutError.busy { }
        await fixture.complete()
        let reply = try await first.value
        XCTAssertEqual(reply, "Terminé")
        XCTAssertEqual(store.data.conversations.count, 1)
    }

    @MainActor
    func testCancellingOldShortcutDoesNotStopNewGeneration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesShortcutCancel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        try PrivateStorage(directory: directory).save(data)
        let fixture = ShortcutCancellationFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: fixture, readKey: { _ in "" })
        let old = Task { try await store.answerShortcut("Première question") }
        for _ in 0..<1000 { if await fixture.count == 1 { break }; await Task.yield() }
        store.newConversation() // Interrupts the old request as navigation normally does.
        let latest = Task { try await store.answerShortcut("Deuxième question") }
        for _ in 0..<1000 { if await fixture.count == 2 { break }; await Task.yield() }
        old.cancel()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(store.isGenerating)
        await fixture.complete(0)
        do { _ = try await old.value; XCTFail("Expected cancellation") } catch is CancellationError { }
        await fixture.complete(1)
        let answer = try await latest.value
        XCTAssertEqual(answer, "Réponse fictive")
        XCTAssertEqual(store.data.conversations.count, 2)
    }

    @MainActor
    func testAlreadyCancelledShortcutDoesNotCreateConversation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesShortcutPrecancel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        try PrivateStorage(directory: directory).save(data)
        let fixture = ShortcutFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: fixture, readKey: { _ in "" })
        let cancelled = Task { try await store.answerShortcut("Question annulée") }
        cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Expected cancellation") } catch is CancellationError { }
        XCTAssertTrue(store.data.conversations.isEmpty)
        let sent = await fixture.requests
        XCTAssertTrue(sent.isEmpty)
    }

    @MainActor
    func testCompactionPreservesHistoryAndRetriesWithSummary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesCompactionTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile(name: "Fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        var conversation = Conversation(serverID: profile.id, model: "alpha")
        let oldQuestion = "Ancienne question : " + String(repeating: "contexte initial à résumer ", count: 10)
        let oldAnswer = "Ancienne réponse : " + String(repeating: "explication détaillée à résumer ", count: 10)
        conversation.messages = [ChatMessage(role: .user, text: oldQuestion), ChatMessage(role: .assistant, text: oldAnswer), ChatMessage(role: .user, text: "Question récente"), ChatMessage(role: .assistant, text: "Réponse récente"), ChatMessage(role: .user, text: "Nouvelle question"), ChatMessage(role: .assistant, text: "", state: .failed)]
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        data.conversations = [conversation]; data.selectedConversationID = conversation.id
        try PrivateStorage(directory: directory).save(data)
        let client = CompactionFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })
        await store.compactContextAndRetry(conversationID: conversation.id)
        for _ in 0..<1000 where store.isGenerating { await Task.yield() }
        let current = try XCTUnwrap(store.current)
        XCTAssertEqual(current.contextSummary, "Résumé fictif")
        XCTAssertEqual(current.messages.prefix(5).map(\.text), conversation.messages.prefix(5).map(\.text))
        let sent = await client.lastMessages
        XCTAssertTrue(sent.first?.text.contains("Résumé fictif") == true)
        XCTAssertFalse(sent.contains(where: { $0.text == oldQuestion }))
        XCTAssertTrue(sent.contains(where: { $0.text == "Nouvelle question" }))
        XCTAssertEqual(try PrivateStorage(directory: directory).load().conversations.first?.contextSummary, "Résumé fictif")
    }

    @MainActor
    func testCopyControlsRenderWithCodeTextAndMarkdown() throws {
        let source = "# Exemple fictif\nUne **réponse** et une liste :\n- [x] Première étape\n> Citation fictive\n```swift\nlet valeur = 42\nprint(valeur)\n```\n```text\nTexte encadré\n  indentation conservée\n```"
        XCTAssertEqual(MessageCopyBlock.parse(source).filter { $0.language != nil }.count, 2)
        for dark in [false, true] {
            UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
                let renderer = ImageRenderer(content: MessageView(message: ChatMessage(role: .assistant, text: source), model: "fictif")
                    .padding(16).frame(width: 390).background(dark ? Color.black : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light))
                renderer.scale = 2
                guard let image = renderer.uiImage else { XCTFail("Missing message render"); return }
                let attachment = XCTAttachment(image: image)
                attachment.name = "copy120-" + (dark ? "dark" : "light")
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testServerModelSheetPreservesSelectionAndRenders() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesCompactSheetTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let storage = try PrivateStorage(directory: directory)
        let server = ServerProfile(name: "Serveur fictif", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData(); data.servers = [server]; data.selectedServerID = server.id
        try storage.save(data)
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: ModelFixtureAPI(models: ["alpha", "beta"]), readKey: { _ in "" })
        await store.loadModels()
        store.selectDraftModel("beta")
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        var addCalls = 0
        for started in [false, true] {
            if started {
                let sent = await store.sendChecked("Message fictif")
                XCTAssertTrue(sent)
                for _ in 0..<100 where store.isGenerating { await Task.yield() }
                store.selectDraftModel("alpha")
                XCTAssertEqual(store.currentModel, "alpha")
            }
            let before = try encoder.encode(store.data)
            for dark in [false, true] {
                UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
                    let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 20) {
                        Text("Serveur et modèle").font(.headline)
                        ServerModelControls { addCalls += 1 }.environmentObject(store)
                    }.padding(20).frame(width: 390)
                        .background(dark ? Color.black : Color.white)
                        .foregroundStyle(dark ? Color.white : Color.black)
                        .environment(\.colorScheme, dark ? .dark : .light))
                    renderer.scale = 2
                    guard let image = renderer.uiImage else { XCTFail("Missing render"); return }
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "compact117-" + (started ? "locked" : "new") + (dark ? "-dark" : "-light")
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
            XCTAssertEqual(try encoder.encode(store.data), before)
            XCTAssertEqual(addCalls, 0)
        }
        let restored = AppStore(storageDirectory: directory, defaults: defaults, client: ModelFixtureAPI(models: []), readKey: { _ in "" })
        XCTAssertEqual(restored.currentModel, "alpha")
        XCTAssertNotNil(restored.current)
    }

    func testFootnotesMathAndEscapes() throws {
        let sections = MessageCopyBlock.parse("Référence[^a].\n[^a]: Note fictive\n```text\n[^hidden]: code\n```")
        let notes = FootnoteDocument(sections: sections)
        XCTAssertEqual(notes.notes, [.init(id: "a", text: "Note fictive")])
        XCTAssertEqual(notes.number("a"), 1)
        XCTAssertNil(notes.number("missing"))
        XCTAssertEqual(notes.clean(sections[0].content), "Référence[^a].\n")
        XCTAssertEqual(RichInline.parts(#"\$x$ et `[^a] $x$` et \[^a]"#), [.text(#"\$x$ et `[^a] $x$` et \[^a]"#)])
        XCTAssertEqual(RichInline.parts("Énergie $E=mc^2$[^a]"), [.text("Énergie "), .math("E=mc^2"), .note("a")])
        XCTAssertEqual(try XCTUnwrap(NativeMath.parse("E=mc^2")).last, .init(value: "2", script: 1))
        let integral = try XCTUnwrap(NativeMath.parse(#"\int_{a}^{b} f(x)\,dx = F(b)-F(a)"#))
        XCTAssertEqual(integral.first?.value, "∫")
        XCTAssertTrue(integral.contains(.init(value: "a", script: -1)))
        XCTAssertNil(NativeMath.parse(#"\input{/etc/passwd}"#))
        XCTAssertNil(NativeMath.parse(#"\href{https://example.com}{x}"#))
        XCTAssertNil(NativeMath.parse("x^{"))
        XCTAssertEqual(MessageMarkdownBlock.parse("$$\nx^2\n$$"), [.math("x^2")])
        XCTAssertEqual(MessageMarkdownBlock.parse("$$\nx^"), [.text("$$\nx^")])
    }

    func testNativeHTMLAllowlistAndSecurity() throws {
        let html = try XCTUnwrap(NativeHTML.parse(#"<div style="background:#ffeaa7; padding:10px; border-radius:5px;"><strong>Encadré</strong> Texte</div>"#))
        XCTAssertEqual(html.background, 0xffeaa7)
        XCTAssertEqual(html.padding, 10)
        XCTAssertEqual(html.radius, 5)
        XCTAssertTrue(html.markdown.contains("**Encadré**"))
        for rejected in ["<script>alert(1)</script>", "<iframe src='https://example.com'/>", "<img src='file:///etc/passwd'/>", "<div onclick='evil()'>x</div>", "<div style='background:url(https://example.com/x)'>x</div>", "<div style='padding:999999px'>x</div>", "<!DOCTYPE x [<!ENTITY a SYSTEM 'file:///etc/passwd'>]><div>&a;</div>", "<div>incomplet", "<svg onload='x'/>"] {
            XCTAssertNil(NativeHTML.parse(rejected), rejected)
        }
        XCTAssertNotNil(NativeHTML.parse("<div>&lt;script&gt;texte&lt;/script&gt;</div>"))
        XCTAssertEqual(MessageCopyBlock.parse("```html\n<div>code</div>\n```").first?.language, "html")
        XCTAssertEqual(RichInline.parts(##"\*littéral\* \# titre \`code\`"##), [.text(##"\*littéral\* \# titre \`code\`"##)])
    }

    func testNativeMermaidBranchesAndRejectedDirectives() throws {
        let source = "graph TD\nA[Début] --> B{Décision}\nB -->|Oui| C[Action 1]\nB -->|Non| D[Action 2]\nC --> E[Fin]\nD --> E"
        let graph = try XCTUnwrap(NativeMermaid.parse(source))
        XCTAssertEqual(graph.nodes.count, 5)
        XCTAssertEqual(graph.edges.count, 5)
        XCTAssertEqual(graph.levels?.map(\.count), [1, 1, 2, 1])
        XCTAssertTrue(graph.nodes.contains { $0.decision && $0.label == "Décision" })
        XCTAssertEqual(graph.edges.filter { !$0.label.isEmpty }.map(\.label), ["Oui", "Non"])
        for bad in ["graph TD\nA -->", "graph TD\nA --> B\nB --> A", "graph TD\nclick A evil()", "graph TD\nA[<script>x</script>]", "%%{init: {securityLevel: 'loose'}}%%\ngraph TD\nA --> B", "sequenceDiagram\nA->>B: x"] {
            XCTAssertNil(NativeMermaid.parse(bad), bad)
        }
        XCTAssertNotNil(NativeMermaid.parse("graph LR\nA --> B"))
    }

    @MainActor
    func testRichMarkdownStaticRendersLightAndDark() throws {
        // Render pure SwiftUI content; ScrollView viewport/gestures require separate UI QA.
        let graph = try XCTUnwrap(NativeMermaid.parse("graph TD\nA[Début] --> B{Décision}\nB -->|Oui| C[Action 1]\nB -->|Non| D[Action 2]\nC --> E[Fin]\nD --> E"))
        let atoms = try XCTUnwrap(NativeMath.parse(#"\int_{a}^{b} f(x)\,dx = F(b)-F(a)"#))
        let fixtures: [(String, AnyView)] = [
            ("notes-inline-math", AnyView(SafeMessageText(text: "Référence[^1] et autre[^2].\n[^1]: Première note.\n[^2]: Deuxième note.\n\nÉnergie $E=mc^2$."))),
            ("block-math", AnyView(NativeMath.rendered(atoms))),
            ("diagram", AnyView(NativeMermaidView(graph: graph).diagram)),
            ("html-escapes", AnyView(SafeMessageText(text: ##"\*Pas italique\* et \# pas titre"## + "\n<div style=\"background:#ffeaa7; padding:10px; border-radius:5px;\"><strong>Encadré HTML :</strong> texte fictif.</div>")))
        ]
        for (name, content) in fixtures {
            for dark in [false, true] {
                UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
                    let renderer = ImageRenderer(content: content.padding(20)
                        .background(dark ? Color.black : Color.white).foregroundStyle(dark ? Color.white : Color.black)
                        .environment(\.colorScheme, dark ? .dark : .light))
                    renderer.proposedSize = ProposedViewSize(width: name == "diagram" ? 440 : 390, height: nil)
                    renderer.scale = 2
                    guard let image = renderer.uiImage else { XCTFail("Native snapshot unavailable"); return }
                    XCTAssertGreaterThan(image.size.height, 40)
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "rich116-" + name + (dark ? "-dark" : "-light")
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }

    func testMarkdownAlertsAndRulesStayOutOfCode() {
        for kind in MarkdownAlertKind.allCases {
            XCTAssertEqual(MessageMarkdownBlock.parse("> [!" + kind.rawValue + "]\n> Message **fictif**"), [.alert(kind, "Message **fictif**")])
        }
        XCTAssertEqual(MessageMarkdownBlock.parse("> [!UNKNOWN]\n> texte"), [.quote("[!UNKNOWN]\ntexte")])
        XCTAssertEqual(MessageMarkdownBlock.parse("---\n***\n___\n* * *"), [.separator, .separator, .separator, .separator])
        XCTAssertEqual(MessageMarkdownBlock.parse("\\---\n    ***\n`___`"), [.text("\\---\n    ***\n`___`")])
        let code = MessageCopyBlock.parse("```text\n> [!WARNING]\n---\n``` **literal**")
        XCTAssertEqual(code.first?.language, "text")
        XCTAssertTrue(code.first!.content.contains("> [!WARNING]\n---"))
    }

    func testTaskAndQuoteMarkdownBlocks() {
        XCTAssertEqual(MessageMarkdownBlock.parse("- [ ] À faire\n- [x] Fait\n> Une citation\n> suite"),
            [.task(false, "À faire"), .task(true, "Fait"), .quote("Une citation\nsuite")])
        XCTAssertEqual(MessageMarkdownBlock.parse("\\- [x] littéral\n    > code"), [.text("\\- [x] littéral\n    > code")])
        let sections = MessageCopyBlock.parse("```text\n- [x] brut\n> brut\n| A | B |\n| --- | --- |\n```\n- [ ] vrai")
        XCTAssertEqual(sections.first?.language, "text")
        XCTAssertEqual(sections.first?.content, "- [x] brut\n> brut\n| A | B |\n| --- | --- |\n")
        XCTAssertEqual(MessageMarkdownBlock.parse(sections.last!.content), [.task(false, "vrai")])
    }

    func testMarkdownTablesAndIncompleteStreamingRows() {
        XCTAssertEqual(MessageMarkdownBlock.parse("| Nom | Valeur |\n| :--- | ---: |\n| A | `x|y` |\n| incomplet"),
            [.table(["Nom", "Valeur"], [["A", "`x|y`"]]), .text("| incomplet")])
        XCTAssertEqual(MessageMarkdownBlock.cells("| a\\|b | c |"), ["a\\|b", "c"])
        XCTAssertEqual(MessageMarkdownBlock.parse("A | B\n--- | ---\nx | y"), [.table(["A", "B"], [["x", "y"]])])
        XCTAssertEqual(MessageMarkdownBlock.parse("A | B\n-- | --"), [.text("A | B\n-- | --")])
    }

    func testMarkdownLinksRemainClickableOnlyForAllowedSchemes() {
        let safe = MessageMarkdownBlock.inline("[Exemple](https://example.com/test) et `code`")
        XCTAssertTrue(safe.runs.contains { $0.link?.absoluteString == "https://example.com/test" })
        let blocked = MessageMarkdownBlock.inline("[Local](file:///private/test) [Script](javascript:alert)")
        XCTAssertFalse(blocked.runs.contains { $0.link != nil })
        XCTAssertFalse(MessageMarkdownBlock.isAllowedLink(URL(string: "custom://test")!))
        XCTAssertTrue(MessageMarkdownBlock.isAllowedLink(URL(string: "mailto:test@example.com")!))
    }

    func testCopyBlocksPreserveOnlyTheirExactSource() {
        let source = "Introduction\n```wlangage\n  # code `littéral`\n\tSuite()\n```\nConclusion\n```text\n  Texte\nligne 2\n```"
        let blocks = MessageCopyBlock.parse(source)
        XCTAssertEqual(blocks.map(\.content), ["Introduction\n", "  # code `littéral`\n\tSuite()\n", "Conclusion\n", "  Texte\nligne 2\n"])
        XCTAssertEqual(blocks.map(\.language), [nil, "wlangage", nil, "text"])
        XCTAssertEqual(MessageCopyBlock.parse(source), blocks)
        XCTAssertEqual(MessageCopyBlock.parse("Une `valeur` et ``` littéraux"), [.init(content: "Une `valeur` et ``` littéraux", language: nil)])
        XCTAssertEqual(MessageCopyBlock.parse("```swift\n  let x = 1").first?.content, "  let x = 1")
        XCTAssertEqual(MessageCopyBlock.parse("````text\n```\n# titre\n````").first?.content, "```\n# titre\n")
        XCTAssertEqual(MessageCopyBlock.parse("```text\nA\n```\nB").count, 2)
    }

    func testResponseSettingsMigrationAndServerIsolation() throws {
        var legacy = AppData()
        legacy.systemPrompt = "Consigne fictive conservée"
        legacy.temperature = 0.3
        var explicit = ServerProfile(name: "Deux", model: "b")
        explicit.systemInstruction = ""
        explicit.creativity = 1.2
        legacy.servers = [ServerProfile(name: "Un", model: "a"), explicit]
        legacy.migrateServerResponseSettings()
        XCTAssertEqual(legacy.servers[0].effectiveInstruction, "Consigne fictive conservée")
        XCTAssertEqual(legacy.servers[0].effectiveCreativity, 0.3)
        XCTAssertEqual(legacy.servers[1].effectiveInstruction, "")
        XCTAssertEqual(legacy.servers[1].effectiveCreativity, 1.2)
        legacy.systemPrompt = "Ancien global ignoré"
        legacy.migrateServerResponseSettings()
        XCTAssertEqual(legacy.servers[0].effectiveInstruction, "Consigne fictive conservée")
        let restored = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(restored.servers, legacy.servers)
        XCTAssertEqual(ServerProfile().effectiveInstruction, "")
        XCTAssertEqual(explicit.duplicate().effectiveCreativity, 1.2)
    }

    @MainActor
    func testLateCatalogCannotReplaceLimitsAfterSelectionOrServerSave() async throws {
        for scenario in ["selection", "save"] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let suite = "EudesCatalogTests." + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
            let profile = ServerProfile(name: "Fictif", baseURL: "https://192.168.254.254/v1", model: "alpha", availableModels: ["alpha", "beta"])
            var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
            try PrivateStorage(directory: directory).save(data)
            let client = CatalogGateFixture()
            let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })
            let loading = Task { await store.loadModels() }
            for _ in 0..<1000 { if await client.started { break }; await Task.yield() }
            if scenario == "selection" { store.selectDraftModel("beta") }
            else { try store.saveServer(profile, key: "") }
            await client.finish()
            await loading.value
            XCTAssertNil(store.selectedServer?.limits(for: "alpha").context)
            XCTAssertFalse(store.loadingModels)
            XCTAssertEqual(store.currentModel, scenario == "selection" ? "beta" : "alpha")
        }
    }

    @MainActor
    func testSendDoesNotRequireBudgetWarningConfirmation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesBudgetTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        var profile = ServerProfile(name: "Fictif", baseURL: "https://192.168.254.254/v1", model: "alpha")
        profile.setContextBudget(1000, model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let client = BackgroundFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })
        let accepted = await store.sendChecked("Fictif modifié")
        XCTAssertTrue(accepted)
        for _ in 0..<100 { await Task.yield() }
        store.stop()
        XCTAssertEqual(store.current?.messages.first?.text, "Fictif modifié")
        let sends = await client.sends; XCTAssertEqual(sends, 1)
        store.saveContextBudget(6000, profile: profile, model: "alpha")
        let restored = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })
        XCTAssertEqual(restored.selectedServer?.contextBudget(for: "alpha"), 6000)
        XCTAssertEqual(restored.data.maxTokens, 2048)
        XCTAssertEqual(restored.current?.messages.first?.text, "Fictif modifié")
    }

    @MainActor
    func testOversizedStandaloneMessageIsRejectedBeforeSendPreservingDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesOversizedDraftTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        var profile = ServerProfile(name: "Fictif", baseURL: "https://192.168.1.20/v1", model: "alpha")
        profile.setContextBudget(2_048, model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let client = BackgroundFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })

        let hugeDraft = String(repeating: "a", count: 7_921)
        let accepted = await store.sendChecked(hugeDraft)
        XCTAssertFalse(accepted)
        XCTAssertNil(store.current)
        XCTAssertTrue(store.data.conversations.isEmpty)
        let sends = await client.sends
        XCTAssertEqual(sends, 0)
        XCTAssertTrue(store.notice?.contains("Ta saisie est conservée") == true)
    }

    @MainActor
    func testFirstTurnContextExceededRestoresDraftAndRemovesEmptyConversation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesFirstTurnOverflowTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        var profile = ServerProfile(name: "Fictif", baseURL: "https://192.168.1.20/v1", model: "alpha")
        profile.setContextBudget(2_048, model: "alpha")
        var data = AppData(); data.servers = [profile]; data.selectedServerID = profile.id
        let storage = try PrivateStorage(directory: directory); try storage.save(data)
        let client = ContextExceededFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults, client: client, readKey: { _ in "" })

        let accepted = await store.sendChecked("Message dense qui dépasse au tokenizer")
        XCTAssertTrue(accepted)
        for _ in 0..<200 where store.isGenerating { await Task.yield() }
        XCTAssertFalse(store.isGenerating)
        XCTAssertNil(store.current)
        XCTAssertTrue(store.data.conversations.isEmpty)
        XCTAssertEqual(store.restoredDraft, "Message dense qui dépasse au tokenizer")
        XCTAssertEqual(store.consumeRestoredDraft(), "Message dense qui dépasse au tokenizer")
        XCTAssertNil(store.restoredDraft)
        XCTAssertTrue(store.notice?.contains("Ta saisie est conservée") == true)
    }

    @MainActor
    func testContextExceededWithPriorHistoryKeepsConversationForCompaction() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesHistoryOverflowTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        var profile = ServerProfile(name: "Fictif", baseURL: "https://192.168.1.20/v1", model: "alpha")
        profile.setContextBudget(2_048, model: "alpha")
        let longText = String(repeating: "Contenu précédent suffisamment long pour compacter. ", count: 6)
        let conversation = Conversation(
