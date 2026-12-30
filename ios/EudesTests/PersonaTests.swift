import XCTest
import CryptoKit
@testable import Eudes

final class PersonaTests: XCTestCase {

    func testBackwardCompatibleAppDataAndConversationDecoding() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "servers": [],
          "conversations": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "title": "Ancienne conversation",
              "serverID": "D9E8B79C-8DF2-4AF5-93B0-83552D804D16",
              "model": "Apple · sur cet appareil",
              "messages": [],
              "updatedAt": 0
            }
          ],
          "systemPrompt": "Consigne globale",
          "temperature": 0.7,
          "maxTokens": 2048
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(AppData.self, from: legacyJSON)
        XCTAssertEqual(decoded.schemaVersion, 1)
        XCTAssertNil(decoded.personas)
        XCTAssertNil(decoded.selectedPersonaID)
        XCTAssertEqual(decoded.conversations.count, 1)
        XCTAssertNil(decoded.conversations.first?.personaID)
    }

    func testPersonaModelRouterAutomaticAndFallback() {
        let largeDevice = DeviceProfile(
            machineIdentifier: "iPhone17,1",
            physicalMemory: 8 * 1024 * 1024 * 1024,
            processAvailableMemory: 6 * 1024 * 1024 * 1024
        )

        // Rôle raisonnement : choisit le premier modèle installé de la préférence (.reasoning).
        let reasoning = PersonaModelRouter.resolve(
            target: .automatic(role: .reasoning),
            installedLocalModelIDs: [LocalModelCatalog.qwen35_2b.id, LocalModelCatalog.qwen35_4b.id],
            appleAvailable: true,
            servers: [],
            device: largeDevice
        )
        XCTAssertEqual(reasoning.destination, .localModel(LocalModelCatalog.qwen35_4b.id))
        XCTAssertNil(reasoning.fallbackNotice)
        XCTAssertNil(reasoning.missingLocalModelID)

        // Modèle local précis non installé : repli vers un modèle local installé + identifiant manquant.
        let missingLocal = PersonaModelRouter.resolve(
            target: .localModel(id: LocalModelCatalog.phi4_mini.id),
            installedLocalModelIDs: [LocalModelCatalog.qwen35_2b.id],
            appleAvailable: false,
            servers: [],
            device: largeDevice
        )
        XCTAssertEqual(missingLocal.destination, .localModel(LocalModelCatalog.qwen35_2b.id))
        XCTAssertEqual(missingLocal.missingLocalModelID, LocalModelCatalog.phi4_mini.id)
        XCTAssertNotNil(missingLocal.fallbackNotice)

        // Rôle vision sans modèle vision installé : repli non bloquant vers Apple Intelligence.
        let missingVision = PersonaModelRouter.resolve(
            target: .automatic(role: .vision),
            installedLocalModelIDs: [],
            appleAvailable: true,
            servers: [],
            device: largeDevice
        )
        XCTAssertEqual(missingVision.destination, .appleIntelligence)
        XCTAssertNotNil(missingVision.fallbackNotice)
        XCTAssertEqual(missingVision.missingLocalModelID, LocalModelCatalog.vision.id)

        // Serveur supprimé : repli propre sans erreur fatale.
        let deletedServer = PersonaModelRouter.resolve(
            target: .server(serverID: UUID(), model: "custom-model"),
            installedLocalModelIDs: [LocalModelCatalog.text.id],
            appleAvailable: false,
            servers: [],
            device: largeDevice
        )
        XCTAssertEqual(deletedServer.destination, .localModel(LocalModelCatalog.text.id))
        XCTAssertNotNil(deletedServer.fallbackNotice)

        // Mode .current : ne modifie jamais le modèle actif.
        let unchanged = PersonaModelRouter.resolve(
            target: .current,
            installedLocalModelIDs: [LocalModelCatalog.text.id],
            appleAvailable: true,
            servers: [],
            device: largeDevice
        )
        XCTAssertEqual(unchanged.destination, .unchanged)
        XCTAssertNil(unchanged.fallbackNotice)
    }

    @MainActor
    func testAppStoreSeedsDefaultsCRUDAndRestore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = AppStore(storageDirectory: dir, defaults: UserDefaults(suiteName: "eudes.persona.\(UUID().uuidString)")!)
        XCTAssertEqual(store.personas.count, PersonaDefaults.all.count)
        XCTAssertFalse(store.canRestoreDefaultPersonas)

        // Création d'un persona personnalisé
        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        store.savePersona(custom)
        XCTAssertEqual(store.personas.count, PersonaDefaults.all.count + 1)

        // Duplication
        let copy = store.duplicatePersona(custom.id)
        XCTAssertNotNil(copy)
        XCTAssertEqual(store.personas.count, PersonaDefaults.all.count + 2)

        // Suppression d'un persona par défaut puis restauration sans perdre le persona personnalisé
        store.deletePersona(PersonaDefaults.visionID)
        XCTAssertTrue(store.canRestoreDefaultPersonas)
        XCTAssertFalse(store.personas.contains(where: { $0.id == PersonaDefaults.visionID }))

        store.restoreDefaultPersonas()
        XCTAssertFalse(store.canRestoreDefaultPersonas)
        XCTAssertTrue(store.personas.contains(where: { $0.id == PersonaDefaults.visionID }))
        XCTAssertTrue(store.personas.contains(where: { $0.id == custom.id }))
    }

    @MainActor
    func testSelectPersonaRoutesAndManualModelSwitchPreservesPersona() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-route-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = AppStore(storageDirectory: dir, defaults: UserDefaults(suiteName: "eudes.persona.route.\(UUID().uuidString)")!)
        let largeDevice = DeviceProfile(
            machineIdentifier: "iPhone17,1",
            physicalMemory: 8 * 1024 * 1024 * 1024,
            processAvailableMemory: 6 * 1024 * 1024 * 1024
        )

        // Enregistré avant la sélection du persona pour que selectServer soit un vrai changement manuel.
        let remote = ServerProfile(name: "Serveur test", baseURL: "http://192.168.1.20:11434/v1", model: "vision-local", allowsHTTP: true)
        try store.saveServer(remote, key: "")

        // Sélection du persona Réflexion -> route vers Qwen3.5 4B
        store.selectPersona(
            PersonaDefaults.reflexionID,
            installedLocalModelIDs: [LocalModelCatalog.qwen35_2b.id, LocalModelCatalog.qwen35_4b.id, LocalModelCatalog.vision.id],
            device: largeDevice
        )
        XCTAssertEqual(store.activePersona?.id, PersonaDefaults.reflexionID)
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_4b.id)
        XCTAssertFalse(store.personaModelOverridden)

        // Vérifie que la consigne et la créativité proviennent du persona sans altérer ServerProfile
        let profile = try XCTUnwrap(store.selectedServer)
        XCTAssertEqual(store.resolvedInstruction(for: store.current, profile: profile), PersonaDefaults.reflexion.systemInstruction)
        XCTAssertEqual(store.resolvedCreativity(for: store.current, profile: profile), PersonaDefaults.reflexion.creativity, accuracy: 0.001)
        XCTAssertNotEqual(profile.effectiveInstruction, PersonaDefaults.reflexion.systemInstruction)

        // Changement manuel vers un serveur (ou modèle vision) : conserve le persona actif !
        store.selectServer(remote.id)
        XCTAssertEqual(store.activePersona?.id, PersonaDefaults.reflexionID)
        XCTAssertTrue(store.personaModelOverridden)
        XCTAssertEqual(store.selectedServer?.id, remote.id)
    }

    @MainActor
    func testReopeningLocalConversationsRestoresEachConversationModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-local-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.local.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var reflexionConversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.qwen35_4b.id)
        reflexionConversation.personaID = PersonaDefaults.reflexionID
        var quotidienConversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.qwen35_2b.id)
        quotidienConversation.personaID = PersonaDefaults.quotidienID

        var data = AppData()
        data.personas = PersonaDefaults.all
        data.conversations = [reflexionConversation, quotidienConversation]
        data.selectedConversationID = quotidienConversation.id
        data.selectedServerID = ServerProfile.lfmTextID
        data.localModelID = LocalModelCatalog.qwen35_2b.id
        try PrivateStorage(directory: dir).save(data)

        let installed: Set<String> = [LocalModelCatalog.qwen35_2b.id, LocalModelCatalog.qwen35_4b.id]
        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             isLocalModelInstalled: { installed.contains($0.id) })
        XCTAssertEqual(store.currentModel, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.selectedServer?.model, LocalModelCatalog.qwen35_2b.id)

        store.selectConversation(reflexionConversation)
        XCTAssertEqual(store.activePersona?.id, PersonaDefaults.reflexionID)
        XCTAssertEqual(store.currentModel, LocalModelCatalog.qwen35_4b.id)
        XCTAssertEqual(store.selectedServer?.model, LocalModelCatalog.qwen35_4b.id)
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_4b.id)

        store.selectConversation(quotidienConversation)
        XCTAssertEqual(store.activePersona?.id, PersonaDefaults.quotidienID)
        XCTAssertEqual(store.currentModel, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.selectedServer?.model, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_2b.id)
    }

    @MainActor
    func testSavingAppearanceOnlyEditKeepsManualModelOverride() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-appearance-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppStore(storageDirectory: dir, defaults: defaults)
        let largeDevice = DeviceProfile(
            machineIdentifier: "iPhone17,1",
            physicalMemory: 8 * 1024 * 1024 * 1024,
            processAvailableMemory: 6 * 1024 * 1024 * 1024
        )
        let remote = ServerProfile(name: "Serveur test", baseURL: "http://192.168.1.20:11434/v1", model: "vision-local", allowsHTTP: true)
        try store.saveServer(remote, key: "")
        store.selectPersona(
            PersonaDefaults.reflexionID,
            installedLocalModelIDs: [LocalModelCatalog.qwen35_2b.id, LocalModelCatalog.qwen35_4b.id],
            device: largeDevice
        )
        store.selectServer(remote.id)
        XCTAssertTrue(store.personaModelOverridden)
        XCTAssertEqual(store.selectedServer?.id, remote.id)

        var edited = try XCTUnwrap(store.activePersona)
        edited.avatar.tint = .coral
        edited.avatar.shape = .cat
        store.savePersona(edited)
        XCTAssertEqual(store.activePersona?.avatar.tint, .coral)
        XCTAssertEqual(store.activePersona?.avatar.shape, .cat)
        XCTAssertTrue(store.personaModelOverridden)
        XCTAssertEqual(store.selectedServer?.id, remote.id)

        edited.modelTarget = .server(serverID: remote.id, model: "other-model")
        store.savePersona(edited)
        XCTAssertFalse(store.personaModelOverridden)
        XCTAssertEqual(store.selectedServer?.id, remote.id)
        XCTAssertEqual(store.currentModel, "other-model")
    }

    @MainActor
    func testDeletedLocalModelDoesNotReplaceInstalledGlobalModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-deleted-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.deleted.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let deletedConversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.qwen35_4b.id)
        let installedConversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.qwen35_2b.id)
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.conversations = [deletedConversation, installedConversation]
        data.selectedConversationID = deletedConversation.id
        data.selectedServerID = ServerProfile.lfmTextID
        data.localModelID = LocalModelCatalog.qwen35_2b.id
        try PrivateStorage(directory: dir).save(data)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             isLocalModelInstalled: { $0.id == LocalModelCatalog.qwen35_2b.id })
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.currentModel, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.selectedServer?.model, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_4b.id)

        store.selectConversation(installedConversation)
        store.selectConversation(deletedConversation)
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.currentModel, LocalModelCatalog.qwen35_2b.id)
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_4b.id)
    }

    @MainActor
    func testSelectingPersonaInEphemeralChatLeavesSavedConversationUntouched() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-ephemeral-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.ephemeral.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let remote = ServerProfile(name: "Serveur test", baseURL: "http://192.168.1.20:11434/v1", model: "vision-local", allowsHTTP: true)
        let saved = Conversation(serverID: remote.id, model: "vision-local")
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.servers = [remote]
        data.conversations = [saved]
        data.selectedConversationID = saved.id
        data.selectedServerID = remote.id
        data.localModelID = LocalModelCatalog.qwen35_2b.id
        try PrivateStorage(directory: dir).save(data)
        let workspaceURL = dir.appendingPathComponent("workspace.json")
        let workspaceBefore = try Data(contentsOf: workspaceURL)

        let store = AppStore(storageDirectory: dir, defaults: defaults)
        let largeDevice = DeviceProfile(
            machineIdentifier: "iPhone17,1",
            physicalMemory: 8 * 1024 * 1024 * 1024,
            processAvailableMemory: 6 * 1024 * 1024 * 1024
        )
        store.startEphemeralConversation()
        store.selectPersona(
            PersonaDefaults.reflexionID,
            installedLocalModelIDs: [LocalModelCatalog.qwen35_4b.id],
            device: largeDevice
        )

        // Le choix et le routage restent en mémoire pour la session éphémère.
        XCTAssertEqual(store.activePersona?.id, PersonaDefaults.reflexionID)
        XCTAssertEqual(store.selectedServer?.id, ServerProfile.lfmTextID)
        XCTAssertEqual(store.currentModel, LocalModelCatalog.qwen35_4b.id)
        let profile = try XCTUnwrap(store.selectedServer)
        XCTAssertEqual(store.resolvedInstruction(for: store.current, profile: profile), PersonaDefaults.reflexion.systemInstruction)

        // Le fichier et la conversation enregistrée sans persona explicite restent intacts.
        XCTAssertEqual(try Data(contentsOf: workspaceURL), workspaceBefore)
        let savedAfter = try XCTUnwrap(store.data.conversations.first)
        XCTAssertEqual(savedAfter.id, saved.id)
        XCTAssertEqual(savedAfter.serverID, remote.id)
        XCTAssertEqual(savedAfter.model, "vision-local")
        XCTAssertNil(savedAfter.personaID)
        XCTAssertNil(store.data.selectedPersonaID)
        XCTAssertEqual(store.data.selectedServerID, remote.id)
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_2b.id)

        // Après relance, le chat sans persona explicite n'hérite pas du choix éphémère.
        let reopened = AppStore(storageDirectory: dir, defaults: defaults)
        XCTAssertNil(reopened.activePersona)
        XCTAssertNil(reopened.current?.personaID)
        XCTAssertEqual(reopened.resolvedInstruction(for: reopened.current, profile: remote), remote.effectiveInstruction)
    }

    @MainActor
    func testSavingSharedPersonaReroutesAllLinkedConversations() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-shared-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.shared.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let oldServer = ServerProfile(name: "Ancien serveur", baseURL: "https://example.invalid/v1", model: "alpha")
        let newServer = ServerProfile(name: "Nouveau serveur", baseURL: "https://example.invalid/v2", model: "beta")
        let shared = Persona(
            name: "Partagé",
            subtitle: "Utilisé dans plusieurs chats",
            avatar: PersonaAvatar(shape: .round, expression: .happy, accessory: .none, tint: .indigo),
            systemInstruction: "Consigne partagée.",
            creativity: 0.5,
            modelTarget: .server(serverID: oldServer.id, model: "alpha")
        )
        var active = Conversation(serverID: oldServer.id, model: "alpha")
        active.personaID = shared.id
        var background = Conversation(serverID: oldServer.id, model: "alpha")
        background.personaID = shared.id
        let unlinked = Conversation(serverID: oldServer.id, model: "alpha")

        var data = AppData()
        data.personas = PersonaDefaults.all + [shared]
        data.servers = [oldServer, newServer]
        data.conversations = [active, background, unlinked]
        data.selectedConversationID = active.id
        data.selectedServerID = oldServer.id
        data.selectedPersonaID = shared.id
        try PrivateStorage(directory: dir).save(data)

        let store = AppStore(storageDirectory: dir, defaults: defaults)
        var edited = try XCTUnwrap(store.personas.first { $0.id == shared.id })
        edited.modelTarget = .server(serverID: newServer.id, model: "beta")
        edited.systemInstruction = "Nouvelle consigne partagée."
        store.savePersona(edited)

        for conversationID in [active.id, background.id] {
            let stored = try XCTUnwrap(store.data.conversations.first { $0.id == conversationID })
            XCTAssertEqual(stored.serverID, newServer.id)
            XCTAssertEqual(stored.model, "beta")
        }
        let storedUnlinked = try XCTUnwrap(store.data.conversations.first { $0.id == unlinked.id })
        XCTAssertEqual(storedUnlinked.serverID, oldServer.id)
        XCTAssertEqual(storedUnlinked.model, "alpha")
        XCTAssertEqual(store.selectedServer?.id, newServer.id)
        XCTAssertEqual(store.currentModel, "beta")
        XCTAssertEqual(store.activePersona?.systemInstruction, "Nouvelle consigne partagée.")

        let persisted = try PrivateStorage(directory: dir).load()
        for conversationID in [active.id, background.id] {
            let stored = try XCTUnwrap(persisted.conversations.first { $0.id == conversationID })
            XCTAssertEqual(stored.serverID, newServer.id)
            XCTAssertEqual(stored.model, "beta")
        }
        let persistedUnlinked = try XCTUnwrap(persisted.conversations.first { $0.id == unlinked.id })
        XCTAssertEqual(persistedUnlinked.serverID, oldServer.id)
        XCTAssertEqual(persistedUnlinked.model, "alpha")
    }

    @MainActor
    func testFailedPersonaSaveRollsBackLinkedConversationRoutes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-rollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.rollback.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let oldServer = ServerProfile(name: "Ancien serveur", baseURL: "https://example.invalid/v1", model: "alpha")
        let newServer = ServerProfile(name: "Nouveau serveur", baseURL: "https://example.invalid/v2", model: "beta")
        let shared = Persona(
            name: "Partagé",
            subtitle: "Utilisé dans plusieurs chats",
            avatar: PersonaAvatar(shape: .round, expression: .happy, accessory: .none, tint: .indigo),
            systemInstruction: "Consigne partagée.",
            creativity: 0.5,
            modelTarget: .server(serverID: oldServer.id, model: "alpha")
        )
        var active = Conversation(serverID: oldServer.id, model: "alpha")
        active.personaID = shared.id
        var background = Conversation(serverID: oldServer.id, model: "alpha")
        background.personaID = shared.id

        var data = AppData()
        data.personas = PersonaDefaults.all + [shared]
        data.servers = [oldServer, newServer]
        data.conversations = [active, background]
        data.selectedConversationID = active.id
        data.selectedServerID = oldServer.id
        data.selectedPersonaID = shared.id
        try PrivateStorage(directory: dir).save(data)

        let store = AppStore(storageDirectory: dir, defaults: defaults)
        let workspaceURL = dir.appendingPathComponent("workspace.json")
        try FileManager.default.removeItem(at: workspaceURL)
        try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: false)

        var edited = try XCTUnwrap(store.personas.first { $0.id == shared.id })
        edited.modelTarget = .server(serverID: newServer.id, model: "beta")
        store.savePersona(edited)

        XCTAssertNotNil(store.notice)
        XCTAssertEqual(store.personas.first { $0.id == shared.id }?.modelTarget, .server(serverID: oldServer.id, model: "alpha"))
        for conversationID in [active.id, background.id] {
            let stored = try XCTUnwrap(store.data.conversations.first { $0.id == conversationID })
            XCTAssertEqual(stored.serverID, oldServer.id)
            XCTAssertEqual(stored.model, "alpha")
        }
        XCTAssertEqual(store.selectedServer?.id, oldServer.id)
        XCTAssertEqual(store.currentModel, "alpha")
    }

    @MainActor
    func testVoiceShortcutPersistsActivePersona() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-voice-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.voice.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let remote = ServerProfile(name: "Serveur test", baseURL: "https://example.invalid/v1", model: "vision-local",
                                   systemInstruction: "Consigne du serveur.")
        let persona = Persona(
            name: "Guide vocal",
            subtitle: "Réponses courtes",
            avatar: PersonaAvatar(shape: .round, expression: .happy, accessory: .none, tint: .sage),
            systemInstruction: "Réponds comme un guide concis.",
            creativity: 0.4,
            modelTarget: .current
        )
        var data = AppData()
        data.personas = PersonaDefaults.all + [persona]
        data.servers = [remote]
        data.selectedServerID = remote.id
        data.selectedPersonaID = persona.id
        try PrivateStorage(directory: dir).save(data)

        let client = PersonaInstructionRecordingClient()
        let store = AppStore(storageDirectory: dir, defaults: defaults, client: client,
                             readKey: { _ in "" }, responseContinuation: NoResponseContinuation(),
                             applicationIsActive: { true }, protectedDataAvailable: { true })
        let answer = try await store.answerShortcut("Quelle heure est-il ?")
        XCTAssertEqual(answer, "Réponse vocale fictive")

        let prompts = await client.prompts
        let expected = VoiceResponseInstruction.appending(
            to: persona.systemInstruction,
            voiceInstruction: VoiceResponseInstruction.selected(defaults: defaults)
        )
        XCTAssertEqual(prompts.last, expected)
        XCTAssertEqual(store.current?.personaID, persona.id)
        let persisted = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(persisted.conversations.first?.personaID, persona.id)
        let reopened = AppStore(storageDirectory: dir, defaults: defaults, client: client, readKey: { _ in "" })
        XCTAssertEqual(reopened.activePersona?.id, persona.id)
    }

    @MainActor
    func testVoiceShortcutDuringEphemeralSessionDoesNotPersistTemporaryPersonaLink() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-voice-ephemeral-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.voice.ephemeral.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let oldServer = ServerProfile(name: "Ancien serveur", baseURL: "https://example.invalid/v1", model: "alpha")
        let newServer = ServerProfile(name: "Nouveau serveur", baseURL: "https://example.invalid/v2", model: "beta")
        let shared = Persona(
            name: "Guide vocal",
            subtitle: "Réponses courtes",
            avatar: PersonaAvatar(shape: .round, expression: .happy, accessory: .none, tint: .sage),
            systemInstruction: "Réponds comme un guide concis.",
            creativity: 0.4,
            modelTarget: .current
        )
        var data = AppData()
        data.personas = PersonaDefaults.all + [shared]
        data.servers = [oldServer, newServer]
        data.selectedServerID = oldServer.id
        try PrivateStorage(directory: dir).save(data)

        let client = PersonaInstructionRecordingClient()
        let store = AppStore(storageDirectory: dir, defaults: defaults, client: client,
                             readKey: { _ in "" }, responseContinuation: NoResponseContinuation(),
                             applicationIsActive: { true }, protectedDataAvailable: { true })
        store.startEphemeralConversation()
        store.selectPersona(shared.id)
        XCTAssertEqual(store.activePersona?.id, shared.id)

        let answer = try await store.answerShortcut("Quelle heure est-il ?")
        XCTAssertEqual(answer, "Réponse vocale fictive")
        let prompts = await client.prompts
        let expected = VoiceResponseInstruction.appending(
            to: shared.systemInstruction,
            voiceInstruction: VoiceResponseInstruction.selected(defaults: defaults)
        )
        XCTAssertEqual(prompts.last, expected)
        XCTAssertNil(store.data.selectedPersonaID)
        XCTAssertTrue(store.isEphemeralMode)

        let persisted = try PrivateStorage(directory: dir).load()
        let voiceConversation = try XCTUnwrap(persisted.conversations.first)
        XCTAssertNil(voiceConversation.personaID)
        XCTAssertEqual(voiceConversation.serverID, oldServer.id)
        XCTAssertEqual(voiceConversation.model, "alpha")

        // Après la session éphémère, modifier la cible du persona ne re-route pas la conversation vocale.
        store.discardEphemeralConversation()
        var edited = try XCTUnwrap(store.personas.first { $0.id == shared.id })
        edited.modelTarget = .server(serverID: newServer.id, model: "beta")
        store.savePersona(edited)
        let afterEdit = try XCTUnwrap(try PrivateStorage(directory: dir).load().conversations.first)
        XCTAssertEqual(afterEdit.serverID, oldServer.id)
        XCTAssertEqual(afterEdit.model, "alpha")
        XCTAssertNil(afterEdit.personaID)
    }

    @MainActor
    func testGenerationAndRetryUseInstalledFallbackModel() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-generation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.generation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let conversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.qwen35_4b.id)
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        data.selectedServerID = ServerProfile.lfmTextID
        data.localModelID = LocalModelCatalog.qwen35_2b.id
        try PrivateStorage(directory: dir).save(data)

        let local = PersonaModelRecordingClient()
        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             localModelClient: local,
                             appleAvailability: { .unsupportedOS },
                             readKey: { _ in XCTFail("Local generation must not read an API key"); return "" },
                             isLocalModelInstalled: { $0.id == LocalModelCatalog.qwen35_2b.id })
        let sent = await store.sendChecked("Bonjour")
        XCTAssertTrue(sent)
        for _ in 0..<1000 {
            if !store.isGenerating { break }
            await Task.yield()
        }
        XCTAssertFalse(store.isGenerating)
        XCTAssertEqual(local.seenModels, [LocalModelCatalog.qwen35_2b.id])
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_4b.id)

        await store.retryChecked()
        for _ in 0..<1000 {
            if !store.isGenerating { break }
            await Task.yield()
        }
        XCTAssertFalse(store.isGenerating)
        XCTAssertEqual(local.seenModels, [LocalModelCatalog.qwen35_2b.id, LocalModelCatalog.qwen35_2b.id])
        XCTAssertEqual(store.current?.model, LocalModelCatalog.qwen35_4b.id)
    }

    @MainActor
    func testLegacyV1WorkspacePersonasAreMigratedToSeparateFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.migration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let expectedPersonas = PersonaDefaults.all + [custom]
        let linked = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.text.id,
                                  personaID: custom.id)
        var legacy = AppData()
        legacy.personas = expectedPersonas
        legacy.selectedPersonaID = custom.id
        legacy.conversations = [linked]
        legacy.selectedConversationID = linked.id
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(legacy).write(to: dir.appendingPathComponent("workspace.json"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("personas.json").path))

        let storage = try PrivateStorage(directory: dir)
        let migrated = try storage.load()
        XCTAssertEqual(migrated.personas, expectedPersonas)
        XCTAssertEqual(migrated.selectedPersonaID, custom.id)
        XCTAssertEqual(migrated.conversations.first?.personaID, custom.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("personas.json").path))

        // Une version antérieure rouvre l'espace de travail et l'enregistre sans les champs personas.
        try simulateOlderVersionSave(in: dir)

        let reopened = AppStore(storageDirectory: dir, defaults: defaults)
        XCTAssertEqual(reopened.personas, expectedPersonas)
        XCTAssertEqual(reopened.data.selectedPersonaID, custom.id)
        XCTAssertEqual(reopened.data.conversations.first?.personaID, custom.id)
        XCTAssertEqual(reopened.persona(for: reopened.data.conversations.first)?.id, custom.id)
    }

    @MainActor
    func testPersonaStateStaysOutOfWorkspaceAndSurvivesOlderVersionOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-isolated-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.isolated.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let linked = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.text.id,
                                  personaID: custom.id)
        var data = AppData()
        data.personas = PersonaDefaults.all + [custom]
        data.selectedPersonaID = custom.id
        data.conversations = [linked]
        data.selectedConversationID = linked.id
        let storage = try PrivateStorage(directory: dir)
        try storage.save(data)

        let workspace = try jsonObject(at: dir.appendingPathComponent("workspace.json"))
        XCTAssertNil(workspace["personas"])
        XCTAssertNil(workspace["selectedPersonaID"])
        let conversations = try XCTUnwrap(workspace["conversations"] as? [[String: Any]])
        XCTAssertNil(conversations.first?["personaID"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("personas.json").path))

        // Une version antérieure réécrit workspace.json et y ajoute une conversation sans persona.
        try simulateOlderVersionSave(in: dir) { workspace in
            var conversations = workspace["conversations"] as? [[String: Any]] ?? []
            conversations.append([
                "id": UUID().uuidString,
                "title": "Conversation ancienne version",
                "serverID": ServerProfile.lfmTextID.uuidString,
                "model": LocalModelCatalog.text.id,
                "messages": [],
                "updatedAt": 0
            ])
            workspace["conversations"] = conversations
        }

        let reopened = AppStore(storageDirectory: dir, defaults: defaults)
        XCTAssertEqual(reopened.personas, data.personas)
        XCTAssertEqual(reopened.data.selectedPersonaID, custom.id)
        XCTAssertEqual(reopened.data.conversations.first(where: { $0.id == linked.id })?.personaID, custom.id)
        XCTAssertNil(reopened.data.conversations.first(where: { $0.title == "Conversation ancienne version" })?.personaID)
    }

    func testPersonaWriteFailureKeepsWorkspaceChangesDurableAndRetriesPersonaSave() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-decoupled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = ServerProfile(name: "Serveur test", baseURL: "http://192.168.1.20:11434/v1",
                                   model: "vision-local", allowsHTTP: true)
        let oldPersona = PersonaDefaults.quotidien
        let oldConversation = Conversation(title: "Suivi", serverID: server.id, model: server.model,
                                           personaID: oldPersona.id)
        var oldData = AppData()
        oldData.servers = [server]
        oldData.personas = [oldPersona]
        oldData.selectedPersonaID = oldPersona.id
        oldData.conversations = [oldConversation]
        oldData.selectedConversationID = oldConversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(oldData), .complete)
        let personaURL = dir.appendingPathComponent("personas.json")
        let oldPersonasData = try Data(contentsOf: personaURL)

        let newPersona = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let newConversation = Conversation(serverID: server.id, model: server.model, personaID: newPersona.id)
        var tracked = oldConversation
        var message = ChatMessage(role: .assistant, text: "")
        message.remoteResponse = RemoteResponseReference(responseID: "resp-1", serverID: server.id,
                                                         baseURL: server.baseURL, cancelRequested: true)
        tracked.messages = [message]
        var updated = oldData
        updated.personas = [oldPersona, newPersona]
        updated.selectedPersonaID = newPersona.id
        updated.conversations = [tracked, newConversation]

        let failing = try PrivateStorage(directory: dir, writePersonaData: { _, _ in
            throw EudesError.storage("fixture")
        })
        XCTAssertEqual(try failing.save(updated), .personasNotSaved)

        // L'historique et l'arrêt demandé sont durables même si personas.json n'a pas été écrit.
        let afterFailure = try storage.load()
        let trackedAfterFailure = afterFailure.conversations.first { $0.id == tracked.id }
        XCTAssertEqual(trackedAfterFailure?.messages.first?.remoteResponse?.cancelRequested, true)
        XCTAssertEqual(afterFailure.conversations.first { $0.id == tracked.id }?.personaID, oldPersona.id)
        XCTAssertNil(afterFailure.conversations.first { $0.id == newConversation.id }?.personaID)
        XCTAssertEqual(afterFailure.personas, [oldPersona])
        XCTAssertEqual(afterFailure.selectedPersonaID, oldPersona.id)
        XCTAssertEqual(try Data(contentsOf: personaURL), oldPersonasData)

        // Une sauvegarde ultérieure complète publie les personas et leurs liens.
        XCTAssertEqual(try storage.save(updated), .complete)
        let retried = try storage.load()
        XCTAssertEqual(retried.personas, updated.personas)
        XCTAssertEqual(retried.selectedPersonaID, newPersona.id)
        XCTAssertEqual(retried.conversations.first { $0.id == newConversation.id }?.personaID, newPersona.id)
    }

    func testStrictSavePreservesPreviousGenerationWhenPersonaWriteFails() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-strict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let oldPersona = PersonaDefaults.quotidien
        let oldConversation = Conversation(title: "Ancienne", serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.text.id, personaID: oldPersona.id)
        var oldData = AppData()
        oldData.personas = [oldPersona]
        oldData.selectedPersonaID = oldPersona.id
        oldData.conversations = [oldConversation]
        oldData.selectedConversationID = oldConversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(oldData), .complete)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))
        let oldPersonaData = try Data(contentsOf: dir.appendingPathComponent("personas.json"))

        let newPersona = Persona(
            name: "Nouveau",
            subtitle: "Strict",
            avatar: PersonaAvatar(shape: .cloud, expression: .happy, accessory: .sparkle, tint: .amber),
            systemInstruction: "Instruction du nouveau persona",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .current
        )
        let newConversation = Conversation(title: "Nouvelle", serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.text.id, personaID: newPersona.id)
        var updated = oldData
        updated.personas = [oldPersona, newPersona]
        updated.selectedPersonaID = newPersona.id
        updated.conversations = [oldConversation, newConversation]
        updated.servers = [ServerProfile(name: "Ajout", baseURL: "https://example.invalid/v1", model: "alpha")]

        let failing = try PrivateStorage(directory: dir, writePersonaData: { _, _ in
            throw EudesError.storage("fixture")
        })
        XCTAssertEqual(try failing.save(updated, requirePersonas: true), .personasNotSaved)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("workspace.json")), oldWorkspace)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("personas.json")), oldPersonaData)
        for name in [".storage-transaction", ".workspace.json.next", ".personas.json.next",
                     ".workspace.json.prev", ".personas.json.prev"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path), name)
        }

        XCTAssertEqual(try storage.save(updated, requirePersonas: true), .complete)
        let reloaded = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(reloaded.personas, updated.personas)
        XCTAssertEqual(reloaded.selectedPersonaID, newPersona.id)
        XCTAssertEqual(reloaded.conversations.first { $0.id == newConversation.id }?.personaID, newPersona.id)
    }

    func testRecoveryKeepsUnsupportedSidecarIntact() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-recovery-guard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let conversation = Conversation(title: "Conservée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var oldData = AppData()
        oldData.personas = PersonaDefaults.all
        oldData.selectedPersonaID = PersonaDefaults.quotidienID
        oldData.conversations = [conversation]
        oldData.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(oldData), .complete)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))

        var newData = oldData
        newData.systemPrompt = "Nouvelle consigne"
        let newWorkspace = try JSONEncoder().encode(newData)
        let newPersona = try JSONEncoder().encode(oldData)
        try newWorkspace.write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try newPersona.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)
        let marker = "{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"\(digest(oldWorkspace))\"}"
        try Data(marker.utf8).write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)
        let personaURL = dir.appendingPathComponent("personas.json")
        let future = Data("{\"schemaVersion\":2,\"conversationPersonaIDs\":{}}".utf8)
        try future.write(to: personaURL, options: .atomic)

        let loaded = try storage.load()
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
        XCTAssertTrue(storage.personaRecoveryFailed)
        XCTAssertNil(loaded.personas)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".personas.json.next").path))
    }

    func testStaleStagedPersonaIsNotPublishedWithoutMatchingWorkspace() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-stale-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let conversation = Conversation(title: "Conservée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var data = AppData()
        data.personas = [PersonaDefaults.quotidien]
        data.selectedPersonaID = PersonaDefaults.quotidienID
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(data), .complete)

        let stagedPersona = Data("""
        {"schemaVersion":1,"selectedPersonaID":"\(PersonaDefaults.visionID.uuidString)","conversationPersonaIDs":{}}
        """.utf8)
        try stagedPersona.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)
        try Data("{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"conflit\"}".utf8)
            .write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)

        let loaded = try storage.load()
        XCTAssertEqual(loaded.personas, [PersonaDefaults.quotidien])
        XCTAssertEqual(loaded.selectedPersonaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(loaded.conversations.first?.personaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(try storage.save(data), .complete)
    }

    @MainActor
    func testRecoveryConflictDoesNotPublishStagedPersonaWithoutAppliedWorkspace() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-recovery-conflict-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-recovery-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let oldPersona = PersonaDefaults.quotidien
        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: oldPersona.id)
        var oldData = AppData()
        oldData.personas = [oldPersona]
        oldData.selectedPersonaID = oldPersona.id
        oldData.conversations = [conversation]
        oldData.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(oldData), .complete)

        let newPersona = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        var newConversation = conversation
        newConversation.personaID = newPersona.id
        var newData = AppData()
        newData.personas = [newPersona]
        newData.selectedPersonaID = newPersona.id
        newData.conversations = [newConversation]
        newData.selectedConversationID = newConversation.id
        XCTAssertEqual(try PrivateStorage(directory: stagedDir).save(newData), .complete)
        let newWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let newPersonas = try Data(contentsOf: stagedDir.appendingPathComponent("personas.json"))

        // Simule une coupure après publication du marqueur, puis une version antérieure
        // qui ajoute un nouvel historique avant le retour sur cette version.
        try newWorkspace.write(to: dir.appendingPathComponent("workspace.json"), options: .atomic)
        try newWorkspace.write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try newPersonas.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)
        try Data("{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"ancien\"}".utf8)
            .write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)
        let added = Conversation(title: "Conversation ancienne version", serverID: ServerProfile.lfmTextID,
                                 model: LocalModelCatalog.text.id)
        try simulateOlderVersionSave(in: dir) { workspace in
            var conversations = workspace["conversations"] as? [[String: Any]] ?? []
            conversations.append([
                "id": added.id.uuidString,
                "title": added.title,
                "serverID": added.serverID.uuidString,
                "model": added.model,
                "messages": [],
                "updatedAt": 0
            ])
            workspace["conversations"] = conversations
        }

        let recovered = try storage.load()
        XCTAssertEqual(Set(recovered.conversations.map(\.id)), Set([conversation.id, added.id]))
        XCTAssertEqual(recovered.conversations.first { $0.id == conversation.id }?.personaID, oldPersona.id)
        XCTAssertNil(recovered.conversations.first { $0.id == added.id }?.personaID)
        XCTAssertEqual(recovered.personas, [oldPersona])
        XCTAssertEqual(recovered.selectedPersonaID, oldPersona.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".workspace.json.next").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".personas.json.next").path))
    }

    func testUnreadableTransactionMarkerDoesNotReplayStagedFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-bad-marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let conversation = Conversation(title: "Conservée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.selectedPersonaID = PersonaDefaults.quotidienID
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(data), .complete)
        let workspaceURL = dir.appendingPathComponent("workspace.json")
        let personaURL = dir.appendingPathComponent("personas.json")
        let workspaceBefore = try Data(contentsOf: workspaceURL)
        let personaBefore = try Data(contentsOf: personaURL)

        try Data("{\"schemaVersion\":1,\"conversations\":[]}".utf8)
            .write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try Data("{\"schemaVersion\":1,\"selectedPersonaID\":\"\(PersonaDefaults.visionID.uuidString)\",\"conversationPersonaIDs\":{}}".utf8)
            .write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)
        try Data("{ marqueur illisible".utf8)
            .write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)

        let loaded = try storage.load()
        XCTAssertEqual(loaded.conversations.map(\.id), [conversation.id])
        XCTAssertEqual(loaded.conversations.first?.personaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(loaded.personas, PersonaDefaults.all)
        XCTAssertEqual(loaded.selectedPersonaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(try Data(contentsOf: workspaceURL), workspaceBefore)
        XCTAssertEqual(try Data(contentsOf: personaURL), personaBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".workspace.json.next").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".personas.json.next").path))
    }

    func testFailedLegacyMigrationKeepsPersonasInWorkspaceFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-migration-failure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: custom.id)
        let legacyPersonas = PersonaDefaults.all + [custom]
        var legacy = AppData()
        legacy.personas = legacyPersonas
        legacy.selectedPersonaID = custom.id
        legacy.conversations = [conversation]
        legacy.selectedConversationID = conversation.id
        try JSONEncoder().encode(legacy).write(to: dir.appendingPathComponent("workspace.json"))
        let personaURL = dir.appendingPathComponent("personas.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath: personaURL.path))

        let failing = try PrivateStorage(directory: dir, writePersonaData: { _, _ in
            throw EudesError.storage("fixture")
        })
        let loaded = try failing.load()
        XCTAssertEqual(loaded.personas, legacyPersonas)
        XCTAssertEqual(loaded.selectedPersonaID, custom.id)
        XCTAssertEqual(loaded.conversations.first?.personaID, custom.id)
        XCTAssertTrue(failing.personaMigrationFailed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: personaURL.path))

        XCTAssertEqual(try failing.save(loaded), .personasNotSaved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: personaURL.path))
        let workspace = try jsonObject(at: dir.appendingPathComponent("workspace.json"))
        XCTAssertNotNil(workspace["personas"])
        XCTAssertEqual(workspace["selectedPersonaID"] as? String, custom.id.uuidString)
        let conversations = workspace["conversations"] as? [[String: Any]]
        XCTAssertEqual(conversations?.first?["personaID"] as? String, custom.id.uuidString)

        let storage = try PrivateStorage(directory: dir)
        let migrated = try storage.load()
        XCTAssertFalse(storage.personaMigrationFailed)
        XCTAssertEqual(migrated.personas, legacyPersonas)
        XCTAssertEqual(migrated.selectedPersonaID, custom.id)
        XCTAssertEqual(migrated.conversations.first?.personaID, custom.id)
        XCTAssertEqual(try storage.save(migrated), .complete)
        let workspaceAfter = try jsonObject(at: dir.appendingPathComponent("workspace.json"))
        XCTAssertNil(workspaceAfter["personas"])
        XCTAssertNil(workspaceAfter["selectedPersonaID"])
        let conversationsAfter = workspaceAfter["conversations"] as? [[String: Any]]
        XCTAssertNil(conversationsAfter?.first?["personaID"])
        let reloaded = try storage.load()
        XCTAssertEqual(reloaded.personas, legacyPersonas)
        XCTAssertEqual(reloaded.selectedPersonaID, custom.id)
        XCTAssertEqual(reloaded.conversations.first?.personaID, custom.id)
    }

    @MainActor
    func testCorruptPersonaFileIsQuarantinedWithoutBlockingWorkspaceHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-corrupt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.corrupt.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let conversation = Conversation(title: "Historique conservé", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: custom.id)
        var data = AppData()
        data.personas = PersonaDefaults.all + [custom]
        data.selectedPersonaID = custom.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        try storage.save(data)

        let personaURL = dir.appendingPathComponent("personas.json")
        let corrupt = Data("{ pas du json".utf8)
        try corrupt.write(to: personaURL, options: .atomic)

        let loaded = try storage.load()
        XCTAssertEqual(loaded.conversations.map(\.id), [conversation.id])
        XCTAssertEqual(loaded.conversations.first?.messages, conversation.messages)
        XCTAssertNil(loaded.conversations.first?.personaID)
        XCTAssertNil(loaded.personas)
        XCTAssertNil(loaded.selectedPersonaID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: personaURL.path))
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let backup = try XCTUnwrap(files.first {
            $0.lastPathComponent.hasPrefix("personas.corrupt-") && $0.pathExtension == "json"
        })
        XCTAssertEqual(try Data(contentsOf: backup), corrupt)
        XCTAssertEqual(try backup.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertTrue(storage.personaFileQuarantined)

        let store = AppStore(storageDirectory: dir, defaults: defaults, appleAvailability: { .unsupportedOS })
        XCTAssertNil(store.startupError)
        XCTAssertEqual(store.data.conversations.map(\.id), [conversation.id])
        XCTAssertEqual(store.personas, PersonaDefaults.all)
        XCTAssertEqual(try storage.save(data), .complete)
        let reloaded = try storage.load()
        XCTAssertEqual(reloaded.personas, data.personas)
        XCTAssertEqual(reloaded.conversations.first?.personaID, custom.id)

        // Un schéma inconnu reste en place et n'est jamais remplacé par un état par défaut.
        let future = Data("{\"schemaVersion\":2,\"conversationPersonaIDs\":{}}".utf8)
        try future.write(to: personaURL, options: .atomic)
        let futureLoaded = try storage.load()
        XCTAssertEqual(futureLoaded.conversations.map(\.id), [conversation.id])
        XCTAssertNil(futureLoaded.personas)
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
        let futureFiles = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertEqual(futureFiles.filter { $0.lastPathComponent.hasPrefix("personas.corrupt-") }.count, 1)

        // L'historique reste enregistrable sans écraser le fichier personas inconnu.
        XCTAssertEqual(try storage.save(data), .personasNotSaved)
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
        let afterSave = try storage.load()
        XCTAssertEqual(afterSave.conversations.map(\.id), [conversation.id])
        XCTAssertNil(afterSave.personas)
    }

    @MainActor
    func testAppStoreReportsUnsavedPersonaChangesInHistoryOnlyMode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-history-only-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.historyOnly.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let conversation = Conversation(title: "Historique conservé", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.selectedPersonaID = PersonaDefaults.quotidienID
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(data), .complete)
        let personaURL = dir.appendingPathComponent("personas.json")
        let future = Data("{\"schemaVersion\":2,\"conversationPersonaIDs\":{}}".utf8)
        try future.write(to: personaURL, options: .atomic)

        let store = AppStore(storageDirectory: dir, defaults: defaults, appleAvailability: { .unsupportedOS })
        XCTAssertNil(store.startupError)
        XCTAssertEqual(store.data.conversations.map(\.id), [conversation.id])

        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        XCTAssertFalse(store.savePersona(custom))
        XCTAssertFalse(store.personas.contains(where: { $0.id == custom.id }))
        XCTAssertTrue(store.personaSaveFailed)
        XCTAssertEqual(store.notice, AppStore.personaSaveFailureMessage)
        XCTAssertEqual(try Data(contentsOf: personaURL), future)

        // L'historique et les autres réglages restent enregistrables sans alerte persona parasite.
        store.notice = nil
        store.saveSettings(prompt: "Consigne", temperature: 0.5, maxTokens: 1024)
        XCTAssertNil(store.notice)
        XCTAssertEqual(try PrivateStorage(directory: dir).load().systemPrompt, "Consigne")

        // Le changement de sélection n'est pas accepté silencieusement.
        let beforeSelected = store.data.selectedPersonaID
        XCTAssertFalse(store.selectPersona(PersonaDefaults.reflexionID, installedLocalModelIDs: []))
        XCTAssertEqual(store.data.selectedPersonaID, beforeSelected)
        XCTAssertEqual(store.notice, AppStore.personaSaveFailureMessage)

        // Une restauration conserve le sidecar illisible dans cette version mais
        // rétablit l’historique et les réglages sans personas.
        let importedConversation = Conversation(title: "Importée", serverID: ServerProfile.lfmTextID,
                                                model: LocalModelCatalog.text.id, personaID: custom.id)
        var imported = AppData()
        imported.personas = PersonaDefaults.all + [custom]
        imported.selectedPersonaID = custom.id
        imported.conversations = [importedConversation]
        imported.selectedConversationID = importedConversation.id
        imported.systemPrompt = "Consigne restaurée"
        XCTAssertTrue(store.replaceAllData(imported))
        XCTAssertEqual(store.data.conversations.map(\.id), [importedConversation.id])
        XCTAssertNil(store.data.conversations.first?.personaID)
        XCTAssertNil(store.data.personas)
        XCTAssertEqual(store.notice, "La restauration a conservé les personas enregistrés, illisibles dans cette version. L’historique a été restauré.")
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
        let restored = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(restored.conversations.map(\.id), [importedConversation.id])
        XCTAssertEqual(restored.systemPrompt, "Consigne restaurée")
        XCTAssertNil(restored.personas)
        XCTAssertNil(restored.selectedPersonaID)
    }

    @MainActor
    func testAppStoreReportsFailedLegacyMigrationWithoutLosingPersonas() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-app-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "eudes.persona.appMigration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let custom = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: custom.id)
        let expectedPersonas = PersonaDefaults.all + [custom]
        var legacy = AppData()
        legacy.personas = expectedPersonas
        legacy.selectedPersonaID = custom.id
        legacy.conversations = [conversation]
        legacy.selectedConversationID = conversation.id
        try JSONEncoder().encode(legacy).write(to: dir.appendingPathComponent("workspace.json"))

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             appleAvailability: { .unsupportedOS },
                             storageFactory: { directory in
            try PrivateStorage(directory: directory, writePersonaData: { _, _ in
                throw EudesError.storage("fixture")
            })
        })
        XCTAssertNil(store.startupError)
        XCTAssertEqual(store.notice, AppStore.personaMigrationFailureMessage)
        XCTAssertTrue(store.personaSaveFailed)
        XCTAssertEqual(store.personas, expectedPersonas)
        XCTAssertEqual(store.data.selectedPersonaID, custom.id)
        XCTAssertEqual(store.data.conversations.first?.personaID, custom.id)

        store.saveSettings(prompt: "Consigne", temperature: 0.4, maxTokens: 1024)
        XCTAssertEqual(store.notice, AppStore.personaMigrationFailureMessage)
        let workspace = try jsonObject(at: dir.appendingPathComponent("workspace.json"))
        XCTAssertNotNil(workspace["personas"])
        let conversations = workspace["conversations"] as? [[String: Any]]
        XCTAssertEqual(conversations?.first?["personaID"] as? String, custom.id.uuidString)
    }

    func testFuturePersonaSchemaWithUnknownShapeIsPreservedWithoutQuarantine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-future-shape-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let conversation = Conversation(title: "Historique conservé", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.selectedPersonaID = PersonaDefaults.quotidienID
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(data), .complete)
        let personaURL = dir.appendingPathComponent("personas.json")
        let future = Data("{\"schemaVersion\":2,\"newPayload\":{\"items\":[]}}".utf8)
        try future.write(to: personaURL, options: .atomic)

        let loaded = try storage.load()
        XCTAssertNil(loaded.personas)
        XCTAssertEqual(loaded.conversations.map(\.id), [conversation.id])
        XCTAssertTrue(storage.personaFilePreserved)
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.contains { $0.lastPathComponent.hasPrefix("personas.corrupt-") })

        XCTAssertEqual(try storage.save(data), .personasNotSaved)
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
    }

    func testSaveFailsBeforeStagingWhenWorkspaceSnapshotIsUnreadable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-snapshot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let conversation = Conversation(title: "Conservée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var data = AppData()
        data.personas = [PersonaDefaults.quotidien]
        data.selectedPersonaID = PersonaDefaults.quotidienID
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(data), .complete)
        let workspaceURL = dir.appendingPathComponent("workspace.json")
        let personaURL = dir.appendingPathComponent("personas.json")
        let personaBefore = try Data(contentsOf: personaURL)
        try FileManager.default.removeItem(at: workspaceURL)
        try FileManager.default.createDirectory(at: workspaceURL, withIntermediateDirectories: false)

        var changed = data
        changed.systemPrompt = "Modification refusée"
        XCTAssertThrowsError(try storage.save(changed))
        XCTAssertEqual(try Data(contentsOf: personaURL), personaBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".workspace.json.next").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".personas.json.next").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
    }

    @MainActor
    func testRejectedPersonaActivationDoesNotPersistEditedPersona() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-rejected-activation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.rejectedActivation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var initial = AppData()
        initial.personas = PersonaDefaults.all
        initial.selectedPersonaID = PersonaDefaults.quotidienID
        initial.conversations = [conversation]
        initial.selectedConversationID = conversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(initial), .complete)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             appleAvailability: { .unsupportedOS },
                             storageFactory: { directory in
            try PrivateStorage(directory: directory, writePersonaData: { _, _ in
                throw EudesError.storage("fixture")
            })
        })
        let candidate = Persona(
            name: "Persona rejeté",
            subtitle: "Ne doit pas rester",
            avatar: PersonaAvatar(shape: .bot, expression: .calm, accessory: .none, tint: .monochrome),
            systemInstruction: "Instruction rejetée",
            creativity: PersonaStyle.balanced.temperature,
            modelTarget: .current
        )
        XCTAssertFalse(store.savePersona(candidate, activate: true))
        XCTAssertEqual(store.personas, PersonaDefaults.all)
        XCTAssertEqual(store.data.selectedPersonaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(store.notice, AppStore.personaSaveFailureMessage)

        let reloaded = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(reloaded.personas, PersonaDefaults.all)
        XCTAssertEqual(reloaded.selectedPersonaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(reloaded.conversations.first?.personaID, PersonaDefaults.quotidienID)
    }

    @MainActor
    func testRejectedPersonaOperationRestoresRoutingDisplay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-routing-rollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "eudes.persona.routingRollback.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let remote = ServerProfile(name: "Serveur test", baseURL: "http://192.168.1.20:11434/v1",
                                   model: "vision-local", allowsHTTP: true)
        let missingPersona = Persona(
            name: "Modèle absent",
            subtitle: "Repli temporaire",
            avatar: PersonaAvatar(shape: .cat, expression: .curious, accessory: .lens, tint: .ocean),
            systemInstruction: "Instruction du persona absent",
            creativity: PersonaStyle.precise.temperature,
            modelTarget: .localModel(id: LocalModelCatalog.phi4_mini.id)
        )
        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var initial = AppData()
        initial.servers = [remote]
        initial.personas = PersonaDefaults.all + [missingPersona]
        initial.selectedPersonaID = PersonaDefaults.quotidienID
        initial.conversations = [conversation]
        initial.selectedConversationID = conversation.id
        XCTAssertEqual(try PrivateStorage(directory: dir).save(initial), .complete)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             appleAvailability: { .unsupportedOS },
                             storageFactory: { directory in
            try PrivateStorage(directory: directory, writePersonaData: { _, _ in
                throw EudesError.storage("fixture")
            })
        })
        store.selectServer(remote.id)
        XCTAssertTrue(store.personaModelOverridden)
        XCTAssertEqual(store.selectedServer?.id, remote.id)

        let largeDevice = DeviceProfile(
            machineIdentifier: "iPhone17,1",
            physicalMemory: 8 * 1024 * 1024 * 1024,
            processAvailableMemory: 6 * 1024 * 1024 * 1024
        )
        XCTAssertFalse(store.selectPersona(missingPersona.id, installedLocalModelIDs: [], device: largeDevice))
        XCTAssertEqual(store.data.selectedPersonaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(store.selectedServer?.id, remote.id)
        XCTAssertTrue(store.personaModelOverridden)
        XCTAssertNil(store.personaFallbackNotice)
        XCTAssertNil(store.personaMissingModelID)

        XCTAssertFalse(store.deletePersona(PersonaDefaults.quotidienID))
        XCTAssertTrue(store.personas.contains(where: { $0.id == PersonaDefaults.quotidienID }))
        XCTAssertEqual(store.data.selectedPersonaID, PersonaDefaults.quotidienID)
        XCTAssertTrue(store.personaModelOverridden)
    }

    @MainActor
    func testLaunchRecoveryReportsPersonaPublicationFailure() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-recovery-report-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-recovery-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let suite = "eudes.persona.recoveryReport.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let oldPersona = PersonaDefaults.quotidien
        let oldConversation = Conversation(title: "Ancienne", serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.text.id, personaID: oldPersona.id)
        var oldData = AppData()
        oldData.personas = [oldPersona]
        oldData.selectedPersonaID = oldPersona.id
        oldData.conversations = [oldConversation]
        oldData.selectedConversationID = oldConversation.id
        let storage = try PrivateStorage(directory: dir)
        XCTAssertEqual(try storage.save(oldData), .complete)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))

        let newPersona = Persona(
            name: "Nouveau",
            subtitle: "Récupéré",
            avatar: PersonaAvatar(shape: .cloud, expression: .happy, accessory: .sparkle, tint: .amber),
            systemInstruction: "Instruction récupérée",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .current
        )
        let newConversation = Conversation(title: "Nouvelle", serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.text.id, personaID: newPersona.id)
        var newData = AppData()
        newData.personas = [newPersona]
        newData.selectedPersonaID = newPersona.id
        newData.conversations = [newConversation]
        newData.selectedConversationID = newConversation.id
        XCTAssertEqual(try PrivateStorage(directory: stagedDir).save(newData), .complete)
        let stagedWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let stagedPersonas = try Data(contentsOf: stagedDir.appendingPathComponent("personas.json"))
        try stagedWorkspace.write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try stagedPersonas.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)
        let marker = "{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"\(digest(oldWorkspace))\"}"
        try Data(marker.utf8).write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             appleAvailability: { .unsupportedOS },
                             storageFactory: { directory in
            try PrivateStorage(directory: directory, writePersonaData: { _, _ in
                throw EudesError.storage("fixture")
            })
        })
        XCTAssertNil(store.startupError)
        XCTAssertEqual(store.data.conversations.map(\.id), [newConversation.id])
        XCTAssertEqual(store.personas, [oldPersona])
        XCTAssertEqual(store.data.selectedPersonaID, oldPersona.id)
        XCTAssertTrue(store.personaSaveFailed)
        XCTAssertEqual(store.notice, AppStore.personaSaveFailureMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
    }

    @MainActor
    func testTransientPersonaReadRetriesAfterUnlock() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-retry-read-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-retry-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let suite = "eudes.persona.retryRead.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let persona = PersonaDefaults.quotidien
        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: persona.id)
        var initial = AppData()
        initial.personas = [persona]
        initial.selectedPersonaID = persona.id
        initial.conversations = [conversation]
        initial.selectedConversationID = conversation.id
        let staging = try PrivateStorage(directory: stagedDir)
        XCTAssertEqual(try staging.save(initial), .complete)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
            .write(to: dir.appendingPathComponent("workspace.json"), options: .atomic)
        // Un fichier illisible simule la lecture protégée impossible avant déverrouillage.
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("personas.json"), withIntermediateDirectories: false)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             appleAvailability: { .unsupportedOS },
                             protectedDataAvailable: { true })
        XCTAssertNil(store.startupError)
        XCTAssertNil(store.data.personas)
        XCTAssertNil(store.data.selectedPersonaID)
        XCTAssertTrue(store.personaSaveFailed)
        XCTAssertEqual(store.notice, AppStore.personaUnavailableMessage)

        let personaData = try Data(contentsOf: stagedDir.appendingPathComponent("personas.json"))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("personas.json"))
        try personaData.write(to: dir.appendingPathComponent("personas.json"), options: .atomic)
        store.sceneChanged(.active)

        XCTAssertEqual(store.data.personas, [persona])
        XCTAssertEqual(store.data.selectedPersonaID, persona.id)
        XCTAssertEqual(store.data.conversations.first?.personaID, persona.id)
        XCTAssertFalse(store.personaSaveFailed)
        XCTAssertNil(store.notice)
    }

    @MainActor
    func testSuccessfulRetryClearsMigrationWarning() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-retry-warning-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = "eudes.persona.retryWarning.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let conversation = Conversation(title: "Liée", serverID: ServerProfile.lfmTextID,
                                        model: LocalModelCatalog.text.id, personaID: PersonaDefaults.quotidienID)
        var legacy = AppData()
        legacy.personas = PersonaDefaults.all
        legacy.selectedPersonaID = PersonaDefaults.quotidienID
        legacy.conversations = [conversation]
        legacy.selectedConversationID = conversation.id
        try JSONEncoder().encode(legacy).write(to: dir.appendingPathComponent("workspace.json"))

        var failWrites = true
        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             appleAvailability: { .unsupportedOS },
                             storageFactory: { directory in
            try PrivateStorage(directory: directory, writePersonaData: { data, url in
                if failWrites { throw EudesError.storage("fixture") }
                try data.write(to: url, options: .atomic)
            })
        })
        XCTAssertEqual(store.notice, AppStore.personaMigrationFailureMessage)
        XCTAssertTrue(store.personaSaveFailed)

        failWrites = false
        store.saveSettings(prompt: "Consigne", temperature: 0.5, maxTokens: 1024)
        XCTAssertNil(store.notice)
        XCTAssertFalse(store.personaSaveFailed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("personas.json").path))
        let workspace = try jsonObject(at: dir.appendingPathComponent("workspace.json"))
        XCTAssertNil(workspace["personas"])
        XCTAssertEqual(try PrivateStorage(directory: dir).load().systemPrompt, "Consigne")
    }

    func testInterruptedStrictRollbackRestoresWorkspaceAndPersonas() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-strict-rollback-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-strict-rollback-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let oldPersona = PersonaDefaults.quotidien
        let oldConversation = Conversation(title: "Ancienne", serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.text.id, personaID: oldPersona.id)
        var oldData = AppData()
        oldData.personas = [oldPersona]
        oldData.selectedPersonaID = oldPersona.id
        oldData.conversations = [oldConversation]
        oldData.selectedConversationID = oldConversation.id
        oldData.systemPrompt = "Ancienne consigne"
        XCTAssertEqual(try PrivateStorage(directory: dir).save(oldData), .complete)

        let newPersona = Persona(
            name: "Nouveau",
            subtitle: "Retour arrière",
            avatar: PersonaAvatar(shape: .cloud, expression: .happy, accessory: .sparkle, tint: .amber),
            systemInstruction: "Instruction du nouveau persona",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .current
        )
        let newConversation = Conversation(title: "Nouvelle", serverID: ServerProfile.lfmTextID,
                                           model: LocalModelCatalog.text.id, personaID: newPersona.id)
        var newData = oldData
        newData.personas = [oldPersona, newPersona]
        newData.selectedPersonaID = newPersona.id
        newData.conversations = [oldConversation, newConversation]
        newData.systemPrompt = "Nouvelle consigne"
        XCTAssertEqual(try PrivateStorage(directory: stagedDir).save(newData), .complete)

        let workspaceURL = dir.appendingPathComponent("workspace.json")
        let personaURL = dir.appendingPathComponent("personas.json")
        let oldWorkspace = try Data(contentsOf: workspaceURL)
        let oldPersonas = try Data(contentsOf: personaURL)
        let newWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let newPersonas = try Data(contentsOf: stagedDir.appendingPathComponent("personas.json"))
        try newWorkspace.write(to: workspaceURL, options: .atomic)
        try newPersonas.write(to: personaURL, options: .atomic)
        try newWorkspace.write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try newPersonas.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)
        try oldWorkspace.write(to: dir.appendingPathComponent(".workspace.json.prev"), options: .atomic)
        try oldPersonas.write(to: dir.appendingPathComponent(".personas.json.prev"), options: .atomic)
        let marker = "{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"\(digest(oldWorkspace))\",\"requiresPersonas\":true,\"restorePrevious\":true}"
        try Data(marker.utf8).write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)

        let loaded = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(loaded.systemPrompt, "Ancienne consigne")
        XCTAssertEqual(loaded.personas, [oldPersona])
        XCTAssertEqual(loaded.selectedPersonaID, oldPersona.id)
        XCTAssertEqual(loaded.conversations.map(\.id), [oldConversation.id])
        XCTAssertEqual(loaded.conversations.first?.personaID, oldPersona.id)
        XCTAssertEqual(try Data(contentsOf: workspaceURL), oldWorkspace)
        XCTAssertEqual(try Data(contentsOf: personaURL), oldPersonas)
        for name in [".storage-transaction", ".workspace.json.next", ".personas.json.next",
                     ".workspace.json.prev", ".personas.json.prev"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path), name)
        }
    }

    @MainActor
    func testCancelRequestSurvivesDeferredRecovery() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-cancel-recovery-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-cancel-recovery-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let suite = "eudes.persona.cancelRecovery.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var profile = ServerProfile(name: "Fictif", baseURL: "https://api.openai.com/v1", model: "alpha")
        profile.protocolKind = .responses
        profile.openAIBackgroundResponses = true
        let reference = RemoteResponseReference(responseID: "resp_fixture", serverID: profile.id,
                                                baseURL: profile.baseURL)
        var message = ChatMessage(role: .assistant, text: "Partiel", state: .interrupted)
        message.remoteResponse = reference
        let conversation = Conversation(title: "Suivi", serverID: profile.id, model: "alpha",
                                        messages: [ChatMessage(role: .user, text: "Question"), message])
        var oldData = AppData()
        oldData.servers = [profile]
        oldData.selectedServerID = profile.id
        oldData.personas = [PersonaDefaults.quotidien]
        oldData.selectedPersonaID = PersonaDefaults.quotidienID
        oldData.conversations = [conversation]
        oldData.selectedConversationID = conversation.id
        oldData.systemPrompt = "Ancienne consigne"
        XCTAssertEqual(try PrivateStorage(directory: dir).save(oldData), .complete)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))

        var newData = oldData
        newData.systemPrompt = "Récupérée"
        XCTAssertEqual(try PrivateStorage(directory: stagedDir).save(newData), .complete)
        let newWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let stagingURL = dir.appendingPathComponent(".workspace.json.next")
        try FileManager.default.createDirectory(at: stagingURL, withIntermediateDirectories: false)
        let marker = "{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"\(digest(oldWorkspace))\"}"
        try Data(marker.utf8).write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             client: PersonaModelRecordingClient(), appleAvailability: { .unsupportedOS },
                             readKey: { _ in "fixture-key" }, responseContinuation: NoResponseContinuation(),
                             recoverableClient: PersonaRecoverableClient(),
                             applicationIsActive: { false }, protectedDataAvailable: { true })
        XCTAssertEqual(store.data.systemPrompt, "Ancienne consigne")
        try FileManager.default.removeItem(at: stagingURL)
        try newWorkspace.write(to: stagingURL, options: .atomic)

        store.cancelPendingResponse(messageID: message.id)
        for _ in 0..<1000 {
            if store.current?.messages.last?.failureDetail?.contains("pas pu être confirmé") == true { break }
            await Task.yield()
        }

        XCTAssertEqual(store.data.systemPrompt, "Récupérée")
        XCTAssertFalse(store.needsReloadFromRecovery)
        let persisted = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(persisted.systemPrompt, "Récupérée")
        XCTAssertEqual(persisted.conversations.first?.messages.last?.remoteResponse?.responseID, "resp_fixture")
        XCTAssertEqual(persisted.conversations.first?.messages.last?.remoteResponse?.cancelRequested, true)
    }

    @MainActor
    func testAbandonSurvivesDeferredRecovery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-abandon-recovery-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-abandon-recovery-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let suite = "eudes.persona.abandonRecovery.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var profile = ServerProfile(name: "Fictif", baseURL: "https://api.openai.com/v1", model: "alpha")
        profile.protocolKind = .responses
        profile.openAIBackgroundResponses = true
        let reference = RemoteResponseReference(responseID: "resp_fixture", serverID: profile.id,
                                                baseURL: profile.baseURL)
        var message = ChatMessage(role: .assistant, text: "Partiel", state: .interrupted)
        message.remoteResponse = reference
        let conversation = Conversation(title: "Suivi", serverID: profile.id, model: "alpha",
                                        messages: [ChatMessage(role: .user, text: "Question"), message])
        var oldData = AppData()
        oldData.servers = [profile]
        oldData.selectedServerID = profile.id
        oldData.personas = [PersonaDefaults.quotidien]
        oldData.selectedPersonaID = PersonaDefaults.quotidienID
        oldData.conversations = [conversation]
        oldData.selectedConversationID = conversation.id
        oldData.systemPrompt = "Ancienne consigne"
        XCTAssertEqual(try PrivateStorage(directory: dir).save(oldData), .complete)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))

        var newData = oldData
        newData.systemPrompt = "Récupérée"
        XCTAssertEqual(try PrivateStorage(directory: stagedDir).save(newData), .complete)
        let newWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let stagingURL = dir.appendingPathComponent(".workspace.json.next")
        try FileManager.default.createDirectory(at: stagingURL, withIntermediateDirectories: false)
        let marker = "{\"schemaVersion\":1,\"previousWorkspaceDigest\":\"\(digest(oldWorkspace))\"}"
        try Data(marker.utf8).write(to: dir.appendingPathComponent(".storage-transaction"), options: .atomic)

        let store = AppStore(storageDirectory: dir, defaults: defaults,
                             client: PersonaModelRecordingClient(), appleAvailability: { .unsupportedOS },
                             readKey: { _ in "fixture-key" }, responseContinuation: NoResponseContinuation(),
                             recoverableClient: PersonaRecoverableClient(),
                             applicationIsActive: { false }, protectedDataAvailable: { true })
        XCTAssertEqual(store.data.systemPrompt, "Ancienne consigne")
        try FileManager.default.removeItem(at: stagingURL)
        try newWorkspace.write(to: stagingURL, options: .atomic)

        store.abandonPendingResponse(messageID: message.id)

        XCTAssertEqual(store.data.systemPrompt, "Récupérée")
        XCTAssertNil(store.current?.messages.last?.remoteResponse)
        XCTAssertNil(store.current?.messages.last?.remoteSubmissionPending)
        XCTAssertEqual(store.current?.messages.last?.state, .interrupted)
        XCTAssertEqual(store.current?.messages.last?.failureDetail, "Suivi abandonné. L’arrêt sur le serveur n’a pas été confirmé.")
        XCTAssertFalse(store.needsReloadFromRecovery)
        let persisted = try PrivateStorage(directory: dir).load()
        XCTAssertEqual(persisted.systemPrompt, "Récupérée")
        XCTAssertNil(persisted.conversations.first?.messages.last?.remoteResponse)
        XCTAssertNil(persisted.conversations.first?.messages.last?.remoteSubmissionPending)
        XCTAssertEqual(persisted.conversations.first?.messages.last?.failureDetail, "Suivi abandonné. L’arrêt sur le serveur n’a pas été confirmé.")
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func jsonObject(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func simulateOlderVersionSave(in directory: URL,
                                         mutate: (inout [String: Any]) -> Void = { _ in }) throws {
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = try jsonObject(at: url)
        workspace.removeValue(forKey: "personas")
        workspace.removeValue(forKey: "selectedPersonaID")
        if var conversations = workspace["conversations"] as? [[String: Any]] {
            for index in conversations.indices {
                conversations[index].removeValue(forKey: "personaID")
            }
            workspace["conversations"] = conversations
        }
        mutate(&workspace)
        try JSONSerialization.data(withJSONObject: workspace, options: [.sortedKeys]).write(to: url, options: .atomic)
    }

    // MARK: - Auto-exécution des personas (issue #189)

    func testPersonaAutoExecuteFieldsDefaultToInactive() throws {
        // Rétrocompatibilité : un JSON sans les champs auto décode avec false/nil.
        let original = PersonaDefaults.quotidien
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as! [String: Any]
        json.removeValue(forKey: "autoExecuteOnly")
        json.removeValue(forKey: "autoTriggerPrompt")
        json.removeValue(forKey: "autoTriggerWebSearch")
        let legacyData = try JSONSerialization.data(withJSONObject: json)
        let persona = try JSONDecoder().decode(Persona.self, from: legacyData)
        XCTAssertFalse(persona.autoExecuteOnly)
        XCTAssertNil(persona.autoTriggerPrompt)
        XCTAssertFalse(persona.autoTriggerWebSearch)
    }

    func testPersonaAutoExecuteFieldsRoundTrip() throws {
        var persona = PersonaDefaults.quotidien
        persona.autoExecuteOnly = true
        persona.autoTriggerPrompt = "Lance la routine du matin"
        persona.autoTriggerWebSearch = true
        let data = try JSONEncoder().encode(persona)
        let decoded = try JSONDecoder().decode(Persona.self, from: data)
        XCTAssertTrue(decoded.autoExecuteOnly)
        XCTAssertEqual(decoded.autoTriggerPrompt, "Lance la routine du matin")
        XCTAssertTrue(decoded.autoTriggerWebSearch)
    }

    func testPersonaDuplicatedCopiesAutoExecuteFields() {
        var persona = PersonaDefaults.quotidien
        persona.autoExecuteOnly = true
        persona.autoTriggerPrompt = "Prompt auto"
        persona.autoTriggerWebSearch = true
        let copy = persona.duplicated()
        XCTAssertTrue(copy.autoExecuteOnly)
        XCTAssertEqual(copy.autoTriggerPrompt, "Prompt auto")
        XCTAssertTrue(copy.autoTriggerWebSearch)
    }
    @MainActor
    func testPersonaAutoExecutionSendsOnlyOnceOnNewConversation() async throws {
        try await withAutoExecutionStore { store, client, persona in
            XCTAssertTrue(store.selectPersona(persona.id))
            XCTAssertTrue(store.selectPersona(persona.id))
            await waitForAutoExecution(store)
            XCTAssertEqual(client.seenModels, [LocalModelCatalog.qwen35_2b.id])
            XCTAssertEqual(store.current?.messages.filter { $0.role == .user }.count, 1)
            XCTAssertFalse(store.isGenerating)
            XCTAssertEqual(store.personaAutoExecuteState, .inactive)
        }
    }

    @MainActor
    func testPersonaAutoExecutionDoesNotSendInExistingConversation() async throws {
        try await withAutoExecutionStore(existingMessages: true) { store, client, persona in
            XCTAssertTrue(store.selectPersona(persona.id))
            for _ in 0..<10 { await Task.yield() }
            XCTAssertTrue(client.seenModels.isEmpty)
            XCTAssertEqual(store.personaAutoExecuteState, .inactive)
        }
    }

    @MainActor
    func testPersonaAutoExecutionManualComposerCancelsPendingSend() async throws {
        try await withAutoExecutionStore { store, client, persona in
            XCTAssertTrue(store.selectPersona(persona.id))
            XCTAssertEqual(store.personaAutoExecuteState, .pending)
            store.showComposerTemporarily()
            XCTAssertTrue(store.temporarilyShowComposer)
            XCTAssertFalse(store.isPersonaAutoComposerHidden)
            XCTAssertEqual(store.personaAutoExecuteState, .inactive)
            for _ in 0..<10 { await Task.yield() }
            XCTAssertTrue(client.seenModels.isEmpty)
            store.newConversation()
            XCTAssertFalse(store.temporarilyShowComposer)
            XCTAssertEqual(store.personaAutoExecuteState, .inactive)
        }
    }

    @MainActor
    func testPersonaAutoExecutionAppliesWebSearchChoiceWithoutSending() async throws {
        for expected in [true, false] {
            try await withAutoExecutionStore(webSearch: expected) { store, client, persona in
                store.webSearchEnabled = !expected
                XCTAssertEqual(store.webSearchEnabled, !expected)
                XCTAssertTrue(store.selectPersona(persona.id))
                XCTAssertEqual(store.webSearchEnabled, expected)
                store.cancelAutoExecution()
                for _ in 0..<10 { await Task.yield() }
                XCTAssertTrue(client.seenModels.isEmpty)
                XCTAssertEqual(store.personaAutoExecuteState, .inactive)
            }
        }
    }

    func testMeteoPersonaIsAutoExecutableWithWebSearch() {
        XCTAssertTrue(PersonaDefaults.meteo.autoExecuteOnly)
        XCTAssertEqual(PersonaDefaults.meteo.autoTriggerPrompt,
                       "Donne-moi la météo du jour à Paris en 3 lignes max")
        XCTAssertTrue(PersonaDefaults.meteo.autoTriggerWebSearch)
        XCTAssertTrue(PersonaDefaults.all.contains { $0.id == PersonaDefaults.meteoID })
    }

    @MainActor
    private func waitForAutoExecution(_ store: AppStore) async {
        for _ in 0..<1000 {
            if store.personaAutoExecuteState == .inactive,
               !store.isGenerating, !store.isPreparingSend { return }
            await Task.yield()
        }
    }

    @MainActor
    private func withAutoExecutionStore(
        webSearch: Bool = false,
        existingMessages: Bool = false,
        body: @MainActor (AppStore, PersonaModelRecordingClient, Persona) async throws -> Void
    ) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "eudes-persona-auto-" + UUID().uuidString
        )
        let suite = "eudes.persona.auto." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: dir)
            defaults.removePersistentDomain(forName: suite)
        }

        var persona = Persona(
            name: "Persona auto de test",
            subtitle: "Comportement automatique",
            avatar: PersonaAvatar(shape: .round, expression: .happy, accessory: .none, tint: .sage),
            systemInstruction: "Réponds de façon fictive et concise.",
            creativity: 0.2,
            modelTarget: .current
        )
        persona.autoExecuteOnly = true
        persona.autoTriggerPrompt = "Question automatique fictive"
        persona.autoTriggerWebSearch = webSearch

        var data = AppData()
        data.personas = PersonaDefaults.all + [persona]
        data.selectedPersonaID = nil
        data.selectedServerID = ServerProfile.lfmTextID
        data.localModelID = LocalModelCatalog.qwen35_2b.id
        if existingMessages {
            let conversation = Conversation(
                serverID: ServerProfile.lfmTextID,
                model: LocalModelCatalog.qwen35_2b.id,
                messages: [ChatMessage(role: .user, text: "Question existante")]
            )
            data.conversations = [conversation]
            data.selectedConversationID = conversation.id
        }
        XCTAssertEqual(try PrivateStorage(directory: dir).save(data), .complete)

        let client = PersonaModelRecordingClient()
        let store = AppStore(
            storageDirectory: dir,
            defaults: defaults,
            localModelClient: client,
            appleAvailability: { .unsupportedOS },
            readKey: { _ in
                XCTFail("Local generation must not read an API key")
                return ""
            },
            responseContinuation: NoResponseContinuation(),
            applicationIsActive: { true },
            protectedDataAvailable: { true },
            isLocalModelInstalled: { $0.id == LocalModelCatalog.qwen35_2b.id }
        )
        try await body(store, client, persona)
    }
}

