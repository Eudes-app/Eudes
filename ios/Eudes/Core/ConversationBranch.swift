import Foundation

/// Logique de duplication d'une conversation en branche légère (issue #166).
/// La conversation originale n'est jamais modifiée ; les identifiants des messages
/// copiés sont renouvelés et les checkpoints de contexte remappés.
enum ConversationBranch {

    /// Erreurs possibles lors de la création d'une branche.
    enum BranchError: Error, Equatable {
        /// Le message demandé n'existe pas dans la conversation.
        case messageNotFound
        /// Le message demandé est une réponse en attente (distante ou locale).
        case pendingResponse
        /// La conversation source est vide.
        case emptyConversation
    }

    /// Crée une nouvelle conversation contenant les messages jusqu'au message
    /// donné (inclus), avec de nouveaux identifiants pour la conversation et
    /// chaque message copié. Aucun envoi réseau n'a lieu.
    ///
    /// - Parameters:
    ///   - source: la conversation originale (non modifiée).
    ///   - messageID: l'identifiant du message à partir duquel brancher.
    ///   - newTitle: le titre de la nouvelle conversation.
    /// - Returns: la nouvelle conversation branche.
    static func createBranch(
        from source: Conversation,
        atMessage messageID: UUID,
        title newTitle: String = "Branche"
    ) throws -> Conversation {
        guard let index = source.messages.firstIndex(where: { $0.id == messageID }) else {
            throw BranchError.messageNotFound
        }
        let target = source.messages[index]
        guard target.state != .streaming else {
            throw BranchError.pendingResponse
        }

        let copiedMessages = source.messages.prefix(through: index)
        guard !copiedMessages.isEmpty else {
            throw BranchError.emptyConversation
        }

        // Renouveler tous les identifiants des messages copiés.
        var idMapping: [UUID: UUID] = [:]
        let newMessages: [ChatMessage] = copiedMessages.map { message in
            var copy = message
            let newID = UUID()
            idMapping[message.id] = newID
            copy.id = newID
            return copy
        }

        // Remapper le checkpoint de contexte vers le nouvel identifiant.
        var branch = Conversation(
            id: UUID(),
            title: newTitle,
            serverID: source.serverID,
            model: source.model,
            messages: newMessages,
            updatedAt: Date(),
            contextSummary: source.contextSummary,
            contextSummaryThrough: source.contextSummaryThrough.flatMap { idMapping[$0] },
            contextSummaryIncludesWebSources: source.contextSummaryIncludesWebSources,
            folderID: source.folderID,
            webSearchEnabled: source.webSearchEnabled,
            personaID: source.personaID,
            recordedWebSearchAttempts: source.recordedWebSearchAttempts,
            parentConversationID: source.id,
            branchFromMessageID: messageID
        )

        return branch
    }

    /// Indique si une conversation est une branche (issue #166).
    static func isBranch(_ conversation: Conversation) -> Bool {
        conversation.parentConversationID != nil
    }
}
