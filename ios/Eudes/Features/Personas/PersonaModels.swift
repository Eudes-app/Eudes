import Foundation
import SwiftUI

/// Preset grand public de créativité mappé sur la température du modèle.
enum PersonaStyle: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case precise, balanced, creative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .precise: return "Précis"
        case .balanced: return "Équilibré"
        case .creative: return "Créatif"
        }
    }

    var caption: String {
        switch self {
        case .precise: return "Factuel"
        case .balanced: return "Naturel"
        case .creative: return "Idées"
        }
    }

    var temperature: Double {
        switch self {
        case .precise: return 0.3
        case .balanced: return 0.7
        case .creative: return 0.95
        }
    }

    static func closest(to temperature: Double) -> PersonaStyle {
        if temperature < 0.5 { return .precise }
        if temperature > 0.82 { return .creative }
        return .balanced
    }
}

/// Rôle d'usage persisté pour le routage automatique vers le meilleur modèle local installé.
enum PersonaUsageRole: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case conversation, reasoning, vision

    var id: String { rawValue }

    var catalogRole: LocalModelCatalog.Role {
        switch self {
        case .conversation: return .conversation
        case .reasoning: return .reasoning
        case .vision: return .vision
        }
    }

    var title: String {
        switch self {
        case .conversation: return "Auto · Quotidien"
        case .reasoning: return "Auto · Réflexion"
        case .vision: return "Auto · Vision"
        }
    }
}

/// Cible de modèle par défaut associée à un persona.
enum PersonaModelTarget: Codable, Equatable, Hashable, Sendable {
    case automatic(role: PersonaUsageRole)
    case localModel(id: String)
    case appleIntelligence
    case server(serverID: UUID, model: String)
    case current

    var shortLabel: String {
        switch self {
        case .automatic(let role):
            return role.title
        case .localModel(let id):
            return LocalModelCatalog.models.first(where: { $0.id == id })?.title ?? id
        case .appleIntelligence:
            return "Apple Intelligence"
        case .server(_, let model):
            return model.isEmpty ? "Serveur configuré" : model
        case .current:
            return "Modèle actuel"
        }
    }
}

/// Silhouette vectorielle du petit avatar d'un persona.
enum PersonaAvatarShape: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case round, squircle, cloud, cat, bot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .round: return "Rond"
        case .squircle: return "Galet"
        case .cloud: return "Nuage"
        case .cat: return "Chaton"
        case .bot: return "Robot"
        }
    }
}

/// Expression du regard de l'avatar.
enum PersonaAvatarExpression: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case happy, curious, calm, smart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .happy: return "Souriant"
        case .curious: return "Curieux"
        case .calm: return "Serein"
        case .smart: return "Malin"
        }
    }
}

/// Accessoire optionnel de l'avatar.
enum PersonaAvatarAccessory: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case none, glasses, sparkle, beret, lens, leaf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Aucun"
        case .glasses: return "Lunettes"
        case .sparkle: return "Étincelle"
        case .beret: return "Béret"
        case .lens: return "Objectif"
        case .leaf: return "Feuille"
        }
    }
}

