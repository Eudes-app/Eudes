import SwiftUI
import Combine
import BackgroundTasks
import OSLog
import LocalAuthentication

/// Keeps a foreground-initiated remote response eligible for extended execution.
/// The ordinary short background task stays in effect until the system grants this one.
@MainActor
protocol ResponseContinuationScheduling: AnyObject {
    func start(token: UUID, onGranted: @escaping @MainActor (UUID) -> Void,
               onExpired: @escaping @MainActor (UUID) -> Void)
    func update(token: UUID, completedBytes: Int64)
    func finish(token: UUID, success: Bool)
}

@available(iOS 26.0, *)
@MainActor
final class SystemResponseContinuation: ResponseContinuationScheduling {
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "fr.eudes.app", category: "BackgroundResponse")
    // The request is configured once on the main actor, then passed immutably to
    // the scheduler on its background submission queue.
    private final class RequestBox: @unchecked Sendable {
        let value: BGContinuedProcessingTaskRequest
        init(_ value: BGContinuedProcessingTaskRequest) { self.value = value }
    }
    private final class Lease: @unchecked Sendable {
        let task: BGContinuedProcessingTask
        private let lock = NSLock()
        private var completed = false
        init(_ task: BGContinuedProcessingTask) { self.task = task }
        func finish(_ success: Bool) {
            lock.lock()
            let shouldFinish = !completed
            completed = true
            lock.unlock()
            if shouldFinish { task.setTaskCompleted(success: success) }
        }
    }
    private struct Pending {
        let token: UUID
        let identifier: String
        var lease: Lease?
        var completedBytes: Int64 = 0
    }
    private var pending: Pending?

    func start(token: UUID, onGranted: @escaping @MainActor (UUID) -> Void,
               onExpired: @escaping @MainActor (UUID) -> Void) {
        guard pending == nil, let bundle = Bundle.main.bundleIdentifier else {
            log.error("Demande de continuation indisponible; conservation du délai court.")
            return
        }
        // A unique identifier per generation is mandatory: registering an identifier
        // twice in the same process is a fatal scheduler error.
        let identifier = "\(bundle).response.\(token.uuidString)"
        pending = Pending(token: token, identifier: identifier)
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { [weak self] rawTask in
            guard let task = rawTask as? BGContinuedProcessingTask else {
                rawTask.setTaskCompleted(success: false)
                return
            }
            let lease = Lease(task)
            // Install the expiration handler before hopping to the main actor.
            task.expirationHandler = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { lease.finish(false); return }
                    self.expire(token: token, lease: lease, onExpired: onExpired)
                }
            }
            Task { @MainActor [weak self] in
                guard let self, self.pending?.token == token else {
                    lease.finish(false)
                    return
                }
                self.pending?.lease = lease
                self.log.notice("Continuation en arrière-plan accordée par iOS.")
                task.progress.totalUnitCount = -1 // The model's final response length is unknown.
                task.progress.completedUnitCount = self.pending?.completedBytes ?? 0
                onGranted(token)
            }
        }
        guard registered else {
            pending = nil
            log.error("Enregistrement de la continuation refusé; conservation du délai court.")
            return
        }
        log.notice("Continuation enregistrée auprès d’iOS.")
        let request = BGContinuedProcessingTaskRequest(identifier: identifier,
            title: "Réponse Eudes en cours", subtitle: "Génération en cours")
        // Never queue a response that has already been sent separately.
        request.strategy = .fail
        if #available(iOS 27.0, *) {
            // The asynchronous API reports conditions that the older synchronous
            // submission could miss; Apple recommends invoking it off the main thread.
            let requestBox = RequestBox(request)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                BGTaskScheduler.shared.submitTaskRequest(requestBox.value) { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        guard self.pending?.token == token else {
                            // The response finished before submission returned.
                            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
                            return
                        }
                        if let error {
                            guard self.pending?.lease == nil else { return }
                            self.pending = nil
                            let code = (error as NSError).code
                            self.log.error("Continuation refusée par iOS (code \(code, privacy: .public)); conservation du délai court.")
                        } else {
                            self.log.notice("Demande de continuation soumise à iOS; attribution en attente.")
                        }
                    }
                }
            }
        } else {
            do {
                try BGTaskScheduler.shared.submit(request)
                log.notice("Demande de continuation soumise à iOS; attribution en attente.")
            } catch {
                pending = nil
                let code = (error as NSError).code
                log.error("Continuation refusée par iOS (code \(code, privacy: .public)); conservation du délai court.")
            }
        }
    }

    func update(token: UUID, completedBytes: Int64) {
        guard pending?.token == token else { return }
        let value = max(pending?.completedBytes ?? 0, completedBytes)
        pending?.completedBytes = value
        pending?.lease?.task.progress.completedUnitCount = value
    }

    func finish(token: UUID, success: Bool) {
        guard let current = pending, current.token == token else { return }
        pending = nil
        log.notice("Continuation terminée (succès : \(success, privacy: .public)).")
        if let lease = current.lease { lease.finish(success) }
        else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: current.identifier) }
    }

    private func expire(token: UUID, lease: Lease,
                        onExpired: @escaping @MainActor (UUID) -> Void) {
        guard let current = pending, current.token == token,
              current.lease == nil || current.lease === lease else {
            lease.finish(false)
            return
        }
        pending = nil
        log.notice("Continuation expirée ou annulée par iOS.")
        // Let the store cancel the stream and persist the partial answer before
        // relinquishing the execution time granted by the system.
        onExpired(token)
        lease.finish(false)
    }
}

@MainActor
final class NoResponseContinuation: ResponseContinuationScheduling {
    func start(token: UUID, onGranted: @escaping @MainActor (UUID) -> Void,
               onExpired: @escaping @MainActor (UUID) -> Void) {}
    func update(token: UUID, completedBytes: Int64) {}
    func finish(token: UUID, success: Bool) {}
}

@MainActor
final class StreamingDisplayCoalescer {
    struct Update: Equatable {
        let text: String?
        let reasoning: String?
    }

    private let interval: TimeInterval
    private let onUpdate: @MainActor (Update) -> Void
    private var deliveredText: String
    private var deliveredReasoning: String
    private var pendingText: String?
    private var pendingReasoning: String?
    private var lastPublication = Date.distantPast
    private var flushTask: Task<Void, Never>?
    private var acceptsUpdates = true

    init(initialText: String = "", initialReasoning: String = "", interval: TimeInterval = 0.1,
         onUpdate: @escaping @MainActor (Update) -> Void) {
        deliveredText = initialText
        deliveredReasoning = initialReasoning
        self.interval = max(0, interval)
        self.onUpdate = onUpdate
    }

