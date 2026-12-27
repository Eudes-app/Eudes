import SwiftUI
import AVFoundation

struct VoiceInstructionSettingsSection: View {
    @EnvironmentObject private var store: AppStore

    private var usesDefaultInstruction: Bool {
        store.voiceResponseInstruction == VoiceResponseInstruction.defaultText
    }

    var body: some View {
        Section {
            NavigationLink {
                VoiceInstructionEditorView(instruction: store.voiceResponseInstruction)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.text.bubble.right")
                        .font(.title3)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Instruction vocale")
                        if usesDefaultInstruction {
                            Text("Réponses très brèves, sans emojis")
                                .font(.footnote)
                                .foregroundStyle(Palette.muted)
                        } else {
                            Text("Instruction personnalisée")
                                .font(.footnote)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
            }
            .accessibilityIdentifier("voice.instruction.settings")
        } header: {
            Text("RÉPONSES VOCALES")
        } footer: {
            Text("Une instruction personnalisable, utilisée uniquement en mode vocal.")
        }
        .listRowBackground(Palette.surface)
        .listRowSeparatorTint(Palette.border)
    }
}

private struct VoiceInstructionEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @FocusState private var editorFocused: Bool

    init(instruction: String) {
        _draft = State(initialValue: VoiceResponseInstruction.effectiveText(instruction))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VoiceInstructionEditorHeader()
                VoiceInstructionEditorField(draft: $draft, focused: $editorFocused)
                VoiceInstructionEditorActions(draft: $draft)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .navigationTitle("Instruction vocale")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarAccessibilityName("Instruction vocale")
        .toolbarBackground(Palette.background, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            Button("Enregistrer") {
                editorFocused = false
                store.setVoiceResponseInstruction(draft)
                dismiss()
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("voice.instruction.save")
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
            .background(Palette.background)
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Masquer le clavier", systemImage: "keyboard.chevron.compact.down") {
                    editorFocused = false
                }
                .labelStyle(.iconOnly)
            }
        }
        .accessibilityIdentifier("voice.instruction.editor")
    }
}

private struct VoiceInstructionEditorHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Des réponses faites pour l’oral.")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Cette instruction s’applique uniquement aux échanges vocaux.")
                .foregroundStyle(Palette.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct VoiceInstructionEditorField: View {
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    @ScaledMetric(relativeTo: .body) private var editorHeight = 360.0

    private var usesDefaultInstruction: Bool {
        VoiceResponseInstruction.effectiveText(draft) == VoiceResponseInstruction.defaultText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("INSTRUCTION")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 12)
                if usesDefaultInstruction {
                    Text("Par défaut")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Palette.surface, in: Capsule())
                }
            }
            TextEditor(text: $draft)
                .font(.body)
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .focused(focused)
                .frame(minHeight: editorHeight)
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("Instruction vocale")
                .accessibilityHint("Modifie le texte puis touche Enregistrer pour l’appliquer au mode vocal.")
                .accessibilityIdentifier("voice.instruction.text")
        }
    }
}

private struct VoiceInstructionEditorActions: View {
    @Binding var draft: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("L’instruction par défaut est en anglais. Elle demande de répondre dans la langue de ta demande.")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                draft = VoiceResponseInstruction.defaultText
            } label: {
                Label("Rétablir l’instruction par défaut", systemImage: "arrow.counterclockwise")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(draft == VoiceResponseInstruction.defaultText)
            .accessibilityIdentifier("voice.instruction.reset")
        }
    }
}

struct VoiceModelSettingsSection: View {
    @EnvironmentObject private var store: AppStore
    private let apple = AppleSpeechModelManager.shared
    private let pocket = PocketTTSModelManager.shared
    @AppStorage(SpeechOutputEngine.preferenceKey) private var speechEngine = SpeechOutputEngine.system
    @AppStorage("voice.reply.identifier") private var voiceIdentifier = ""
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var checkingApple = true
    @State private var showSiriInformation = false
    @State private var showDownloadConfirmation = false
    @State private var showCellularConfirmation = false
    @State private var showLegacyRemoval = false
    @State private var legacyRemovalError: String?
    @AppStorage(BackgroundVoiceSession.lastErrorKey) private var backgroundVoiceError = ""
    private let backgroundSession = BackgroundVoiceSession.shared
    @Environment(\.scenePhase) private var scenePhase

