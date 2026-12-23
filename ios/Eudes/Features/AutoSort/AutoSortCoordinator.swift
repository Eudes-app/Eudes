import Combine
import Foundation

/// Orchestre le rangement automatique (issue #45) : analyse par le modèle actif,
/// plan à valider ligne par ligne (jamais de déplacement silencieux), application
/// et annulation complète via un instantané (fig. 2 et fig. 3 de la maquette).
@MainActor
final class AutoSortCoordinator: ObservableObject {
    enum State: Equatable {
        case idle
        case analyzing
        case planReady
        case error(String)
        case applied(appliedCount: Int)
    }

    /// Sidecar des parents de dossiers, en attendant `parentID` sur `ConversationFolder`.
    static let folderParentsKey = "autoSort.folderParents.v1"

    @Published private(set) var state: State = .idle
    @Published var plan: AutoSortPlan?
    @Published var settings: AutoSortSettings

    private let store: AppStore
    private let makeClassifier: () -> AutoSortClassifier?
    private var lastSnapshot: AutoSortSnapshot?
    private var lastParentsSnapshot: [String: String?]?
    private let defaults: UserDefaults
    private var analysisTask: Task<AutoSortPlan, Error>?
    private var settlingTask: Task<AutoSortPlan, Error>?
    private var analysisID: UUID?
    private var analysisUsesLocalGGUF = false
    private var analysisCancelledForThermal = false
    private var conditionsObserver: AnyCancellable?