    func receive(text: String? = nil, reasoning: String? = nil) {
        guard acceptsUpdates else { return }
        if let text { pendingText = text }
        if let reasoning { pendingReasoning = reasoning }
        guard flushTask == nil, hasPendingChanges else { return }
        let delay = max(0, interval - Date().timeIntervalSince(lastPublication))
        let milliseconds = Int(ceil(delay * 1000))
        flushTask = Task { @MainActor [weak self] in
            if milliseconds > 0 {
                do {
                    try await Task.sleep(for: .milliseconds(milliseconds))
                } catch {
                    return
                }
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled else { return }
            self?.timerFired()
        }
    }

    func flush() {
        flushTask?.cancel()
        flushTask = nil
        publish()
    }

    func finish() {
        acceptsUpdates = false
        flush()
    }

    func invalidate() {
        acceptsUpdates = false
        flushTask?.cancel()
        flushTask = nil
        pendingText = nil
        pendingReasoning = nil
    }

    private var hasPendingChanges: Bool {
        if let pendingText, pendingText != deliveredText { return true }
        if let pendingReasoning, pendingReasoning != deliveredReasoning { return true }
        return false
    }

    private func timerFired() {
        flushTask = nil
        publish()
    }

    private func publish() {
        let text = pendingText
        let reasoning = pendingReasoning
        pendingText = nil
        pendingReasoning = nil
        let changedText = text == deliveredText ? nil : text
        let changedReasoning = reasoning == deliveredReasoning ? nil : reasoning
        guard changedText != nil || changedReasoning != nil else { return }
        if let changedText { deliveredText = changedText }
        if let changedReasoning { deliveredReasoning = changedReasoning }
        lastPublication = Date()
        onUpdate(Update(text: changedText, reasoning: changedReasoning))
    }
}

enum PendingEphemeralExitAction: Equatable {
    case leaveToEmpty
    case startNewEphemeral
    case openConversation(Conversation)
    case openQuickControl(personaID: UUID?, preloadLocalModel: Bool)
}

/// Résultat distinct d’une ouverture depuis un contrôle rapide : le fil peut être
/// créé sans que le persona demandé ait pu être appliqué.
enum QuickControlOpenOutcome: Equatable, Sendable {
    case opened
    case awaitingEphemeralDecision
    case personaUnavailable
    case personaNotApplied
}

@MainActor
final class AppStore: ObservableObject {
    /// Tâche auxiliaire associée au moteur qui l'a lancée : seul un moteur GGUF
    /// local est interrompu par le garde-fou thermique, même après changement de modèle.
    private struct TrackedLocalTask<Success> {
        let task: Task<Success, Error>
        let isLocalGGUF: Bool

        func cancelIfLocalGGUF() {
            if isLocalGGUF { task.cancel() }
        }
    }
    @Published private(set) var data = AppData()
    private struct EphemeralRoute {
        var personaID: UUID? = nil
        var serverID: UUID? = nil
        var localModelID: String? = nil
        var draftModels: [String: String]? = nil
    }
    @Published private(set) var isEphemeralMode = false
    @Published private(set) var ephemeralSessionID: UUID?
    @Published private var ephemeralConversation: Conversation?
    @Published private(set) var quickControlLoadingModelName: String?
    private var quickControlLoadingToken: UUID?
    private var conversationDrafts: [UUID: String] = [:]
    private var blankConversationDraft = ""
    @Published var composerDraft = ""
    @Published private var ephemeralRoute = EphemeralRoute()
    private var ephemeralSavedConversationID: UUID?
    @Published private var ephemeralDraftImages: [ImageAttachment] = []
    @Published private var ephemeralDraftDocuments: [DocumentAttachment] = []
    @Published var pendingEphemeralExit: PendingEphemeralExitAction?
    var hasEphemeralMessages: Bool { isEphemeralMode && !(ephemeralConversation?.messages.isEmpty ?? true) }
    @Published private(set) var isGenerating = false
    @Published private(set) var deviceConditions = DeviceConditionSnapshot.nominal
    private let deviceConditionsProvider: any DeviceConditionsProviding
    @Published private(set) var chatWebSearchMode: ChatWebSearchMode
    @Published private(set) var voiceWebSearchMode: VoiceWebSearchMode
    @Published private(set) var webSearchMasterEnabled: Bool
    @Published private(set) var showWebSearchEngineNotice = false
    @Published private(set) var webToolCallLimit: Int
    private let webSearchMasterEnabledKey = "webSearchMasterEnabled"
    private let webSearchEngineNoticeKey = "webSearchEngineNoticeSeenV1"
    @Published private var draftWebSearchEnabled = false
    var canToggleConversationWebSearch: Bool { chatWebSearchMode == .perConversation }
    var webSearchEnabled: Bool {
        get {
            guard webSearchMasterEnabled else { return false }
            switch chatWebSearchMode {
            case .disabled: return false
            case .allConversations: return true
            case .perConversation: return current?.webSearchEnabled ?? (current == nil ? draftWebSearchEnabled : false)
            }
        }
        set {
            guard canToggleConversationWebSearch, !isGenerating, !isPreparingSend else { return }
            if newValue { maybeShowWebSearchEngineNotice() }
            if isEphemeralMode {
                if var conversation = ephemeralConversation {
                    conversation.webSearchEnabled = newValue
                    ephemeralConversation = conversation
                } else {
                    draftWebSearchEnabled = newValue
                }
            } else if let index = currentIndex {
                let previous = data.conversations[index].webSearchEnabled
                data.conversations[index].webSearchEnabled = newValue
                if !persist() { data.conversations[index].webSearchEnabled = previous }
            } else {
                draftWebSearchEnabled = newValue
            }
        }
    }
    /// Voice search actually allowed right now: a fully disabled Web overrides the mode.
    var effectiveVoiceWebSearchMode: VoiceWebSearchMode {
        webSearchMasterEnabled ? voiceWebSearchMode : .disabled
    }
    private func chatWebSearchEnabled(for conversation: Conversation) -> Bool {
        guard webSearchMasterEnabled else { return false }
        switch chatWebSearchMode {
        case .disabled: return false
        case .allConversations: return true
        case .perConversation: return conversation.webSearchEnabled ?? false
        }
    }
    private func usesWebSearch(for conversation: Conversation) -> Bool {
        guard let question = conversation.messages.last(where: { $0.role == .user }) else { return false }
        return question.isVoiceRequest == true
            ? effectiveVoiceWebSearchMode.shouldSearch(for: question.text)
            : chatWebSearchEnabled(for: conversation)
    }
    var retryUsesWebSearch: Bool {
        current.map { usesWebSearch(for: $0) } ?? false
    }
    func setChatWebSearchMode(_ mode: ChatWebSearchMode) {
        guard !isGenerating, !isPreparingSend else { return }
        chatWebSearchMode = mode
        defaults.set(mode.rawValue, forKey: "chatWebSearchMode")
        if mode != .disabled { maybeShowWebSearchEngineNotice() }
    }
    func setVoiceWebSearchMode(_ mode: VoiceWebSearchMode) {
        guard !isGenerating, !isPreparingSend else { return }
        voiceWebSearchMode = mode
        defaults.set(mode.rawValue, forKey: "voiceWebSearchMode")
        if mode != .disabled { maybeShowWebSearchEngineNotice() }
    }
    func setWebSearchMasterEnabled(_ enabled: Bool) {
        guard !isGenerating, !isPreparingSend, enabled != webSearchMasterEnabled else { return }
        webSearchMasterEnabled = enabled
        defaults.set(enabled, forKey: webSearchMasterEnabledKey)
        if enabled { maybeShowWebSearchEngineNotice() }
    }
    /// One-time notice: searches go straight from the iPhone to DuckDuckGo's HTML engine.
    private func maybeShowWebSearchEngineNotice() {
        guard !defaults.bool(forKey: webSearchEngineNoticeKey) else { return }
        defaults.set(true, forKey: webSearchEngineNoticeKey)
        showWebSearchEngineNotice = true
    }
    func dismissWebSearchEngineNotice() { showWebSearchEngineNotice = false }
    func setWebToolCallLimit(_ value: Int) {
        guard !isGenerating, !isPreparingSend else { return }
        webToolCallLimit = WebResearchBudget.normalized(value)
        defaults.set(webToolCallLimit, forKey: WebResearchBudget.defaultsKey)
    }
    @Published private(set) var isSearchingWeb = false
    @Published private(set) var webResearchTrace: WebResearchTrace?
    @Published private(set) var voiceResponseInstruction = VoiceResponseInstruction.defaultText
    @Published private(set) var personaFallbackNotice: String?
    @Published private(set) var personaMissingModelID: String?
    @Published private(set) var personaModelOverridden = false
    @Published private(set) var personaSaveFailed = false
    static let personaSaveFailureMessage = "Les modifications de personas n’ont pas pu être enregistrées. L’historique et les autres réglages restent conservés."
    static let quickControlPersonaUnavailableMessage = "Le persona configuré est introuvable. Ouvre Eudes pour vérifier les personas disponibles, puis reconfigure le contrôle rapide."
    static let quickControlPersonaNotAppliedMessage = "Le persona demandé n’a pas pu être sélectionné pendant l’envoi. Réessaie depuis la conversation."
    static let personaMigrationFailureMessage = "Les personas n’ont pas encore pu être séparés de l’historique. Ils restent conservés ; la migration sera réessayée."
    static let personaUnavailableMessage = "Les personas enregistrés ne sont pas lisibles dans cette version. Ils restent conservés dans leur fichier et ne seront pas remplacés."
    static let personaQuarantinedMessage = "Les personas enregistrés étaient illisibles et ont été mis de côté. Les personas par défaut sont utilisés."

