import SwiftUI

/// Vue du reçu d'envoi (issue #164), consultable depuis le badge de transparence.
/// Affiche uniquement des métadonnées : destination, transport, volume, état.
/// Aucun contenu de prompt, clé API ou journal de texte n'est exposé.
struct SendReceiptView: View {
    let receipt: SendReceipt
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Destination") {
                    Label(receipt.destination.label, systemImage: receipt.destination.symbol)
                    Label(receipt.transport.label, systemImage: receipt.transport.symbol)
                        .foregroundStyle(Palette.muted)
                }

                Section("Volume transmis") {
                    Text(receipt.volumeSummary)
                        .font(.body)
                    if receipt.hasInstructions {
                        Label("Instructions système présentes", systemImage: "text.bubble")
                            .foregroundStyle(Palette.muted)
                    }
                }

                Section("État") {
                    Label(receipt.state.label, systemImage: receipt.state.symbol)
                        .foregroundStyle(stateColor)
                }

                Section {
                    Text(receipt.privacyNote)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .themedPanel()
            .navigationTitle("Reçu d'envoi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
            .foregroundStyle(Palette.ink)
        }
    }

    private var stateColor: Color {
        switch receipt.state {
        case .completed: return .green
        case .failed: return .red
        case .interrupted: return .orange
        case .unknown: return Palette.muted
        }
    }
}

#Preview {
    SendReceiptView(receipt: SendReceipt(
        destination: .remoteServer,
        transport: .https,
        state: .completed,
        historyMessageCount: 6,
        estimatedHistoryTokens: 1240,
        hasInstructions: true,
        imageCount: 1,
        documentCount: 0,
        webSearchPerformed: true,
        webSourceCount: 3,
        createdAt: Date()
    ))
}
