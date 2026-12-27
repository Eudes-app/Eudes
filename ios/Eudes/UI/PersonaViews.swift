import SwiftUI

/// Message non bloquant lorsqu'un persona a dû se replier sur un autre modèle.
struct PersonaFallbackBanner: View {
    let message: String
    let missingModelID: String?
    let onOpenModels: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(message)
                .font(.caption)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if missingModelID != nil {
                Button("Installer") { onOpenModels() }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Palette.accent, in: Capsule())
                    .foregroundStyle(Palette.onAccent)
                    .accessibilityIdentifier("persona.fallback.install")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.border, lineWidth: 0.5))
        .accessibilityIdentifier("persona.fallbackNotice")
    }
}

/// Bandeau de sélection rapide des personas sur l'écran d'accueil d'une nouvelle conversation.
struct PersonaPickerStrip: View {
    @EnvironmentObject private var store: AppStore
    let onCreatePersona: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Tes personas")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                Spacer()
                if store.activePersona != nil {
                    Button("Standard") { store.selectPersona(nil) }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Palette.muted)
                        .disabled(store.isGenerating || store.isPreparingSend)
                        .accessibilityIdentifier("persona.strip.standard")
                }
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(store.personas) { persona in
                    let selected = store.activePersona?.id == persona.id
                    Button {
                        store.selectPersona(selected ? nil : persona.id)
                    } label: {
                        HStack(spacing: 9) {
                            PersonaAvatarView(avatar: persona.avatar, size: 36, state: .idle)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(persona.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                Text(persona.modelTarget.shortLabel)
                                    .font(.caption2)
                                    .foregroundStyle(Palette.muted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                        .frame(minHeight: 52, alignment: .leading)
                        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(selected ? Palette.accent : Palette.border, lineWidth: selected ? 1.5 : 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(store.isGenerating || store.isPreparingSend)
                    .accessibilityLabel("\(persona.name), \(persona.subtitle), modèle \(persona.modelTarget.shortLabel)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("persona.card.\(persona.id.uuidString)")
                }

                Button(action: onCreatePersona) {
                    Label("Créer", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Palette.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Palette.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        )
                }
                .buttonStyle(.plain)
                .disabled(store.isGenerating || store.isPreparingSend)
                .accessibilityLabel("Créer un nouveau persona")
                .accessibilityIdentifier("persona.strip.create")
            }
        }
        .frame(maxWidth: 340)
    }
}

/// Écran Réglages → Personas : liste quotidienne, création, modification, duplication et suppression.
struct PersonasSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var editingPersona: Persona?
    @State private var creatingNew = false

    var body: some View {
        Form {
            Section {
                if store.personas.isEmpty {
                    Text("Aucun persona pour l’instant. Crée ton premier avatar ou restaure les personas par défaut.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                } else {
                    ForEach(store.personas) { persona in
                        Button { editingPersona = persona } label: {
                            HStack(spacing: 12) {
                                PersonaAvatarView(avatar: persona.avatar, size: 42, state: .idle)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(persona.name)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(Palette.ink)
                                        if store.activePersona?.id == persona.id {
                                            Text("Actif")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Palette.accent, in: Capsule())
                                                .foregroundStyle(Palette.onAccent)
                                        }
                                    }
                                    if !persona.subtitle.isEmpty {
                                        Text(persona.subtitle)
                                            .font(.footnote)
                                            .foregroundStyle(Palette.muted)
                                            .lineLimit(1)
                                    }
                                    Text("Modèle : \(persona.modelTarget.shortLabel)")
                                        .font(.caption)
                                        .foregroundStyle(Palette.muted)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(Palette.muted)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Supprimer", role: .destructive) {
                                store.deletePersona(persona.id)
                            }
                            Button("Dupliquer") {
                                _ = store.duplicatePersona(persona.id)
                            }
                            .tint(.gray)
                        }
                        .contextMenu {
                            Button("Modifier", systemImage: "pencil") { editingPersona = persona }
                            Button("Utiliser maintenant", systemImage: "checkmark.circle") { store.selectPersona(persona.id) }
                            Button("Dupliquer", systemImage: "plus.square.on.square") { _ = store.duplicatePersona(persona.id) }
                            Button("Supprimer", systemImage: "trash", role: .destructive) { store.deletePersona(persona.id) }
                        }
                        .accessibilityIdentifier("settings.personas.row.\(persona.id.uuidString)")
                    }
                }
            } header: {
                Text("Tes personas")
            } footer: {
                Text("Chaque persona embarque sa personnalité, son petit avatar et un modèle par défaut. Tu peux toujours changer de modèle en haut du chat à tout moment.")
            }

            Section {
                Button {
                    creatingNew = true
                } label: {
                    Label("Nouvel avatar persona", systemImage: "plus.circle.fill")
                        .fontWeight(.semibold)
                }
                .accessibilityIdentifier("settings.personas.add")

                if store.canRestoreDefaultPersonas {
                    Button {
                        store.restoreDefaultPersonas()
                    } label: {
                        Label("Restaurer les personas par défaut", systemImage: "arrow.counterclockwise")
                    }
                    .accessibilityIdentifier("settings.personas.restore")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .themedPanel()
        .sheet(item: $editingPersona) { persona in
            PersonaEditorView(persona: persona, isNew: false)
        }
        .sheet(isPresented: $creatingNew) {
            PersonaEditorView(persona: Self.makeNewDraft(), isNew: true)
        }
    }

    static func makeNewDraft() -> Persona {
        Persona(
            name: "",
            subtitle: "",
            avatar: PersonaAvatar(shape: .cat, expression: .happy, accessory: .sparkle, tint: .indigo),
            systemInstruction: "",
            creativity: PersonaStyle.balanced.temperature,
            modelTarget: .automatic(role: .conversation),
            isBuiltIn: false
        )
    }
}

/// Studio d'avatar : création et personnalisation en direct d'un persona.
struct PersonaEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: Persona
    @State private var previewState: PersonaAvatarState = .thinking
    @State private var saveError: String?
    let isNew: Bool
    var activateOnSave: Bool = false

    init(persona: Persona, isNew: Bool, activateOnSave: Bool = false) {
        _draft = State(initialValue: persona)
        self.isNew = isNew
        self.activateOnSave = activateOnSave
    }

    private var selectedStyle: PersonaStyle {
        PersonaStyle.closest(to: draft.creativity)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let saveError {
                    Section {
                        Text(saveError)
                            .font(.footnote)
                            .foregroundStyle(Palette.warningText)
                            .accessibilityIdentifier("persona.editor.saveError")
                    }
                }

                Section {
                    VStack(spacing: 12) {
                        PersonaAvatarView(avatar: draft.avatar, size: 84, state: previewState)
                        VStack(spacing: 2) {
                            Text(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Mon assistant" : draft.name)
                                .font(.headline)
                            Text(draft.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Rôle en une ligne" : draft.subtitle)
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                        HStack(spacing: 6) {
                            previewStateButton("Repos", state: .idle)
                            previewStateButton("Réflexion", state: .thinking)
                            previewStateButton("Réponse", state: .responding)
                            previewStateButton("Web", state: .searching)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }

                Section("Apparence de l’avatar") {
                    optionRow(title: "Silhouette") {
                        ForEach(PersonaAvatarShape.allCases) { shape in
                            pillButton(shape.title, selected: draft.avatar.shape == shape) {
                                draft.avatar.shape = shape
                            }
                        }
                    }
                    optionRow(title: "Regard") {
                        ForEach(PersonaAvatarExpression.allCases) { expression in
                            pillButton(expression.title, selected: draft.avatar.expression == expression) {
                                draft.avatar.expression = expression
                            }
                        }
                    }
                    optionRow(title: "Accessoire") {
                        ForEach(PersonaAvatarAccessory.allCases) { accessory in
                            pillButton(accessory.title, selected: draft.avatar.accessory == accessory) {
                                draft.avatar.accessory = accessory
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Couleur")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.muted)
                        HStack(spacing: 10) {
                            ForEach(PersonaTint.allCases) { tint in
                                Button {
                                    draft.avatar.tint = tint
                                } label: {
                                    Circle()
                                        .fill(tint.bodyColor)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle()
                                                .stroke(Palette.background, lineWidth: 2)
                                                .padding(2)
                                                .opacity(draft.avatar.tint == tint ? 1 : 0)
                                        )
                                        .overlay(
                                            Circle()
                                                .stroke(Palette.accent, lineWidth: draft.avatar.tint == tint ? 2 : 0)
                                        )
                                }
                                .buttonStyle(.plain)
                                .frame(minWidth: 32, minHeight: 32)
                                .accessibilityLabel(tint.title)
                                .accessibilityAddTraits(draft.avatar.tint == tint ? .isSelected : [])
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section("Identité") {
                    TextField("Nom (ex. Coach cuisine)", text: $draft.name)
                        .accessibilityIdentifier("persona.editor.name")
                    TextField("Rôle en une ligne", text: $draft.subtitle)
                        .accessibilityIdentifier("persona.editor.subtitle")
                }

                Section {
                    Picker("Modèle par défaut", selection: $draft.modelTarget) {
                        Section("Automatique selon l’usage") {
                            ForEach(PersonaUsageRole.allCases) { role in
                                Text(role.title).tag(PersonaModelTarget.automatic(role: role))
                            }
                            Text("Garder le modèle actuel").tag(PersonaModelTarget.current)
                        }
                        Section("Sur cet iPhone") {
                            Text("Apple Intelligence").tag(PersonaModelTarget.appleIntelligence)
                            ForEach(LocalModelCatalog.models) { model in
                                let installed = LocalModelDownloads.isInstalled(model)
                                let suffix = installed ? " · Installé" : " · \(model.sizeLabel)"
                                Text("\(model.title)\(suffix)").tag(PersonaModelTarget.localModel(id: model.id))
                            }
                        }
                        if !store.data.servers.isEmpty {
                            Section("Serveurs configurés") {
                                ForEach(store.data.servers) { server in
                                    let label = server.model.isEmpty ? server.name : "\(server.name) · \(server.model)"
                                    Text(label).tag(PersonaModelTarget.server(serverID: server.id, model: server.model))
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("persona.editor.modelTarget")
                } header: {
                    Text("Modèle LLM par défaut")
                } footer: {
                    Text("Tu peux toujours changer de modèle en haut de la conversation à tout moment (par exemple pour passer sur un modèle vision).")
                }

                Section("Personnalité et style") {
                    HStack(spacing: 8) {
                        ForEach(PersonaStyle.allCases) { style in
                            let on = selectedStyle == style
                            Button {
                                draft.creativity = style.temperature
                            } label: {
                                VStack(spacing: 2) {
                                    Text(style.title).font(.subheadline.weight(.semibold))
                                    Text(style.caption).font(.caption2).opacity(0.8)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(on ? Palette.accent : Palette.background,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(on ? Palette.onAccent : Palette.ink)
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(on ? Palette.accent : Palette.border, lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 2)

                    TextField("Consignes (ex. Explique simplement avec des exemples concrets.)",
                              text: $draft.systemInstruction, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("persona.editor.instruction")
                }

                if !isNew {
                    Section {
                        Button("Supprimer ce persona", role: .destructive) {
                            if store.deletePersona(draft.id) {
                                dismiss()
                            } else {
                                saveError = store.notice ?? AppStore.personaSaveFailureMessage
                            }
                        }
                        .accessibilityIdentifier("persona.editor.delete")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .themedPanel()
            .navigationTitle(isNew ? "Nouvel avatar" : "Modifier le persona")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarAccessibilityName(isNew ? "Nouvel avatar" : "Modifier le persona")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        if store.savePersona(draft, activate: activateOnSave) {
                            dismiss()
                        } else {
                            saveError = store.notice ?? AppStore.personaSaveFailureMessage
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("persona.editor.save")
                }
            }
        }
        .tint(Palette.accent)
    }

    private func previewStateButton(_ title: String, state: PersonaAvatarState) -> some View {
        let selected = previewState == state
        return Button(title) { previewState = state }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(selected ? Palette.accent : Palette.background, in: Capsule())
            .foregroundStyle(selected ? Palette.onAccent : Palette.muted)
            .overlay(Capsule().stroke(selected ? Palette.accent : Palette.border, lineWidth: 0.5))
            .buttonStyle(.plain)
    }

    private func optionRow<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) { content() }
            }
        }
        .padding(.vertical, 2)
    }

    private func pillButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(selected ? Palette.accent : Palette.background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .foregroundStyle(selected ? Palette.onAccent : Palette.ink)
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(selected ? Palette.accent : Palette.border, lineWidth: 0.5))
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
