import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [SettingsDestination]

    init(openServerConfiguration: Bool = false, openPersonas: Bool = false) {
        if openPersonas {
            _path = State(initialValue: [.personas])
        } else {
            _path = State(initialValue: openServerConfiguration ? [.connections] : [])
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsHomeView()
                .disabled(store.isGenerating || store.isPreparingSend)
                .toolbar {
                    if #available(iOS 26.0, *) {
                        ToolbarItem(placement: .topBarLeading) {
                            Text("Eudes").font(.title3.weight(.medium)).fixedSize()
                        }
                        .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) {
                            Text("Eudes").font(.title3.weight(.medium)).fixedSize()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Terminé") { dismiss() }.fontWeight(.semibold)
                    }
                }
                .navigationDestination(for: SettingsDestination.self) { destination in
                    SettingsDestinationView(destination: destination)
                        .disabled(store.isGenerating || store.isPreparingSend)
                        .navigationTitle(Text(destination.title))
                        .navigationBarTitleDisplayMode(.inline)
                        .navigationBarAccessibilityName(String(localized: destination.title))
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Terminé") { dismiss() }.fontWeight(.semibold)
                            }
                        }
                }
        }
        .tint(Palette.accent)
        .onAppear { store.refreshAppleAvailability() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.refreshAppleAvailability() }
        }
    }
}

private enum SettingsDestination: String, Hashable {
    case connections, personas, voice, web, appearance, conversations, documents, privacy, backup, diagnostics, about

    var title: LocalizedStringResource {
        switch self {
        case .connections: "Modèles et serveurs"
        case .personas: "Personas"
        case .voice: "Assistant vocal"
        case .web: "Recherche Web"
        case .appearance: "Apparence"
        case .conversations: "Conversations"
        case .documents: "Bibliothèque"
        case .privacy: "Confidentialité"
        case .backup: "Sauvegarde"
        case .diagnostics: "Diagnostic"
        case .about: "À propos d'Eudes"
        }
    }

    var subtitle: LocalizedStringResource? {
        switch self {
        case .connections: "Sur cet iPhone ou via une API"
        case .personas: "Avatars, personnalités et modèles"
        case .voice: "Voix, transcription et Siri"
        case .web: "Chat et mode vocal"
        case .appearance: "Thème, icône et transparence"
        case .conversations: "Menu, clavier et historique"
        case .documents: "Documents locaux réutilisables"
        case .privacy: "Verrouillage et écran"
        case .backup: "Export chiffré et iCloud"
        case .diagnostics: "Journaux techniques"
        case .about: nil
        }
    }

    var symbol: String {
        switch self {
        case .connections: "server.rack"
        case .personas: "face.smiling"
        case .voice: "waveform"
        case .web: "globe"
        case .appearance: "circle.lefthalf.filled"
        case .conversations: "bubble.left"
        case .documents: "books.vertical"
        case .privacy: "lock.shield"
        case .backup: "icloud.and.arrow.up"
        case .diagnostics: "ladybug"
        case .about: "info.circle"
        }
    }
}

private struct SettingsHomeView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsHomeHeader()
                SettingsMenuGroup(title: "TON ASSISTANT") {
                    SettingsMenuRow(destination: .connections)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .personas)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .voice)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .web)
                }
                SettingsMenuGroup(title: "PRÉFÉRENCES") {
                    SettingsMenuRow(destination: .appearance)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .conversations)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .documents)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .privacy)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .backup)
                    SettingsMenuDivider()
                    SettingsMenuRow(destination: .diagnostics)
                }
                SettingsMenuRow(destination: .about)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22))
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .accessibilityIdentifier("settings.home")
        .navigationBarAccessibilityName("Réglages")
    }
}

extension View {
    /// Nomme la barre de navigation SwiftUI : sans cela, son identifiant interne
    /// (`_TtGC7SwiftUI32NavigationStackHosting`) est exposé dans l’arbre d’accessibilité.
    func navigationBarAccessibilityName(_ name: String) -> some View {
        background(
            NavigationBarAccessibilityName(name: name)
                .accessibilityHidden(true)
        )
    }
}

