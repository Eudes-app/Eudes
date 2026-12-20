import XCTest
@testable import Eudes

@MainActor
private final class FakeDeviceConditions: DeviceConditionsProviding {
    var snapshot: DeviceConditionSnapshot
    private var onChange: (@MainActor (DeviceConditionSnapshot) -> Void)?

    init(_ snapshot: DeviceConditionSnapshot = .nominal) {
        self.snapshot = snapshot
    }

    func observeChanges(_ onChange: @escaping @MainActor (DeviceConditionSnapshot) -> Void) {
        self.onChange = onChange
    }

    func emit(_ snapshot: DeviceConditionSnapshot) {
        self.snapshot = snapshot
        onChange?(snapshot)
    }
}

private actor ThermalGenerationFixture: EudesAPIClient {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var sends = 0
    var isWaiting: Bool { continuation != nil }

    func checkConnection(profile: ServerProfile, key: String) async throws -> ConnectionProof { .reachable }
    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }
    func complete() {
        continuation?.resume()
        continuation = nil
    }

    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        sends += 1
        await onText("Réponse partielle")
        await withCheckedContinuation { continuation = $0 }
        await onText("Réponse terminée")
    }
}

final class LocalThermalGuardTests: XCTestCase {
    func testNominalAndFairStatesStaySilent() {
        let nominal = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.8),
            isLocalGGUFActive: true)
        XCTAssertEqual(nominal.severity, .nominal)
        XCTAssertFalse(nominal.isVisible)
        XCTAssertFalse(nominal.reducesLoad)
        XCTAssertFalse(nominal.interruptsGeneration)
        XCTAssertNil(nominal.message)
        XCTAssertTrue(nominal.triggers.isEmpty)

        let fair = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .fair, batteryLevel: 0.8),
            isLocalGGUFActive: true)
        XCTAssertEqual(fair.severity, .fair)
        XCTAssertFalse(fair.isVisible)
        XCTAssertFalse(fair.reducesLoad)
        XCTAssertFalse(fair.interruptsGeneration)
        XCTAssertNil(fair.message)
    }

    func testSeriousThermalStateWarnsAndReducesLoad() {
        let serious = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .serious, batteryLevel: 0.8),
            isLocalGGUFActive: true)
        XCTAssertEqual(serious.severity, .warning)
        XCTAssertTrue(serious.isVisible)
        XCTAssertTrue(serious.reducesLoad)
        XCTAssertFalse(serious.interruptsGeneration)
        XCTAssertEqual(serious.triggers, [.thermalSerious])
        XCTAssertTrue(serious.message?.contains("chauffe") == true)
        XCTAssertTrue(serious.message?.contains("ralentie") == true)
    }

    func testCriticalThermalStateInterruptsWithFrenchMessage() {
        let critical = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8),
            isLocalGGUFActive: true)
        XCTAssertEqual(critical.severity, .critical)
        XCTAssertTrue(critical.isVisible)
        XCTAssertTrue(critical.reducesLoad)
        XCTAssertTrue(critical.interruptsGeneration)
        XCTAssertEqual(critical.triggers, [.thermalCritical])
        XCTAssertEqual(critical.message, LocalThermalGuard.criticalMessage)
        XCTAssertTrue(critical.message?.contains("trop chaud") == true)
    }

    func testLowPowerModeAndLowBatteryProduceWarnings() {
        let lowPower = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .nominal, lowPowerModeEnabled: true,
                                                batteryLevel: 0.8),
            isLocalGGUFActive: true)
        XCTAssertEqual(lowPower.severity, .warning)
        XCTAssertTrue(lowPower.reducesLoad)
        XCTAssertEqual(lowPower.triggers, [.lowPowerMode])
        XCTAssertTrue(lowPower.message?.contains("économie d’énergie") == true)

        let lowBattery = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.15),
            isLocalGGUFActive: true)
        XCTAssertEqual(lowBattery.severity, .warning)
        XCTAssertFalse(lowBattery.reducesLoad)
        XCTAssertEqual(lowBattery.triggers, [.lowBattery])
        XCTAssertTrue(lowBattery.message?.contains("batterie est faible (15 %)") == true)

        let threshold = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.20),
            isLocalGGUFActive: true)
        XCTAssertEqual(threshold.severity, .warning)
        XCTAssertEqual(threshold.triggers, [.lowBattery])

        let charging = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.05, isCharging: true),
            isLocalGGUFActive: true)
        XCTAssertEqual(charging.severity, .nominal)

        let aboveThreshold = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .nominal, batteryLevel: 0.21),
            isLocalGGUFActive: true)
        XCTAssertEqual(aboveThreshold.severity, .nominal)
    }

    func testCombinedTriggersKeepCriticalWinning() {
        let warmAndLow = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .serious, lowPowerModeEnabled: true,
                                                batteryLevel: 0.1),
            isLocalGGUFActive: true)
        XCTAssertEqual(warmAndLow.severity, .warning)
        XCTAssertTrue(warmAndLow.reducesLoad)
        XCTAssertEqual(warmAndLow.triggers, [.thermalSerious, .lowPowerMode, .lowBattery])

        let critical = LocalThermalGuard.evaluate(
            conditions: DeviceConditionSnapshot(thermalState: .critical, lowPowerModeEnabled: true,
                                                batteryLevel: 0.1),
            isLocalGGUFActive: true)
        XCTAssertEqual(critical.severity, .critical)
        XCTAssertTrue(critical.interruptsGeneration)
        XCTAssertEqual(critical.triggers, [.thermalCritical, .lowPowerMode, .lowBattery])
    }

    func testGuardIsInactiveForNonGGUFEngines() {
        let critical = DeviceConditionSnapshot(thermalState: .critical, lowPowerModeEnabled: true,
                                               batteryLevel: 0.05)
        let state = LocalThermalGuard.evaluate(conditions: critical, isLocalGGUFActive: false)
        XCTAssertEqual(state, .inactive)
        XCTAssertFalse(state.isVisible)
        XCTAssertFalse(state.interruptsGeneration)
    }

    func testAlternativePrefersAppleThenConfiguredServer() throws {
        let server = ServerProfile(name: "Serveur de test", baseURL: "https://example.invalid/v1",
                                   model: "alpha")
        let apple = try XCTUnwrap(LocalThermalGuard.alternative(appleAvailable: true, servers: [server]))
        XCTAssertEqual(apple.destination, .apple)
        XCTAssertEqual(apple.buttonTitle, "Utiliser le modèle Apple")

        let fallback = try XCTUnwrap(LocalThermalGuard.alternative(appleAvailable: false, servers: [server]))
        XCTAssertEqual(fallback.destination, .server(server.id))
        XCTAssertEqual(fallback.name, "Serveur de test")
        XCTAssertEqual(fallback.buttonTitle, "Utiliser Serveur de test")

        XCTAssertNil(LocalThermalGuard.alternative(appleAvailable: false, servers: []))

        let unnamed = ServerProfile(name: "   ", baseURL: "https://example.invalid/v1", model: "alpha")
        let unnamedFallback = try XCTUnwrap(LocalThermalGuard.alternative(appleAvailable: false, servers: [unnamed]))
        XCTAssertEqual(unnamedFallback.name, "Serveur configuré")
    }

    @MainActor
    func testCriticalStateInterruptsOngoingLocalGeneration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalInterrupt." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let local = ThermalGenerationFixture()
        let conditions = FakeDeviceConditions()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        store.selectServer(ServerProfile.lfmTextID)
        store.saveSettings(prompt: "", temperature: 0.7, maxTokens: 128)
        let sent = await store.sendChecked("Question")
        XCTAssertTrue(sent)
        for _ in 0..<2000 {
            if await local.isWaiting { break }
            await Task.yield()
        }
        let waiting = await local.isWaiting
        XCTAssertTrue(waiting)
        XCTAssertTrue(store.isGenerating)

        conditions.emit(DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        XCTAssertFalse(store.isGenerating)
        XCTAssertEqual(store.localThermalGuardState.severity, .critical)
        XCTAssertTrue(store.localThermalGuardState.isVisible)
        let message = try XCTUnwrap(store.current?.messages.last)
        XCTAssertEqual(message.role, .assistant)
        XCTAssertEqual(message.state, .interrupted)
        XCTAssertEqual(message.failureDetail, LocalThermalGuard.criticalMessage)
        XCTAssertTrue(message.failureDetail?.contains("trop chaud") == true)
        await local.complete()
    }

    @MainActor
    func testCriticalStateBlocksNewLocalGeneration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalBlocked." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let local = ThermalGenerationFixture()
        let conditions = FakeDeviceConditions(
            DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        store.selectServer(ServerProfile.lfmTextID)
        let sent = await store.sendChecked("Question")
        XCTAssertFalse(sent)
        XCTAssertEqual(store.notice, LocalThermalGuard.criticalMessage)
        let sends = await local.sends
        XCTAssertEqual(sends, 0)
    }

    @MainActor
    func testCriticalStateDoesNotAffectConfiguredServer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalRemote." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let server = ServerProfile(name: "Serveur de test", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData()
        data.servers = [server]
        data.selectedServerID = server.id
        try PrivateStorage(directory: directory).save(data)
        let remote = ThermalGenerationFixture()
        let conditions = FakeDeviceConditions(
            DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: remote, appleAvailability: { .unsupportedOS },
                             readKey: { _ in "" }, deviceConditions: conditions)
        XCTAssertEqual(store.localThermalGuardState, .inactive)
        let sent = await store.sendChecked("Question")
        XCTAssertTrue(sent)
        for _ in 0..<2000 {
            if await remote.isWaiting { break }
            await Task.yield()
        }
        let waiting = await remote.isWaiting
        XCTAssertTrue(waiting)
        XCTAssertTrue(store.isGenerating)
        await remote.complete()
        for _ in 0..<2000 {
            if !store.isGenerating { break }
            await Task.yield()
        }
    }

    @MainActor
    func testBannerCanSwitchFromLocalModelToAppleOrServer() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalSwitch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let server = ServerProfile(name: "Serveur de test", baseURL: "https://example.invalid/v1", model: "alpha")
        var data = AppData()
        data.servers = [server]
        data.selectedServerID = ServerProfile.lfmTextID
        try PrivateStorage(directory: directory).save(data)
        let conditions = FakeDeviceConditions()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), appleAvailability: { .available },
                             readKey: { _ in "" }, deviceConditions: conditions)
        XCTAssertEqual(store.selectedServer?.isLocalLFM, true)
        conditions.emit(DeviceConditionSnapshot(thermalState: .serious, batteryLevel: 0.8))
        let state = store.localThermalGuardState
        XCTAssertEqual(state.severity, .warning)
        XCTAssertTrue(state.reducesLoad)
        XCTAssertEqual(store.localThermalGuardAlternative?.buttonTitle, "Utiliser le modèle Apple")
        store.switchToThermalGuardAlternative()
        XCTAssertEqual(store.selectedServer?.id, ServerProfile.appleID)
        XCTAssertEqual(store.localThermalGuardState, .inactive)

        store.selectServer(ServerProfile.lfmTextID)
        let fallback = AppStore(storageDirectory: directory, defaults: defaults,
                                client: ForbiddenThermalNetwork(), appleAvailability: { .unsupportedOS },
                                readKey: { _ in "" }, deviceConditions: conditions)
        XCTAssertEqual(fallback.selectedServer?.isLocalLFM, true)
        XCTAssertEqual(fallback.localThermalGuardState.severity, .warning)
        XCTAssertEqual(fallback.localThermalGuardAlternative?.buttonTitle, "Utiliser Serveur de test")
        fallback.switchToThermalGuardAlternative()
        XCTAssertEqual(fallback.selectedServer?.id, server.id)
        XCTAssertEqual(fallback.localThermalGuardState, .inactive)
    }

    @MainActor
    func testCriticalStateBlocksAuxiliaryLocalInference() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalAuxiliary." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile.lfmText
        let conversation = Conversation(serverID: profile.id, model: profile.model,
                                        messages: [ChatMessage(role: .user, text: "Bonjour")])
        var data = AppData()
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        data.selectedConversationID = conversation.id
        try PrivateStorage(directory: directory).save(data)
        let local = ThermalGenerationFixture()
        let conditions = FakeDeviceConditions(
            DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        let conversationID = try XCTUnwrap(store.current?.id)
        XCTAssertEqual(store.selectedServer?.isLocalLFM, true)

        let improved = await store.improvePrompt("Bonjour le monde")
        XCTAssertNil(improved)
        XCTAssertEqual(store.notice, LocalThermalGuard.criticalMessage)

        let compacted = await store.compactContext(conversationID: conversationID, retry: false)
        XCTAssertFalse(compacted)
        XCTAssertEqual(store.notice, LocalThermalGuard.criticalMessage)

        do {
            _ = try await store.planVoiceAction("Quelle heure est-il ?")
            XCTFail("planVoiceAction doit être bloqué en état critique")
        } catch EudesShortcutError.sendFailed {
            XCTAssertEqual(store.notice, LocalThermalGuard.criticalMessage)
        } catch {
            XCTFail("Erreur inattendue : \(error)")
        }

        let sends = await local.sends
        XCTAssertEqual(sends, 0)
    }

    @MainActor
    func testCriticalStateCancelsLocalImprovementAfterModelSwitch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalLocalSwitch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let remoteProfile = ServerProfile(name: "Serveur de test", baseURL: "https://example.invalid/v1",
                                          model: "alpha")
        var data = AppData()
        data.servers = [remoteProfile]
        data.selectedServerID = ServerProfile.lfmTextID
        try PrivateStorage(directory: directory).save(data)
        let conditions = FakeDeviceConditions()
        let local = ThermalGenerationFixture()
        let remote = ThermalGenerationFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: remote, localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        let improvement = Task { await store.improvePrompt("Bonjour le monde") }
        for _ in 0..<2000 {
            if await local.isWaiting { break }
            await Task.yield()
        }
        let waiting = await local.isWaiting
        XCTAssertTrue(waiting)
        store.selectServer(remoteProfile.id)
        XCTAssertEqual(store.selectedServer?.id, remoteProfile.id)
        conditions.emit(DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        await local.complete()
        let improved = await improvement.value
        XCTAssertNil(improved)
        let localSends = await local.sends
        let remoteSends = await remote.sends
        XCTAssertEqual(localSends, 1)
        XCTAssertEqual(remoteSends, 0)
    }

    @MainActor
    func testCriticalStateKeepsRemoteImprovementAfterSwitchToLocal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalRemoteSwitch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let remoteProfile = ServerProfile(name: "Serveur de test", baseURL: "https://example.invalid/v1",
                                          model: "alpha")
        var data = AppData()
        data.servers = [remoteProfile]
        data.selectedServerID = remoteProfile.id
        try PrivateStorage(directory: directory).save(data)
        let conditions = FakeDeviceConditions()
        let local = ThermalGenerationFixture()
        let remote = ThermalGenerationFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: remote, localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        let improvement = Task { await store.improvePrompt("Bonjour le monde") }
        for _ in 0..<2000 {
            if await remote.isWaiting { break }
            await Task.yield()
        }
        let waiting = await remote.isWaiting
        XCTAssertTrue(waiting)
        store.selectServer(ServerProfile.lfmTextID)
        XCTAssertEqual(store.selectedServer?.isLocalLFM, true)
        conditions.emit(DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        await remote.complete()
        let improved = await improvement.value
        XCTAssertEqual(improved, "Réponse terminée")
        let localSends = await local.sends
        XCTAssertEqual(localSends, 0)
    }

    @MainActor
    func testCriticalStateCancelsLocalVoicePlanAfterModelSwitch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalVoiceSwitch." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let remoteProfile = ServerProfile(name: "Serveur de test", baseURL: "https://example.invalid/v1",
                                          model: "alpha")
        var data = AppData()
        data.servers = [remoteProfile]
        data.selectedServerID = ServerProfile.lfmTextID
        try PrivateStorage(directory: directory).save(data)
        let conditions = FakeDeviceConditions()
        let local = ThermalGenerationFixture()
        let remote = ThermalGenerationFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: remote, localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        let planning = Task { try await store.planVoiceAction("Quelle heure est-il ?") }
        for _ in 0..<2000 {
            if await local.isWaiting { break }
            await Task.yield()
        }
        let waiting = await local.isWaiting
        XCTAssertTrue(waiting)
        store.selectServer(remoteProfile.id)
        XCTAssertEqual(store.selectedServer?.id, remoteProfile.id)
        conditions.emit(DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        await local.complete()
        do {
            _ = try await planning.value
            XCTFail("planVoiceAction doit être annulé en état critique")
        } catch is CancellationError {
        } catch {
            XCTFail("Erreur inattendue : \(error)")
        }
        let localSends = await local.sends
        let remoteSends = await remote.sends
        XCTAssertEqual(localSends, 1)
        XCTAssertEqual(remoteSends, 0)
    }

    @MainActor
    func testVoicePlanningForwardsCallerCancellation() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalVoiceCancel." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        var data = AppData()
        data.selectedServerID = ServerProfile.lfmTextID
        try PrivateStorage(directory: directory).save(data)
        let conditions = FakeDeviceConditions()
        let stream = CancellableStreamFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), localModelClient: stream,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        let planning = Task { try await store.planVoiceAction("Quelle heure est-il ?") }
        for _ in 0..<2000 {
            if await stream.sends > 0 { break }
            await Task.yield()
        }
        let sends = await stream.sends
        XCTAssertEqual(sends, 1)
        planning.cancel()
        do {
            _ = try await planning.value
            XCTFail("Une tâche annulée ne doit pas rendre d’action")
        } catch is CancellationError {
        } catch {
            XCTFail("Erreur inattendue : \(error)")
        }
        let cancelled = await stream.cancelled
        XCTAssertTrue(cancelled)
    }

    @MainActor
    func testCriticalStateBlocksAndCancelsAutoSortAnalysis() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "EudesThermalAutoSort." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let profile = ServerProfile.lfmText
        let conversation = Conversation(serverID: profile.id, model: profile.model,
                                        messages: [ChatMessage(role: .user, text: "Bonjour")])
        var data = AppData()
        data.selectedServerID = profile.id
        data.conversations = [conversation]
        try PrivateStorage(directory: directory).save(data)
        let conditions = FakeDeviceConditions()
        let local = ThermalGenerationFixture()
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        let coordinator = AutoSortCoordinator(store: store, makeClassifier: store.makeAutoSortClassifier,
                                              defaults: defaults)
        let analysis = Task { await coordinator.buildPlan() }
        for _ in 0..<2000 {
            if await local.isWaiting { break }
            await Task.yield()
        }
        let waiting = await local.isWaiting
        XCTAssertTrue(waiting)
        conditions.emit(DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        for _ in 0..<20 { await Task.yield() }
        await local.complete()
        await analysis.value
        XCTAssertEqual(coordinator.state, .error(LocalThermalGuard.criticalMessage))
        XCTAssertEqual(store.notice, LocalThermalGuard.criticalMessage)

        XCTAssertNil(store.makeAutoSortClassifier())
        let blocked = AutoSortCoordinator(store: store, makeClassifier: store.makeAutoSortClassifier,
                                          defaults: defaults)
        await blocked.buildPlan()
        XCTAssertEqual(blocked.state, .error(LocalThermalGuard.criticalMessage))
        let sends = await local.sends
        XCTAssertEqual(sends, 1)
    }

    func testAnswerAccountingSeparatesReasoningFromLiveCap() {
        // "\u{3C}think\u{3E}" est la balise ouvrante de raisonnement du modèle.
        let thinkingOutput = "\u{3C}think\u{3E}réflexion"
        var nominal = LocalAnswerAccounting(reasoningLimit: 480)
        for _ in 0..<479 {
            XCTAssertFalse(nominal.recordGeneratedToken(output: thinkingOutput, pendingIsEmpty: true))
        }
        XCTAssertEqual(nominal.thinkingTokens, 479)
        XCTAssertEqual(nominal.answerTokens, 0)
        XCTAssertTrue(nominal.recordGeneratedToken(output: thinkingOutput, pendingIsEmpty: true))
        nominal.recordForcedClosingTag(tokenCount: 1)
        XCTAssertTrue(nominal.closedThinking)
        for _ in 0..<32 {
            XCTAssertFalse(nominal.recordGeneratedToken(output: "réponse", pendingIsEmpty: true))
        }
        XCTAssertEqual(nominal.answerTokens, 32)
        XCTAssertEqual(nominal.outputTokens, 480 + 1 + 32)
        XCTAssertFalse(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: nominal.answerTokens, maxTokens: 512, liveAnswerCap: 1024))
        for _ in 32..<511 {
            _ = nominal.recordGeneratedToken(output: "réponse", pendingIsEmpty: true)
        }
        XCTAssertEqual(nominal.answerTokens, 511)
        XCTAssertFalse(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: nominal.answerTokens, maxTokens: 512, liveAnswerCap: 1024))
        _ = nominal.recordGeneratedToken(output: "réponse", pendingIsEmpty: true)
        XCTAssertTrue(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: nominal.answerTokens, maxTokens: 512, liveAnswerCap: 1024))

        // Passage au plafond réduit : le compteur de réponse déjà avancé s'arrête à 256.
        var reduced = LocalAnswerAccounting(reasoningLimit: nil)
        for _ in 0..<255 {
            XCTAssertFalse(reduced.recordGeneratedToken(output: "mot", pendingIsEmpty: true))
        }
        XCTAssertEqual(reduced.answerTokens, 255)
        XCTAssertFalse(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: reduced.answerTokens, maxTokens: 512, liveAnswerCap: 256))
        _ = reduced.recordGeneratedToken(output: "mot", pendingIsEmpty: true)
        XCTAssertTrue(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: reduced.answerTokens, maxTokens: 512, liveAnswerCap: 256))

        // Une réponse visible directe ne compte pas deux fois.
        var direct = LocalAnswerAccounting(reasoningLimit: 100)
        _ = direct.recordGeneratedToken(output: "Bonjour", pendingIsEmpty: true)
        XCTAssertEqual(direct.answerTokens, 1)
        XCTAssertTrue(direct.closedThinking)
    }

    func testLiveAnswerCapExcludesReasoningTokens() {
        // Avec 480 tokens de raisonnement et 32 tokens de réponse visible,
        // le plafond nominal (512) ne doit pas couper la réponse.
        XCTAssertFalse(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: 0, maxTokens: 512, liveAnswerCap: 1024))
        XCTAssertFalse(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: 32, maxTokens: 512, liveAnswerCap: 1024))
        XCTAssertTrue(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: 512, maxTokens: 512, liveAnswerCap: 1024))

        // Après passage à un plafond réduit, la coupure s'applique aux tokens de réponse.
        XCTAssertFalse(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: 128, maxTokens: 512, liveAnswerCap: 256))
        XCTAssertTrue(LocalLlamaEngine.shouldStopForLivePolicy(
            answerTokens: 256, maxTokens: 512, liveAnswerCap: 256))
    }
}

private actor CancellableStreamFixture: EudesAPIClient {
    private(set) var sends = 0
    private(set) var cancelled = false
    func checkConnection(profile: ServerProfile, key: String) async throws -> ConnectionProof { .reachable }
    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        sends += 1
        do {
            try await Task.sleep(for: .seconds(5))
        } catch {
            cancelled = true
            throw error
        }
    }
}

private struct ForbiddenThermalNetwork: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        XCTFail("Le réseau ne doit pas être appelé dans ce test")
    }
}