/// Teinte d'avatar adaptée aux modes clair et sombre.
enum PersonaTint: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case monochrome, indigo, sage, amber, coral, ocean, plum, rose

    var id: String { rawValue }

    var title: String {
        switch self {
        case .monochrome: return "Monochrome"
        case .indigo: return "Indigo"
        case .sage: return "Sauge"
        case .amber: return "Ambre"
        case .coral: return "Corail"
        case .ocean: return "Océan"
        case .plum: return "Prune"
        case .rose: return "Rose"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .monochrome: return Color(personaLight: 0xE8E8EC, dark: 0x34343A)
        case .indigo: return Color(personaLight: 0xEEF2FF, dark: 0x26294A)
        case .sage: return Color(personaLight: 0xECFDF5, dark: 0x1E352B)
        case .amber: return Color(personaLight: 0xFEF3C7, dark: 0x3B2F18)
        case .coral: return Color(personaLight: 0xFFEDD5, dark: 0x3D241C)
        case .ocean: return Color(personaLight: 0xE0F2FE, dark: 0x193242)
        case .plum: return Color(personaLight: 0xF3E8FF, dark: 0x332145)
        case .rose: return Color(personaLight: 0xFFE4E6, dark: 0x3E1E28)
        }
    }

    var bodyColor: Color {
        switch self {
        case .monochrome: return Color(personaLight: 0x222226, dark: 0xF2F2F5)
        case .indigo: return Color(personaLight: 0x5B5CE6, dark: 0x818CF8)
        case .sage: return Color(personaLight: 0x2E9E6B, dark: 0x4ADE80)
        case .amber: return Color(personaLight: 0xD97706, dark: 0xFBBF24)
        case .coral: return Color(personaLight: 0xEA580C, dark: 0xFB923C)
        case .ocean: return Color(personaLight: 0x0284C7, dark: 0x38BDF8)
        case .plum: return Color(personaLight: 0x9333EA, dark: 0xC084FC)
        case .rose: return Color(personaLight: 0xE11D48, dark: 0xFB7185)
        }
    }

    var faceColor: Color {
        switch self {
        case .monochrome: return Color(personaLight: 0xFFFFFF, dark: 0x171717)
        case .indigo: return Color(personaLight: 0xFFFFFF, dark: 0x171724)
        case .sage: return Color(personaLight: 0xFFFFFF, dark: 0x10241A)
        case .amber: return Color(personaLight: 0xFFFFFF, dark: 0x241A09)
        case .coral: return Color(personaLight: 0xFFFFFF, dark: 0x24120C)
        case .ocean: return Color(personaLight: 0xFFFFFF, dark: 0x0C1F2B)
        case .plum: return Color(personaLight: 0xFFFFFF, dark: 0x1D1029)
        case .rose: return Color(personaLight: 0xFFFFFF, dark: 0x260F16)
        }
    }

    var cheekColor: Color {
        switch self {
        case .monochrome: return Color(personaLight: 0xF472B6, dark: 0xF472B6)
        case .indigo: return Color(personaLight: 0xFDA4AF, dark: 0xFDA4AF)
        case .sage: return Color(personaLight: 0xFDBA74, dark: 0xFDBA74)
        case .amber: return Color(personaLight: 0xFB7185, dark: 0xFB7185)
        case .coral: return Color(personaLight: 0xFDE047, dark: 0xFDE047)
        case .ocean: return Color(personaLight: 0xF9A8D4, dark: 0xF9A8D4)
        case .plum: return Color(personaLight: 0xFDBA74, dark: 0xFDBA74)
        case .rose: return Color(personaLight: 0xFDE68A, dark: 0xFDE68A)
        }
    }
}

private extension Color {
    init(personaLight: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : personaLight
            return UIColor(red: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

/// Configuration visuelle complète d'un petit avatar.
struct PersonaAvatar: Codable, Equatable, Hashable, Sendable {
    var shape: PersonaAvatarShape = .round
    var expression: PersonaAvatarExpression = .happy
    var accessory: PersonaAvatarAccessory = .none
    var tint: PersonaTint = .monochrome
}

/// État d'animation de l'avatar en fonction de l'activité du chat.
enum PersonaAvatarState: Equatable, Sendable {
    case idle
    case thinking
    case responding
    case searching
}

/// Persona (agent personnalisé) stocké localement dans `personas.json`, avec la sélection active et les liens des conversations.
struct Persona: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var subtitle: String
    var avatar: PersonaAvatar
    var systemInstruction: String
    var creativity: Double
    var modelTarget: PersonaModelTarget
    var isBuiltIn: Bool = false
    /// Mode auto-exécutable (maquette PR #191 / issue #189) : au tap sur le persona
    /// sur une conversation vierge, le prompt de déclenchement est envoyé automatiquement.
    var autoExecuteOnly: Bool = false
    /// Prompt envoyé automatiquement quand `autoExecuteOnly` est actif. Obligatoire dans ce mode.
    var autoTriggerPrompt: String? = nil
    /// Active la recherche Web sur le prompt de déclenchement automatique.
    var autoTriggerWebSearch: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, subtitle, avatar, systemInstruction, creativity
        case modelTarget, isBuiltIn
        case autoExecuteOnly, autoTriggerPrompt, autoTriggerWebSearch
    }

    func duplicated() -> Persona {
        Persona(
            id: UUID(),
            name: name + " — copie",
            subtitle: subtitle,
            avatar: avatar,
            systemInstruction: systemInstruction,
            creativity: creativity,
            modelTarget: modelTarget,
            isBuiltIn: false,
            autoExecuteOnly: autoExecuteOnly,
            autoTriggerPrompt: autoTriggerPrompt,
            autoTriggerWebSearch: autoTriggerWebSearch
        )
    }
}

extension Persona {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        avatar = try c.decode(PersonaAvatar.self, forKey: .avatar)
        systemInstruction = try c.decode(String.self, forKey: .systemInstruction)
        creativity = try c.decode(Double.self, forKey: .creativity)
        modelTarget = try c.decode(PersonaModelTarget.self, forKey: .modelTarget)
        isBuiltIn = try c.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        // Champs auto-execute : rétrocompatibles (absents = false/nil)
        autoExecuteOnly = try c.decodeIfPresent(Bool.self, forKey: .autoExecuteOnly) ?? false
        autoTriggerPrompt = try c.decodeIfPresent(String.self, forKey: .autoTriggerPrompt) ?? nil
        autoTriggerWebSearch = try c.decodeIfPresent(Bool.self, forKey: .autoTriggerWebSearch) ?? false
    }
}