private struct PersonaRecoverableClient: RecoverableResponseClient {
    func start(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
               systemPrompt: String, temperature: Double, maxTokens: Int?,
               onCreated: @escaping @MainActor (String) throws -> Void,
               onText: @escaping @MainActor (String) -> Void,
               onReasoning: @escaping @MainActor (String) -> Void,
               onUsage: @escaping @MainActor (TokenUsage) -> Void) async throws {}

    func retrieve(profile: ServerProfile, key: String, responseID: String) async throws -> RecoverableSnapshot {
        RecoverableSnapshot(status: .inProgress, text: nil, reasoning: nil, usage: nil)
    }

    func cancel(profile: ServerProfile, key: String, responseID: String) async throws {
        throw URLError(.notConnectedToInternet)
    }
}

private final class PersonaModelRecordingClient: EudesAPIClient {
    @MainActor var seenModels: [String] = []

    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }

    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage], systemPrompt: String,
                temperature: Double, maxTokens: Int?, onText: @escaping @MainActor (String) -> Void) async throws {
        await record(model)
        await onText("Réponse locale")
    }

    @MainActor private func record(_ model: String) {
        seenModels.append(model)
    }
}

private actor PersonaInstructionRecordingClient: EudesAPIClient {
    private(set) var prompts: [String] = []

    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }

    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage], systemPrompt: String,
                temperature: Double, maxTokens: Int?, onText: @escaping @MainActor (String) -> Void) async throws {
        prompts.append(systemPrompt)
        await onText("Réponse vocale fictive")
    }
}
