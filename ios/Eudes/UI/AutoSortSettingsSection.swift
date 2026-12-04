import SwiftUI

/// Section « Rangement automatique » (fig. 4 de la maquette), prévue pour
/// Réglages ▸ Conversations, après l'historique. v1 : seul « Toujours proposer
/// un plan » est actif ; les autres interrupteurs restent éteints.
struct AutoSortSettingsSection: View {
    @ObservedObject var coordinator: AutoSortCoordinator

    var body: some View {
        Section {
            Picker("Profondeur des dossiers", selection: $coordinator.settings.depth) {
                Text("1 niveau").tag(1)
                Text("2 niveaux").tag(2)
            }
            .onChange(of: coordinator.settings.depth) { _, _ in coordinator.saveSettings() }

            HStack {
                Text("Modèle d’analyse")
                Spacer()
                Text(coordinator.settings.modelID ?? "Modèle actif")
                    .foregroundStyle(Palette.muted)
            }

            Toggle("Toujours proposer un plan", isOn: $coordinator.settings.alwaysProposePlan)
                .onChange(of: coordinator.settings.alwaysProposePlan) { _, _ in coordinator.saveSettings() }

            Toggle("Ranger après chaque réponse", isOn: $coordinator.settings.sortAfterEachReply)
                .onChange(of: coordinator.settings.sortAfterEachReply) { _, _ in coordinator.saveSettings() }
        } header: {
            Text("Rangement automatique")
        } footer: {
            Text("Seuls les titres et les résumés de contexte sont envoyés au modèle choisi. Aucun rangement n’est appliqué sans le plan validé.")
        }
    }
}