    private var selectedVoiceTitle: String {
        guard !voiceIdentifier.isEmpty else { return "Par défaut" }
        return voices.first { $0.identifier == voiceIdentifier }?.name ?? "Indisponible"
    }

    private func refreshVoices() {
        voices = VoiceChoiceSettingsView.frenchVoices()
    }

    private var controlsBusy: Bool {
        apple.isPreparing || apple.isTranscribing || pocket.isDownloading
            || backgroundSession.isRunning || store.voiceAssistantRequested
    }

    private var appleStatus: LocalizedStringKey {
        if apple.isPreparing { return "Préparation…" }
        if checkingApple { return "Vérification…" }
        if !apple.isAvailable { return "Indisponible" }
        return apple.isReady ? "Modèle disponible" : "À préparer"
    }

    private var pocketStatus: LocalizedStringKey {
        if pocket.isDownloading { return "Téléchargement…" }
        return pocket.isDownloaded ? "Téléchargé" : "Non téléchargé"
    }

    var body: some View {
        Section {
            LabeledContent("Transcription") {
                Text("Apple · local").foregroundStyle(Palette.muted)
            }
            .accessibilityIdentifier("voice.transcription.engine")
            LabeledContent("Apple") {
                Text(appleStatus).foregroundStyle(Palette.muted)
            }
            .accessibilityIdentifier("voice.apple.status")
            if !checkingApple && apple.isAvailable && !apple.isReady {
                Text("Ouvre l’assistant vocal dans Eudes une première fois pour préparer la transcription avant de l’utiliser avec Siri.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            if let message = apple.errorMessage {
                Text(message).font(.footnote).foregroundStyle(Palette.muted)
                    .accessibilityIdentifier("voice.apple.message")
            }
            HStack {
                Toggle("Siri, écran verrouillé", isOn: Binding(
                    get: { store.siriWhileLockedEnabled },
                    set: { store.setSiriWhileLocked($0) }
                ))
                .accessibilityIdentifier("voice.siri.locked")
                Button {
                    showSiriInformation = true
                } label: {
                    Image(systemName: "info.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Informations sur Siri et l’écran verrouillé")
                .accessibilityIdentifier("voice.siri.info")
            }
            .alert("Siri, écran verrouillé", isPresented: $showSiriInformation) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Dis « Siri, parler à Eudes mains libres » pour discuter sans ouvrir l’écran d'Eudes, même écran verrouillé si cette option est activée. « Siri, ouvre l’assistant vocal Eudes » démarre également cette même session mains libres. Touche l’activité pour afficher l’interface et utiliser les actions sur l’iPhone, après déverrouillage si nécessaire. Une activité affiche l’écoute mains libres et permet de l’arrêter. Le serveur, sa clé et les échanges en attente restent accessibles après le premier déverrouillage. Le fonctionnement dans CarPlay reste à vérifier.")
            }
            if let error = store.siriConfigurationError {
                Text(error).font(.footnote).foregroundStyle(Palette.warningText)
                    .accessibilityIdentifier("voice.siri.error")
            }
            if !backgroundVoiceError.isEmpty {
                Text(backgroundVoiceError).font(.footnote).foregroundStyle(Palette.warningText)
                    .accessibilityIdentifier("voice.background.error")
            }
            if backgroundSession.isRunning {
                Button("Arrêter l’assistant vocal", systemImage: "stop.circle") {
                    Task { await backgroundSession.stop() }
                }
                .accessibilityIdentifier("voice.background.stop")
                Text("Arrête l’assistant vocal avant de changer de voix.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }

            Picker("Synthèse vocale", selection: $speechEngine) {
                ForEach(SpeechOutputEngine.allCases) { engine in
                    Text(engine.title).tag(engine)
                }
            }
            .accessibilityIdentifier("voice.speech.engine")
            .onChange(of: speechEngine) { _, _ in
                backgroundVoiceError = ""
            }

            if speechEngine == .pocketTTS {
                Picker("Modèle PocketTTS", selection: Binding(
                    get: { pocket.variant },
                    set: { pocket.selectVariant($0) }
                )) {
                    ForEach(PocketTTSVariant.allCases) { variant in
                        Text(variant.title).tag(variant)
                    }
                }
                .disabled(controlsBusy)
                .accessibilityIdentifier("voice.pocket.variant")
                LabeledContent("PocketTTS") {
                    Text(pocketStatus).foregroundStyle(Palette.muted)
                }
                .accessibilityIdentifier("voice.pocket.status")
                if pocket.isDownloading {
                    VStack(spacing: 8) {
                        ModelDownloadProgressView(stage: pocket.downloadStage)
                            .accessibilityIdentifier("voice.pocket.downloadProgress")
                        Button("Annuler le téléchargement") { pocket.cancelDownload() }
                            .disabled(pocket.downloadStage == .cancelling)
                    }
                } else if pocket.isDownloaded {
                    NavigationLink {
                        PocketTTSSettingsView()
                    } label: {
                        HStack {
                            Label("Voix PocketTTS", systemImage: "waveform")
                            Spacer()
                            Text((pocket.availableVoices.first { $0.id == PocketTTSVoices.selected().id } ?? pocket.availableVoices.first { $0.id == PocketTTSVoices.defaultID })?.displayName ?? "Estelle")
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    .accessibilityIdentifier("voice.pocket.settings")
                } else {
                    Button {
                        showDownloadConfirmation = true
                    } label: {
                        Label("Télécharger PocketTTS · environ \(pocket.estimatedDownloadMegabytes) Mo", systemImage: "arrow.down.circle")
                    }
                    .disabled(controlsBusy)
                    .accessibilityIdentifier("voice.pocket.download")
                }
                if pocket.hasLegacyModel {
                    Button("Supprimer l’ancien modèle ONNX") { showLegacyRemoval = true }
                        .disabled(controlsBusy)
                        .accessibilityIdentifier("voice.pocket.removeLegacy")
                }
                if let legacyRemovalError {
                    Text(legacyRemovalError).font(.footnote).foregroundStyle(Palette.warningText)
                }
                if let error = pocket.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(Palette.warningText)
                        .accessibilityIdentifier("voice.pocket.error")
                }
                Text("PocketTTS lit tes réponses en français sur cet iPhone. Le modèle n’est téléchargé qu’après ton accord, puis fonctionne hors ligne.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            } else {
                NavigationLink {
                    VoiceChoiceSettingsView()
                } label: {
                    HStack {
                        Label("Voix de l’assistant", systemImage: "speaker.wave.2")
                        Spacer()
                        Text(selectedVoiceTitle)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .accessibilityIdentifier("voice.output.settings")
            }
        } header: {
            Text("Assistant vocal")
        } footer: {
            Text("Apple transcrit ta voix sur cet iPhone. Seul le texte est transmis au modèle de conversation choisi s’il est distant. Pour la lecture, choisis les voix système iOS ou le modèle local PocketTTS.")
        }
        .listRowBackground(Palette.surface)
        .listRowSeparatorTint(Palette.border)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            refreshVoices()
            checkingApple = true
            await apple.refreshAvailability()
            checkingApple = false
        }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
            refreshVoices()
        }
        .alert("Télécharger PocketTTS ?", isPresented: $showDownloadConfirmation) {
            Button("Annuler", role: .cancel) {}
            Button("Télécharger") {
                Task { @MainActor in
                    if NetworkMonitor.requiresCellularConfirmation(usesCellular: await NetworkMonitor.usesCellular()) {
                        showCellularConfirmation = true
                    } else {
                        await pocket.download()
                    }
                }
            }
        } message: {
            Text("Le modèle PocketTTS et ses voix (environ \(pocket.estimatedDownloadMegabytes) Mo) seront téléchargés depuis Hugging Face, puis utilisés hors ligne sur cet iPhone.")
        }
        .alert("Supprimer l’ancien modèle ?", isPresented: $showLegacyRemoval) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) {
                do { try pocket.removeLegacyModel(); legacyRemovalError = nil }
                catch { legacyRemovalError = "Impossible de supprimer l’ancien modèle : " + error.localizedDescription }
            }
        } message: {
            Text("Le modèle Core ML et tes conversations seront conservés.")
        }
        .alert("Utiliser les données cellulaires ?", isPresented: $showCellularConfirmation) {
            Button("Annuler", role: .cancel) {}
            Button("Télécharger en cellulaire") {
                Task { @MainActor in await pocket.download() }
            }
        } message: {
            Text("Tu es connecté en données cellulaires. Ce téléchargement d’environ \(pocket.estimatedDownloadMegabytes) Mo peut être facturé par ton opérateur.")
        }
    }


}

/// Chooses among installed system voices; audio preview never changes selection.
@MainActor
private struct VoiceChoiceSettingsView: View {
    @AppStorage("voice.reply.identifier") private var voiceIdentifier = ""
    @AppStorage("voice.reply.rate") private var rate = Double(AVSpeechUtteranceDefaultSpeechRate)
    @Environment(\.scenePhase) private var scenePhase
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var synthesizer = Self.makePreviewSynthesizer()

    private static func makePreviewSynthesizer() -> AVSpeechSynthesizer {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.usesApplicationAudioSession = false
        return synthesizer
    }

    static func frenchVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.lowercased().hasPrefix("fr-") || $0.language.lowercased() == "fr" }
            .sorted {
                let comparison = $0.name.localizedStandardCompare($1.name)
                return comparison == .orderedSame ? $0.identifier < $1.identifier : comparison == .orderedAscending
            }
    }

    private var selectedVoiceUnavailable: Bool {
        !voiceIdentifier.isEmpty && !voices.contains { $0.identifier == voiceIdentifier }
    }

    var body: some View {
        Form {
            Section {
                choiceRow(identifier: "", title: "Par défaut", detail: "Voix française automatique")
                ForEach(voices, id: \.identifier) { voice in
                    choiceRow(identifier: voice.identifier, title: voice.name, detail: voiceDetail(voice))
                }
            } header: {
                Text("Choisis une voix")
            } footer: {
                Text("Voix françaises disponibles sur cet iPhone. Pour en ajouter, consulte les réglages d’accessibilité d’iOS.")
            }
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.border)

            if selectedVoiceUnavailable {
                Section {
                    Text("La voix choisie n’est plus disponible. La voix par défaut sera utilisée ; tu peux en choisir une autre.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
                .listRowBackground(Palette.surface)
            }

            Section {
                HStack {
                    Text("Vitesse de la voix")
                    Spacer()
                    Text(rate == Double(AVSpeechUtteranceDefaultSpeechRate) ? "Normale" : (rate / Double(AVSpeechUtteranceDefaultSpeechRate)).formatted(.percent.precision(.fractionLength(0))))
                        .foregroundStyle(Palette.muted)
                }
                Slider(value: $rate, in: 0.35...0.6, step: 0.01)
                    .accessibilityLabel("Vitesse de la voix")
                    .accessibilityIdentifier("voice.output.rate")
                Button("Rétablir la vitesse normale") {
                    rate = Double(AVSpeechUtteranceDefaultSpeechRate)
                }
            }
            .listRowBackground(Palette.surface)
            .listRowSeparatorTint(Palette.border)
        }
        .scrollContentBackground(.hidden)
        .themedPanel()
        .navigationTitle("Voix de l’assistant")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarAccessibilityName("Voix de l’assistant")
        .onAppear { voices = Self.frenchVoices() }
        .onReceive(NotificationCenter.default.publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)) { _ in
            voices = Self.frenchVoices()
        }
        .onDisappear { synthesizer.stopSpeaking(at: .immediate) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { voices = Self.frenchVoices() }
            else { synthesizer.stopSpeaking(at: .immediate) }
        }
    }

    private func voiceDetail(_ voice: AVSpeechSynthesisVoice) -> String {
        let quality: String
        switch voice.quality {
        case .premium: quality = "Premium"
        case .enhanced: quality = "Améliorée"
        default: quality = "Standard"
        }
        return "\(voice.language) · \(quality)"
    }

    private func choiceRow(identifier: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Button {
                synthesizer.stopSpeaking(at: .immediate)
                voiceIdentifier = identifier
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).foregroundStyle(Palette.ink)
                        Text(detail).font(.caption).foregroundStyle(Palette.muted)
                    }
                    Spacer()
                    if voiceIdentifier == identifier || (identifier.isEmpty && selectedVoiceUnavailable) {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Palette.ink)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(voiceIdentifier == identifier || (identifier.isEmpty && selectedVoiceUnavailable) ? "Sélectionnée" : "")
            .accessibilityIdentifier(identifier.isEmpty ? "voice.output.default" : "voice.output.choice.\(identifier)")

            Button {
                synthesizer.stopSpeaking(at: .immediate)
                let utterance = VoiceOutputSettings.makeUtterance(
                    text: "Bonjour, je suis ton assistante Eudes. Comment puis-je t’aider ?",
                    voiceIdentifier: identifier,
                    rate: rate
                )
                synthesizer.speak(utterance)
            } label: {
                Image(systemName: "play.fill")
                    .frame(width: 44, height: 44)
                    .background(Palette.surface, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Écouter la voix \(title)")
        }
    }
}

/// Shared progress view for on-demand model downloads in settings.
struct PocketTTSSettingsView: View {
    private let manager = PocketTTSModelManager.shared
    @AppStorage(PocketTTSVoices.preferenceKey) private var selectedVoiceID = PocketTTSVoices.defaultID
    @State private var confirmRemoval = false
    @State private var confirmLegacyRemoval = false
    @State private var removalError: String?
    @State private var previewError: String?
    @State private var voiceSelectionChanged = false
    @State private var previewTask: Task<Void, Never>?
    @State private var previewingVoiceID: String?
    @AppStorage(SpeechOutputEngine.preferenceKey) private var speechEngine = SpeechOutputEngine.system.rawValue

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    Image(systemName: "waveform.circle")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 110, height: 110)
                        .background(Palette.surface, in: Circle())
                    Text("PocketTTS")
                        .font(.title.bold())
                    Text("Synthèse vocale en français sur cet iPhone")
                        .foregroundStyle(Palette.muted)
                }
                .padding(.top, 20)

                if voiceSelectionChanged {
                    Text("La voix précédemment sélectionnée n’est pas disponible avec ce modèle. Estelle est sélectionnée.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }

                if manager.isDownloading {
                    VStack(spacing: 12) {
                        ModelDownloadProgressView(stage: manager.downloadStage)
                            .accessibilityIdentifier("voice.model.downloadProgress")
                        Button("Annuler le téléchargement") { manager.cancelDownload() }
                            .disabled(manager.downloadStage == .cancelling)
                    }
                } else if manager.isDownloaded {
                    Label("Modèle téléchargé", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Palette.ink)
                        .accessibilityIdentifier("voice.model.downloaded")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Voix disponibles (\(manager.availableVoices.count))")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Palette.ink)
                        Text("Seules les voix à licence compatible avec un usage commercial (CC0 ou CC-BY-4.0) sont proposées.")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    ForEach(manager.availableVoices) { voice in
                        HStack(spacing: 12) {
                            Button {
                                selectedVoiceID = voice.id
                            } label: {
                                HStack {
                                    Text(voice.displayName).foregroundStyle(Palette.ink)
                                    Spacer()
                                    if selectedVoiceID == voice.id {
                                        Image(systemName: "checkmark").foregroundStyle(Palette.ink)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("voice.pocket.choice.\(voice.id)")
                            Button {
                                previewError = nil
                                previewingVoiceID = voice.id
                                previewTask = Task { @MainActor in
                                    defer { previewingVoiceID = nil; previewTask = nil }
                                    do { try await manager.preview(voice) }
                                    catch is CancellationError { }
                                    catch { if !Task.isCancelled { previewError = error.localizedDescription } }
                                }
                            } label: {
                                Image(systemName: previewingVoiceID == voice.id ? "hourglass" : "play.fill")
                                    .frame(width: 44, height: 44)
                                    .background(Palette.surface, in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Écouter la voix \(voice.displayName)")
                            .disabled(previewingVoiceID != nil)
                        }
                    }
                    Button("Supprimer le modèle", role: .destructive) { confirmRemoval = true }
                        .accessibilityIdentifier("voice.model.remove")
                } else {
                    Text("Le modèle sera proposé au téléchargement depuis les réglages de l’assistant vocal.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }

                if manager.hasLegacyModel {
                    Button("Supprimer l’ancien modèle ONNX") { confirmLegacyRemoval = true }
                        .disabled(manager.isDownloading)
                        .accessibilityIdentifier("voice.model.removeLegacy")
                    Text("L’ancien modèle téléchargé est conservé jusqu’à sa suppression.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }

                if let message = manager.errorMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Palette.warningText)
                        .accessibilityIdentifier("voice.model.error")
                }
                if let removalError {
                    Text(removalError)
                        .font(.footnote)
                        .foregroundStyle(Palette.warningText)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Crédits et licences")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text("PocketTTS par Kyutai (CC-BY-4.0) — attribution requise dans l’app.")
                    Link("Modèle PocketTTS et licence CC-BY-4.0", destination: URL(string: "https://huggingface.co/kyutai/pocket-tts")!)
                    Text("Moteur Core ML d'Eudes ; composants adaptés de FluidAudio (Apache-2.0) ; voix Kyutai (CC0, CC-BY-4.0).")
                    if manager.variant == .french6 {
                        Link("Conversion Core ML française par Line of Flight", destination: URL(string: "https://huggingface.co/lineofflight/pocket-tts-coreml")!)
                    }
                    Link("Composants libres et attribution", destination: URL(string: "https://github.com/FluidInference/FluidAudio")!)
                    Link("Voix de référence Kyutai", destination: URL(string: "https://huggingface.co/kyutai/tts-voices")!)
                }
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .accessibilityIdentifier("voice.model.credits")

                VStack(alignment: .leading, spacing: 8) {
                    Text("Licence de l’application")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.ink)
                    Text("Eudes est un logiciel libre distribué sous GNU GPL v3, avec une permission supplémentaire autorisant une distribution par les magasins d’applications. Le texte complet accompagne l’application et le code source correspondant est publié.")
                    Link("Texte de la licence (GPL v3)", destination: URL(string: "https://github.com/Eudes-app/Eudes/blob/main/LICENSE")!)
                    Link("Permission supplémentaire (section 7)", destination: URL(string: "https://github.com/Eudes-app/Eudes/blob/main/LICENSE-EXCEPTIONS.md")!)
                    Link("Code source d’Eudes", destination: URL(string: "https://github.com/Eudes-app/Eudes")!)
                }
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
                .accessibilityIdentifier("app.license")
            }
            .padding(20)
            .frame(maxWidth: 500)
            .frame(maxWidth: .infinity)
        }
        .themedPanel()
        .navigationTitle("PocketTTS")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarAccessibilityName("PocketTTS")
        .onAppear {
            if !manager.availableVoices.contains(where: { $0.id == selectedVoiceID }) {
                selectedVoiceID = PocketTTSVoices.defaultID
                voiceSelectionChanged = true
            }
        }
        .onDisappear {
            previewTask?.cancel()
            manager.cancelSpeak()
        }
        .alert("Aperçu indisponible", isPresented: Binding(
            get: { previewError != nil },
            set: { if !$0 { previewError = nil } }
        )) {
            Button("Utiliser les voix iOS") { speechEngine = SpeechOutputEngine.system.rawValue }
            Button("Fermer", role: .cancel) { previewError = nil }
        } message: {
            Text(previewError ?? "")
        }
        .alert("Supprimer l’ancien modèle ?", isPresented: $confirmLegacyRemoval) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) {
                do { try manager.removeLegacyModel(); removalError = nil }
                catch { removalError = "Impossible de supprimer l’ancien modèle : " + error.localizedDescription }
            }
        } message: {
            Text("Le modèle Core ML et tes conversations seront conservés.")
        }
        .alert("Supprimer le modèle PocketTTS ?", isPresented: $confirmRemoval) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) {
                do {
                    try manager.removeModel()
                    removalError = nil
                } catch {
                    removalError = "Impossible de supprimer le modèle : " + error.localizedDescription
                }
            }
        } message: {
            Text("Il faudra le télécharger à nouveau pour utiliser PocketTTS.")
        }
    }
}