struct NavigationBarAccessibilityName: UIViewControllerRepresentable {
    let name: String

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.name = name
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.name = name
        controller.apply()
    }

    final class Controller: UIViewController {
        var name = ""
        private weak var configuredBar: UINavigationBar?
        private var previousIdentifier: String?
        private var previousLabel: String?

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            restore()
        }

        func apply() {
            guard let bar = navigationController?.navigationBar, !name.isEmpty else { return }
            if configuredBar !== bar {
                restore()
                previousIdentifier = bar.accessibilityIdentifier
                previousLabel = bar.accessibilityLabel
                configuredBar = bar
            }
            bar.accessibilityIdentifier = name
            bar.accessibilityLabel = name
        }

        private func restore() {
            guard let bar = configuredBar else { return }
            // Ne pas écraser le nom posé entre-temps par l’écran qui remplace celui-ci.
            if bar.accessibilityIdentifier == name {
                bar.accessibilityIdentifier = previousIdentifier
            }
            if bar.accessibilityLabel == name {
                bar.accessibilityLabel = previousLabel
            }
            configuredBar = nil
        }
    }
}

private struct SettingsHomeHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Réglages")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Ton IA, chez toi.")
                .font(.body)
                .foregroundStyle(Palette.muted)
        }
        .padding(.bottom, 4)
    }
}

private struct SettingsMenuGroup<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 14)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22))
        }
    }
}

private struct SettingsMenuDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.border)
            .frame(height: Palette.separatorWidth)
            .padding(.leading, 68)
            .accessibilityHidden(true)
    }
}

private struct SettingsMenuRow: View {
    let destination: SettingsDestination

    var body: some View {
        NavigationLink(value: destination) {
            HStack(spacing: 14) {
                Image(systemName: destination.symbol)
                    .font(.title3.weight(.regular))
                    .frame(width: 40, height: 40)
                    .background(Palette.ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(destination.title)
                        .font(.body.weight(destination == .about ? .medium : .semibold))
                    if let subtitle = destination.subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .frame(minHeight: destination == .about ? 64 : 78)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings." + destination.rawValue)
    }
}

private struct SettingsDestinationView: View {
    let destination: SettingsDestination

    var body: some View {
        switch destination {
        case .connections:
            ConnectionSettingsView()
        case .personas:
            PersonasSettingsView()
        case .voice:
            SettingsForm {
                VoiceModelSettingsSection()
                VoiceInstructionSettingsSection()
            }
        case .web:
            SettingsForm {
                WebSearchSettingsSection()
                WebToolBudgetSettingsSection()
            }
        case .appearance:
            AppearanceSettingsView()
        case .conversations:
            ConversationSettingsView()
        case .documents:
            DocumentLibrarySettingsView()
        case .privacy:
            PrivacySettingsView()
        case .backup:
            BackupSettingsView()
        case .diagnostics:
            DiagnosticsSettingsView()
        case .about:
            AboutEudesSettingsView()
        }
    }
}

struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }
            .scrollContentBackground(.hidden)
            .themedPanel()
    }
}