    private enum PersistOutcome {
        case complete, personasNotSaved, failed
    }

    private struct PersonaStorageSnapshot: Equatable {
        private let personas: [Persona]?
        private let selectedPersonaID: UUID?
        private let links: [UUID: UUID]

        init(_ data: AppData) {
            personas = data.personas
            selectedPersonaID = data.selectedPersonaID
            var links: [UUID: UUID] = [:]
            for conversation in data.conversations {
                if let personaID = conversation.personaID {
                    links[conversation.id] = personaID
                }
            }
            self.links = links
        }
    }

    private struct PersonaRoutingState {
        var fallbackNotice: String?
        var missingModelID: String?
        var modelOverridden: Bool
    }

    private var personaRoutingState: PersonaRoutingState {
        PersonaRoutingState(fallbackNotice: personaFallbackNotice,
                            missingModelID: personaMissingModelID,
                            modelOverridden: personaModelOverridden)
    }

    private func restorePersonaRoutingState(_ state: PersonaRoutingState) {
        personaFallbackNotice = state.fallbackNotice
        personaMissingModelID = state.missingModelID
        personaModelOverridden = state.modelOverridden
    }

    private var lastObservedPersonaSnapshot = PersonaStorageSnapshot(AppData())

    // MARK: - Personas

    var personas: [Persona] { data.personas ?? PersonaDefaults.all }

    private var effectiveSelectedPersonaID: UUID? {
        isEphemeralMode ? ephemeralRoute.personaID : data.selectedPersonaID
    }

    private var effectiveSelectedServerID: UUID? {
        isEphemeralMode ? ephemeralRoute.serverID : data.selectedServerID
    }

    private var effectiveLocalModelID: String? {
        isEphemeralMode ? ephemeralRoute.localModelID : data.localModelID
    }

    private func draftModel(for serverID: UUID) -> String? {
        let drafts = isEphemeralMode ? ephemeralRoute.draftModels : data.draftModels
        return drafts?[serverID.uuidString]
    }

    private struct SelectionContext {
        let conversation: Conversation?
        let serverID: UUID?
        let localModelID: String?
        let draftModels: [String: String]?
    }

    private var liveSelection: SelectionContext {
        SelectionContext(conversation: current, serverID: effectiveSelectedServerID,
                         localModelID: effectiveLocalModelID,
                         draftModels: isEphemeralMode ? ephemeralRoute.draftModels : data.draftModels)
    }

    /// Siri is governed only by the saved selection. Temporary ephemeral selections
    /// are never published to its Keychain snapshot; refreshes and expiration read here.
    private var savedSelectionForSiri: SelectionContext {
        let conversationID = isEphemeralMode ? ephemeralSavedConversationID : data.selectedConversationID
        return SelectionContext(conversation: data.conversations.first { $0.id == conversationID },
                                serverID: data.selectedServerID, localModelID: data.localModelID,
                                draftModels: data.draftModels)
    }

    private func resolvePersonaRoute(
        for persona: Persona,
        installedLocalModelIDs: Set<String>? = nil,
        device: DeviceProfile = .current
    ) -> PersonaRouteResolution {
        let installed = installedLocalModelIDs ?? Set(
            LocalModelCatalog.models.filter { isLocalModelInstalled($0) }.map(\.id)
        )
        return PersonaModelRouter.resolve(
            target: persona.modelTarget,
            installedLocalModelIDs: installed,
            appleAvailable: appleStatus == .available,
            servers: data.servers,
            device: device
        )
    }

    private func rerouteConversationsLinked(to personaID: UUID, using resolution: PersonaRouteResolution) {
        for index in data.conversations.indices where data.conversations[index].personaID == personaID {
            switch resolution.destination {
            case .localModel(let id):
                guard let model = LocalModelCatalog.models.first(where: { $0.id == id }) else { continue }
                let profileID = model.supportsImages ? ServerProfile.lfmVisionID : ServerProfile.lfmTextID
                applyRoute(serverID: profileID, model: model.id, toSavedConversationAt: index)
            case .appleIntelligence:
                applyRoute(serverID: ServerProfile.appleID, model: ServerProfile.appleModel, toSavedConversationAt: index)
            case .server(let serverID, let model):
                applyRoute(serverID: serverID, model: model, toSavedConversationAt: index)
            case .unchanged:
                continue
            }
        }
    }

    private func applyRoute(serverID: UUID, model: String, toSavedConversationAt index: Int) {
        guard data.conversations[index].serverID != serverID || data.conversations[index].model != model else { return }
        stampLegacyReasoningSources(at: index)
        data.conversations[index].serverID = serverID
        data.conversations[index].model = model
    }

    var activePersona: Persona? {
        persona(for: current)
    }

