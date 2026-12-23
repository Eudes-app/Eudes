import SwiftUI

/// Écran « Plan de rangement » (fig. 2 de la maquette) : chaque création, renommage,
/// déplacement de dossier et chaque conversation se décoche indépendamment.
struct AutoSortPlanView: View {
    @ObservedObject var coordinator: AutoSortCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "info.circle").foregroundStyle(Palette.ink).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Le modèle actif propose un plan pour tes \(coordinator.unfiledCount) conversations sans dossier.")
                                .font(.subheadline)
                            Text("Analyse à partir des titres et des résumés de contexte. Juste les cases, puis applique.")
                                .font(.caption).foregroundStyle(Palette.muted)
                        }
                    }
                    .listRowBackground(Palette.surface)
                }
                switch coordinator.state {
                case .analyzing:
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Analyse en cours…")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                Text("Le modèle actif prépare un plan de rangement.")
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Palette.surface)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("autoSort.analyzing")
                    }
                case .error(let message):
                    errorSection(message: message)
                case .planReady:
                    if let plan = coordinator.plan, (!plan.folderActions.isEmpty || !plan.moves.isEmpty) {
                        if !plan.folderActions.isEmpty {
                            Section("Arborescence proposée · \(plan.checkedFolderActions.count) action(s)") {
                                ForEach(plan.folderActions) { action in
                                    PlanActionRow(action: folderActionBinding(action))
                                        .listRowBackground(Palette.surface)
                                }
                            }
                        }
                        if !plan.moves.isEmpty {
                            Section("Conversations à ranger · \(plan.moves.count) dont \(plan.checkedMoves.count) proposées") {
                                ForEach(plan.moves) { move in
                                    PlanMoveRow(move: moveBinding(move), coordinator: coordinator)
                                        .listRowBackground(Palette.surface)
                                }
                            }
                        }
                    } else {
                        errorSection(message: AutoSortError.analysisFailed.errorDescription ?? "")
                    }
                case .idle, .applied:
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Aucune analyse en cours.")
                                .font(.subheadline)
                                .foregroundStyle(Palette.muted)
                            Button("Lancer l’analyse") {
                                Task { await coordinator.buildPlan() }
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("autoSort.start")
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Palette.surface)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .themedPanel(background: Palette.historyBackground)
            .navigationTitle("Plan de rangement")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear {
                if case .analyzing = coordinator.state {
                    coordinator.dismissPlan()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { coordinator.dismissPlan(); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ranger \(coordinator.plan?.checkedMoves.count ?? 0) conversations") {
                        coordinator.applyChecked()
                        dismiss()
                    }
                    .disabled(coordinator.plan?.checkedMoves.isEmpty != false)
                }
            }
        }
    }
}

private extension AutoSortPlanView {
    @ViewBuilder
    func errorSection(message: String) -> some View {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayMessage = trimmed.isEmpty
            ? (AutoSortError.analysisFailed.errorDescription ?? "Le modèle n’a pas renvoyé de plan exploitable. Réessaie.")
            : trimmed
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.warningText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Impossible de proposer un plan")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                        Text(displayMessage)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button("Réessayer") {
                    Task { await coordinator.buildPlan() }
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("autoSort.retry")
            }
            .padding(.vertical, 4)
            .listRowBackground(Palette.surface)
            .accessibilityIdentifier("autoSort.error")
        }
    }

    func folderActionBinding(_ action: PlanFolderNode) -> Binding<PlanFolderNode> {
        Binding(
            get: { coordinator.plan?.folderActions.first { $0.id == action.id } ?? action },
            set: { newValue in
                guard let index = coordinator.plan?.folderActions.firstIndex(where: { $0.id == action.id }) else { return }
                coordinator.plan?.folderActions[index] = newValue
            })
    }

    func moveBinding(_ move: PlanMove) -> Binding<PlanMove> {
        Binding(
            get: { coordinator.plan?.moves.first { $0.id == move.id } ?? move },
            set: { newValue in
                guard let index = coordinator.plan?.moves.firstIndex(where: { $0.id == move.id }) else { return }
                coordinator.plan?.moves[index] = newValue
            })
    }
}

private struct PlanActionRow: View {
    @Binding var action: PlanFolderNode

    var body: some View {
        Button { action.isChecked.toggle() } label: {
            HStack(spacing: 11) {
                Image(systemName: action.isChecked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Palette.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(action.title).font(.body).foregroundStyle(Palette.ink)
                    Text(action.subtitle).font(.caption).foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(action.isChecked ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }
}

private struct PlanMoveRow: View {
    @Binding var move: PlanMove
    let coordinator: AutoSortCoordinator

    private var destination: String {
        guard let key = move.folderKey else { return "Sans dossier" }
        if let creation = coordinator.plan?.folderActions.first(where: {
            if case .create(let k, _, _) = $0.kind { return k == key } else { return false }
        }), case .create(_, let name, _) = creation.kind { return name }
        if let id = UUID(uuidString: key), let folder = coordinator.folders.first(where: { $0.id == id }) {
            return folder.name
        }
        return "Sans dossier"
    }

    var body: some View {
        Button { move.isChecked.toggle() } label: {
            HStack(spacing: 11) {
                Image(systemName: move.isChecked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Palette.accent)
                Text(conversationTitle).font(.body).foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Label(destination, systemImage: "folder")
                    .font(.caption.weight(.semibold)).foregroundStyle(Palette.ink)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Palette.userBubble, in: RoundedRectangle(cornerRadius: 8))
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(move.isChecked ? 1 : 0.45)
        }
        .buttonStyle(.plain)
    }

    private var conversationTitle: String {
        coordinator.unfiledConversations.first { $0.id == move.conversationID }?.title ?? "Conversation"
    }
}

/// Bandeau réversible après application (fig. 3 de la maquette) : annulation complète du plan.
struct AutoSortUndoBanner: View {
    let appliedCount: Int
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.ink).accessibilityHidden(true)
            Text("\(appliedCount) conversation(s) rangée(s)").font(.subheadline).fontWeight(.semibold)
            Spacer(minLength: 0)
            Button("Annuler", action: onUndo)
                .font(.subheadline).fontWeight(.bold).foregroundStyle(Palette.warningText)
        }
        .padding(.horizontal, 13).padding(.vertical, 11)
        .background(Palette.userBubble, in: RoundedRectangle(cornerRadius: Palette.cornerRadius))
        .padding(.horizontal, 16).padding(.top, 14)
    }
}
