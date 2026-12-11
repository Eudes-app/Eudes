import Foundation
import Combine

// MARK: - Confirmation explicite pour actions proposees issues du Web (issue #102, sous-issue #143)

struct WebSourcedActionConfirmation: Identifiable, Equatable {
    let id = UUID()
    let actionName: String
    let actionValue: String
    let sourceDescription: String
    var isConfirmed: Bool = false
    var isRejected: Bool = false
    var requiresExplicitConfirmation: Bool { true }
    var confirmationMessage: String {
        "Action \(actionName) depuis \(sourceDescription) - confirmer ?"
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
        case .localModel: return "modele local"
        }
    }
}

final class ActionConfirmationGate: ObservableObject {
    @Published var pendingWebAction: WebSourcedActionConfirmation?

    @discardableResult
    func propose(_ actionName: String, value: String, source: ActionSource) -> Bool {
        if source == .webSearch {
            pendingWebAction = WebSourcedActionConfirmation(
                actionName: actionName,
                actionValue: value,
                sourceDescription: source.description
            )
            return false
        }
        return true
    }

    func confirm() { pendingWebAction?.isConfirmed = true }
    func reject() { pendingWebAction?.isRejected = true; pendingWebAction = nil }
}