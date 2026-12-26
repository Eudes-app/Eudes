import Foundation

/// État d'un envoi observé par Eudes (issue #164).
/// Distinct de toute confirmation de réception par le destinataire.
enum SendReceiptState: String, Codable, Sendable {
    /// Génération terminée normalement.
    case completed
    /// Échec observé (réseau, serveur, modèle local).
    case failed
    /// Interrompu par l'utilisateur ou par la perte de premier plan.
    case interrupted
    /// Aucun reçu enregistré (anciennes conversations, message utilisateur).
    case unknown

    var label: String {
        switch self {
        case .completed: return "Terminé"
        case .failed: return "Échoué"
        case .interrupted: return "Interrompu"
        case .unknown: return "Inconnu"
        }
    }

    var symbol: String {
        switch self {
        case .completed: return "checkmark.circle"
        case .failed: return "xmark.circle"
        case .interrupted: return "pause.circle"
        case .unknown: return "questionmark.circle"
        }
    }
}

/// Transport réseau utilisé pour l'envoi (issue #164).
enum SendReceiptTransport: String, Codable, Sendable {
    /// Aucun flux réseau : génération 100 % sur l'appareil.
    case onDevice
    /// HTTPS vers un serveur distant configuré.
    case https
    /// HTTP local (consentement explicite requis par profil).
    case httpLocal

    var label: String {
        switch self {
        case .onDevice: return "Sur l'appareil"
        case .https: return "HTTPS"
        case .httpLocal: return "HTTP local"
        }
    }

    var symbol: String {
        switch self {
        case .onDevice: return "iphone"
        case .https: return "lock"
        case .httpLocal: return "wifi"
        }
    }
}

/// Destination de l'envoi (issue #164). Aucun détail sensible : ni URL complète,
/// ni nom de serveur brut — seulement une catégorie lisible.
enum SendReceiptDestination: String, Codable, Sendable {
    /// Modèle Apple embarqué (Apple Intelligence).
    case appleOnDevice
    /// Modèle GGUF exécuté localement via llama.cpp.
    case localGGUF
    /// Serveur distant configuré par l'utilisateur.
    case remoteServer

    var label: String {
        switch self {
        case .appleOnDevice: return "Apple · sur l'appareil"
        case .localGGUF: return "GGUF local · sur l'appareil"
        case .remoteServer: return "Serveur distant"
        }
    }

    var symbol: String {
        switch self {
        case .appleOnDevice: return "applelogo"
        case .localGGUF: return "cpu"
        case .remoteServer: return "server.rack"
        }
    }
}

/// Reçu d'envoi (issue #164) : métadonnées agrégées sur ce qu'Eudes a transmis
/// pour produire une réponse. Aucun contenu de prompt, aucune clé API, aucun
/// journal de texte — uniquement des catégories et des compteurs.
struct SendReceipt: Codable, Equatable, Sendable {
    /// Destination de l'envoi.
    var destination: SendReceiptDestination
    /// Transport utilisé.
    var transport: SendReceiptTransport
    /// État observé par Eudes à la fin de la génération.
    var state: SendReceiptState
    /// Nombre de messages complets de l'historique envoyés (hors message en cours).
    var historyMessageCount: Int
    /// Taille estimée de l'historique en tokens (estimation locale, pas un comptage exact).
    var estimatedHistoryTokens: Int?
    /// Indique si des instructions système (persona) étaient présentes.
    var hasInstructions: Bool
    /// Nombre d'images jointes transmises.
    var imageCount: Int
    /// Nombre de documents (texte extrait) joints.
    var documentCount: Int
    /// Indique si une recherche Web a été effectuée pour cette réponse.
    var webSearchPerformed: Bool
    /// Nombre de sources Web transmises dans le contexte.
    var webSourceCount: Int?
    /// Date de création du reçu.
    var createdAt: Date

    /// Résumé lisible du volume transmis.
    var volumeSummary: String {
        var parts: [String] = []
        if historyMessageCount > 0 {
            parts.append("\(historyMessageCount) message\(historyMessageCount > 1 ? "s" : "") d'historique")
        }
        if let tokens = estimatedHistoryTokens, tokens > 0 {
            parts.append("~\(tokens) tokens estimés")
        }
        if imageCount > 0 {
            parts.append("\(imageCount) image\(imageCount > 1 ? "s" : "")")
        }
        if documentCount > 0 {
            parts.append("\(documentCount) document\(documentCount > 1 ? "s" : "")")
        }
        if webSearchPerformed, let count = webSourceCount, count > 0 {
            parts.append("\(count) source\(count > 1 ? "s" : "") Web")
        }
        return parts.isEmpty ? "Aucune donnée transmise" : parts.joined(separator: ", ")
    }

    /// Mention de confidentialité selon la destination.
    var privacyNote: String {
        switch destination {
        case .appleOnDevice, .localGGUF:
            return "Aucun flux réseau associé à cette génération."
        case .remoteServer:
            return "Les messages ont été envoyés au serveur sélectionné."
        }
    }
}
