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
    @Environment(\ .dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.memoryFacts.isEmpty {
                    Section {
                        Text("Aucun fait mémorisé pour le moment. Les faits sont extraits automatiquement à la fin de chaque conversation.")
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
                    Button("+ Extraire les préférences de cette conversation", systemImage: "brain") {
                        Task { await store.extractMemoryFromCurrentConversation() }
                        dismiss()
                    }
                    .disabled(store.isGenerating || store.isEphemeralMode)

                    if !store.memoryFacts.isEmpty {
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
                Text("Les faits mémorisés sont injectés dans chaque nouvelle conversation (+~80–150 tokens selon le nombre de faits). Sur un serveur distant payant, cela représente un coût légèrement supérieur par conversation. Tu peux désactiver la mémoire à tout moment dans les réglages.")
            }
    }
}

extension View {
    func memoryTokenWarning(showAlert: Binding<Bool>) -> some View {
        modifier(MemoryTokenWarningAlert(showAlert: showAlert))
    }
}
