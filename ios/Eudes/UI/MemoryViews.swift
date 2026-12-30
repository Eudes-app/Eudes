import SwiftUI

/// Bouton cerveau affiché dans le composeur à côté du bouton « sparkles ».
/// Affiche un badge avec le nombre de faits actifs. Masqué quand la mémoire est OFF.
struct MemoryComposerButton: View {
    @EnvironmentObject private var store: AppStore
    @Binding var showMemorySheet: Bool

    private var factCount: Int { store.memoryFactCount }
    private var isEnabled: Bool { store.memoryEnabled }

    var body: some View {
        if isEnabled, !store.isEphemeralMode {
            Button {
                showMemorySheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "brain")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 40, height: 40)
                        .background(Palette.ink.opacity(0.04), in: Circle())
                        .overlay(Circle().stroke(Palette.border.opacity(0.65), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                    if factCount > 0 {
                        Text("\(factCount)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Palette.accent, in: Capsule())
                            .offset(x: 6, y: -6)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mémoire long terme")
            .accessibilityHint("\(factCount) fait\(factCount > 1 ? "s" : "") mémorisé\(factCount > 1 ? "s" : ""). Ouvre la liste des faits.")
            .accessibilityIdentifier("composer.memory")
        }
    }
}

/// Sheet listant les faits mémorisés, avec suppression individuelle et « Tout effacer ».
struct MemoryFactsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.memoryFacts.isEmpty {
                    Section {
                        Text("Aucun fait mémorisé pour le moment. L’extraction a lieu à la création d’un nouveau fil ou au changement de conversation, ou avec le bouton manuel.")
                            .foregroundStyle(Palette.muted)
                            .font(.callout)
                    }
                } else {
                    Section {
                        ForEach(store.memoryFacts) { fact in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: fact.category.systemImage)
                                        .font(.caption)
                                        .foregroundStyle(Palette.accent)
                                    Text(fact.category.title.capitalized)
                                        .font(.caption)
                                        .foregroundStyle(Palette.muted)
                                    Spacer()
                                    Text("\(Int(fact.confidence * 100)) %")
                                        .font(.caption2)
                                        .foregroundStyle(Palette.muted)
                                }
                                Text(fact.text)
                                    .font(.body)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Oublier", role: .destructive) {
                                    store.forgetMemoryFact(fact)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("\(fact.text). Catégorie \(fact.category.title), confiance \(Int(fact.confidence * 100)) pour cent.")
                        }
                    } header: {
                        Text("\(store.memoryFacts.count) fait\(store.memoryFacts.count > 1 ? "s" : "") mémorisé\(store.memoryFacts.count > 1 ? "s" : "")")
                    }
                }

                Section {
                    Text(store.memoryExtractionStatusText)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)

                    if store.isExtractingMemory {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Extraction locale en cours…")
                                .font(.callout)
                        }
                        .accessibilityIdentifier("memory.extractionProgress")
                    }

                    if let error = store.memoryExtractionError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(Palette.warningText)
                            .accessibilityIdentifier("memory.extractionError")
                    }

                    Button {
                        store.startManualMemoryExtraction()
                    } label: {
                        Label(
                            store.isExtractingMemory ? "Extraction en cours…" : "Extraire les préférences de cette conversation",
                            systemImage: "brain"
                        )
                    }
                    .disabled(!store.canExtractMemory)
                    .accessibilityIdentifier("memory.extract")
                } header: {
                    Text("Extraction locale")
                } footer: {
                    Text("Aucun message n’est envoyé à un serveur pour cette extraction et aucun modèle n’est téléchargé automatiquement. L’extraction automatique ne lance pas de GGUF en arrière-plan.")
                }

                if !store.memoryFacts.isEmpty {
                    Section {
                        Button("Tout effacer", role: .destructive) {
                            store.forgetAllMemoryFacts()
                        }
                    }
                }
            }
            .navigationTitle("Mémoire")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
    }
}

/// Alerte affichée à la première activation de la mémoire (conso de tokens).
struct MemoryTokenWarningAlert: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var showAlert: Bool

    func body(content: Content) -> some View {
        content
            .alert("Mémoire long terme activée", isPresented: $showAlert) {
                Button("J'ai compris", role: .cancel) {
                    store.markTokenWarningSeen()
                }
            } message: {
                Text("Les faits mémorisés pertinents pour la question sont injectés dans chaque nouvelle conversation (+~80–150 tokens selon le nombre de faits). Un classement local borné peut ajouter de la latence et consommer des tokens sur l’iPhone. Sur un serveur distant payant, l’injection représente un coût légèrement supérieur par conversation. Tu peux désactiver la mémoire à tout moment dans les réglages.")
            }
    }
}

extension View {
    func memoryTokenWarning(showAlert: Binding<Bool>) -> some View {
        modifier(MemoryTokenWarningAlert(showAlert: showAlert))
    }
}