    func persona(for conversation: Conversation?) -> Persona? {
        let id: UUID?
        if let conversation {
            id = conversation.personaID
        } else {
            id = effectiveSelectedPersonaID
        }
        guard let id else { return nil }
        return personas.first { $0.id == id }
    }

    func resolvedInstruction(for conversation: Conversation?, profile: ServerProfile) -> String {
        if let persona = persona(for: conversation) {
            return persona.systemInstruction
        }
        return profile.effectiveInstruction
    }

    func resolvedCreativity(for conversation: Conversation?, profile: ServerProfile) -> Double {
        if let persona = persona(for: conversation) {
            return persona.creativity
        }
        return profile.effectiveCreativity
    }

    var canRestoreDefaultPersonas: Bool {
        let existingIDs = Set(personas.map(\.id))
        return PersonaDefaults.all.contains { !existingIDs.contains($0.id) }
    }

    func dismissPersonaFallbackNotice() {
        personaFallbackNotice = nil
        personaMissingModelID = nil
    }

    @discardableResult
    func selectPersona(
        _ id: UUID?,
        installedLocalModelIDs: Set<String>? = nil,
        device: DeviceProfile = .current
    ) -> Bool {
        guard !isGenerating, !isPreparingSend else { return false }
        if isEphemeralMode {
            // En éphémère, le choix reste en mémoire et n'écrit ni le workspace ni les personas.
            applyPersonaSelection(id, installedLocalModelIDs: installedLocalModelIDs, device: device)
            return true
        }
        let previousData = data
        let previousEphemeral = ephemeralConversation
        let previousEphemeralRoute = ephemeralRoute
        let previousRouting = personaRoutingState
        applyPersonaSelection(id, installedLocalModelIDs: installedLocalModelIDs, device: device)
        return persistPersonaChange(previousData: previousData,
                                    previousEphemeral: previousEphemeral,
                                    previousEphemeralRoute: previousEphemeralRoute,
                                    previousRouting: previousRouting)
    }

    private func applyPersonaSelection(
        _ id: UUID?,
        installedLocalModelIDs: Set<String>? = nil,
        device: DeviceProfile = .current
    ) {
        guard !isGenerating, !isPreparingSend else { return }
        personaFallbackNotice = nil
        personaMissingModelID = nil
        personaModelOverridden = false
        if isEphemeralMode {
            ephemeralRoute.personaID = id
            if var conversation = ephemeralConversation {
                conversation.personaID = id
                ephemeralConversation = conversation
            }
        } else {
            data.selectedPersonaID = id
            if let index = currentIndex {
                data.conversations[index].personaID = id
            }
        }
        guard let id, let chosen = personas.first(where: { $0.id == id }) else { return }
        let resolution = resolvePersonaRoute(
            for: chosen,
            installedLocalModelIDs: installedLocalModelIDs,
            device: device
        )
        personaFallbackNotice = resolution.fallbackNotice
        personaMissingModelID = resolution.missingLocalModelID
        switch resolution.destination {
        case .localModel(let modelID):
            applyRoutedLocalModel(modelID)
        case .appleIntelligence:
            applyRoutedServer(ServerProfile.appleID, model: nil)
        case .server(let serverID, let model):
            applyRoutedServer(serverID, model: model)
        case .unchanged:
            break
        }
    }

    private func applyRoutedLocalModel(_ id: String) {
        guard let model = LocalModelCatalog.models.first(where: { $0.id == id }) else { return }
        resetModelLoading()
        let profileID = model.supportsImages ? ServerProfile.lfmVisionID : ServerProfile.lfmTextID
        if isEphemeralMode {
            ephemeralRoute.localModelID = model.id
            ephemeralRoute.serverID = profileID
            if var conversation = ephemeralConversation {
                stampLegacyReasoningSources(in: &conversation)
                conversation.serverID = profileID
                conversation.model = model.id
                ephemeralConversation = conversation
            }
            warmAutomaticContext()
            return
        }
        data.localModelID = model.id
        data.selectedServerID = profileID
        if let index = currentIndex {
            stampLegacyReasoningSources(at: index)
            data.conversations[index].serverID = profileID
            data.conversations[index].model = model.id
        }
        warmAutomaticContext()
    }

    private func applyRoutedServer(_ id: UUID, model: String?) {
        guard let server = connectionChoices.first(where: { $0.id == id }) else { return }
        resetModelLoading()
        let resolvedModel = model.flatMap { $0.isEmpty ? nil : $0 }
            ?? draftModel(for: id)
            ?? server.model
        if isEphemeralMode {
            ephemeralRoute.serverID = id
            if let model, !model.isEmpty {
                if ephemeralRoute.draftModels == nil { ephemeralRoute.draftModels = [:] }
                ephemeralRoute.draftModels?[id.uuidString] = model
            }
            if var conversation = ephemeralConversation {
                stampLegacyReasoningSources(in: &conversation)
                conversation.serverID = id
                conversation.model = resolvedModel
                ephemeralConversation = conversation
            }
            return
        }
        data.selectedServerID = id
        if let model, !model.isEmpty {
            if data.draftModels == nil { data.draftModels = [:] }
            data.draftModels?[id.uuidString] = model
        }
        if let index = currentIndex {
            stampLegacyReasoningSources(at: index)
            data.conversations[index].serverID = id
            data.conversations[index].model = resolvedModel
        }
    }

    @discardableResult
    func savePersona(_ persona: Persona, activate: Bool = false) -> Bool {
        guard !isGenerating, !isPreparingSend else { return false }
        let previousData = data
        let previousEphemeral = ephemeralConversation
        let previousEphemeralRoute = ephemeralRoute
        let previousRouting = personaRoutingState
        var normalized = persona
        normalized.name = normalized.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.name.isEmpty { normalized.name = "Mon assistant" }
        normalized.subtitle = normalized.subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        normalized.systemInstruction = normalized.systemInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = personas.first(where: { $0.id == normalized.id })
        let wasActive = activePersona?.id == normalized.id
        let modelTargetChanged = previous.map { $0.modelTarget != normalized.modelTarget } ?? false
        var list = personas
        if let index = list.firstIndex(where: { $0.id == normalized.id }) {
            list[index] = normalized
        } else {
            list.append(normalized)
        }
        data.personas = list
        if modelTargetChanged {
            let resolution = resolvePersonaRoute(for: normalized)
            rerouteConversationsLinked(to: normalized.id, using: resolution)
        }
        if activate || (wasActive && modelTargetChanged) {
            applyPersonaSelection(normalized.id)
        }
        return persistPersonaChange(previousData: previousData,
                                    previousEphemeral: previousEphemeral,
                                    previousEphemeralRoute: previousEphemeralRoute,
                                    previousRouting: previousRouting)
    }

    @discardableResult
    func duplicatePersona(_ id: UUID) -> Persona? {
        guard !isGenerating, !isPreparingSend,
              let source = personas.first(where: { $0.id == id }) else { return nil }
        let previousData = data
        let copy = source.duplicated()
        var list = personas
        if let index = list.firstIndex(where: { $0.id == id }) {
            list.insert(copy, at: index + 1)
        } else {
            list.append(copy)
        }
        data.personas = list
        guard persistPersonaChange(previousData: previousData) else { return nil }
        return copy
    }