private struct AppearanceSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var appliedIcon = UIApplication.shared.alternateIconName
    @State private var showIconChoice = false
    @State private var changingIcon = false
    @State private var iconError: String?

    
    private var contrastLabel: String {
        let ratio = AccentColor.contrastRatio(accent: store.accent, background: Palette.background)
        let formatted = String(format: "%.1f", ratio)
        let status = ratio < 3 ? " — insuffisant" : (ratio < 4.5 ? " — limite pour le texte" : " — ok")
        return "Contraste accent/fond : \(formatted):1\(status)"
    }
    var body: some View {
        SettingsForm {
            Section {
                Picker("Couleur", selection: Binding(
                    get: { store.appearance }, set: { store.setAppearance($0) }
                )) {
                    ForEach([AppAppearance.light, .dark, .automatic]) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .accessibilityIdentifier("appearance.mode")
                Toggle("Liquid Glass", isOn: Binding(
                    get: { store.liquidGlassEnabled }, set: { store.setLiquidGlassEnabled($0) }
                )).accessibilityIdentifier("appearance.liquidGlass")
                Text("Champs et boutons translucides sur iOS 26 ou ultérieur. Désactive cette option pour retrouver le style classique. Réduire la transparence conserve un fond opaque.")
                    .font(.caption).foregroundStyle(Palette.muted)
            } header: { Text("Apparence") }
            footer: { Text("Automatique suit l’apparence d’iOS. Le changement s’applique immédiatement.") }

            Section("Couleur d'accentuation") {
                Button {
                    store.setAccentColor(.system)
                } label: {
                    HStack {
                        Circle()
                            .fill(LinearGradient(colors: [.black, .white], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 24, height: 24)
                        Text("Par défaut (système)")
                        Spacer()
                        if store.accentColor == .system {
                            Image(systemName: "checkmark").foregroundStyle(store.accent)
                        }
                    }
                }
                .accessibilityIdentifier("accent.system")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 36))], spacing: 12) {
                    ForEach(AccentColorPreset.all) { preset in
                        Button {
                            store.setAccentColor(.preset(preset.id))
                        } label: {
                            Circle()
                                .fill(preset.color)
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Circle()
                                        .stroke(store.accentColor == .preset(preset.id) ? Color.primary : Color.clear, lineWidth: 2)
                                )
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preset.name)
                        .accessibilityAddTraits(store.accentColor == .preset(preset.id) ? .isSelected : [])
                        .accessibilityIdentifier("accent.preset.\(preset.id)")
                    }
                }
                .padding(.vertical, 4)
                ColorPicker("Personnalisée", selection: Binding(
                    get: {
                        switch store.accentColor {
                        case .custom(let hex): return Color(hex: hex)
                        case .preset(let id): return AccentColorPreset.all.first(where: { $0.id == id })?.color ?? .primary
                        case .system: return Color(hex: 0x171717)
                        }
                    },
                    set: { store.setAccentColor(.custom($0.hexValue)) }
                ), supportsOpacity: false)
                .accessibilityIdentifier("accent.custom")
                Text(contrastLabel)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
            .listRowBackground(Palette.surface)
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.border)
            Section("Icône de l’app") {
                Button { showIconChoice = true } label: {
                    HStack(spacing: 14) {
                        Image(appliedIcon == "AppIconWhite" ? "RibbonWhite" : "RibbonDark")
                            .resizable().scaledToFit().frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .accessibilityHidden(true)
                        Text("Icône d'Eudes")
                        Spacer()
                        Text(appliedIcon == "AppIconWhite" ? "Blanche" : "Sombre")
                            .foregroundStyle(Palette.muted)
                    }
                }
                .accessibilityLabel("Changer l’icône d'Eudes")
                .accessibilityIdentifier("appearance.icon")
                .disabled(changingIcon || !UIApplication.shared.supportsAlternateIcons)
                if let iconError {
                    Text(iconError).font(.footnote).foregroundStyle(Palette.warningText)
                }
            }
            .listRowBackground(Palette.surface)
        }
        .confirmationDialog("Icône d'Eudes", isPresented: $showIconChoice, titleVisibility: .visible) {
            Button("Sombre") { changeIcon(nil) }
            Button("Blanche") { changeIcon("AppIconWhite") }
            Button("Annuler", role: .cancel) {}
        }
        .onAppear { appliedIcon = UIApplication.shared.alternateIconName }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { appliedIcon = UIApplication.shared.alternateIconName }
        }
    }

    private func changeIcon(_ name: String?) {
        guard !changingIcon, UIApplication.shared.supportsAlternateIcons,
              name != UIApplication.shared.alternateIconName else { return }
        changingIcon = true
        iconError = nil
        UIApplication.shared.setAlternateIconName(name) { error in
            Task { @MainActor in
                appliedIcon = UIApplication.shared.alternateIconName
                changingIcon = false
                if let error { iconError = "iOS a signalé un problème : " + error.localizedDescription + ". Le choix affiché correspond à l’état actuel du système." }
            }
        }
    }
}

