import Foundation

// MARK: - Confirmation explicite pour actions proposées issues d'une source Web (issue #102, sous-issue #143)

/// Une action proposée par le modèle et issue d'une source Web (recherche)
/// requiert une confirmation explicite de l'utilisateur avant exécution.
struct WebSourcedActionConfirmation: Identifiable, Equatable {
    let id = UUID()
    let actionName: String
    let actionValue: String
    let sourceDescription: String
    var isConfirmed: Bool = false
    var isRejected: Bool = false

    /// Toujours true pour une action issue d'une source Web.
    var requiresExplicitConfirmation: Bool { true }

    var confirmationMessage: String {
        "L'action « \(actionName) » provient d'une source Web (\(sourceDescription)). Confirmer l'exécution ?"
    }
}

/// Gestionnaire de confirmation pour les actions proposées par le modèle.
final class ActionConfirmationGate: ObservableObject {
    @Published var pendingWebAction: WebSourcedActionConfirmation?

    /// Appelé quand le modèle propose une action. Si elle provient d'une source Web,
    /// elle est mise en attente de confirmation explicite.
    func propose(_ actionName: String, value: String, source: ActionSource) -> Bool {
        if source == .webSearch {
            pendingWebAction = WebSourcedActionConfirmation(
                actionName: actionName,
                actionValue: value,
                sourceDescription: source.description
            )
            return false // Ne pas exécuter automatiquement
        }
        return true // Exécution immédiate pour les autres sources
    }

    func confirm() {
        pendingWebAction?.isConfirmed = true
    }

    func reject() {
        pendingWebAction?.isRejected = true
        pendingWebAction = nil
    }
}

enum ActionSource: Equatable {
    case webSearch
    case userInput
    case localModel

    var description: String {
        switch self {
        case .webSearch: return "recherche Web"
        case .userInput: return "saisie utilisateur"
        case .localModel: return "modèle local"
        }
    }
}