    @discardableResult
    func deletePersona(_ id: UUID) -> Bool {
        guard !isGenerating, !isPreparingSend else { return false }
        let previousData = data
        let previousEphemeral = ephemeralConversation
        let previousEphemeralRoute = ephemeralRoute
        let previousRouting = personaRoutingState
        var list = personas
        list.removeAll { $0.id == id }
        data.personas = list
        let wasSelected = effectiveSelectedPersonaID == id
        if data.selectedPersonaID == id { data.selectedPersonaID = nil }
        if ephemeralRoute.personaID == id { ephemeralRoute.personaID = nil }
        if wasSelected {
            personaFallbackNotice = nil
            personaMissingModelID = nil
            personaModelOverridden = false
        }
        if isEphemeralMode {
            if var conversation = ephemeralConversation, conversation.personaID == id {
                conversation.personaID = nil
                ephemeralConversation = conversation
            }
        } else if let index = currentIndex, data.conversations[index].personaID == id {
            data.conversations[index].personaID = nil
        }
        return persistPersonaChange(previousData: previousData,
                                    previousEphemeral: previousEphemeral,
                                    previousEphemeralRoute: previousEphemeralRoute,
                                    previousRouting: previousRouting)
    }

    @discardableResult
    func restoreDefaultPersonas() -> Bool {
        guard !isGenerating, !isPreparingSend else { return false }
        var list = personas
        let existingIDs = Set(list.map(\.id))
        let missing = PersonaDefaults.all.filter { !existingIDs.contains($0.id) }
        guard !missing.isEmpty else { return false }
        let previousData = data
        list.insert(contentsOf: missing, at: 0)
        data.personas = list
        return persistPersonaChange(previousData: previousData)
    }
    var localReasoningTokens: Int { LocalModelCatalog.reasoningSize(data.lfmReasoningTokens) }
    func setLocalReasoningTokens(_ value: Int) {
        guard !isGenerating, !isPreparingSend, LocalModelCatalog.reasoningOptions.contains(value), value != localReasoningTokens else { return }
        let previous = data.lfmReasoningTokens
        data.lfmReasoningTokens = value
        if !persist() { data.lfmReasoningTokens = previous }
    }

    /// Modèle local sélectionné dans le catalogue. Lu SANS construire de profil :
    /// `selectedServer` l'utilise, donc l'appeler ici provoquerait une récursion infinie.
    var localModel: LocalModelCatalog.Model {
        selectedLocalModel(for: liveSelection)
    }

    private func selectedLocalModel(for selection: SelectionContext) -> LocalModelCatalog.Model {
        // Une conversation locale conserve son propre modèle, même si une autre
        // conversation a changé le modèle local global entre-temps.
        if let conversation = selection.conversation,
           conversation.serverID == ServerProfile.lfmTextID || conversation.serverID == ServerProfile.lfmVisionID,
           let model = installedLocalModel(withID: conversation.model) {
            return model
        }
        let stored = selection.localModelID.flatMap { id in LocalModelCatalog.models.first { $0.id == id } }
        guard let stored else { return LocalModelCatalog.text }
        return stored
    }

    private func resolvedLocalModel(for conversation: Conversation?) -> LocalModelCatalog.Model {
        let selection = SelectionContext(
            conversation: conversation,
            serverID: effectiveSelectedServerID,
            localModelID: effectiveLocalModelID,
            draftModels: isEphemeralMode ? ephemeralRoute.draftModels : data.draftModels
        )
        return selectedLocalModel(for: selection)
    }

    private func effectiveModel(for conversation: Conversation) -> String {
        guard conversation.serverID == ServerProfile.lfmTextID ||
              conversation.serverID == ServerProfile.lfmVisionID else { return conversation.model }
        return resolvedLocalModel(for: conversation).id
    }

    private func installedLocalModel(withID id: String) -> LocalModelCatalog.Model? {
        guard let model = LocalModelCatalog.models.first(where: { $0.id == id }),
              isLocalModelInstalled(model) else { return nil }
        return model
    }

    private var localModelIdentifier: String? {
        let id = current?.serverID ?? effectiveSelectedServerID
        guard id == ServerProfile.lfmTextID || id == ServerProfile.lfmVisionID else { return nil }
        return localModel.id
    }

    /// Choisit un modèle du catalogue ; le profil suit la famille (texte ou vision).
    func selectLocalModel(_ id: String) {
        guard !isGenerating, !isPreparingSend,
              let model = LocalModelCatalog.models.first(where: { $0.id == id }),
              model.compatibility().isSupported,
              // Un modèle absent du disque ne peut pas être sélectionné : le moteur
              // n'aurait aucun fichier à charger, et l'écran laisserait croire le contraire.
              LocalModelDownloads.isInstalled(model) else { return }
        resetModelLoading()
        let profileID = model.supportsImages ? ServerProfile.lfmVisionID : ServerProfile.lfmTextID
        if isEphemeralMode {
            ephemeralRoute.localModelID = model.id
            ephemeralRoute.serverID = profileID
            if var conversation = ephemeralConversation {
                stampLegacyReasoningSources(in: &conversation)
                conversation.serverID = profileID
                conversation.model = model.id
                ephemeralConversation = conversation
            }
        } else {
            data.localModelID = model.id
            data.selectedServerID = profileID
            if let index = currentIndex {
                stampLegacyReasoningSources(at: index)
                data.conversations[index].serverID = profileID
                data.conversations[index].model = model.id
            }
        }
        personaFallbackNotice = nil
        personaMissingModelID = nil
        if activePersona != nil { personaModelOverridden = true }
        if !isEphemeralMode { _ = persist() }
        warmAutomaticContext()
    }

