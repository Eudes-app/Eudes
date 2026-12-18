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
        let local = ThermalGenerationFixture()
        let conditions = FakeDeviceConditions(
            DeviceConditionSnapshot(thermalState: .critical, batteryLevel: 0.8))
        let store = AppStore(storageDirectory: directory, defaults: defaults,
                             client: ForbiddenThermalNetwork(), localModelClient: local,
                             appleAvailability: { .unsupportedOS }, readKey: { _ in "" },
                             deviceConditions: conditions)
        store.selectServer(ServerProfile.lfmTextID)
        store.newConversation()
        let conversationID = try XCTUnwrap(store.current?.id)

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

private struct ForbiddenThermalNetwork: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        XCTFail("Le réseau ne doit pas être appelé dans ce test")
    }
}
