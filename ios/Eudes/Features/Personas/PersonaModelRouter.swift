import Foundation

/// Résultat déterministe du routage d'un persona vers un moteur disponible.
struct PersonaRouteResolution: Equatable, Sendable {
    enum Destination: Equatable, Sendable {
        case localModel(String)
        case appleIntelligence
        case server(serverID: UUID, model: String)
        case unchanged
    }

    let destination: Destination
    /// Message court et non bloquant lorsqu'un repli a été nécessaire.
    let fallbackNotice: String?
    /// Identifiant du modèle local souhaité mais non encore installé, pour proposer son téléchargement.
    let missingLocalModelID: String?

    init(destination: Destination, fallbackNotice: String? = nil, missingLocalModelID: String? = nil) {
        self.destination = destination
        self.fallbackNotice = fallbackNotice
        self.missingLocalModelID = missingLocalModelID
    }
}

/// Résout la cible d'un persona en fonction des modèles réellement installés,
/// de la disponibilité d'Apple Intelligence et des serveurs configurés.
enum PersonaModelRouter {
    static func resolve(
        target: PersonaModelTarget,
        installedLocalModelIDs: Set<String>,
        appleAvailable: Bool,
        servers: [ServerProfile],
        device: DeviceProfile = .current
    ) -> PersonaRouteResolution {
        let usableLocal = LocalModelCatalog.models.filter {
            installedLocalModelIDs.contains($0.id) && $0.compatibility(device: device).isSupported
        }

        switch target {
        case .current:
            return PersonaRouteResolution(destination: .unchanged)

        case .appleIntelligence:
            if appleAvailable {
                return PersonaRouteResolution(destination: .appleIntelligence)
            }
            if let fallback = preferredFallbackLocal(from: usableLocal, wantsVision: false) {
                return PersonaRouteResolution(
                    destination: .localModel(fallback.id),
                    fallbackNotice: "Apple Intelligence indisponible : utilisation de \(fallback.title)."
                )
            }
            return PersonaRouteResolution(
                destination: .unchanged,
                fallbackNotice: "Apple Intelligence n’est pas disponible sur cet appareil."
            )

        case .localModel(let id):
            if let exact = usableLocal.first(where: { $0.id == id }) {
                return PersonaRouteResolution(destination: .localModel(exact.id))
            }
            let wanted = LocalModelCatalog.models.first(where: { $0.id == id })
            let wantedTitle = wanted?.title ?? id
            let wantsVision = wanted?.supportsImages ?? false
            if let wanted, !wanted.compatibility(device: device).isSupported {
                if let fallback = preferredFallbackLocal(from: usableLocal, wantsVision: wantsVision) {
                    return PersonaRouteResolution(
                        destination: .localModel(fallback.id),
                        fallbackNotice: "\(wantedTitle) dépasse la mémoire de cet iPhone : utilisation de \(fallback.title)."
                    )
                }
                if appleAvailable {
                    return PersonaRouteResolution(
                        destination: .appleIntelligence,
                        fallbackNotice: "\(wantedTitle) dépasse la mémoire de cet iPhone : utilisation d’Apple Intelligence."
                    )
                }
                return PersonaRouteResolution(
                    destination: .unchanged,
                    fallbackNotice: "\(wantedTitle) dépasse la mémoire de cet iPhone."
                )
            }
            if let fallback = preferredFallbackLocal(from: usableLocal, wantsVision: wantsVision) {
                return PersonaRouteResolution(
                    destination: .localModel(fallback.id),
                    fallbackNotice: "\(wantedTitle) n’est pas téléchargé : repli sur \(fallback.title).",
                    missingLocalModelID: wanted?.id
                )
            }
            if appleAvailable {
                return PersonaRouteResolution(
                    destination: .appleIntelligence,
                    fallbackNotice: "\(wantedTitle) n’est pas téléchargé : repli sur Apple Intelligence.",
                    missingLocalModelID: wanted?.id
                )
            }
            return PersonaRouteResolution(
                destination: .unchanged,
                fallbackNotice: "\(wantedTitle) n’est pas encore téléchargé.",
                missingLocalModelID: wanted?.id
            )

        case .automatic(let usageRole):
            let role = usageRole.catalogRole
            let preferences = LocalModelCatalog.preference(for: role)
            if let match = preferences.first(where: { candidate in usableLocal.contains(where: { $0.id == candidate.id }) }) {
                return PersonaRouteResolution(destination: .localModel(match.id))
            }
            let wantsVision = role == .vision
            let recommended = preferences.first(where: { $0.compatibility(device: device).isSupported })
            if let sameCapability = usableLocal.first(where: { $0.supportsImages == wantsVision }) {
                return PersonaRouteResolution(destination: .localModel(sameCapability.id))
            }
            if let anyLocal = usableLocal.first {
                let notice = wantsVision
                    ? "Aucun modèle vision téléchargé : repli sur \(anyLocal.title)."
                    : nil
                return PersonaRouteResolution(
                    destination: .localModel(anyLocal.id),
                    fallbackNotice: notice,
                    missingLocalModelID: wantsVision ? recommended?.id : nil
                )
            }
            if appleAvailable {
                let notice = wantsVision
                    ? "Aucun modèle vision téléchargé : repli sur Apple Intelligence (texte uniquement)."
                    : nil
                return PersonaRouteResolution(
                    destination: .appleIntelligence,
                    fallbackNotice: notice,
                    missingLocalModelID: wantsVision ? recommended?.id : nil
                )
            }
            return PersonaRouteResolution(
                destination: .unchanged,
                fallbackNotice: recommended.map { "Télécharge \($0.title) pour utiliser ce persona hors ligne." },
                missingLocalModelID: recommended?.id
            )

        case .server(let serverID, let model):
            guard let server = servers.first(where: { $0.id == serverID }) else {
                if let fallback = preferredFallbackLocal(from: usableLocal, wantsVision: false) {
                    return PersonaRouteResolution(
                        destination: .localModel(fallback.id),
                        fallbackNotice: "Le serveur de ce persona n’existe plus : repli sur \(fallback.title)."
                    )
                }
                if appleAvailable {
                    return PersonaRouteResolution(
                        destination: .appleIntelligence,
                        fallbackNotice: "Le serveur de ce persona n’existe plus : repli sur Apple Intelligence."
                    )
                }
                return PersonaRouteResolution(
                    destination: .unchanged,
                    fallbackNotice: "Le serveur configuré pour ce persona n’existe plus."
                )
            }
            let resolvedModel = model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? server.model : model
            return PersonaRouteResolution(destination: .server(serverID: server.id, model: resolvedModel))
        }
    }

    private static func preferredFallbackLocal(
        from usable: [LocalModelCatalog.Model],
        wantsVision: Bool
    ) -> LocalModelCatalog.Model? {
        usable.first(where: { $0.supportsImages == wantsVision }) ?? usable.first
    }
}