    /// Supprime un modèle installé : téléchargement annulé, moteur déchargé, fichiers
    /// effacés. La sélection ne reste jamais sur un modèle absent : un autre modèle
    /// installé prend le relais, sinon la suppression est refusée plutôt que de laisser
    /// un profil local sans fichier à charger.
    func deleteLocalModel(_ id: String) async throws {
        guard !isGenerating, !isPreparingSend else { throw LocalModelRemovalError.busy }
        guard let model = LocalModelCatalog.models.first(where: { $0.id == id }) else { return }
        let installed = Set(LocalModelCatalog.models.filter { LocalModelDownloads.isInstalled($0) }.map(\.id))
        let replacement = LocalModelCatalog.replacement(afterRemoving: id, installed: installed)
        let savedUsesDeleted = data.localModelID == id
        let ephemeralUsesDeleted = isEphemeralMode && ephemeralRoute.localModelID == id
        // Le refus ne vaut que si Eudes tourne sur le profil local : avec Apple ou un
        // serveur sélectionné, le modèle local n'est pas utilisé et peut disparaître.
        let inUse = selectedServer?.isLocalLFM == true
        if inUse, replacement == nil { throw LocalModelRemovalError.selectedWithoutReplacement }

        await LocalModelDownloads.shared.cancel(model: model)
        if await LocalModelRuntime.shared.loadedModelID() == id { try? await LocalModelRuntime.shared.unload() }
        let directory = LocalModelDownloads.root.appendingPathComponent(model.id, isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            do { try FileManager.default.removeItem(at: directory) }
            catch { throw LocalModelRemovalError.failed(error.localizedDescription) }
        }

        let replacementProfileID = replacement.map {
            $0.supportsImages ? ServerProfile.lfmVisionID : ServerProfile.lfmTextID
        }
        // Sauvegardé et éphémère peuvent pointer sur des modèles différents : chaque
        // sélection est réparée indépendamment, sans publier la route temporaire.
        if savedUsesDeleted {
            resetModelLoading()
            if let replacement, let profileID = replacementProfileID {
                data.localModelID = replacement.id
                if data.selectedServerID == ServerProfile.lfmTextID || data.selectedServerID == ServerProfile.lfmVisionID {
                    data.selectedServerID = profileID
                    if let index = currentIndex {
                        stampLegacyReasoningSources(at: index)
                        data.conversations[index].serverID = profileID
                        data.conversations[index].model = replacement.id
                    }
                }
            } else {
                data.localModelID = nil
            }
        }
        if ephemeralUsesDeleted {
            resetModelLoading()
            if let replacement, let profileID = replacementProfileID {
                ephemeralRoute.localModelID = replacement.id
                if ephemeralRoute.serverID == ServerProfile.lfmTextID || ephemeralRoute.serverID == ServerProfile.lfmVisionID {
                    ephemeralRoute.serverID = profileID
                    if var conversation = ephemeralConversation {
                        stampLegacyReasoningSources(in: &conversation)
                        conversation.serverID = profileID
                        conversation.model = replacement.id
                        ephemeralConversation = conversation
                    }
                }
            } else {
                ephemeralRoute.localModelID = nil
            }
        }
        if !isEphemeralMode || savedUsesDeleted { _ = persist() }
    }

    var localContextTokens: Int {
        localContextTokens(for: liveSelection)
    }

    private func localContextTokens(for selection: SelectionContext) -> Int {
        // `localContextStoredTokens` vaut « Automatique » quand rien n'est enregistré :
        // résoudre la valeur brute laissait la fenêtre réelle à 4 096 alors que l'écran
        // affichait « Automatique (16 384 tokens) ».
        // « Automatique » se résout en lisant l'en-tête GGUF : passer par le cache, sinon
        // chaque accès à `selectedServer` (des dizaines par frappe) relisait le fichier.
        let id = selection.conversation?.serverID ?? selection.serverID
        let modelID: String? = (id == ServerProfile.lfmTextID || id == ServerProfile.lfmVisionID)
            ? selectedLocalModel(for: selection).id : nil
        let stored = localContextStoredTokens
        guard stored == LocalModelCatalog.automaticContext else {
            return LocalModelCatalog.resolvedContextSize(stored, modelID: modelID)
        }
        return LocalModelCatalog.automaticTokens(for: LocalModelCatalog.models.first { $0.id == modelID })
    }
    /// Valeur stockée, `automaticContext` compris : ce que le sélecteur doit afficher.
    var localContextStoredTokens: Int {
        // Nouvelle installation : « Automatique » par défaut, pas un 4096 figé qui
        // apparaissait deux fois dans le sélecteur quand le calcul tombait sur 16 384.
        data.lfmContextTokens ?? LocalModelCatalog.automaticContext
    }
    /// Fenêtre qu'Eudes choisirait elle-même pour le modèle sélectionné, sans rien charger.
    /// Le résultat est mémorisé par le catalogue, par (modèle, taille du fichier) : la vue de
    /// chat lit cette valeur plusieurs fois par frappe et ne doit pas relire l'en-tête GGUF.
    var automaticContextTokens: Int {
        LocalModelCatalog.automaticTokens(for: LocalModelCatalog.models.first { $0.id == localModelIdentifier })
    }
    private var automaticContextWarmup: Task<Void, Never>?
    /// Résout la fenêtre automatique hors du thread principal, une lecture d'en-tête par modèle
    /// installé. Sans cela, le premier rendu de la vue de chat paierait cette lecture lui-même.
    func warmAutomaticContext() {
        guard localContextStoredTokens == LocalModelCatalog.automaticContext else { return }
        let model = LocalModelCatalog.models.first { $0.id == localModelIdentifier }
        automaticContextWarmup?.cancel()
        automaticContextWarmup = Task.detached(priority: .utility) {
            _ = LocalModelCatalog.automaticTokens(for: model)
        }
    }

    func setLocalContextTokens(_ value: Int) {
        guard !isGenerating, !isPreparingSend,
              value == LocalModelCatalog.automaticContext || LocalModelCatalog.contextOptions.contains(value),
              value != localContextStoredTokens else { return }
        let previous = data.lfmContextTokens
        data.lfmContextTokens = value
        if !persist() { data.lfmContextTokens = previous }
    }
    /// Une seule fois : les versions précédentes enregistraient une fenêtre figée (4 096,
    /// puis 16 384) au lieu de « Automatique ». On remet le calcul automatique ; les valeurs
    /// manuelles restent proposées dans le sélecteur.
    private func migrateAutomaticContextIfNeeded() {
        let key = "lfm.automaticContextV1"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        guard data.lfmContextTokens != nil else { return }
        data.lfmContextTokens = LocalModelCatalog.automaticContext
        _ = persist()
    }

    @Published private(set) var startupError: String?
    @Published private(set) var needsReloadFromRecovery = false
    @Published var voiceAssistantRequested = false
    @Published var notice: String?
    @Published private(set) var restoredDraft: String?
    func consumeRestoredDraft() -> String? {
        let value = restoredDraft
        restoredDraft = nil
        return value
    }
    @Published private(set) var contextStatusNotice: String?
    func dismissContextStatusNotice() { contextStatusNotice = nil }

    static func standaloneContextOverflowNotice(
        profile: ServerProfile,
        model: String,
        message: ChatMessage,
        instructions: String,
        requestedOutput: Int?,
        measuredTokens: Int? = nil
    ) -> String? {
        let standalone = ContextAssessment.make(
            profile: profile,
            model: model,
            messages: [message],
            instructions: instructions,
            requestedOutput: requestedOutput
        )
        guard let budget = standalone.budget, budget > 0 else { return nil }
        let tokens = measuredTokens ?? standalone.estimatedInput
        guard tokens > budget - standalone.margin else { return nil }
        let countLabel = measuredTokens != nil
            ? "\(tokens.formatted()) tokens"
            : "≈ \(tokens.formatted()) tokens"
        if profile.isLocalLFM,
           let nextWindow = LocalModelCatalog.contextOptions.first(where: { $0 > budget }) {
            return "Ton message fait \(countLabel), ce qui dépasse la fenêtre de \(budget.formatted()) tokens. Raccourcis-le, joins-le en fichier ou passe la fenêtre à \(nextWindow.formatted()) tokens dans les réglages. Ta saisie est conservée."
        }
        return "Ton message fait \(countLabel), ce qui dépasse la fenêtre de \(budget.formatted()) tokens. Raccourcis-le, joins-le en fichier ou augmente la fenêtre de conversation. Ta saisie est conservée."
    }