/// Cinq personas prêts à l'emploi dès la première ouverture, modifiables et supprimables.
enum PersonaDefaults {
    static let quotidienID = UUID(uuidString: "A1E0D501-4E21-4B6A-9D11-000000000001")!
    static let reflexionID = UUID(uuidString: "A1E0D501-4E21-4B6A-9D11-000000000002")!
    static let redactionID = UUID(uuidString: "A1E0D501-4E21-4B6A-9D11-000000000003")!
    static let visionID = UUID(uuidString: "A1E0D501-4E21-4B6A-9D11-000000000004")!
    static let meteoID = UUID(uuidString: "A1E0D501-4E21-4B6A-9D11-000000000005")!

    static let quotidien = Persona(
        id: quotidienID,
        name: "Quotidien",
        subtitle: "Simple et rapide",
        avatar: PersonaAvatar(shape: .round, expression: .happy, accessory: .none, tint: .monochrome),
        systemInstruction: "Réponds simplement, clairement et sans jargon technique inutile. Va à l’essentiel avec un ton chaleureux et direct.",
        creativity: 0.6,
        modelTarget: .automatic(role: .conversation),
        isBuiltIn: true
    )

    static let reflexion = Persona(
        id: reflexionID,
        name: "Réflexion",
        subtitle: "Analyse étape par étape",
        avatar: PersonaAvatar(shape: .squircle, expression: .smart, accessory: .glasses, tint: .indigo),
        systemInstruction: "Prends le temps d’analyser le problème étape par étape, vérifie tes hypothèses et propose une conclusion claire et structurée.",
        creativity: 0.3,
        modelTarget: .automatic(role: .reasoning),
        isBuiltIn: true
    )

    static let redaction = Persona(
        id: redactionID,
        name: "Rédaction",
        subtitle: "Écrire et reformuler",
        avatar: PersonaAvatar(shape: .cloud, expression: .calm, accessory: .beret, tint: .amber),
        systemInstruction: "Aide à écrire, corriger, reformuler et structurer des textes avec un français naturel, fluide et adapté au contexte.",
        creativity: 0.85,
        modelTarget: .automatic(role: .conversation),
        isBuiltIn: true
    )

    static let vision = Persona(
        id: visionID,
        name: "Vision",
        subtitle: "Photos et captures",
        avatar: PersonaAvatar(shape: .bot, expression: .curious, accessory: .lens, tint: .ocean),
        systemInstruction: "Décris précisément les photos, captures d’écran et documents photographiés, extrais les informations utiles et réponds directement à la question.",
        creativity: 0.4,
        modelTarget: .automatic(role: .vision),
        isBuiltIn: true
    )

    static let meteo = Persona(
        id: meteoID,
        name: "Météo",
        subtitle: "Les conditions du jour",
        avatar: PersonaAvatar(shape: .cloud, expression: .calm, accessory: .none, tint: .ocean),
        systemInstruction: "Réponds avec des informations météo concises et prudentes. Appuie-toi sur la recherche Web lorsqu’elle est disponible et n’invente pas de mesures.",
        creativity: 0.2,
        modelTarget: .automatic(role: .conversation),
        isBuiltIn: true,
        autoExecuteOnly: true,
        autoTriggerPrompt: "Donne-moi la météo du jour à Paris en 3 lignes max",
        autoTriggerWebSearch: true
    )

    static let all: [Persona] = [quotidien, reflexion, redaction, vision, meteo]
}