private struct ConversationSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var confirmErase = false
    @State private var autoSortCoordinator: AutoSortCoordinator?

    var body: some View {
        SettingsForm {
            Section {
                Picker("Menu des conversations", selection: Binding(
                    get: { store.conversationMenuMode }, set: { store.setConversationMenuMode($0) }
                )) {
                    ForEach(ConversationMenuMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .accessibilityIdentifier("conversationMenu.mode")
            } header: { Text("Présentation") }
            footer: { Text(store.conversationMenuMode.explanation) }
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.border)
            Section {
                Toggle("Balayer pour une nouvelle conversation", isOn: $store.newConversationSwipeEnabled)
                    .accessibilityIdentifier("conversation.newConversationSwipe")
            } header: { Text("Nouvelle conversation") }
            footer: {
                Text("Dans les messages, balaie du bord droit vers le centre pour ouvrir une conversation vide. L’échange précédent reste dans l’historique. Le geste est inactif pendant une réponse.")
                if store.conversationMenuMode == .right {
                    Text("Quand ce geste est activé, utilise le bouton du menu pour ouvrir l’historique à droite.")
                }
            }
            .listRowBackground(Palette.surface)
            Section {
                Toggle("Ouvrir le clavier automatiquement", isOn: Binding(
                    get: { store.automaticKeyboard }, set: { store.setAutomaticKeyboard($0) }
                )).accessibilityIdentifier("keyboard.automatic")
            } header: { Text("Clavier des conversations") }
            footer: { Text("À l’entrée dans une conversation. Désactivé, touche le champ pour écrire. Ton brouillon reste conservé.") }
            .listRowBackground(Palette.surface)
            Section {
                Toggle("Correction et vérification orthographiques", isOn: Binding(
                    get: { store.spellCheckEnabled }, set: { store.setSpellCheckEnabled($0) }
                )).accessibilityIdentifier("keyboard.spellCheck")
            } header: { Text("Correcteur") }
            footer: { Text("Le clavier iOS souligne les fautes et peut corriger les mots automatiquement pendant la frappe, selon la langue et le clavier utilisés.") }
            .listRowBackground(Palette.surface)
            Section {
                Toggle("Compactage automatique du contexte", isOn: Binding(
                    get: { store.autoCompactContext }, set: { store.setAutoCompactContext($0) }
                ))
                .accessibilityIdentifier("context.autoCompact")
                LabeledContent("Alerte de contexte", value: "\(ContextUsage.warningPercent) %")
            } header: { Text("Contexte") }
            footer: {
                Text("Désactivé par défaut. Eudes ne résume jamais la conversation sans ton accord. À 80 %, un avertissement propose de compacter ; à 100 %, la réponse s’arrête avec une carte « Contexte plein » et le message envoyé reste dans la conversation.")
            }
            .listRowBackground(Palette.surface)
            Section("Historique") {
                Button("Effacer toutes les conversations", role: .destructive) { confirmErase = true }
            }
            .listRowBackground(Palette.surface)
            if let autoSort = autoSortCoordinator {
                AutoSortSettingsSection(coordinator: autoSort)
                    .listRowBackground(Palette.surface)
            }
        }
        .task {
            if autoSortCoordinator == nil {
                autoSortCoordinator = AutoSortCoordinator(store: store, makeClassifier: store.makeAutoSortClassifier)
            }
        }
        .alert("Effacer l’historique ?", isPresented: $confirmErase) {
            Button("Annuler", role: .cancel) {}
            Button("Tout effacer", role: .destructive) { store.eraseHistory() }
        } message: {
            Text("Toutes les conversations de cet iPhone seront supprimées. Les serveurs et leurs clés sont conservés.")
        }
    }
}

private struct AboutEudesSettingsView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                BrandMark(size: 72)
                VStack(spacing: 6) {
                    Text("Eudes").font(.title.bold())
                    Text("Ton IA, chez toi.").foregroundStyle(Palette.muted)
                    Text("Version \(AppRelease.displayVersion)")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
                Text("Conçu pour discuter simplement avec un modèle local. Connexion compatible OpenAI Chat Completions ou Responses ; pas de compte ni d’abonnement dans l’app.")
                    .font(.body)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.muted)
            }
            .padding(24)
            .padding(.top, 24)
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
        }
        .themedPanel()
    }
}

