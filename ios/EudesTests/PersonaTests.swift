import XCTest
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
        XCTAssertEqual(store.personas.count, 4)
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
        XCTAssertEqual(store.personas.count, 5)

        // Duplication
        let copy = store.duplicatePersona(custom.id)
        XCTAssertNotNil(copy)
        XCTAssertEqual(store.personas.count, 6)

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
