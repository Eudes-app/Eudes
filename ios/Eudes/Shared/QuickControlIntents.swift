import AppIntents
import Foundation

/// Identifiants stables des contrôles rapides iOS 18+ (Centre de contrôle, Écran verrouillé, Bouton Action).
enum QuickControlKind {
    static let voice = "fr.eudes.control.voice"
    static let newConversation = "fr.eudes.control.new-conversation"
    static let persona = "fr.eudes.control.persona"
}

/// Erreur renvoyée à Shortcuts quand le persona demandé n’a pas pu être appliqué.
enum QuickControlOpenError: Error, LocalizedError {
    case personaUnavailable
    case personaNotApplied
    case awaitingEphemeralDecision

    var errorDescription: String? {
        switch self {
        case .personaUnavailable:
            return "Le persona configuré est introuvable. Ouvre Eudes pour vérifier les personas disponibles, puis reconfigure le contrôle rapide."
        case .personaNotApplied:
            return "Le persona demandé n’a pas pu être sélectionné pendant l’envoi. Réessaie depuis la conversation."
        case .awaitingEphemeralDecision:
            return "Confirme la sortie de la conversation éphémère dans Eudes pour continuer."
        }
    }
}

/// Démarre ou arrête la session vocale mains libres depuis un contrôle rapide iOS 18+.
struct ToggleEudesVoiceControlIntent: AppIntent, LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Assistant vocal Eudes"
    static let description = IntentDescription("Démarre ou arrête l’assistant vocal mains libres d’Eudes, compatible avec les modèles locaux, Apple et serveur API.")
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var openAppWhenRun: Bool { false }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .background }
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    init() {}

    func perform() async throws -> some IntentResult {
        #if EUDES_WIDGET_EXTENSION
        throw QuickControlUnavailable()
        #else
        guard #available(iOS 18.0, *) else { throw BackgroundVoiceError.needsNewerSystem }
        if await BackgroundVoiceSession.shared.isRunning {
            await BackgroundVoiceSession.shared.stop()
        } else {
            try await BackgroundVoiceSession.shared.start()
        }
        #endif
        return .result()
    }
}

@available(iOS 18.0, *)
extension ToggleEudesVoiceControlIntent: AudioRecordingIntent {}

/// Ouvre Eudes sur une nouvelle conversation vierge sans écraser de brouillon en cours.
struct OpenNewConversationIntent: AppIntent {
    static let title: LocalizedStringResource = "Nouvelle conversation"
    static let description = IntentDescription("Ouvre Eudes sur une nouvelle conversation avec le moteur actif (GGUF local, modèle Apple ou serveur API).")
    static var openAppWhenRun: Bool { true }

    #if !EUDES_WIDGET_EXTENSION
    @Dependency private var store: AppStore
    #endif

    init() {}

    func perform() async throws -> some IntentResult {
        #if EUDES_WIDGET_EXTENSION
        throw QuickControlUnavailable()
        #else
        let outcome = await MainActor.run {
            store.openFromQuickControl()
        }
        try Self.validate(outcome)
        #endif
        return .result()
    }

    #if !EUDES_WIDGET_EXTENSION
    static func validate(_ outcome: QuickControlOpenOutcome) throws {
        switch outcome {
        case .awaitingEphemeralDecision:
            throw QuickControlOpenError.awaitingEphemeralDecision
        case .personaUnavailable:
            throw QuickControlOpenError.personaUnavailable
        case .personaNotApplied:
            throw QuickControlOpenError.personaNotApplied
        case .opened:
            break
        }
    }
    #endif
}

/// Configuration du contrôle « Persona rapide » dans le Centre de contrôle ou le Bouton Action.
@available(iOS 18.0, *)
struct PersonaControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Persona rapide"
    static let description = IntentDescription("Choisis le persona à ouvrir depuis ce contrôle rapide.")

    @Parameter(title: "Persona")
    var personaName: String?

    @Parameter(title: "Identifiant du persona")
    var personaID: String?

    init() {}

    init(personaID: String? = nil, personaName: String? = nil) {
        self.personaID = personaID
        self.personaName = personaName
    }
}

/// Ouvre Eudes sur une nouvelle conversation avec un persona donné (ou le persona actif).
struct OpenPersonaConversationIntent: AppIntent {
    static let title: LocalizedStringResource = "Ouvrir un persona dans Eudes"
    static let description = IntentDescription("Ouvre une nouvelle conversation dans Eudes avec le persona configuré.")
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Persona")
    var personaName: String?

    @Parameter(title: "Identifiant du persona")
    var personaID: String?

    #if !EUDES_WIDGET_EXTENSION
    @Dependency private var store: AppStore
    #endif

    init() {}

    init(personaID: String? = nil, personaName: String? = nil) {
        self.personaID = personaID
        self.personaName = personaName
    }

    func perform() async throws -> some IntentResult {
        #if EUDES_WIDGET_EXTENSION
        throw QuickControlUnavailable()
        #else
        let targetID = personaID
        let targetName = personaName
        let outcome = await MainActor.run {
            store.openFromQuickControl(personaID: targetID, personaName: targetName)
        }
        switch outcome {
        case .personaUnavailable:
            throw QuickControlOpenError.personaUnavailable
        case .personaNotApplied:
            throw QuickControlOpenError.personaNotApplied
        case .awaitingEphemeralDecision:
            throw QuickControlOpenError.awaitingEphemeralDecision
        case .opened:
            break
        }
        #endif
        return .result()
    }
}

private struct QuickControlUnavailable: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "Ouvre Eudes pour utiliser ce contrôle rapide."
    }
}