    static func standaloneContextOverflowFallbackNotice(profile: ServerProfile, model: String) -> String {
        let limits = [profile.maximumContext(for: model), profile.limits(for: model).server.map(\.tokens).min()].compactMap { $0 }
        if let budget = limits.min(), budget > 0 {
            if profile.isLocalLFM,
               let nextWindow = LocalModelCatalog.contextOptions.first(where: { $0 > budget }) {
                return "Ton message dépasse la fenêtre de \(budget.formatted()) tokens. Raccourcis-le, joins-le en fichier ou passe la fenêtre à \(nextWindow.formatted()) tokens dans les réglages. Ta saisie est conservée."
            }
            return "Ton message dépasse la fenêtre de \(budget.formatted()) tokens. Raccourcis-le, joins-le en fichier ou augmente la fenêtre de conversation. Ta saisie est conservée."
        }
        return "Ton message dépasse la fenêtre de contexte de ce modèle. Raccourcis-le ou augmente la fenêtre de conversation. Ta saisie est conservée."
    }
    func effectiveContextInstructions(for conversation: Conversation?, profile: ServerProfile) -> String {
        let hasEvidence = conversation?.messages.contains { $0.role == .assistant && $0.state == .complete && $0.webContext != nil } ?? false
        return resolvedInstruction(for: conversation, profile: profile) + (webSearchEnabled || hasEvidence ? "\n\n" + HybridWebResearch.evidenceInstructions : "")
    }

    func compactionPlan(for conversation: Conversation, retry: Bool) -> Result<ContextCompactionPlan, ContextCompactionPlan.Rejection> {
        guard let profile = selectedServer else { return .failure(.notEnoughHistory) }
        return ContextCompactionPlan.evaluate(
            conversation: conversation,
            isApple: profile.isApple,
            retry: retry,
            profile: profile,
            model: currentModel,
            instructions: effectiveContextInstructions(for: conversation, profile: profile),
            requestedOutput: data.requestedMaxTokens
        )
    }

    func canCompact(_ conversation: Conversation, retry: Bool) -> Bool {
        if case .success = compactionPlan(for: conversation, retry: retry) { return true }
        return false
    }

    func contextLimitDiagnosis(for conversation: Conversation) -> ContextLimitDiagnosis {
        guard let profile = selectedServer else {
            let empty = conversation.messages.last?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
            return empty ? .requestRejectedBeforeGeneration : .responseInterrupted
        }
        return ContextLimitDiagnosis.evaluate(
            conversation: conversation,
            profile: profile,
            model: currentModel,
            instructions: effectiveContextInstructions(for: conversation, profile: profile),
            requestedOutput: data.requestedMaxTokens
        )
    }

    func budgetAssessment(text: String) -> ContextAssessment? {
        guard let profile = selectedServer else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var messages = current?.modelMessages ?? []
        if !trimmed.isEmpty || !draftImages.isEmpty || !draftDocuments.isEmpty {
            messages.append(ChatMessage(role: .user, text: trimmed, images: draftImages,
                                        documents: draftDocuments.isEmpty ? nil : draftDocuments))
        }
        return ContextAssessment.make(profile: profile, model: currentModel,
            messages: messages,
            instructions: resolvedInstruction(for: current, profile: profile), requestedOutput: data.requestedMaxTokens)
    }
    func countContext(text: String) async -> Int? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--lue-isolated-qa"),
           ProcessInfo.processInfo.environment["EUDES_QA_VOICE"] != nil { return nil }
        if (ProcessInfo.processInfo.arguments.contains("--lue-isolated-qa")
                && ProcessInfo.processInfo.environment["EUDES_QA_CONTEXT"] != nil)
            || UserDefaults.standard.string(forKey: "EUDES_QA_CONTEXT") != nil {
            return budgetAssessment(text: text)?.estimatedInput
        }
        #endif
        guard !isGenerating, let profile = selectedServer, draftImages.isEmpty else { return nil }
        var messages = current?.modelMessages ?? []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard messages.allSatisfy({ ($0.images ?? []).isEmpty }) else { return nil }
        if profile.isLocalLFM {
            // Include the next user turn's template even while the draft is empty.
            if !trimmed.isEmpty || !draftDocuments.isEmpty || messages.last(where: { $0.state == .complete })?.role != .user {
                messages.append(ChatMessage(role: .user, text: trimmed,
                                            documents: draftDocuments.isEmpty ? nil : draftDocuments))
            }
            guard let local = localModelClient as? LocalModelClient else { return nil }
            let hasEvidence = current?.messages.contains { $0.role == .assistant && $0.state == .complete && $0.webContext != nil } ?? false
            let instruction = resolvedInstruction(for: current, profile: profile) + (webSearchEnabled || hasEvidence ? "\n\n" + HybridWebResearch.evidenceInstructions : "")
            return try? await local.countIfLoaded(model: currentModel, messages: messages, instructions: instruction,
                                                  contextTokens: localContextTokens)
        }
        if profile.isApple {
            // iOS 26.4+ : comptage exact via tokenCount(for:). Avant 26.4, nil :
            // l'estimation par octets reste affichée et identifiée comme une estimation.
            if !trimmed.isEmpty || messages.last(where: { $0.state == .complete })?.role != .user {
                messages.append(ChatMessage(role: .user, text: trimmed))
            }
            let hasEvidence = current?.messages.contains { $0.role == .assistant && $0.state == .complete && $0.webContext != nil } ?? false
            let instruction = resolvedInstruction(for: current, profile: profile) + (webSearchEnabled || hasEvidence ? "\n\n" + HybridWebResearch.evidenceInstructions : "")
            return await AppleModelClient.measuredContextTokens(messages: messages, instructions: instruction)
        }
        guard !profile.isOnDevice else { return nil }
        if !trimmed.isEmpty || !draftDocuments.isEmpty {
            messages.append(ChatMessage(role: .user, text: trimmed,
                                        documents: draftDocuments.isEmpty ? nil : draftDocuments))
        }
        guard !messages.isEmpty else { return nil }
        guard let key = try? credential(for: profile) else { return nil }
        return try? await LocalAPIClient().countInput(profile: profile, key: key, model: currentModel, messages: messages)
    }
    func saveContextBudget(_ value: Int?, profile: ServerProfile, model: String) {
        guard !isGenerating, !profile.isApple else { return }
        if let index = data.servers.firstIndex(where: { $0.id == profile.id }) {
            data.servers[index].setContextBudget(value, model: model)
        }
        _ = persist()
    }
    private var storage: PrivateStorage?
    private let keys = KeychainStore()
    private let appleClient: any EudesAPIClient
    private let localModelClient: any EudesAPIClient
    private let appleAvailability: () -> AppleModelAvailability
    private let appleContextLimits: () -> ModelLimits
    private var cachedAppleContextLimits = ModelLimits()
    @Published private(set) var appleStatus: AppleModelAvailability = .unsupportedOS
    func refreshAppleAvailability() {
        appleStatus = appleAvailability()
        if appleStatus == .available { cachedAppleContextLimits = appleContextLimits() }
        selectAvailableDefaultIfNeeded()
    }
    var connectionChoices: [ServerProfile] {
        (appleStatus == .available ? [ServerProfile.apple] : []) + [ServerProfile.lfmText, ServerProfile.lfmVision] + data.servers
    }
    private func selectAvailableDefaultIfNeeded() {
        guard startupError == nil, current == nil, effectiveSelectedServerID == nil,
              data.servers.isEmpty, appleStatus == .available else { return }
        invalidateConnection()
        if isEphemeralMode {
            ephemeralRoute.serverID = ServerProfile.appleID
            return
        }
        data.selectedServerID = ServerProfile.appleID
        _ = persist()
    }
    private func engine(for profile: ServerProfile) -> any EudesAPIClient {
        if profile.isApple { return appleClient }
        if profile.isLocalLFM { return localModelClient }
        return client
    }
    private func credential(for profile: ServerProfile) throws -> String { profile.isOnDevice ? "" : try readKey(profile.id) }
    private let client: any EudesAPIClient
    private let webResearch: HybridWebResearch
    private let readKey: (UUID) throws -> String
    private let siriAssistant: SiriAssistantService?
    private let protectedDataAvailable: @MainActor () -> Bool
    private var reloadAfterUnlock = false
    private var retryPersonaReadAfterUnlock = false
    @Published private(set) var siriWhileLockedEnabled = false
    @Published private(set) var siriConfigurationError: String?

