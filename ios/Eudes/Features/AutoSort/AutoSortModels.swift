import Foundation

/// Réglages du rangement automatique (issue #45), persistés dans UserDefaults.
/// Aucun champ n'est ajouté à `AppData` : les anciennes sauvegardes restent lisibles sans migration.
struct AutoSortSettings: Codable, Equatable {
    static let defaultsKey = "autoSort.settings.v1"

    /// Profondeur maximale de l'arborescence proposée (1 ou 2 niveaux).
    var depth: Int = 2
    /// Modèle d'analyse explicite ; nil = modèle actif de la conversation en cours.
    var modelID: String? = nil
    /// v1 : seul interrupteur actif. Toujours proposer un plan avant tout rangement.
    var alwaysProposePlan: Bool = true
    /// Évolutions derrière interrupteur, hors scope v1.
    var sortAfterEachReply: Bool = false
    var silentMode: Bool = false
    /// Mis à true après la première application : masque le point rouge du bouton d'entrée.
    var hasEverApplied: Bool = false

    static func load(_ defaults: UserDefaults = .standard) -> AutoSortSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(AutoSortSettings.self, from: data) else {
            return AutoSortSettings()
        }
        return settings
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// Nœud d'arborescence proposé par le modèle : création avec parent optionnel (clé de création ou UUID de dossier existant).
struct PlanFolderNode: Identifiable, Equatable {
    enum Kind: Equatable {
        case create(key: String, name: String, parentKey: String?)
        case rename(folderID: UUID, newName: String)
        case reparent(folderID: UUID, newParentKey: String?)
    }
    let id = UUID()
    var kind: Kind
    var isChecked: Bool = true

    var title: String {
        switch kind {
        case .create(_, let name, _): return "Créer le dossier « \(name) »"
        case .rename(_, let newName): return "Renommer en « \(newName) »"
        case .reparent: return "Déplacer le dossier sous un autre dossier"
        }
    }

    var subtitle: String {
        switch kind {
        case .create(_, _, let parentKey): return parentKey == nil ? "Nouveau" : "Sous-dossier"
        case .rename(let folderID, _): return "Renommé depuis le nom actuel"
        case .reparent(_, let newParentKey): return newParentKey == nil ? "Dossier racine" : "Nouveau dossier parent"
        }
    }
}

/// Déplacement d'une conversation proposé par le modèle.
/// `folderKey` : clé de création ("c1"…), UUID textuel d'un dossier existant, ou nil = reste dans « Récentes ».
struct PlanMove: Identifiable, Equatable {
    let id = UUID()
    let conversationID: UUID
    var folderKey: String?
    var isChecked: Bool = true
}

/// Plan complet proposé par le modèle, validable ligne par ligne (fig. 2 de la maquette).
struct AutoSortPlan: Equatable {
    var folderActions: [PlanFolderNode] = []
    var moves: [PlanMove] = []

    var checkedMoves: [PlanMove] { moves.filter { $0.isChecked } }
    var checkedFolderActions: [PlanFolderNode] { folderActions.filter { $0.isChecked } }
}

/// Instantané de l'état avant application, pour annuler complètement le plan (fig. 3).
struct AutoSortSnapshot: Codable {
    let folders: [ConversationFolder]
    let conversationFolderIDs: [String: String?]
    let appliedAt = Date()
}

enum AutoSortError: LocalizedError {
    case noModel, noUnfiledConversation, analysisFailed, invalidPlan
    var errorDescription: String? {
        switch self {
        case .noModel: return "Choisis d’abord un modèle actif."
        case .noUnfiledConversation: return "Aucune conversation sans dossier à ranger."
        case .analysisFailed: return "Le modèle n’a pas renvoyé de plan exploitable. Réessaie."
        case .invalidPlan: return "Le plan proposé est invalide. Rien n’a été appliqué."
        }
    }
}