private struct WebSearchSettingsSection: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { store.webSearchMasterEnabled },
                set: { store.setWebSearchMasterEnabled($0) }
            )) {
                Text("Recherche Web")
            }
            .accessibilityIdentifier("webSearch.masterToggle")

            Picker("Chat", selection: Binding(
                get: { store.chatWebSearchMode },
                set: { store.setChatWebSearchMode($0) }
            )) {
                ForEach(ChatWebSearchMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.navigationLink)
            .disabled(!store.webSearchMasterEnabled)
            .accessibilityIdentifier("webSearch.chatMode")

            Picker("Vocal", selection: Binding(
                get: { store.voiceWebSearchMode },
                set: { store.setVoiceWebSearchMode($0) }
            )) {
                ForEach(VoiceWebSearchMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.navigationLink)
            .disabled(!store.webSearchMasterEnabled)
            .accessibilityIdentifier("webSearch.voiceMode")
        } footer: {
            Text("Désactivée, la recherche Internet est complètement coupée : aucune recherche, et le bouton globe disparaît du chat. Les recherches partent directement de l'iPhone vers DuckDuckGo, sans compte ni clé.")
        }
        .listRowBackground(Palette.surface)
        .listRowSeparatorTint(Palette.border)
    }
}

private struct WebToolBudgetSettingsSection: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        Section {
            WebToolBudgetEditor(limit: Binding(
                get: { store.webToolCallLimit },
                set: { store.setWebToolCallLimit($0) }
            ))
            .disabled(store.isGenerating || store.isPreparingSend)

            LabeledContent("À la limite", value: "Rédiger la réponse")
                .font(.subheadline)
        } header: {
            Text("Outils du modèle")
        } footer: {
            Text("Le compteur repart de zéro à chaque réponse. Ce réglage s’applique aux outils utilisés par le modèle.")
        }
        .listRowBackground(Palette.surface)
        .listRowSeparatorTint(Palette.border)
    }
}

private struct WebToolBudgetEditor: View {
    @Binding var limit: Int
    @State private var entry = ""
    @FocusState private var isFocused: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var valueFontSize = 44

    private var parsedEntry: Int? {
        guard let value = Int(entry.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Maximum d’appels par réponse")
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                WebToolBudgetStepButton(symbol: "minus", label: "Retirer dix appels", identifier: "webSearch.toolLimit.decrease") {
                    change(by: -10)
                }
                .disabled(limit <= 1)

                VStack(spacing: 4) {
                    TextField("100", text: Binding(
                        get: { entry },
                        set: { value in
                            entry = value
                            if let parsedEntry { limit = parsedEntry }
                        }
                    ))
                    .keyboardType(.numberPad)
                    .focused($isFocused)
                    .font(.system(size: valueFontSize, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Maximum d’appels par réponse")
                    .accessibilityIdentifier("webSearch.toolLimit")
                    .onSubmit { finishEditing() }
                    Text("appels maximum")
                        .font(.caption).foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)

                WebToolBudgetStepButton(symbol: "plus", label: "Ajouter dix appels", identifier: "webSearch.toolLimit.increase") {
                    change(by: 10)
                }
                .disabled(limit == Int.max)
            }
            .padding(.vertical, 6)
            if isFocused, !entry.isEmpty, parsedEntry == nil {
                Text("Saisis un nombre entier supérieur à zéro.")
                    .font(.caption).foregroundStyle(Palette.warningText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Recherches et lectures de pages partagent ce plafond. Le modèle peut s’arrêter dès qu’il a assez d’informations.")
                .font(.caption).foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .onAppear { entry = String(limit) }
        .onChange(of: limit) { _, value in
            if !isFocused { entry = String(value) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { finishEditing() }
        }
        .onDisappear { finishEditing() }
        .toolbar {
            if isFocused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Terminé") { isFocused = false }
                }
            }
        }
    }

    private func finishEditing() {
        if let parsedEntry { limit = parsedEntry }
        entry = String(limit)
    }

    private func change(by delta: Int) {
        let value = (parsedEntry ?? limit).addingReportingOverflow(delta)
        limit = value.overflow ? Int.max : max(1, value.partialValue)
        entry = String(limit)
    }
}

private struct WebToolBudgetStepButton: View {
    let symbol: String
    let label: LocalizedStringResource
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body)
                .frame(width: 44, height: 44)
                .background(Palette.background, in: Circle())
                .overlay(Circle().stroke(Palette.border, lineWidth: Palette.separatorWidth))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
    }
}

private struct DiagnosticsSettingsView: View {
    @StateObject private var log = DiagnosticLog.shared
    @StateObject private var report = LocalEngineReport.shared
    @State private var copied = false
    @State private var filter: DiagnosticCategory?
    @AppStorage(LocalEngineDiagnostics.traceKey) private var traceEngine = false