    func setSiriWhileLocked(_ enabled: Bool) {
        guard let siriAssistant else { return }
        siriConfigurationError = nil
        guard protectedDataAvailable(), startupError == nil else {
            siriConfigurationError = "Déverrouille ton iPhone pour modifier l’accès de Siri."
            return
        }
        if !enabled {
            do {
                try siriAssistant.disable()
                siriWhileLockedEnabled = false
            } catch {
                siriWhileLockedEnabled = siriAssistant.isEnabled
                siriConfigurationError = siriWhileLockedEnabled
                    ? "La désactivation de Siri a échoué. Réessaie avant de verrouiller ton iPhone."
                    : "Siri est désactivé, mais la suppression de ses réglages n’a pas pu être terminée. Réessaie après déverrouillage."
            }
            return
        }
        do {
            try configureSiriAssistant(siriAssistant)
            siriWhileLockedEnabled = true
        } catch {
            revokeSiriAccess(message: "Siri n’a pas pu être configuré. Vérifie le serveur, le modèle et sa clé API.")
        }
    }

    private func configureSiriAssistant(_ service: SiriAssistantService) throws {
        let selection = savedSelectionForSiri
        let model = model(for: selection)
        guard let profile = serverProfile(for: selection), !model.isEmpty else { throw EudesShortcutError.noModel }
        try service.configure(profile: profile, model: model,
                              key: credential(for: profile), maxTokens: data.requestedMaxTokens,
                              voiceInstruction: VoiceResponseInstruction.selected(defaults: defaults))
    }

    /// Save only the voice preference, then refresh the explicitly enabled Siri snapshot.
    func setVoiceResponseInstruction(_ text: String) {
        let instruction = VoiceResponseInstruction.effectiveText(text)
        if instruction == VoiceResponseInstruction.defaultText {
            defaults.removeObject(forKey: VoiceResponseInstruction.preferenceKey)
        } else {
            defaults.set(instruction, forKey: VoiceResponseInstruction.preferenceKey)
        }
        voiceResponseInstruction = instruction
        syncSiriConfiguration()
    }

    /// Keep only the explicitly enabled Siri snapshot in sync. The private
    /// workspace and its ordinary API-key protection never change.
    private func syncSiriConfiguration() {
        // During a cold Siri launch the protected-data grace period can outlast
        // Keychain's when-unlocked access. Only the active UI refreshes credentials.
        guard let siriAssistant, siriWhileLockedEnabled, applicationIsActive(),
              protectedDataAvailable(), startupError == nil else { return }
        do {
            try configureSiriAssistant(siriAssistant)
            siriConfigurationError = nil
        } catch {
            revokeSiriAccess(message: "L’accès de Siri a été désactivé car les réglages du modèle ne sont plus disponibles. Réactive-le après les avoir vérifiés.")
        }
    }

    private func revokeSiriAccess(message: String) {
        guard let siriAssistant else { return }
        do {
            try siriAssistant.disable()
            siriWhileLockedEnabled = false
            siriConfigurationError = message
        } catch {
            siriWhileLockedEnabled = siriAssistant.isEnabled
            siriConfigurationError = siriWhileLockedEnabled
                ? "La révocation de l’accès de Siri a échoué. Réessaie de le désactiver avant de verrouiller ton iPhone."
                : "Siri est désactivé, mais la suppression de ses réglages n’a pas pu être terminée. Réessaie après déverrouillage."
        }
    }

    /// Persist before acknowledging. Stable conversation IDs make a retry after
    /// an acknowledgement failure safe, without selecting it or consuming a draft.
    func importSiriConversations() {
        guard let siriAssistant, let storage, protectedDataAvailable(), startupError == nil else { return }
        do {
            let pending = try siriAssistant.pendingConversationsForImport()
            guard !pending.isEmpty else { return }
            var existingIDs = Set(data.conversations.map(\.id))
            var updated = data
            updated.conversations.append(contentsOf: pending.filter { existingIDs.insert($0.id).inserted })
            let outcome = try storage.save(updated)
            data = updated
            if outcome == .complete {
                let snapshot = PersonaStorageSnapshot(updated)
                let isPendingSnapshot = snapshot == lastObservedPersonaSnapshot
                lastObservedPersonaSnapshot = snapshot
                recordPersonaSucceeded(clearSaveWarning: isPendingSnapshot)
            }
            try siriAssistant.acknowledge(Set(pending.map(\.id)))
        } catch {
            siriConfigurationError = "Les réponses de Siri n’ont pas encore pu être ajoutées à l’historique. Elles restent en attente ; réessaie en rouvrant Eudes."
        }
    }
    @Published private(set) var loadingModels = false
    @Published private(set) var modelListNote: String?
    private var modelLoadID: UUID?
    private var generation: Task<Void, Never>?
    private var generationID: UUID?
    private var cancelledLocalGeneration: Task<Void, Never>?
    private var compactionTask: TrackedLocalTask<String>?
    private var improvePromptTask: TrackedLocalTask<String?>?
    private var voicePlanTask: TrackedLocalTask<VoiceAction>?
    private var isCheckingSend = false
    private var localResumeTask: Task<Void, Never>?
    private var generationIsRemote = false
    private var detachedRemoteReasons: [UUID: InterruptionReason] = [:]
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let responseContinuation: any ResponseContinuationScheduling
    private let recoverableClient: any RecoverableResponseClient
    private var recoveryTasks: [UUID: Task<Void, Never>] = [:]
