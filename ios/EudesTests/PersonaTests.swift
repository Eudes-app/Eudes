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
        let saved = Conversation(serverID: remote.id, model: "vision-local", personaID: PersonaDefaults.quotidienID)
        var data = AppData()
        data.personas = PersonaDefaults.all
        data.servers = [remote]
        data.conversations = [saved]
        data.selectedConversationID = saved.id
        data.selectedServerID = remote.id
        data.selectedPersonaID = PersonaDefaults.quotidienID
        try PrivateStorage(directory: dir).save(data)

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

        let savedAfter = try XCTUnwrap(store.data.conversations.first)
        XCTAssertEqual(savedAfter.id, saved.id)
        XCTAssertEqual(savedAfter.serverID, remote.id)
        XCTAssertEqual(savedAfter.model, "vision-local")
        XCTAssertEqual(savedAfter.personaID, PersonaDefaults.quotidienID)
        XCTAssertEqual(store.data.selectedPersonaID, PersonaDefaults.reflexionID)
        XCTAssertEqual(store.data.localModelID, LocalModelCatalog.qwen35_4b.id)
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

    @MainActor
    func testInterruptedTwoFileSaveRecoversCompleteSnapshot() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-transaction-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        let oldPersona = PersonaDefaults.quotidien
        var oldData = AppData()
        oldData.personas = [oldPersona]
        oldData.selectedPersonaID = oldPersona.id
        let storage = try PrivateStorage(directory: dir)
        try storage.save(oldData)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))

        let newPersona = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let newConversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.text.id,
                                           personaID: newPersona.id)
        var newData = AppData()
        newData.personas = PersonaDefaults.all + [newPersona]
        newData.selectedPersonaID = newPersona.id
        newData.conversations = [newConversation]
        newData.selectedConversationID = newConversation.id
        try PrivateStorage(directory: stagedDir).save(newData)
        let newWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let newPersonas = try Data(contentsOf: stagedDir.appendingPathComponent("personas.json"))

        // Simule une coupure après le remplacement de workspace.json mais avant personas.json.
        try newWorkspace.write(to: dir.appendingPathComponent("workspace.json"), options: .atomic)
        try writeTransactionMarker(in: dir, previousWorkspace: oldWorkspace)
        try newWorkspace.write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try newPersonas.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)

        let recovered = try storage.load()
        XCTAssertEqual(recovered.personas, newData.personas)
        XCTAssertEqual(recovered.selectedPersonaID, newPersona.id)
        XCTAssertEqual(recovered.conversations.map(\.id), [newConversation.id])
        XCTAssertEqual(recovered.conversations.first?.personaID, newPersona.id)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("personas.json")), newPersonas)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".workspace.json.next").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".personas.json.next").path))
    }

    @MainActor
    func testInterruptedSavePreservesOlderVersionWorkspaceChangesDuringRecovery() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-conflict-\(UUID().uuidString)")
        let stagedDir = FileManager.default.temporaryDirectory.appendingPathComponent("eudes-persona-conflict-staged-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: stagedDir)
        }
        var oldData = AppData()
        oldData.personas = [PersonaDefaults.quotidien]
        oldData.selectedPersonaID = PersonaDefaults.quotidienID
        let storage = try PrivateStorage(directory: dir)
        try storage.save(oldData)
        let oldWorkspace = try Data(contentsOf: dir.appendingPathComponent("workspace.json"))

        let newPersona = Persona(
            name: "Coach cuisine",
            subtitle: "Recettes simples",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .leaf, tint: .sage),
            systemInstruction: "Propose des recettes en 5 étapes.",
            creativity: PersonaStyle.creative.temperature,
            modelTarget: .automatic(role: .conversation)
        )
        let newConversation = Conversation(serverID: ServerProfile.lfmTextID, model: LocalModelCatalog.text.id,
                                           personaID: newPersona.id)
        var newData = AppData()
        newData.personas = PersonaDefaults.all + [newPersona]
        newData.selectedPersonaID = newPersona.id
        newData.conversations = [newConversation]
        newData.selectedConversationID = newConversation.id
        try PrivateStorage(directory: stagedDir).save(newData)
        let newWorkspace = try Data(contentsOf: stagedDir.appendingPathComponent("workspace.json"))
        let newPersonas = try Data(contentsOf: stagedDir.appendingPathComponent("personas.json"))

        try newWorkspace.write(to: dir.appendingPathComponent("workspace.json"), options: .atomic)
        try writeTransactionMarker(in: dir, previousWorkspace: oldWorkspace)
        try newWorkspace.write(to: dir.appendingPathComponent(".workspace.json.next"), options: .atomic)
        try newPersonas.write(to: dir.appendingPathComponent(".personas.json.next"), options: .atomic)

        // Une version antérieure enregistre son propre historique pendant la transaction restée en attente.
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
        XCTAssertEqual(Set(recovered.conversations.map(\.id)), Set([newConversation.id, added.id]))
        XCTAssertEqual(recovered.conversations.first { $0.id == newConversation.id }?.personaID, newPersona.id)
        XCTAssertNil(recovered.conversations.first { $0.id == added.id }?.personaID)
        XCTAssertEqual(recovered.personas, newData.personas)
        XCTAssertEqual(recovered.selectedPersonaID, newPersona.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".storage-transaction").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".workspace.json.next").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".personas.json.next").path))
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

        let store = AppStore(storageDirectory: dir, defaults: defaults, appleAvailability: { .unsupportedOS })
        XCTAssertNil(store.startupError)
        XCTAssertEqual(store.data.conversations.map(\.id), [conversation.id])
        XCTAssertEqual(store.personas, PersonaDefaults.all)
        try storage.save(data)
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
        try storage.save(data)
        XCTAssertEqual(try Data(contentsOf: personaURL), future)
        let afterSave = try storage.load()
        XCTAssertEqual(afterSave.conversations.map(\.id), [conversation.id])
        XCTAssertNil(afterSave.personas)
    }

    private func jsonObject(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func writeTransactionMarker(in directory: URL, previousWorkspace: Data?) throws {
        let marker: [String: Any] = [
            "schemaVersion": 1,
            "previousWorkspaceDigest": previousWorkspace.map { sha256Hex($0) } ?? NSNull()
        ]
        try JSONSerialization.data(withJSONObject: marker)
            .write(to: directory.appendingPathComponent(".storage-transaction"), options: .atomic)
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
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