    private var visibleEntries: [DiagnosticEntry] {
        let entries = filter.map { category in log.entries.filter { $0.category == category } } ?? log.entries
        return Array(entries.reversed())
    }

    private var categories: [DiagnosticCategory] {
        DiagnosticCategory.allCases.filter { category in
            log.entries.contains { $0.category == category }
        }
    }

    var body: some View {
        SettingsForm {
            Section {
                if let generation = report.generation {
                    LabeledContent("Modèle", value: generation.modelTitle)
                    LabeledContent("Décodage", value: String(format: "%.1f tok/s", generation.decodeRate))
                    LabeledContent("Prefill", value: String(format: "%.0f tok/s en %.1f s",
                                                             generation.prefillRate, generation.prefillSeconds))
                    LabeledContent("Cache de prompt", value: generation.cachedTokens > 0
                                   ? "\(generation.cachedTokens) tokens réutilisés"
                                   : "aucun")
                    LabeledContent("Dernière réponse", value: String(format: "%d tokens en %.1f s",
                                                                     generation.answerTokens, generation.decodeSeconds))
                    LabeledContent("Téléphone", value: generation.lowPower
                                   ? "\(generation.thermal) · économie d’énergie"
                                   : generation.thermal)
                } else {
                    Text("Aucune réponse du modèle local depuis l’ouverture de l’app.")
                        .foregroundStyle(.secondary)
                }
                if let verification = report.verification {
                    LabeledContent("Vérification d’empreinte",
                                   value: String(format: "%.2f s%@", verification.seconds,
                                                 verification.reused ? " (cache)" : " (hachage)"))
                }
                Toggle("Tracer chaque génération", isOn: $traceEngine)
            } header: {
                Text("Moteur local")
            } footer: {
                Text(traceEngine
                     ? "Chaque réponse écrit ses mesures dans le journal ci-dessous."
                     : "Le journal ne retient que les mesures anormales : décodage lent, téléphone chaud ou mode économie d’énergie.")
            }
            if !log.entries.isEmpty {
                Section {
                    Picker("Catégorie", selection: $filter) {
                        Text("Toutes les catégories").tag(DiagnosticCategory?.none)
                        ForEach(categories) { category in
                            Text(category.label).tag(DiagnosticCategory?.some(category))
                        }
                    }
                }
            }

            Section {
                ForEach(DefenseEvent.allCases) { event in
                    LabeledContent(event.title, value: "\(log.defenseCounts[event] ?? 0)")
                }
            } header: {
                Text("Rejets défensifs")
            } footer: {
                Text("Compteurs cumulés depuis l’ouverture de l’app : marqueurs réservés, recopies de données internes et actions hors whitelist. "
                    + "Aucun contenu rejeté n’est conservé ni envoyé.")
            }

            Section {
                if visibleEntries.isEmpty {
                    Text(log.entries.isEmpty ? "Aucun événement enregistré."
                        : "Aucun événement pour cette catégorie.")
                        .foregroundStyle(Palette.muted)
                } else {
                    ForEach(visibleEntries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(entry.category.label.uppercased())
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Palette.muted)
                                if entry.repeatCount > 1 {
                                    Text("×\(entry.repeatCount)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Palette.muted)
                                }
                                Spacer()
                                Text(entry.level.label)
                                    .font(.caption2)
                                    .foregroundStyle(levelColor(entry.level))
                            }
                            Text(entry.message)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if let detail = entry.detail, detail != entry.message {
                                Text(detail)
                                    .font(.caption2)
                                    .foregroundStyle(Palette.muted)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            } header: {
                Text("Événements récents")
            } footer: {
                Text("Ces journaux restent sur cet iPhone et ne sont jamais envoyés. "
                    + "\(log.entries.count) entrée(s) en mémoire ; le journal se vide à la fermeture de l’app.")
            }

            Section {
                Button(copied ? "Journal copié" : "Copier le journal") {
                    UIPasteboard.general.string = log.text()
                    copied = true
                }
                .disabled(visibleEntries.isEmpty)
                ShareLink(item: log.text()) {
                    Text("Partager le journal")
                }
                .disabled(log.entries.isEmpty)
                Button("Effacer", role: .destructive) { log.clear() }
                    .disabled(log.entries.isEmpty)
            }
        }
        .onDisappear { copied = false }
    }

    private func levelColor(_ level: DiagnosticLevel) -> Color {
        switch level {
        case .info: return Palette.muted
        case .warning: return Palette.ink
        case .error: return Palette.warningText
        }
    }
}


private struct PrivacySettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showMemoryTokenAlert = false

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Verrouillage biométrique", isOn: Binding(
                    get: { store.appLockEnabled }, set: { store.setAppLockEnabled($0) }
                )).accessibilityIdentifier("privacy.appLock")
                Toggle("Verrouiller aussi au retour de l'arrière-plan", isOn: Binding(
                    get: { store.appLockOnBackground }, set: { store.setAppLockOnBackground($0) }
                ))
                .disabled(!store.appLockEnabled)
                .accessibilityIdentifier("privacy.appLockBackground")
            } header: { Text("Verrouillage") }
            footer: {
                Text("Face ID ou Touch ID au lancement de l'app. Désactivé par défaut ; le code de l'iPhone reste le repli. Sans authentification réussie, aucun contenu de conversation n'est visible.")
            }
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.border)
            Section {
                Toggle("Mémoire long terme", isOn: Binding(
                    get: { store.memoryEnabled },
                    set: { newValue in
                        store.setMemoryEnabled(newValue)
                        if newValue && !store.hasSeenMemoryTokenWarning {
                            showMemoryTokenAlert = true
                        }
                    }
                ))
                .accessibilityIdentifier("privacy.memoryLongTerm")
                .memoryTokenWarning(showAlert: $showMemoryTokenAlert)

                if store.memoryEnabled {
                    HStack(spacing: 11) {
                        Image(systemName: "brain")
                            .font(.title3)
                            .frame(width: 22)
                            .foregroundStyle(Palette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Conso de tokens")
                                .font(.body)
                            Text("+~80–150 tokens par conversation selon le nombre de faits mémorisés (\(store.memoryFactCount) fait\(store.memoryFactCount > 1 ? "s" : "") actuellement). Sur un serveur distant payant, cela représente un coût légèrement supérieur.")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .accessibilityIdentifier("privacy.memoryTokenWarning")

                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.memoryExtractionStatusText)
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                        if store.isExtractingMemory {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Extraction locale en cours…")
                                    .font(.caption)
                            }
                        }
                        if let error = store.memoryExtractionError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(Palette.warningText)
                        }
                    }
                    .accessibilityIdentifier("privacy.memoryExtractionStatus")
                }
            } header: { Text("Mémoire long terme") }
            footer: {
                Text("Les faits sont extraits sur cet iPhone lors de la création d’un nouveau fil ou du changement de conversation, puis injectés dans les nouvelles lorsqu’ils sont pertinents pour la question. Un embedding manquant est recalculé localement, avec un repli lexical puis, si nécessaire, un classement local borné lors de l’envoi. Ce classement peut ajouter de la latence et consommer des tokens sur l’iPhone. Aucun client réseau ni téléchargement automatique n’est utilisé pour l’extraction ou le classement. Stockage local dans EudesPrivate/memory.json, exclu des sauvegardes. OFF = aucune extraction, aucune injection, icône masquée partout. Mode éphémère : aucune extraction ni injection.")
            }
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.border)
            Section {
                HStack(spacing: 11) {
                    Image(systemName: "eye.slash")
                        .font(.title3)
                        .frame(width: 22)
                        .foregroundStyle(Palette.muted)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Protection des données à l'écran")
                            .font(.body)
                        Text("Toujours active : l'aperçu est masqué dans le sélecteur d'applications quand l'app est inactive.")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                }
                .accessibilityIdentifier("privacy.screenProtectionInfo")
            } header: { Text("Affichage") }
            footer: { Text("Ce masquage est intégré au système et indépendant du verrouillage biométrique.") }
            .listRowBackground(Palette.surface)
        }
    }
}