    init(store: AppStore, makeClassifier: @escaping () -> AutoSortClassifier?,
         defaults: UserDefaults = .standard) {
        self.store = store
        self.makeClassifier = makeClassifier
        self.defaults = defaults
        self.settings = AutoSortSettings.load(defaults)
        conditionsObserver = store.$deviceConditions
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.deviceConditionsDidChange()
                }
            }
    }

    var unfiledConversations: [Conversation] {
        let folderIDs = Set((store.data.folders ?? []).map { $0.id })
        return store.data.conversations.filter { $0.folderID.map(folderIDs.contains) != true }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var unfiledCount: Int { unfiledConversations.count }

    var folders: [ConversationFolder] { store.data.folders ?? [] }

    /// Le point rouge reste tant que la fonctionnalité n'a jamais servi (fig. 1).
    var showRedDot: Bool { unfiledCount > 0 && !settings.hasEverApplied }

    func saveSettings() {
        settings.save(defaults)
    }

    private func deviceConditionsDidChange() {
        guard analysisUsesLocalGGUF, analysisTask != nil,
              LocalThermalGuard.evaluate(conditions: store.deviceConditions, isLocalGGUFActive: true).interruptsGeneration else { return }
        analysisCancelledForThermal = true
        analysisTask?.cancel()
    }

    func buildPlan() async {
        switch state {
        case .analyzing, .planReady: return
        case .idle, .error, .applied: break
        }
        let usesLocalGGUF = store.selectedServer?.isLocalLFM == true
        if let settlingTask {
            state = .analyzing
            _ = try? await settlingTask.value
            self.settlingTask = nil
            guard case .analyzing = state else { return }
        }
        if usesLocalGGUF,
           LocalThermalGuard.evaluate(conditions: store.deviceConditions,
                                      isLocalGGUFActive: true).interruptsGeneration {
            store.notice = LocalThermalGuard.criticalMessage
            state = .error(LocalThermalGuard.criticalMessage)
            return
        }
        guard let classifier = makeClassifier() else {
            DiagnosticLog.record(AutoSortError.noModel, context: "rangement automatique")
            state = .error(AutoSortError.noModel.errorDescription ?? "Choisis d’abord un modèle actif.")
            return
        }
        state = .analyzing
        analysisUsesLocalGGUF = usesLocalGGUF
        analysisCancelledForThermal = false
        let conversations = unfiledConversations
        let folders = store.data.folders ?? []
        let depth = settings.depth
        let task = Task {
            let plan = try await classifier.proposePlan(
                conversations: conversations,
                existingFolders: folders,
                depth: depth)
            try Task.checkCancellation()
            return plan
        }
        let operationID = UUID()
        analysisID = operationID
        analysisTask = task
        defer {
            if analysisID == operationID {
                analysisID = nil
                analysisTask = nil
                analysisUsesLocalGGUF = false
                analysisCancelledForThermal = false
            }
        }
        do {
            let plan = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard analysisID == operationID else { return }
            if analysisCancelledForThermal {
                store.notice = LocalThermalGuard.criticalMessage
                state = .error(LocalThermalGuard.criticalMessage)
                return
            }
            self.plan = plan
            state = .planReady
        } catch is CancellationError {
            guard analysisID == operationID else { return }
            if analysisCancelledForThermal {
                store.notice = LocalThermalGuard.criticalMessage
                state = .error(LocalThermalGuard.criticalMessage)
            } else {
                state = .idle
            }
        } catch {
            guard analysisID == operationID else { return }
            DiagnosticLog.record(error, context: "rangement automatique")
            let message = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            state = .error(message.isEmpty ? (AutoSortError.analysisFailed.errorDescription ?? "Le modèle n’a pas renvoyé de plan exploitable. Réessaie.") : message)
        }
    }

    func dismissPlan() {
        settlingTask = analysisTask
        analysisTask?.cancel()
        analysisID = nil
        analysisTask = nil
        analysisUsesLocalGGUF = false
        analysisCancelledForThermal = false
        plan = nil
        state = .idle
    }

    /// Applique uniquement les lignes cochées. Rien n'est déplacé sans le bouton « Ranger ».
    func applyChecked() {
        guard case .planReady = state, let plan = plan else { return }
        lastSnapshot = AutoSortSnapshot(
            folders: store.data.folders ?? [],
            conversationFolderIDs: Dictionary(uniqueKeysWithValues: store.data.conversations.map {
                ($0.id.uuidString, $0.folderID?.uuidString)
            }))
        lastParentsSnapshot = Self.loadParents(defaults)

        var keyToID: [String: UUID] = [:]
        for action in plan.checkedFolderActions {
            if case .create(let key, let name, _) = action.kind {
                keyToID[key] = store.createFolder(name: name) ?? UUID()
            }
        }
        for action in plan.checkedFolderActions {
            switch action.kind {
            case .create(let key, _, let parentKey):
                guard let id = keyToID[key] else { continue }
                setFolderParent(id, key: parentKey, keyToID: keyToID)
            case .rename(let folderID, let newName):
                _ = store.renameFolder(folderID, name: newName)
            case .reparent(let folderID, let newParentKey):
                setFolderParent(folderID, key: newParentKey, keyToID: keyToID)
            }
        }
        let applied = plan.checkedMoves.filter { move in
            store.moveConversations(ids: [move.conversationID],
                                    to: resolveFolderKey(move.folderKey, keyToID: keyToID))
        }
        settings.hasEverApplied = true
        saveSettings()
        self.plan = nil
        state = .applied(appliedCount: applied.count)
    }

    /// Annulation complète de la dernière application (fig. 3) :
    /// dossiers, parents et rangements retrouvent leur instantané d'avant-plan.
    func undo() {
        defer {
            lastSnapshot = nil
            lastParentsSnapshot = nil
            state = .idle
        }
        guard let snapshot = lastSnapshot else { return }
        guard store.restoreAutoSortState(folders: snapshot.folders,
                                         conversationFolderIDs: snapshot.conversationFolderIDs) else { return }
        if let parents = lastParentsSnapshot {
            Self.saveParents(parents, defaults)
        } else {
            defaults.removeObject(forKey: Self.folderParentsKey)
        }
    }

    private func resolveFolderKey(_ key: String?, keyToID: [String: UUID]) -> UUID? {
        guard let key else { return nil }
        if let id = keyToID[key] { return id }
        guard let id = UUID(uuidString: key), folders.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private func setFolderParent(_ folderID: UUID, key: String?, keyToID: [String: UUID]) {
        var parents = Self.loadParents(defaults)
        if let key {
            guard let parentID = keyToID[key] ?? UUID(uuidString: key), parentID != folderID else { return }
            parents[folderID.uuidString] = parentID.uuidString
            guard !wouldCreateCycle(folderID: folderID, parents: parents) else { return }
        } else {
            parents[folderID.uuidString] = nil
        }
        Self.saveParents(parents, defaults)
    }

    private func wouldCreateCycle(folderID: UUID, parents: [String: String?]) -> Bool {
        var current = parents[folderID.uuidString].flatMap({ $0 }).flatMap({ UUID(uuidString: $0) })
        var seen: Set<UUID> = []
        while let next = current {
            if next == folderID || !seen.insert(next).inserted { return true }
            current = parents[next.uuidString].flatMap({ $0 }).flatMap({ UUID(uuidString: $0) })
        }
        return false
    }

    private static func loadParents(_ defaults: UserDefaults) -> [String: String?] {
        guard let data = defaults.data(forKey: folderParentsKey),
              let parents = try? JSONDecoder().decode([String: String?].self, from: data) else { return [:] }
        return parents
    }

    private static func saveParents(_ parents: [String: String?], _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(parents) {
            defaults.set(data, forKey: folderParentsKey)
        }
    }
}
