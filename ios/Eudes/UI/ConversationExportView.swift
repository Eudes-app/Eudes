import SwiftUI

private struct PreparedConversationExport: Equatable {
    let url: URL
    let filename: String
}

struct ConversationExportView: View {
    static let title = "Exporter la conversation"

    let conversation: Conversation
    let isEphemeral: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var format: ConversationExportFormat = .markdown
    @State private var options = ConversationExportOptions()
    @State private var prepared: PreparedConversationExport?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Format") {
                    Picker("Format de l’export", selection: $format) {
                        ForEach(ConversationExportFormat.allCases) { value in
                            Text(value.title).tag(value)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Contenu facultatif") {
                    Toggle("Inclure le raisonnement", isOn: $options.includeReasoning)
                    Toggle("Inclure les documents et leur texte extrait", isOn: $options.includeDocuments)
                    Toggle("Inclure les sources Web", isOn: $options.includeWebSources)
                    Toggle("Inclure les métadonnées des moteurs", isOn: $options.includeEngineMetadata)
                    Text("Seule cette conversation est exportée, sans images ni réglages de connexion.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }

                if isEphemeral {
                    Section("Copie persistante") {
                        Label {
                            Text("Cette conversation éphémère n’est pas enregistrée. L’export crée une copie persistante du contenu sélectionné.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                        .foregroundStyle(Palette.ink)
                    }
                }

                Section("Fichier") {
                    Button(action: prepare) {
                        Label(prepared == nil ? "Préparer le fichier" : "Actualiser le fichier",
                              systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("conversation.export.prepare")

                    if let prepared {
                        ShareLink(
                            item: prepared.url,
                            preview: SharePreview(prepared.filename, image: Image(systemName: "doc.text"))
                        ) {
                            Label("Partager le fichier", systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("conversation.export.share")
                        Text(prepared.filename)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                        Text("Fichier temporaire protégé et exclu des sauvegardes. Il est supprimé à la fermeture de cette feuille et purgé après 15 minutes.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .onAppear { ConversationExportFileStore.purgeExpired() }
        .onChange(of: format) { _, _ in invalidatePrepared() }
        .onChange(of: options) { _, _ in invalidatePrepared() }
        .onDisappear { invalidatePrepared() }
    }

    private func prepare() {
        invalidatePrepared()
        errorMessage = nil
        do {
            let exported = try ConversationExportRenderer.render(
                conversation: conversation,
                format: format,
                options: options,
                isEphemeral: isEphemeral
            )
            let url = try ConversationExportFileStore.write(exported)
            prepared = PreparedConversationExport(url: url, filename: exported.filename)
        } catch {
            errorMessage = "Impossible de préparer l’export. \(error.localizedDescription)"
        }
    }

    private func invalidatePrepared() {
        if let prepared {
            ConversationExportFileStore.remove(fileAt: prepared.url)
        }
        prepared = nil
    }
}
