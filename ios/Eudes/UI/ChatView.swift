import SwiftUI
import CryptoKit
import Foundation
import PhotosUI
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var showAddServer: Bool
    @Binding var showConnection: Bool
    var topControlsHeight: CGFloat = 0
    var covered = false
    var openHistory: () -> Void = {}
    var openModels: () -> Void = {}
    @State private var showCreatePersona = false
    @State private var pendingEntryFocus = true
    @State private var showKeyboardIntroduction = false
    @State private var isImprovingPrompt = false
    @State private var improvementOriginal: String?
    @State private var improvementResult: String?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var showLibraryImporter = false
    @State private var showLibraryPicker = false
    @State private var showCamera = false
    @State private var importingDocuments = false
    @State private var documentPreview: DocumentAttachment?
    @State private var attachmentExplanation: String?
    @State private var showContextSummary = false
    @State private var showTransparency = false
    @State private var editingSummary = ""
    @State private var summaryConversationID: UUID?
    @State private var showContextDetails = false
    @State private var contextCount: Int?
    @State private var countedKey: String?
    @State private var allocatedLocalContext: Int?
    @State private var contextWarningDismissed = false
    @State private var showAutoCompactOffer = false

    @State private var branchSheetMessageID: UUID?
    @State private var branchTitle = "Nouvelle conversation"
    @State private var branchLastMessage = ""
    @State private var showBranchSheet = false

    @State private var showPasteHelp = false
    @State private var showMemorySheet = false
    @State private var importingImages = false
    @StateObject private var clipboardPreview = ClipboardImagePreview()
    @State private var followsLatest = true
    @State private var isAtTop = true
    @State private var highlightedMessageID: UUID?
    @State private var replayHighlightNonce = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorContrast
    @State private var composerFocused = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection

    /// Le brouillon texte vit dans AppStore pour survivre aux changements de conversation.
    private var draft: String {
        get { store.composerDraft }
        nonmutating set { store.composerDraft = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 0) {
                    conversationContent
                        .simultaneousGesture(conversationEdgeGesture(width: geometry.size.width))
                        .frame(maxHeight: .infinity)
                    ScrollView {
                        composer.fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxHeight: geometry.size.height * 0.65)
                    .accessibilityIdentifier("composer.accessibleScroll")
                }
            } else {
                conversationContent
                    .simultaneousGesture(conversationEdgeGesture(width: geometry.size.width))
                    .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            }
        }
        .task(id: store.connectionIdentity + String(composerFocused) + String(describing: scenePhase)) {
            guard scenePhase == .active, !store.connectionIdentity.isEmpty else { return }
            repeat {
                if !store.isGenerating && !store.isPreparingSend { _ = await store.checkConnection() }
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            } while composerFocused && !Task.isCancelled
        }
        .task(id: contextKey + "|voice:" + String(store.voiceAssistantRequested)) {
            guard !store.voiceAssistantRequested else { return }
            let key = contextKey
            contextCount = nil; countedKey = nil
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            let count = await store.countContext(text: draft)
            guard !Task.isCancelled, contextKey == key else { return }
            contextCount = count; countedKey = key
        }
        .alert("Activer le compactage automatique ?", isPresented: $showAutoCompactOffer) {
            Button("Pas maintenant", role: .cancel) { }
            Button("Activer") { store.setAutoCompactContext(true) }
        } message: {
            Text("À 80 % du contexte, Eudes résumera les anciens échanges avec le même modèle avant d’envoyer. La conversation complète restera visible. Tu pourras le désactiver dans Réglages › Conversations.")
        }
        .sheet(isPresented: $showContextSummary) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Ce résumé est envoyé avec les échanges récents. Tu peux le modifier.").foregroundStyle(.secondary)
                    TextEditor(text: $editingSummary).frame(minHeight: 220)
                    Text("Les anciens échanges restent dans la conversation.").font(.footnote).foregroundStyle(.secondary)
                }.padding().navigationTitle("Résumé du contexte").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Annuler") { showContextSummary = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") {
                            if let id = summaryConversationID { store.saveContextSummary(editingSummary, conversationID: id) }
                            showContextSummary = false
                        }.disabled(editingSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                    }
            }
        }
        .sheet(isPresented: $showBranchSheet) {
            BranchConversationSheet(
                title: $branchTitle,
                lastMessage: $branchLastMessage,
                messageCount: branchSheetMessageID.flatMap { id in
                    store.current?.messages.firstIndex(where: { $0.id == id }).map { $0 + 1 }
                } ?? 0,
                sourceTitle: store.current?.title ?? "",
                onCreate: { regenerate in
                    guard let messageID = branchSheetMessageID else { return }
                    _ = store.branchConversation(atMessage: messageID, title: branchTitle)
                    showBranchSheet = false
                    // "Créer et régénérer" : la branche est sélectionnée, il suffit de relancer.
                    if regenerate { Task { await store.retryChecked() } }
                },
                onCancel: { showBranchSheet = false }
            )
        }
        .sheet(isPresented: $showTransparency) {
            NavigationStack {
                if let conversation = store.current {
                    ConversationTransparencyView(conversation: conversation)
                }
            }
        }
        .sheet(isPresented: $showContextDetails) {
            NavigationStack {
                if let assessment = store.budgetAssessment(text: draft) {
                    Form {
                        Section("Contexte de cette conversation") {
                            if let count = currentContextCount { LabeledContent("Prochain envoi", value: "\(count.formatted()) tokens") }
                            else if store.selectedServer?.isLocalLFM == true {
                                Text("Le prochain envoi peut être compté lorsque le modèle est chargé et que le contexte ne contient pas d’image.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            } else if store.selectedServer?.isApple == true {
                                LabeledContent("Prochain envoi (estimation)", value: "≈ \(assessment.estimatedInput.formatted()) tokens")
                                Text("Avant iOS 26.4, le modèle Apple ne mesure pas les tokens : cette valeur est une estimation, pas un comptage exact.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if store.webSearchEnabled {
                                Text("Comptage hors extraits Web à rechercher. Ils s’ajouteront au contexte avant la réponse.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            LabeledContent(store.selectedServer?.isLocalLFM == true ? "Contexte configuré" : "Limite contexte", value: assessment.budget.map { "\($0.formatted()) tokens" } ?? "Non renseignée")
                            if store.selectedServer?.isLocalLFM == true {
                                LabeledContent("Contexte chargé", value: allocatedLocalContext.map { "\($0.formatted()) tokens" } ?? "Modèle non chargé")
                            }
                            LabeledContent("Source", value: contextSource(assessment))
                        }
                        if store.selectedServer?.isLocalLFM == true {
                            Section("Dernière requête · modèle local") {
                                if let usage = localLastUsage {
                                    LabeledContent("Entrée envoyée", value: "\(usage.input.formatted()) tokens")
                                    LabeledContent("Sortie générée", value: "\(usage.output.formatted()) tokens")
                                    Text("L’entrée inclut les éventuelles sources Web et les positions occupées par les images envoyées au modèle.").font(.footnote).foregroundStyle(.secondary)
                                } else {
                                    Text("Comptage exact non disponible pour cette requête. Une nouvelle réponse locale permettra de le mesurer.").foregroundStyle(.secondary)
                                }
                            }
                        } else if let usage = store.current?.messages.last(where: { $0.role == .assistant && $0.state == .complete })?.usage {
                            Section(store.selectedServer?.isApple == true ? "Dernière requête · modèle Apple" : "Dernière requête · données de l’API") {
                                LabeledContent("Entrée envoyée", value: "\(usage.input.formatted()) tokens")
                                LabeledContent("Sortie générée", value: "\(usage.output.formatted()) tokens")
                                Text("Ces nombres concernent la dernière requête terminée, pas le prochain envoi.").font(.footnote).foregroundStyle(.secondary)
                            }
                        } else {
                            Section(store.selectedServer?.isApple == true ? "Dernière requête · modèle Apple" : "Dernière requête · données de l’API") {
                                Text(store.selectedServer?.isApple == true ? "Non mesurées par le modèle Apple avant iOS 26.4." : "Non communiquées par l’API.").foregroundStyle(.secondary)
                            }
                        }
                    }.task {
                        if store.selectedServer?.isLocalLFM == true {
                            allocatedLocalContext = await LocalModelRuntime.shared.loadedContext(for: store.currentModel)
                        }
                    }.navigationTitle("Contexte").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { showContextDetails = false } } }
                }
            }
        }
        .alert("Éviter les demandes de collage répétées ?", isPresented: $showPasteHelp) {
            Button("Ouvrir les réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Plus tard", role: .cancel) { }
        } message: {
            Text("Dans les réglages iOS d'Eudes, tu peux choisir « Coller depuis d’autres apps → Autoriser ». Cela permet de lire le presse-papiers sans nouvelle demande de collage. Eudes ne peut pas modifier cette permission. Le bouton ouvre la page d'Eudes, pas directement ce sous-menu.")
        }
        .task(id: pasteHelpCanPresent) {
            guard pasteHelpCanPresent else { return }
            // Finish the native paste/import transaction before presenting help.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard pasteHelpCanPresent, store.claimPasteHelp() else { return }
            showPasteHelp = true
        }
        .onAppear {
            applyEntryFocus(); refreshClipboardPresence()
            store.restoreBlankConversationDraft()
        }
        .onChange(of: scenePhase) { _, _ in refreshClipboardPresence() }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in refreshClipboardPresence() }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.removedNotification)) { _ in refreshClipboardPresence() }
        .onChange(of: store.composerEntryID) { _, _ in
            pendingEntryFocus = true
            applyEntryFocus()
        }
        .onChange(of: covered) { _, covered in
            if covered { composerFocused = false }
            else { applyEntryFocus() }
            refreshClipboardPresence()
        }
        .sheet(isPresented: $showCreatePersona) {
            PersonaEditorView(persona: PersonasSettingsView.makeNewDraft(), isNew: true, activateOnSave: true)
        }
        .sheet(isPresented: $showMemorySheet) {
            MemoryFactsSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showKeyboardIntroduction, onDismiss: {
            // Restore the deliberate first focus without triggering the demo again.
            Task { @MainActor in
                await Task.yield()
                if !covered { composerFocused = true }
            }
        }) { KeyboardIntroductionView() }

         .onChange(of: store.data.selectedConversationID) { _, newValue in
            followsLatest = true
            isAtTop = true
            contextWarningDismissed = false
            showAutoCompactOffer = false
            store.dismissContextStatusNotice()
            if newValue == nil { store.restoreBlankConversationDraft() }
        }
        .onChange(of: store.isEphemeralMode) { _, isEphemeral in
            if !isEphemeral { store.restoreBlankConversationDraft() }
        }
        .onChange(of: store.restoredDraft) { _, value in
            guard value != nil else { return }
            Task { @MainActor in
                if let restored = store.consumeRestoredDraft(), store.composerDraft.isEmpty {
                    store.composerDraft = restored
                }
            }
        }
        .onChange(of: contextUsage?.percent) { _, percent in
            guard let percent else { return }
            guard percent >= ContextUsage.warningPercent else {
                contextWarningDismissed = false
                return
            }
            guard let usage = contextUsage, !usage.isFull, !hasContextLimitFailure,
                  canCompactCurrentConversation,
                  !store.autoCompactContext, !store.isGenerating, !store.isPreparingSend,
                  let id = store.current?.id,
                  !store.hasOfferedAutoCompact(conversationID: id) else { return }
            store.markAutoCompactOffered(conversationID: id)
            showAutoCompactOffer = true
        }
        .onChange(of: store.ephemeralSessionID) { oldSession, newSession in
            if oldSession != nil || newSession != nil {
                followsLatest = true
            }
        }
        .onChange(of: composerFocused) { _, focused in
            if focused && !covered && store.claimKeyboardIntroduction() {
                composerFocused = false
                showKeyboardIntroduction = true
            } else { refreshClipboardPresence() }
        }
        .onChange(of: store.draftImages) { _, images in
            // An image-only draft must also refresh an expired connection check.
            if !images.isEmpty && !store.connectionReady {
                Task { _ = await store.checkConnection() }
            }
        }
        .onChange(of: store.draftDocuments) { _, documents in
            if !documents.isEmpty && !store.connectionReady {
                Task { _ = await store.checkConnection() }
            }
        }
        .onChange(of: selectedPhotos) { _, items in
            guard !items.isEmpty else { return }
            let originSession = store.ephemeralSessionID
            importingImages = true
            Task {
                for item in items {
                    if let originSession, store.ephemeralSessionID != originSession { break }
                    do {
                        guard let bytes = try await item.loadTransferable(type: Data.self) else { throw ImageAttachmentError.invalid }
                        if let originSession, store.ephemeralSessionID != originSession { break }
                        store.addImage(try ImageAttachment.importData(bytes), fromEphemeralSession: originSession)
                    } catch {
                        if let originSession, store.ephemeralSessionID != originSession { break }
                        store.notice = error.localizedDescription
                    }
                }
                selectedPhotos = []
                importingImages = false
            }
        }
    }

    @ViewBuilder private var conversationContent: some View {
        if let conversation = store.current, !conversation.messages.isEmpty {
            transcript(conversation)
        } else {
            VStack(spacing: 0) {
                EmptyConversationView(topControlsHeight: topControlsHeight,
                                      needsServer: store.selectedServer == nil,
                                      isEphemeral: store.isEphemeralMode,
                                      documents: store.draftDocuments,
                                      modelLabel: store.currentModelDisplayName,
                                      serverLabel: emptyStateServerLabel,
                                      activePersona: store.activePersona,
                                      isModelOverridden: store.personaModelOverridden,
                                      onCreatePersona: { showCreatePersona = true },
                                      onStartEphemeral: {
                                          store.startEphemeralConversation()
                                      },
                                      onSuggestion: { suggestion in
                                          draft = suggestion
                                          composerFocused = true
                                      }) {
                    await store.refreshConnectionFromConversation()
                }
                .frame(maxHeight: .infinity)
            }
            .overlay(alignment: floatingControlsAlignment) {
                if !store.isEphemeralMode {
                    ConversationNavigationControls(newConversation: {
                        store.requestLeaveEphemeral(.leaveToEmpty)
                    })
                        .padding(20)
                }
            }
        }
    }

    private var floatingControlsAlignment: Alignment {
        layoutDirection == .leftToRight ? .bottomTrailing : .bottomLeading
    }

    // Restrict navigation gestures to the transcript, excluding the composer,
    // header and presentations. A simultaneous gesture preserves native scrolling.
    private func conversationEdgeGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .local)
            .onEnded { value in
                guard scenePhase == .active, !covered, store.notice == nil,
                      !showKeyboardIntroduction, !showContextSummary, !showContextDetails,
                      !showPasteHelp, !showPhotoPicker, !showFileImporter, !showLibraryImporter, !showLibraryPicker, !showCamera,
                      !importingImages, !importingDocuments,
                      attachmentExplanation == nil,
                      value.startLocation.y > topControlsHeight else { return }
                let action = ConversationEdgeSwipe.action(
                    startX: value.startLocation.x, width: width, translation: value.translation,
                    menuMode: store.conversationMenuMode,
                    newConversationEnabled: store.newConversationSwipeEnabled,
                    canStartNewConversation: !store.isGenerating && !store.isPreparingSend && !isImprovingPrompt)
                switch action {
                case .newConversation: store.requestLeaveEphemeral(.leaveToEmpty)
                case .history: openHistory()
                case nil: break
                }
            }
    }

    /// Nom court du serveur affiché sous le modèle sur l’accueil d’une conversation vide.
    private var emptyStateServerLabel: String {
        guard let server = store.selectedServer, !server.isApple else { return "" }
        if server.isLocalLFM { return "Serveur local" }
        return server.name
    }

    /// Le composeur annonce ce qu'il attend : une question sur les pièces jointes, sinon un message.
    private var composerPlaceholder: String {
        if !store.draftDocuments.isEmpty {
            if !store.draftImages.isEmpty { return "Pose ta question sur ces pièces jointes…" }
            return store.draftDocuments.count == 1
                ? "Pose ta question sur ce document…"
                : "Pose ta question sur ces documents…"
        }
        switch store.draftImages.count {
        case 0:
            if let persona = store.activePersona {
                return "Écrire à \(persona.name)…"
            }
            return store.isEphemeralMode ? "Message éphémère…" : "Écris ton message…"
        case 1: return "Pose ta question sur cette photo…"
        default: return "Pose ta question sur ces photos…"
        }
    }

    private var documentExtractSummary: String {
        let count = store.draftDocuments.count
        let label = count == 1 ? "1 document" : "\(count) documents"
        let total = DocumentPresentation.bytes(store.documentExtractBytes)
        let cap = count > 1 ? " / \(DocumentPresentation.bytes(DocumentAttachment.maxTotalTextBytes))" : ""
        return "\(label) · \(total)\(cap) de texte extrait · lu sur l’appareil"
    }

    private var pasteHelpCanPresent: Bool {
        store.pasteHelpPending && scenePhase == .active && !covered && !showKeyboardIntroduction
        && !showPhotoPicker && !showFileImporter && !showLibraryImporter && !showLibraryPicker && !showCamera && !importingImages
        && !importingDocuments && attachmentExplanation == nil
    }

    private func refreshClipboardPresence() {
        clipboardPreview.refresh(active: composerFocused && scenePhase == .active && !covered && !showKeyboardIntroduction)

    }

    private func applyEntryFocus() {
        guard pendingEntryFocus, !covered, !showKeyboardIntroduction else { return }
        pendingEntryFocus = false
        composerFocused = store.automaticKeyboard
    }

    private func transcript(_ conversation: Conversation) -> some View {
        let activeFocus = activeMessageSearchFocus(for: conversation)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    Color.clear
                        .frame(height: 1)
                        .background(
                            GeometryReader { topProxy in
                                Color.clear.preference(
                                    key: TranscriptTopAnchorMinYKey.self,
                                    value: topProxy.frame(in: .named("transcriptScroll")).minY
                                )
                            }
                        )
                        .onDisappear { isAtTop = false }
                        .id("top")
                    if let summary = conversation.contextSummary, !summary.isEmpty {
                        Button {
                            summaryConversationID = conversation.id
                            editingSummary = summary
                            showContextSummary = true
                        } label: {
                            HStack {
                                Label("Contexte compacté", systemImage: "text.alignleft")
                                Spacer()
                                Text("Voir le résumé").foregroundStyle(Palette.accent)
                            }.font(.subheadline).padding(14).background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius))
                        }.buttonStyle(.plain)
                    }
                    ForEach(conversation.messages.indices, id: \.self) { index in
                        let message = conversation.messages[index]
                        let isFoundTarget = activeFocus?.messageID == message.id
                        VStack(alignment: .leading, spacing: 8) {
                            if message.role == .assistant, message.state == .streaming,
                               let persona = store.persona(for: conversation) {
                                let state = streamingAvatarState(for: message)
                                HStack(spacing: 8) {
                                    PersonaAvatarView(avatar: persona.avatar, size: 34, state: state)
                                    Text(persona.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Palette.ink)
                                    Text(streamingStateLabel(for: state))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Palette.muted)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Palette.surface, in: Capsule())
                                        .overlay(Capsule().stroke(Palette.border, lineWidth: 0.5))
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("conversation.personaActivity")
                            }
                            MessageView(message: message, model: conversation.model,
                                        showsReasoning: store.showsReasoning(for: message, in: conversation),
                                        isSearchingWeb: store.isSearchingWeb && message.state == .streaming,
                                        onRetryPendingResponse: {
                                            store.retryPendingResponse(messageID: message.id)
                                        },
                                        onCancelPendingResponse: {
                                            store.cancelPendingResponse(messageID: message.id)
                                        },
                                        onAbandonPendingResponse: {
                                            store.abandonPendingResponse(messageID: message.id)
                                        },
                                        onBranchFromMessage: message.state == .streaming ? nil : {
                                            branchSheetMessageID = message.id
                                            branchTitle = "Nouvelle conversation"
                                            branchLastMessage = message.text
                                            showBranchSheet = true
                                        },
                                        highlightedQuery: isFoundTarget ? activeFocus?.query ?? "" : "",
                                        isFoundMessage: isFoundTarget,
                                        foundPosition: isFoundTarget ? index + 1 : nil,
                                        foundCount: isFoundTarget ? conversation.messages.count : nil,
                                        foundDocumentExcerpt: isFoundTarget
                                            ? foundDocumentExcerpt(for: message, query: activeFocus?.query ?? "")
                                            : nil,
                                        showsFoundEmphasis: isFoundTarget && highlightedMessageID == message.id,
                                        onReplayFound: isFoundTarget ? { replayHighlightNonce += 1 } : nil)
                        }
                        .id(message.id)
                    }
                    if conversation.messages.last?.contextLimitReached == true,
                       !store.isGenerating, !store.isPreparingSend {
                        contextLimitCard(conversation: conversation, usage: contextUsage)
                    }
                    ConversationActionsFooter(
                        showsRegenerate: !store.isGenerating && conversation.messages.last?.role == .assistant
                            && conversation.messages.last?.remoteResponse == nil
                            && conversation.messages.last?.remoteSubmissionPending != true,
                        regenerateDisabled: store.selectedServer == nil || store.isPreparingSend,
                        usesWebSearch: store.retryUsesWebSearch,
                        context: contextIndicatorData,
                        regenerate: { Task { await store.retryChecked() } },
                        showContext: { composerFocused = false; showContextDetails = true },
                        showTransparency: { composerFocused = false; showTransparency = true })
                    // Keep the footer above the floating controls even when scrollTo
                    // aligns the bottom anchor with the edge of the visible transcript.
                    Color.clear.frame(height: followsLatest ? 128 : 188).accessibilityHidden(true)
                    Color.clear.frame(height: 2).id("bottom")
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 24).padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.top, topControlsHeight, for: .scrollContent)
        .contentMargins(.top, topControlsHeight, for: .scrollIndicators)
        .coordinateSpace(name: "transcriptScroll")
        .onPreferenceChange(TranscriptTopAnchorMinYKey.self) { minY in
            let atTop = ConversationNavigationControls.isAtTop(topAnchorMinY: minY, topInset: topControlsHeight)
            if isAtTop != atTop {
                followsLatest = ConversationNavigationControls.shouldFollowLatest(
                    currentlyFollowing: followsLatest,
                    wasAtTop: isAtTop,
                    isAtTop: atTop
                )
                isAtTop = atTop
            }
        }
        .refreshable { await store.refreshConnectionFromConversation() }
        .accessibilityAction(named: "Vérifier la connexion") { Task { await store.refreshConnectionFromConversation() } }
        .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(DragGesture().onChanged { _ in followsLatest = false })
            .onAppear {
                if activeFocus == nil { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .task(id: "\(activeFocus?.id.uuidString ?? "none")-\(replayHighlightNonce)") {
                guard let focus = activeFocus else {
                    highlightedMessageID = nil
                    return
                }
                highlightedMessageID = nil
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                followsLatest = false
                if reduceMotion {
                    proxy.scrollTo(focus.messageID, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(focus.messageID, anchor: .center)
                    }
                }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                    highlightedMessageID = focus.messageID
                }
                try? await Task.sleep(for: .seconds(4.2))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) {
                    highlightedMessageID = nil
                }
            }
            .onChange(of: conversation.messages.last?.text) { _, _ in
                guard followsLatest else { return }
                Task { @MainActor in
                    await Task.yield()
                    guard followsLatest else { return }
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: store.isGenerating) { wasGenerating, isGenerating in
                guard wasGenerating, !isGenerating, followsLatest,
                      conversation.messages.last?.role == .assistant else { return }
                Task { @MainActor in
                    await Task.yield()
                    guard followsLatest, !store.isGenerating else { return }
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .onChange(of: conversation.messages.count) { _, _ in
                followsLatest = true
                guard activeFocus == nil else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .overlay(alignment: floatingControlsAlignment) {
                ConversationNavigationControls(
                    scrollToTop: isAtTop ? nil : {
                        followsLatest = false
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("top", anchor: .top)
                        }
                    },
                    scrollToBottom: followsLatest ? nil : {
                        followsLatest = true
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("bottom", anchor: .bottom)
                        }
                    },
                    newConversation: {
                        store.requestLeaveEphemeral(.leaveToEmpty)
                    }
                ).padding(20)
            }
        }
    }

    private func activeMessageSearchFocus(for conversation: Conversation) -> MessageSearchFocus? {
        guard let focus = store.messageSearchFocus,
              focus.conversationID == conversation.id,
              conversation.messages.contains(where: { $0.id == focus.messageID }) else { return nil }
        return focus
    }

    private func foundDocumentExcerpt(for message: ChatMessage, query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let foldedQuery = HistorySearchText.fold(trimmed)
        guard !HistorySearchText.fold(message.text).contains(foldedQuery) else { return nil }
        guard let document = (message.documents ?? []).first(where: {
            HistorySearchText.fold($0.text).contains(foldedQuery)
                || HistorySearchText.fold($0.name).contains(foldedQuery)
        }) else { return nil }
        let source = document.text.isEmpty ? document.name : document.text
        return HistorySearchText.excerpt(from: source, query: trimmed)
    }

    private var composer: some View {
        VStack(spacing: 9) {
            // Zone auto-exécutable (issue #189) : remplace le composer quand un
            // persona auto-exécutable est actif sur une conversation vierge.
            if store.personaAutoExecuteState != .inactive,
               store.current?.messages.isEmpty == true,
               let persona = store.activePersona, persona.autoExecuteOnly {
                personaAutoExecuteZone(persona: persona)
            }
            if let loadingModel = store.quickControlLoadingModelName {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chargement de \(loadingModel) en mémoire…")
                            .font(.caption.weight(.semibold))
                        Text("Tu peux déjà rédiger ta question ; l’envoi partira dès qu’il sera prêt.")
                            .font(.caption2)
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.border, lineWidth: Palette.separatorWidth))
                .padding(.horizontal, 18)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("conversation.quickControlModelLoading")
            }
            if store.localThermalGuardState.isVisible, store.localThermalGuardState.message != nil {
                LocalThermalGuardBanner(state: store.localThermalGuardState,
                                        alternative: store.localThermalGuardAlternative,
                                        onSwitch: { store.switchToThermalGuardAlternative() })
                    .padding(.horizontal, 18)
            }
            if let fallback = store.personaFallbackNotice {
                PersonaFallbackBanner(message: fallback,
                                      missingModelID: store.personaMissingModelID,
                                      onOpenModels: openModels)
                    .padding(.horizontal, 18)
            }
            if let status = store.contextStatusNotice {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle").font(.caption)
                    Text(status).font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button { store.dismissContextStatusNotice() } label: {
                        Image(systemName: "xmark").font(.caption2).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Masquer le message de compactage")
                }
                .padding(10)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous)
                    .stroke(Palette.border, lineWidth: 0.5))
                .padding(.horizontal, 18)
                .accessibilityIdentifier("context.compacted")
            }
            if let usage = contextUsage, usage.isWarning, !hasContextLimitFailure, !contextWarningDismissed,
               !store.autoCompactContext, !store.isGenerating, !store.isPreparingSend,
               store.selectedServer?.isApple != true, store.current != nil {
                contextWarningBanner(usage, hasImages: contextIndicatorData?.hasImages == true,
                                     canCompact: canCompactCurrentConversation)
            }
            if !store.draftImages.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(store.draftImages) { attachment in
                            ZStack(alignment: .topTrailing) {
                                if let image = UIImage(data: attachment.data) {
                                    Image(uiImage: image).resizable().scaledToFit().frame(width: 72, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .accessibilityLabel("Image jointe")
                                }
                                Button { store.removeImage(attachment.id) } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Palette.ink)
                                        .frame(width: 24, height: 24)
                                        .background(Circle().fill(Palette.background))
                                        .overlay(Circle().strokeBorder(Palette.border, lineWidth: 0.5))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Circle())
                                }
                                .offset(x: 8, y: -8)
                                .accessibilityLabel("Retirer cette image du brouillon")
                                .accessibilityIdentifier("attachment.remove")
                                .disabled(store.isGenerating)
                            }
                        }
                    }.padding(.horizontal, 20)
                }
                if !store.canAttachImages {
                    Text(store.selectedServer?.isLocalLFM == true
                         ? "Images conservées. Ce modèle est textuel : choisis le modèle texte et images ou retire les images avant d’envoyer."
                         : (store.selectedServer?.isApple == true ? "Images conservées. Apple Intelligence est textuel : choisis une connexion compatible ou retire les images avant d'envoyer." : "Images conservées. Active la compatibilité vision de cette connexion et de ce modèle, ou retire les images avant d'envoyer."))
                        .font(.caption).foregroundStyle(Palette.muted).padding(.horizontal, 20)
                }
            }
            if !store.draftDocuments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(store.draftDocuments) { document in
                            DraftDocumentChip(document: document,
                                              onOpen: { documentPreview = document },
                                              onRemove: { store.removeDocument(document.id) })
                                .disabled(store.isGenerating)
                        }
                    }.padding(.horizontal, 20)
                }
                HStack(spacing: 4) {
                    Image(systemName: "lock").font(.system(size: 9, weight: .semibold))
                    Text(documentExtractSummary)
                }
                .font(.caption2).foregroundStyle(Palette.muted)
                .padding(.horizontal, 20)
            }
            if store.current?.messages.isEmpty == false && store.selectedServer?.isApple == true && !store.canAttachImages && !store.isGenerating
                && store.draftImages.isEmpty && store.draftDocuments.isEmpty {
                Text("Modèle Apple : texte uniquement dans Eudes.")
                    .font(.caption2).foregroundStyle(Palette.muted).padding(.horizontal, 20)
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--lue-isolated-qa"),
               ProcessInfo.processInfo.environment["EUDES_QA_CLIPBOARD"] == "1" {
                HStack {
                    Button("QA image") {
                        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
                            UIColor.gray.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
                            UIColor.white.setFill(); context.fill(CGRect(x: 16, y: 16, width: 32, height: 32))
                        }
                        UIPasteboard.general.setItems([[UTType.png.identifier: bytes]], options: [.localOnly: true])
                    }
                    Button("QA texte") {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: "Texte fictif"]], options: [.localOnly: true])
                    }
                }.font(.caption)
            }
            #endif
            if importingImages { ProgressView("Préparation des images…") }
            if importingDocuments { ProgressView("Lecture du document…") }
            if composerFocused && clipboardPreview.hasImage && !covered && scenePhase == .active {
                HStack(spacing: 12) {
                    if let attachment = clipboardPreview.image, let image = UIImage(data: attachment.data) {
                        Button { attachPreview(attachment) } label: {
                            Image(uiImage: image).resizable().scaledToFit().frame(width: 64, height: 64)
                        }
                        .accessibilityLabel("Ajouter l’image prévisualisée")
                        .disabled(!store.canAttachImages || importingImages || store.draftImages.contains(where: { $0.data == attachment.data }))
                    } else {
                        Image(systemName: "photo.badge.plus").font(.title2)
                            .frame(width: 44, height: 44).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Image dans le presse-papiers").font(.caption.weight(.semibold))
                        if let reason = store.selectedServer?.imageUnavailableReason(store.currentModel) {
                            Text(reason)
                                .font(.body.weight(.medium))
                                .foregroundStyle(Palette.warningText)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                        } else if store.selectedServer == nil {
                            Text("Choisis une connexion compatible avec les images.").font(.caption2)
                        } else {
                            Text(clipboardPreview.image != nil ? "Touche la miniature ou Coller pour joindre l’image, sans l’envoyer." : (clipboardPreview.message ?? "Chargement de l’aperçu…")).font(.caption2)
                        }
                    }
                    Button { clipboardPreview.dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel("Masquer la proposition du presse-papiers")
                    .accessibilityIdentifier("clipboard.dismissProposal")
                    if store.canAttachImages {
                        PasteButton(supportedContentTypes: [.image]) { providers in importPastedImages(providers) }
                            .labelStyle(.titleOnly).accessibilityLabel("Coller une image")
                            .accessibilityHint("Ajoute l’image au brouillon sans l’envoyer")
                            .disabled(importingImages || store.draftImages.count >= ImageAttachment.maxCount)
                    }
                }
                .foregroundStyle(Palette.muted).padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius))
                .padding(.horizontal, 18)
                .accessibilityIdentifier("clipboard.imageProposal")
            }
            if store.current != nil && store.selectedServer == nil {
                Text("Le serveur de cette conversation a été supprimé. Son historique reste lisible.")
                    .font(.caption).foregroundStyle(Palette.muted).padding(.horizontal, 24)
            }
            VStack(spacing: 0) {
                if let original = improvementOriginal {
                    Button {
                        draft = original
                        improvementOriginal = nil
                        improvementResult = nil
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Original : « \(original) »")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 6)
                            Text("Rétablir")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.ink)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rétablir le message original")
                    Divider()
                }
                ImagePasteComposer(text: Binding(
                    get: { store.composerDraft },
                    set: { store.composerDraft = $0 }
                ), focused: $composerFocused,
                    spellCheckEnabled: store.spellCheckEnabled,
                    onImagePaste: pasteImageFromMenu, onProviders: importPastedImages,
                    onSuccessfulTextPaste: store.recordSuccessfulPaste)
                    .frame(minHeight: 44)
                    .overlay(alignment: .topLeading) {
                        if draft.isEmpty {
                            ViewThatFits(in: .horizontal) {
                                Text(composerPlaceholder).fixedSize(horizontal: true, vertical: false)
                                Text(store.draftImages.isEmpty && store.draftDocuments.isEmpty ? "Message…" : "Ta question…").lineLimit(1)
                            }
                            .foregroundStyle(Palette.muted)
                            .padding(.top, 11).padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 12).padding(.top, 4)
                HStack(spacing: 8) {
                    Menu {
                        if CameraPicker.isAvailable {
                            Button("Prendre une photo", systemImage: "camera") {
                                if !store.canAttachImages {
                                    attachmentExplanation = store.selectedServer?.imageUnavailableReason(store.currentModel) ?? "Choisis une connexion et un modèle compatibles avec les images."
                                } else if store.draftImages.count >= ImageAttachment.maxCount {
                                    attachmentExplanation = ImageAttachmentError.limit.localizedDescription
                                } else {
                                    composerFocused = false
                                    showCamera = true
                                }
                            }
                            .disabled(store.selectedServer?.isLocalLFM == true && !store.canAttachImages)
                        }
                        Button("Ajouter une image", systemImage: "paperclip") {
                            if !store.canAttachImages {
                                attachmentExplanation = store.selectedServer?.imageUnavailableReason(store.currentModel) ?? "Choisis une connexion et un modèle compatibles avec les images."
                            } else if importingImages {
                                attachmentExplanation = "Importation d’images en cours."
                            } else if store.draftImages.count >= ImageAttachment.maxCount {
                                attachmentExplanation = ImageAttachmentError.limit.localizedDescription
                            } else {
                                composerFocused = false
                                showPhotoPicker = true
                            }
                        }
                        .disabled(store.selectedServer?.isLocalLFM == true && !store.canAttachImages)
                        Button("Ajouter un fichier", systemImage: "doc") {
                            if !store.canAttachDocuments {
                                attachmentExplanation = "Attends la fin de la réponse pour ajouter un document."
                            } else if importingDocuments {
                                attachmentExplanation = "Lecture d’un document en cours."
                            } else if store.draftDocuments.count >= DocumentAttachment.maxCount
                                        || store.documentExtractBytes >= DocumentAttachment.maxTotalTextBytes {
                                attachmentExplanation = DocumentAttachmentError.limit.localizedDescription
                            } else {
                                composerFocused = false
                                showFileImporter = true
                            }
                        }
                        .accessibilityIdentifier("composer.addDocument")
                        Button("Garder dans la bibliothèque", systemImage: "plus.doc") {
                            if !store.canAttachDocuments {
                                attachmentExplanation = "Attends la fin de la réponse pour ajouter un document."
                            } else if importingDocuments {
                                attachmentExplanation = "Lecture d’un document en cours."
                            } else {
                                composerFocused = false
                                showLibraryImporter = true
                            }
                        }
                        .accessibilityIdentifier("composer.keepInLibrary")
                        Button("Depuis la bibliothèque", systemImage: "books.vertical") {
                            if !store.canAttachDocuments {
                                attachmentExplanation = "Attends la fin de la réponse pour ajouter un document."
                            } else if importingDocuments {
                                attachmentExplanation = "Lecture d’un document en cours."
                            } else if store.draftDocuments.count >= DocumentAttachment.maxCount
                                        || store.documentExtractBytes >= DocumentAttachment.maxTotalTextBytes {
                                attachmentExplanation = DocumentAttachmentError.limit.localizedDescription
                            } else {
                                composerFocused = false
                                showLibraryPicker = true
                            }
                        }
                        .accessibilityIdentifier("composer.addFromLibrary")
                        if store.selectedServer?.isLocalLFM == true && !store.canAttachImages && !store.isGenerating {
                            Text("Ce modèle accepte uniquement du texte. Les documents restent disponibles.")
                        }
                        Button("Serveur", systemImage: "server.rack") {
                            composerFocused = false
                            showConnection = true
                        }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Ajouter une photo, une image ou un fichier, ou ouvrir les réglages du serveur")
                    .accessibilityIdentifier("composer.actions")
                    .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotos,
                                  maxSelectionCount: max(1, ImageAttachment.maxCount - store.draftImages.count),
                                  matching: .images, preferredItemEncoding: .current)
                    .fileImporter(isPresented: $showFileImporter,
                                  allowedContentTypes: DocumentImport.allowedContentTypes,
                                  allowsMultipleSelection: true,
                                  onCompletion: importDocuments)
                    .fileImporter(isPresented: $showLibraryImporter,
                                  allowedContentTypes: DocumentImport.allowedContentTypes,
                                  allowsMultipleSelection: false,
                                  onCompletion: importLibraryDocument)
                    .sheet(isPresented: $showLibraryPicker) {
                        DocumentLibraryPickerView()
                            .environmentObject(store)
                    }
                    .fullScreenCover(isPresented: $showCamera) {
                        CameraPicker { data in
                            showCamera = false
                            guard let data else { return }
                            do { store.addImage(try ImageAttachment.importData(data)) }
                            catch { store.notice = error.localizedDescription }
                        }
                        .ignoresSafeArea()
                    }
                    .alert("Pièces jointes", isPresented: Binding(get: { attachmentExplanation != nil }, set: { if !$0 { attachmentExplanation = nil } })) {
                        Button("OK", role: .cancel) { attachmentExplanation = nil }
                    } message: { Text(attachmentExplanation ?? "") }
                    if store.webSearchMasterEnabled {
                        WebSearchComposerButton(enabled: Binding(
                                                    get: { store.webSearchEnabled },
                                                    set: { store.webSearchEnabled = $0 }
                                                ), mode: store.chatWebSearchMode,
                                                canToggle: store.canToggleConversationWebSearch,
                                                disabled: store.isGenerating || store.isPreparingSend)
                    }
                    Spacer(minLength: 8)
                    MemoryComposerButton(showMemorySheet: $showMemorySheet)
                    Button {
                        let current = draft
                        guard !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        // Le résultat doit revenir au composeur qui a lancé la demande :
                        // quitter le mode éphémère réinitialise le composeur, et le texte
                        // effacé ne doit pas y réapparaître quand la tâche se termine.
                        let originEntry = store.composerEntryID
                        isImprovingPrompt = true
                        Task {
                            let improved = await store.improvePrompt(current)
                            isImprovingPrompt = false
                            guard store.composerEntryID == originEntry else { return }
                            if let improved {
                                improvementOriginal = current
                                improvementResult = improved
                                draft = improved
                            } else {
                                store.notice = "L'amélioration du message a échoué avec ce modèle. Réessaie ou choisis un autre modèle."
                            }
                        }
                    } label: {
                        Group {
                            if isImprovingPrompt {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 18, weight: .medium))
                            }
                        }
                        .foregroundStyle(draft.isEmpty ? Palette.muted : Palette.ink)
                        .frame(width: 40, height: 40)
                        .background(Palette.ink.opacity(0.04), in: Circle())
                        .overlay(Circle().stroke(Palette.border.opacity(0.65), lineWidth: 0.5))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isImprovingPrompt || store.isGenerating || store.isPreparingSend || draft.isEmpty)
                    .accessibilityLabel("Améliorer le message")
                    .accessibilityHint("Reformule le message avec le modèle sélectionné")
                    .accessibilityIdentifier("composer.improvePrompt")
                    if store.isGenerating {
                        Button { store.stop(reason: .user) } label: {
                            ComposerActionLabel(symbol: "stop.fill", emphasized: true)
                        }
                        .buttonStyle(ComposerActionButtonStyle())
                        .accessibilityLabel("Arrêter la réponse")
                        .accessibilityIdentifier("composer.stop")
                    } else {
                        Button(action: { send() }) {
                            ComposerActionLabel(symbol: "arrow.up", emphasized: canSend)
                        }
                        .buttonStyle(ComposerActionButtonStyle())
                        .disabled(!canSend)
                        .accessibilityLabel("Envoyer")
                        .accessibilityIdentifier("composer.send")
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 6)
            }
            .onChange(of: store.composerDraft) { _, newValue in
                // Une modification manuelle du texte masque le bandeau « Rétablir ».
                if let result = improvementResult, newValue != result {
                    improvementOriginal = nil
                    improvementResult = nil
                }
            }
            .controlSurface(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                if store.isEphemeralMode {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Palette.muted.opacity(0.7),
                                      style: StrokeStyle(lineWidth: 1.25, dash: [5, 4]))
                        .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Palette.border.opacity(0.7), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: 720).padding(.horizontal, 18)
        }
        .padding(.top, 10).frame(maxWidth: .infinity)
        .background(Palette.background.opacity(composerGlassAvailable ? 0.9 : 1))
        .sheet(item: $documentPreview) { document in
            DocumentTextSheet(document: document,
                              onRemove: { store.removeDocument(document.id) })
        }
    }

    private var composerGlassAvailable: Bool {
        if #available(iOS 26.0, *) {
            return store.liquidGlassEnabled && !reduceTransparency && colorContrast != .increased
        }
        return false
    }

    private var currentContextCount: Int? { countedKey == contextKey ? contextCount : nil }
    private var contextCountResolved: Bool { countedKey == contextKey }
    private var contextUsage: ContextUsage? { contextIndicatorData?.usage }
    private var hasContextLimitFailure: Bool { store.current?.messages.last?.contextLimitReached == true }
    private var canCompactCurrentConversation: Bool {
        guard let conversation = store.current else { return false }
        return store.canCompact(conversation, retry: false)
    }
    private var localLastUsage: TokenUsage? {
        guard let profile = store.selectedServer, profile.isLocalLFM else { return nil }
        return store.current?.messages.last(where: {
            $0.role == .assistant && $0.state == .complete && $0.reasoningServerID == profile.id && $0.reasoningModel == store.currentModel
        })?.usage
    }
    private var contextIndicatorData: ConversationContextData? {
        guard let assessment = store.budgetAssessment(text: draft) else { return nil }
        let usage: ContextUsage?
        if let budget = assessment.budget, budget > 0 {
            if let count = currentContextCount {
                usage = ContextUsage(count: count, budget: budget, isEstimated: false)
            } else if contextCountResolved, !store.isGenerating {
                usage = ContextUsage(count: assessment.estimatedInput, budget: budget, isEstimated: true)
            } else {
                usage = nil
            }
        } else {
            usage = nil
        }
        let estimatedInput: Int? = (currentContextCount == nil
            && (store.selectedServer?.isApple == true || usage?.isWarning == true))
            ? assessment.estimatedInput : nil
        return ConversationContextData(
            nextInputCount: currentContextCount,
            lastInputCount: store.selectedServer?.isLocalLFM == true ? localLastUsage?.input : store.current?.messages.last(where: { $0.role == .assistant && $0.state == .complete })?.usage?.input,
            budget: assessment.budget,
            isLocalLFM: store.selectedServer?.isLocalLFM == true,
            usage: usage,
            estimatedInput: estimatedInput,
            hasImages: assessment.images > 0)
    }

    private func streamingAvatarState(for message: ChatMessage) -> PersonaAvatarState {
        if store.isSearchingWeb { return .searching }
        return message.text.isEmpty ? .thinking : .responding
    }

    private func streamingStateLabel(for state: PersonaAvatarState) -> String {
        switch state {
        case .searching: return "Recherche Web…"
        case .thinking: return "Réfléchit…"
        case .responding: return "Écrit…"
        case .idle: return ""
        }
    }

    private var contextKey: String {
        let messages = (store.current?.modelMessages ?? []).filter { $0.state == .complete }
        let parts = messages.map { "\($0.role.rawValue):\($0.images?.count ?? 0):\($0.documents?.count ?? 0):\($0.text)" }
        let instruction = store.selectedServer.map { store.resolvedInstruction(for: store.current, profile: $0) } ?? ""
        return ([store.connectionIdentity, store.currentModel, instruction, store.activePersona?.id.uuidString ?? "", draft,
                 String(store.isGenerating), String(store.draftImages.count), String(store.draftDocuments.count),
                 String(store.documentExtractBytes), String(store.webSearchEnabled), String(store.localContextTokens)] + parts).joined(separator: "\u{0}")
    }

    private func contextSource(_ assessment: ContextAssessment) -> String {
        guard assessment.budget != nil, let profile = store.selectedServer else { return "Non renseignée" }
        if profile.isLocalLFM { return "Réglage du modèle local" }
        if profile.isApple { return "Foundation Models · contextSize" }
        let limits = profile.limits(for: store.currentModel)
        if let server = limits.server.map(\.tokens).filter({ $0 > 0 }).min(), server == assessment.budget { return "API du serveur" }
        return profile.hasManualContext(for: store.currentModel) ? "Saisie manuelle" : "API du serveur"
    }

    private func contextWarningBanner(_ usage: ContextUsage, hasImages: Bool, canCompact: Bool) -> some View {
        let title = usage.isEstimated ? "Contexte estimé à ≈ \(usage.percent) %" : "Contexte à \(usage.percent) %"
        let detail: String
        if usage.isEstimated {
            let scope = hasImages ? "estimation texte, hors images" : "estimation texte"
            detail = "≈ \(usage.count.formatted()) / \(usage.budget.formatted()) tokens (\(scope)). La prochaine réponse peut s’arrêter en cours de route."
        } else {
            detail = "\(usage.count.formatted()) / \(usage.budget.formatted()) tokens. La prochaine réponse peut s’arrêter en cours de route."
        }
        return VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.warningText)
            Text(detail)
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if canCompact {
                    Button("Compacter") {
                        guard let id = store.current?.id else { return }
                        Task { _ = await store.compactContext(conversationID: id, retry: false) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(Palette.accent)
                    .foregroundStyle(Palette.onAccent)
                    .disabled(store.isPreparingSend)
                } else {
                    Button("Nouvelle conversation") { store.newConversation() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(Palette.accent)
                        .foregroundStyle(Palette.onAccent)
                }
                Button("Plus tard") { contextWarningDismissed = true }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 4)
                if canCompact {
                    Button("Activer l’automatique") { showAutoCompactOffer = true }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Palette.ink)
                }
            }
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous)
            .stroke(Palette.warningText.opacity(0.45), lineWidth: 0.5))
        .padding(.horizontal, 18)
        .accessibilityIdentifier("context.warning")
    }

    private func contextLimitCard(conversation: Conversation, usage: ContextUsage?) -> some View {
        let diagnosis = store.contextLimitDiagnosis(for: conversation)
        let canCompact: Bool = {
            if case .messageExceedsBudget = diagnosis { return false }
            return store.canCompact(conversation, retry: true)
        }()
        let message: String = {
            switch diagnosis {
            case .messageExceedsBudget(let estimatedTokens, let budget):
                return "Ton message fait ≈ \(estimatedTokens.formatted()) tokens, la fenêtre de ce modèle en accepte \(budget.formatted()). Raccourcis le message, joins-le en fichier, ou augmente la fenêtre de conversation."
            case .requestRejectedBeforeGeneration:
                return usage.map {
                    let prefix = $0.isEstimated ? "≈ " : ""
                    let suffix = $0.isEstimated ? " (estimation)" : ""
                    return "Le message n’a pas pu être envoyé : le contexte atteint \(prefix)\($0.count.formatted()) / \($0.budget.formatted()) tokens\(suffix). Eudes n’a ni résumé ni supprimé la conversation."
                } ?? "Le message n’a pas pu être envoyé : le contexte du modèle est plein. Eudes n’a ni résumé ni supprimé la conversation."
            case .responseInterrupted:
                return usage.map {
                    let prefix = $0.isEstimated ? "≈ " : ""
                    let suffix = $0.isEstimated ? " (estimation)" : ""
                    return "La réponse s’est arrêtée à \(prefix)\($0.count.formatted()) / \($0.budget.formatted()) tokens\(suffix). Eudes n’a ni résumé ni supprimé la conversation."
                } ?? "La réponse s’est arrêtée : le contexte du modèle est plein. Eudes n’a ni résumé ni supprimé la conversation."
            }
        }()
        return VStack(alignment: .leading, spacing: 9) {
            Label("Contexte plein", systemImage: "exclamationmark.triangle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.warningText)
            Text(message)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            if canCompact {
                Button("Compacter et continuer") {
                    composerFocused = false
                    Task { await store.compactContextAndRetry(conversationID: conversation.id) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .foregroundStyle(Palette.onAccent)
                .disabled(store.isPreparingSend)
                Button("Nouvelle conversation") { store.newConversation() }
                    .buttonStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                Text("Le résumé est fait avec le même modèle. La conversation complète reste visible.")
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            } else {
                Button("Nouvelle conversation") { store.newConversation() }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .foregroundStyle(Palette.onAccent)
            }
        }
        .padding(14)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Palette.cornerRadius, style: .continuous)
            .stroke(Palette.warningText.opacity(0.45), lineWidth: 0.5))
        .frame(maxWidth: 720, alignment: .leading)
        .accessibilityIdentifier("context.full")
    }

    private var canSend: Bool {
        (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !store.draftImages.isEmpty || !store.draftDocuments.isEmpty)
        && store.selectedServer != nil && !importingImages && !importingDocuments
        && store.connectionReady && !store.isPreparingSend
        && (store.draftImages.isEmpty || store.canAttachImages)
    }

    private func attachPreview(_ attachment: ImageAttachment) {
        guard store.canAttachImages, !importingImages else { return }
        guard clipboardPreview.isCurrent else { refreshClipboardPresence(); return }
        store.addPastedImage(attachment)
        if store.draftImages.contains(where: { $0.data == attachment.data }) { store.recordSuccessfulPaste() }
    }

    private func pasteImageFromMenu() {
        guard store.canAttachImages else {
            store.notice = store.selectedServer?.imageUnavailableReason(store.currentModel)
                ?? "Choisis une connexion compatible avec les images."
            return
        }
        importPastedImages(UIPasteboard.general.itemProviders)
    }

    private func importPastedImages(_ providers: [NSItemProvider]) {
        // Explicit paste action; preview reads are separate and never attach automatically.
        guard store.canAttachImages else {
            store.notice = store.selectedServer?.imageUnavailableReason(store.currentModel)
                ?? "Choisis une connexion compatible avec les images."
            return
        }
        guard !importingImages, store.draftImages.count < ImageAttachment.maxCount else { return }
        let originSession = store.ephemeralSessionID
        importingImages = true
        Task {
            for provider in providers.prefix(ImageAttachment.maxCount) {
                if let originSession, store.ephemeralSessionID != originSession { break }
                do {
                    let image = try await PastedImageLoader.load(provider)
                    if let originSession, store.ephemeralSessionID != originSession { break }
                    store.addPastedImage(image, fromEphemeralSession: originSession)
                    if store.draftImages.contains(where: { $0.data == image.data }) { store.recordSuccessfulPaste() }
                } catch {
                    if let originSession, store.ephemeralSessionID != originSession { break }
                    store.notice = error.localizedDescription
                }
            }
            importingImages = false
            refreshClipboardPresence()
        }
    }

    private func importDocuments(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty, !importingDocuments else { return }
            let remaining = DocumentAttachment.maxCount - store.draftDocuments.count
            guard remaining > 0 else {
                store.notice = DocumentAttachmentError.limit.localizedDescription
                return
            }
            let originSession = store.ephemeralSessionID
            importingDocuments = true
            Task { @MainActor in
                for url in urls.prefix(remaining) {
                    if let originSession, store.ephemeralSessionID != originSession { break }
                    do {
                        let document = try await DocumentImport.load(url)
                        if let originSession, store.ephemeralSessionID != originSession { break }
                        store.addDocument(document, fromEphemeralSession: originSession)
                    } catch {
                        if let originSession, store.ephemeralSessionID != originSession { break }
                        store.notice = error.localizedDescription
                    }
                }
                importingDocuments = false
            }
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            store.notice = error.localizedDescription
        }
    }

    private func importLibraryDocument(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first, !importingDocuments else { return }
            importingDocuments = true
            Task { @MainActor in
                do {
                    let imported = try await DocumentImport.loadPreservingOriginal(url)
                    if store.importToLibrary(attachment: imported.attachment, original: imported.original) != nil {
                        store.notice = "Document ajouté à la bibliothèque."
                    }
                } catch {
                    store.notice = friendlyError(error)
                }
                importingDocuments = false
            }
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            store.notice = friendlyError(error)
        }
    }

    private func send(confirmedBudget: Bool = false) {
        let content = draft
        Task {
            if await store.sendChecked(content, confirmedBudget: confirmedBudget) {
                if draft == content { draft = "" }
                followsLatest = true; composerFocused = false
            }
        }
    }

    /// Zone violette « Persona auto-exécutable » affichée à la place du composer
    /// quand un persona auto-exécutable est sélectionné sur une conversation vierge (issue #189).
    private func personaAutoExecuteZone(persona: Persona) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.autoInk)
                Text("\(persona.name) s’exécute automatiquement")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.autoInk)
                Spacer(minLength: 8)
            }
            if let prompt = persona.autoTriggerPrompt, !prompt.isEmpty {
                Text(prompt)
                    .font(.caption)
                    .foregroundStyle(Palette.autoInk.opacity(0.85))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button {
                    store.cancelAutoExecution()
                    store.stop(reason: .user)
                } label: {
                    Label("Arrêter", systemImage: "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.autoInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Palette.autoBackground.opacity(0.6), in: Capsule())
                        .overlay(Capsule().stroke(Palette.autoBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("persona.auto.stop")
                Spacer(minLength: 8)
                Button {
                    store.cancelAutoExecution()
                    composerFocused = true
                } label: {
                    Label("Écrire un message", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("persona.auto.write")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Palette.autoBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.autoBorder, lineWidth: 1))
        .padding(.horizontal, 18)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("persona.autoExecuteZone")
    }
}

/// Vue de la zone auto-exécutable d’un persona (issue #189).
private struct PersonaAutoExecuteZone: View {
    let persona: Persona
    let onStop: () -> Void
    let onWrite: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Palette.autoInk)
                Text("\(persona.name) s’exécute automatiquement")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.autoInk)
                Spacer(minLength: 8)
            }
            if let prompt = persona.autoTriggerPrompt, !prompt.isEmpty {
                Text(prompt)
                    .font(.caption)
                    .foregroundStyle(Palette.autoInk.opacity(0.85))
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button(action: onStop) {
                    Label("Arrêter", systemImage: "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.autoInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Palette.autoBackground.opacity(0.6), in: Capsule())
                        .overlay(Capsule().stroke(Palette.autoBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("persona.auto.stop")
                Spacer(minLength: 8)
                Button(action: onWrite) {
                    Label("Écrire un message", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Palette.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("persona.auto.write")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Palette.autoBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.autoBorder, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("persona.autoExecuteZone")
    }
}

private struct TranscriptTopAnchorMinYKey: PreferenceKey {
    static var defaultValue: CGFloat?
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

/// The new-conversation control anchors a column at the physical right edge.
/// Navigation arrows sit above it, with 16 points between their 44-point targets.
struct ConversationNavigationControls: View {
    var scrollToTop: (() -> Void)?
    var scrollToBottom: (() -> Void)?
    let newConversation: () -> Void

    static func isAtTop(topAnchorMinY: CGFloat?, topInset: CGFloat, tolerance: CGFloat = 24) -> Bool {
        guard let topAnchorMinY else { return false }
        return topAnchorMinY >= topInset - tolerance
    }

    static func shouldFollowLatest(currentlyFollowing: Bool, wasAtTop: Bool, isAtTop: Bool) -> Bool {
        if !wasAtTop && isAtTop { return false }
        return currentlyFollowing
    }

    var body: some View {
        VStack(spacing: 16) {
            if let scrollToTop {
                RoundButton(symbol: "arrow.up", label: "Début de la conversation", floating: true,
                            action: scrollToTop)
                    .accessibilityIdentifier("conversation.scrollToTop")
            }
            if let scrollToBottom {
                RoundButton(symbol: "arrow.down", label: "Dernier message", floating: true,
                            action: scrollToBottom)
                    .accessibilityIdentifier("conversation.scrollToBottom")
            }
            Button(action: newConversation) {
                RoundControlLabel(symbol: "square.and.pencil", floating: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nouvelle conversation")
            .accessibilityHint("Ouvre une conversation vide et conserve cet échange dans l’historique")
            .accessibilityIdentifier("composer.newConversation")
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct ConversationContextData {
    let nextInputCount: Int?
    let lastInputCount: Int?
    let budget: Int?
    let isLocalLFM: Bool
    let usage: ContextUsage?
    let estimatedInput: Int?
    let hasImages: Bool
}

private struct ConversationActionsFooter: View {
    let showsRegenerate: Bool
    let regenerateDisabled: Bool
    let usesWebSearch: Bool
    let context: ConversationContextData?
    let regenerate: () -> Void
    let showContext: () -> Void
    let showTransparency: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsRegenerate {
                Button(action: regenerate) {
                    if usesWebSearch {
                        Label("Régénérer avec recherche Web", systemImage: "arrow.clockwise")
                    } else {
                        Label("Régénérer la réponse", systemImage: "arrow.clockwise")
                    }
                }
                .font(.caption).foregroundStyle(Palette.muted)
                .disabled(regenerateDisabled)
                .accessibilityIdentifier("conversation.regenerate")
            }
            if let context {
                ConversationContextIndicator(data: context, action: showContext)
                    // Keep the context control clear of the floating scroll buttons.
                    .padding(.trailing, 56)
            }
            Button(action: showTransparency) {
                Label("Transparence", systemImage: "eye")
            }
            .font(.caption).foregroundStyle(Palette.muted)
            .accessibilityIdentifier("conversation.transparency")
            .accessibilityHint("Moteurs utilisés et recherches Web de cette conversation")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("conversation.actionsFooter")
    }
}

private struct ConversationContextIndicator: View {
    let data: ConversationContextData
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let count = data.nextInputCount {
                        Text("Prochain envoi : \(count.formatted()) tokens")
                    } else if let count = data.lastInputCount {
                        Text("Dernière entrée : \(count.formatted()) tokens")
                    } else if let estimate = data.estimatedInput {
                        Text("Prochain envoi : ≈ \(estimate.formatted()) tokens (estimation)")
                    } else if data.isLocalLFM, let budget = data.budget {
                        Text("Contexte : \(budget.formatted()) tokens max")
                    } else {
                        Text("Contexte")
                    }
                    Image(systemName: "info.circle")
                    if let usage = data.usage, usage.isWarning {
                        Text(usage.isEstimated ? "≈ \(usage.percent) %" : "\(usage.percent) %").monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
                if let usage = data.usage, usage.budget > 0, (data.nextInputCount != nil || usage.isWarning) {
                    ProgressView(value: min(1, Double(usage.count) / Double(usage.budget)))
                        .tint(usage.isWarning ? Palette.warningText : Palette.accent)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(data.usage?.isWarning == true ? Palette.warningText : Palette.muted)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Afficher les détails du contexte")
        .accessibilityIdentifier("context.indicator")
    }
}

struct EphemeralFactRow: View {
    static let savingHint = "Enregistrable à tout moment via le menu « … »"

    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(Palette.ink)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.leading)
                .lineLimit(nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Palette.border, lineWidth: 0.5)
        )
    }
}

private struct EmptyConversationView: View {
    let topControlsHeight: CGFloat
    let needsServer: Bool
    let isEphemeral: Bool
    let documents: [DocumentAttachment]
    let modelLabel: String
    let serverLabel: String
    let activePersona: Persona?
    let isModelOverridden: Bool
    let onCreatePersona: () -> Void
    let onStartEphemeral: () -> Void
    let onSuggestion: (String) -> Void
    let refreshConnection: @MainActor () async -> Void

    /// Libellé affiché et texte inséré : la puce reste courte, le message est une phrase complète.
    private static let documentSuggestions: [(label: String, prompt: String)] = [
        ("Résume le document en trois points", "Résume le document en trois points."),
        ("Cite les pages qui parlent des priorités", "Cite les pages qui parlent des priorités."),
        ("Explique les chiffres principaux", "Explique les chiffres principaux."),
    ]

    private var subtitle: String {
        [modelLabel, serverLabel].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 20) {
                    if isEphemeral {
                        ephemeralEmptyState
                    } else {
                        if let persona = activePersona {
                            VStack(spacing: 10) {
                                PersonaAvatarView(avatar: persona.avatar, size: 84, state: .idle)
                                VStack(spacing: 3) {
                                    Text(persona.name)
                                        .font(.title3.bold())
                                    if !persona.subtitle.isEmpty {
                                        Text(persona.subtitle)
                                            .font(.subheadline)
                                            .foregroundStyle(Palette.muted)
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                if !modelLabel.isEmpty {
                                    HStack(spacing: 5) {
                                        Text(isModelOverridden ? "Modèle ponctuel :" : "Modèle par défaut :")
                                            .foregroundStyle(Palette.muted)
                                        Text(modelLabel)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(Palette.ink)
                                    }
                                    .font(.caption)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Palette.surface, in: Capsule())
                                    .overlay(
                                        Capsule().stroke(
                                            Palette.border,
                                            style: isModelOverridden ? StrokeStyle(lineWidth: 1, dash: [4, 3]) : StrokeStyle(lineWidth: 0.5)
                                        )
                                    )
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("conversation.emptyPersonaHero")
                        } else {
                            ZStack {
                                BrandMark(size: 100)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Eudes, conversation vide")
                            .accessibilityIdentifier("conversation.emptyLogo")
                        }
                        if documents.isEmpty {
                            if needsServer {
                                Text("Ajoute un serveur pour commencer une conversation.")
                                    .font(.callout)
                                    .foregroundStyle(Palette.muted)
                                    .multilineTextAlignment(.center)
                            } else {
                                Button(action: onStartEphemeral) {
                                    Label("Conversation éphémère", systemImage: "eye.slash")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Palette.ink)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                        .frame(minHeight: 44)
                                        .background(Palette.surface, in: Capsule())
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(Palette.muted.opacity(0.65),
                                                              style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Ouvre une discussion temporaire en mémoire, sans sauvegarde dans l’historique")
                                .accessibilityIdentifier("conversation.startEphemeral")
                            }
                            PersonaPickerStrip(onCreatePersona: onCreatePersona)
                        } else {
                            documentReady
                        }
                    }
                }
                .frame(maxWidth: 620)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity,
                       minHeight: max(0, geometry.size.height - topControlsHeight))
            }
            .contentMargins(.top, topControlsHeight, for: .scrollContent)
            .contentMargins(.top, topControlsHeight, for: .scrollIndicators)
            .refreshable { await refreshConnection() }
            .accessibilityAction(named: "Vérifier la connexion") { Task { await refreshConnection() } }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var ephemeralEmptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Palette.surface)
                    .frame(width: 82, height: 82)
                    .overlay(
                        Circle()
                            .strokeBorder(Palette.muted.opacity(0.65),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    )
                Image(systemName: "eye.slash")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(Palette.ink)
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Conversation éphémère")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Text("Cette discussion reste uniquement en mémoire et disparaît dès que tu la quittes ou fermes Eudes.")
                    .font(.callout)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }

            if !documents.isEmpty {
                documentReady
            } else if needsServer {
                Text("Ajoute un serveur pour commencer une conversation.")
                    .font(.callout)
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            } else {
                VStack(spacing: 8) {
                    EphemeralFactRow(symbol: "lock.shield",
                                     text: "Absente de l’historique et du stockage local")
                    EphemeralFactRow(symbol: "tray.and.arrow.down",
                                     text: EphemeralFactRow.savingHint)
                }
                .frame(maxWidth: 300)
            }
        }
        .accessibilityIdentifier("conversation.ephemeralEmpty")
    }

    private var documentReady: some View {
        VStack(spacing: 12) {
            VStack(spacing: 5) {
                Text("Document prêt")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Text("Le texte a été extrait sur cet iPhone. Touche la puce pour le vérifier, ou écris ta question.")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 262)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("conversation.documentReady")
            VStack(spacing: 8) {
                ForEach(Array(Self.documentSuggestions.enumerated()), id: \.offset) { index, suggestion in
                    Button { onSuggestion(suggestion.prompt) } label: {
                        Text(suggestion.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(minHeight: 44, alignment: .leading)
                            .background(Palette.surface,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Palette.border, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("conversation.suggestion.\(index)")
                    .accessibilityHint("Remplit le message avec cette question")
                }
            }
            .frame(maxWidth: 280)
        }
    }
}

/// Bandeau discret du garde-fou thermique et batterie, affiché uniquement avec un modèle GGUF local.
private struct LocalThermalGuardBanner: View {
    let state: LocalThermalGuard.State
    let alternative: LocalThermalGuard.Alternative?
    let onSwitch: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: state.severity == .critical ? "thermometer.sun.fill" : "thermometer.medium")
                .font(.caption)
                .foregroundStyle(Palette.warningText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let message = state.message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let alternative {
                    Button(alternative.buttonTitle, action: onSwitch)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Palette.accent)
                        .frame(minHeight: 36, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("thermal.switchEngine")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Palette.warningText.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Palette.warningText.opacity(0.35), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("thermal.banner")
    }
}

private struct WebSearchComposerButton: View {
    @Binding var enabled: Bool
    let mode: ChatWebSearchMode
    let canToggle: Bool
    let disabled: Bool
    @State private var showModeExplanation = false

    var body: some View {
        Button {
            if canToggle {
                enabled.toggle()
            } else {
                showModeExplanation = true
            }
        } label: {
            Image(systemName: "globe")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(enabled ? Palette.onAccent : Palette.ink)
                .frame(width: 40, height: 40)
                .background(Palette.ink.opacity(enabled ? 1 : 0.04), in: Circle())
                .overlay(Circle().stroke(Palette.border.opacity(enabled ? 0 : 0.65), lineWidth: 0.5))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel("Recherche Web")
        .accessibilityValue(canToggle ? (enabled ? Text("Activée pour cette conversation") : Text("Désactivée pour cette conversation")) : Text(mode.title))
        .accessibilityAddTraits(enabled ? .isSelected : [])
        .accessibilityHint(canToggle ? Text("Change la recherche Web pour cette conversation") : Text("Explique le mode choisi dans Réglages, Recherche Web"))
        .accessibilityIdentifier("composer.webSearch")
        .alert("Mode de recherche Web", isPresented: $showModeExplanation) {
            Button("OK", role: .cancel) { }
        } message: {
            if mode == .allConversations {
                Text("La recherche Web est activée pour toutes les conversations. Pour la gérer avec ce bouton, choisis « Par conversation » dans Réglages → Recherche Web → Chat.")
            } else {
                Text("La recherche Web est désactivée pour le chat. Pour l’activer avec ce bouton, choisis « Par conversation » dans Réglages → Recherche Web → Chat.")
            }
        }
    }
}

private struct ComposerActionLabel: View {
    let symbol: String
    let emphasized: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: symbol == "stop.fill" ? 15 : 20, weight: .semibold))
            .foregroundStyle(emphasized ? Palette.onAccent : Palette.muted)
            .frame(width: 40, height: 40)
            .background(Palette.ink.opacity(emphasized ? 0.62 : 0.1), in: Circle())
            .overlay(Circle().stroke(Palette.ink.opacity(emphasized ? 0.16 : 0.08), lineWidth: 0.5))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

private struct ComposerActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}


private struct KeyboardIntroductionView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animateKeyboard = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Ton clavier, à ton rythme").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text("Choisis ce qui se passe quand tu ouvres une conversation. Un appui dans le champ permet toujours d’écrire.")
                    .foregroundStyle(Palette.muted)
                HStack(alignment: .top, spacing: 12) {
                    preview(title: "Sur demande", automatic: false)
                    preview(title: "Automatiquement", automatic: true)
                }
                Toggle("Ouvrir le clavier automatiquement", isOn: Binding(
                    get: { store.automaticKeyboard }, set: { store.setAutomaticKeyboard($0) }
                ))
                Text("Tu peux changer ce choix dans Réglages. Cette présentation ne sera affichée qu’une fois.")
                    .font(.caption).foregroundStyle(Palette.muted)
                Button("Continuer à écrire") { dismiss() }.buttonStyle(PrimaryButtonStyle())
            }.padding(24)
        }
        .background(Palette.surface)
        .foregroundStyle(Palette.ink)
        .presentationDetents([.large])
        .task(id: reduceMotion) {
            guard !reduceMotion else { animateKeyboard = true; return }
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.65)) { animateKeyboard.toggle() }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
    }

    private func preview(title: String, automatic: Bool) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.caption.weight(.semibold))
            VStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6).fill(Palette.border).frame(height: 25)
                Spacer(minLength: 8)
                Text("Message…").font(.caption2).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).background(Palette.background, in: RoundedRectangle(cornerRadius: 6))
                if automatic && (reduceMotion || animateKeyboard) {
                    Image(systemName: "keyboard").font(.system(size: 34)).frame(maxWidth: .infinity).frame(height: 52)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(10).frame(height: 160).background(Palette.background)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.border))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(automatic ? "Automatiquement : le clavier apparaît à l’ouverture de la conversation" : "Sur demande : la conversation s’ouvre sans clavier")
    }
}

/// Persist only rejection metadata and an image digest, never clipboard contents.
@MainActor
final class ClipboardImageDismissal {
    static let shared = ClipboardImageDismissal()
    private static let key = "clipboardImageDismissedChangeCount"
    private static let digestKey = "clipboardImageDismissedDigest"
    private static let revisionKey = "clipboardImageDismissedRevision"
    private let defaults: UserDefaults
    var checkedChange: Int?
    private(set) var revision: String {
        get { defaults.string(forKey: Self.revisionKey) ?? "" }
        set { defaults.set(newValue, forKey: Self.revisionKey) }
    }
    var hasRejection: Bool { changeCount != nil || digest != nil }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var digest: Data? {
        get { defaults.data(forKey: Self.digestKey) }
        set {
            if let newValue { defaults.set(newValue, forKey: Self.digestKey) }
            else { defaults.removeObject(forKey: Self.digestKey) }
        }
    }

    // Without a digest, a counter collision after restart may hide a later copy.
    var changeCount: Int? {
        get { defaults.object(forKey: Self.key) as? Int }
        set {
            if let newValue { defaults.set(newValue, forKey: Self.key) }
            else { defaults.removeObject(forKey: Self.key) }
        }
    }

    func reject(changeCount: Int, digest: Data?) {
        revision = UUID().uuidString
        self.changeCount = changeCount
        checkedChange = changeCount
        self.digest = digest
    }

    func rememberDigest(_ digest: Data, for revision: String) {
        // A late preview must never replace a more recent dismissal.
        guard self.revision == revision, hasRejection else { return }
        self.digest = digest
    }

    func clear() {
        guard hasRejection else { return }
        revision = UUID().uuidString
        changeCount = nil
        checkedChange = nil
        digest = nil
    }
}

@MainActor
private final class ClipboardPreviewRequest {
    var rejectionRevision: String?
}

/// Reads only after an explicit composer focus, with normal iOS paste permission handling.
@MainActor
final class ClipboardImagePreview: ObservableObject {
    @Published private(set) var hasImage = false
    @Published private(set) var image: ImageAttachment?
    @Published private(set) var message: String?
    private var attemptedChange: Int?
    private var task: Task<Void, Never>?
    private var request: ClipboardPreviewRequest?
    private let changeCount: () -> Int
    private let containsImage: () -> Bool
    private let providers: () -> [NSItemProvider]
    private let dismissal: ClipboardImageDismissal
    var isCurrent: Bool { attemptedChange == changeCount() && image != nil }

    init(changeCount: @escaping () -> Int = { UIPasteboard.general.changeCount },
         containsImage: @escaping () -> Bool = { UIPasteboard.general.hasImages },
         providers: @escaping () -> [NSItemProvider] = { UIPasteboard.general.itemProviders },
         dismissal: ClipboardImageDismissal? = nil) {
        self.changeCount = changeCount; self.containsImage = containsImage; self.providers = providers
        self.dismissal = dismissal ?? .shared
    }
    func dismiss() {
        let count = attemptedChange ?? changeCount()
        dismissal.reject(changeCount: count, digest: image.map { Data(SHA256.hash(data: $0.data)) })
        // An already requested read may finish solely to fingerprint the rejected
        // image. It cannot show a preview or attach anything after this dismissal.
        request?.rejectionRevision = dismissal.revision
        hideProposal()
    }
    func refresh(active: Bool) {
        guard active else { return }
        let count = changeCount()
        guard containsImage() else {
            retireRequest()
            attemptedChange = count
            dismissal.clear()
            hideProposal()
            return
        }
        if dismissal.hasRejection && (dismissal.digest == nil ||
            (dismissal.changeCount == count && dismissal.checkedChange == count)) {
            // A counter change alone cannot identify a different image. In
            // particular, do not reopen an unavailable preview on every focus.
            hideProposal()
            return
        }
        guard attemptedChange != count else { return }
        retireRequest()
        attemptedChange = count; image = nil; message = nil
        // While comparing a rejected image, avoid flashing its proposal again.
        hasImage = !dismissal.hasRejection
        let items = providers()
        guard let provider = items.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) else {
            guard !dismissal.hasRejection else { hideProposal(); return }
            hasImage = true
            message = "Aperçu indisponible ou accès non accordé. Tu peux choisir Coller explicitement."
            return
        }
        let request = ClipboardPreviewRequest()
        self.request = request
        let dismissal = dismissal
        task = Task { [weak self, request, dismissal] in
            do {
                let attachment = try await PastedImageLoader.load(provider)
                let digest = Data(SHA256.hash(data: attachment.data))
                if let revision = request.rejectionRevision {
                    dismissal.rememberDigest(digest, for: revision)
                }
                guard let self, !Task.isCancelled, self.request === request,
                      self.changeCount() == count else { return }
                self.task = nil; self.request = nil
                // Consult the current shared refusal, not the snapshot from the
                // start of this read: another view may have rejected it meanwhile.
                if dismissal.hasRejection && (dismissal.digest == nil || dismissal.digest == digest ||
                    (dismissal.changeCount == count && dismissal.checkedChange == count)) {
                    dismissal.changeCount = count
                    dismissal.checkedChange = count
                    if dismissal.digest == nil { dismissal.digest = digest }
                    self.hideProposal()
                    return
                }
                dismissal.clear()
                self.image = attachment
                self.hasImage = true
            } catch {
                guard let self, !Task.isCancelled, self.request === request,
                      self.changeCount() == count else { return }
                self.task = nil; self.request = nil
                guard !dismissal.hasRejection else { self.hideProposal(); return }
                self.hasImage = true
                self.message = "Aperçu indisponible : accès non accordé ou image non prise en charge. Tu peux choisir Coller explicitement."
            }
        }
    }

    private func hideProposal() {
        hasImage = false; image = nil; message = nil
    }

    private func retireRequest() {
        // Keep only an in-flight read explicitly rejected by the user alive, so
        // it can finish its fingerprint even if the conversation view disappears.
        if request?.rejectionRevision == nil { task?.cancel() }
        task = nil; request = nil
    }
}

/// Native editing menu retains text paste; image paste routes into the attachment list.
final class ImagePasteTextView: UITextView {
    func setCorrectionEnabled(_ enabled: Bool) {
        let correction: UITextAutocorrectionType = enabled ? .yes : .no
        let spelling: UITextSpellCheckingType = enabled ? .yes : .no
        guard autocorrectionType != correction || spellCheckingType != spelling else { return }
        autocorrectionType = correction
        spellCheckingType = spelling
        if isFirstResponder { reloadInputViews() }
    }
    var imagePresence: () -> Bool = { UIPasteboard.general.hasImages }
    var onImagePaste: () -> Void = {}
    var onSuccessfulTextPaste: () -> Void = {}
    var onProviders: ([NSItemProvider]) -> Void = { _ in }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)), imagePresence() { return true }
        return super.canPerformAction(action, withSender: sender)
    }
    override func paste(_ sender: Any?) {
        if imagePresence() { onImagePaste() }
        else {
            let before = text
            super.paste(sender)
            if text != before { onSuccessfulTextPaste() }
        }
    }
    override func paste(itemProviders: [NSItemProvider]) {
        let images = itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        if !images.isEmpty { onProviders(images) }
        else {
            // Providers originate from the explicit native paste operation.
            for provider in itemProviders where provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { [weak self] value, error in
                    guard error == nil, let value = value as? String, !value.isEmpty else { return }
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.insertText(value)
                        self.onSuccessfulTextPaste()
                    }
                }
            }
        }
    }
}

private struct ImagePasteComposer: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var spellCheckEnabled: Bool
    var onImagePaste: () -> Void
    var onProviders: ([NSItemProvider]) -> Void
    var onSuccessfulTextPaste: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> ImagePasteTextView {
        let view = ImagePasteTextView()
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 11, left: 0, bottom: 11, right: 0)
        view.textContainer.lineFragmentPadding = 5
        view.setCorrectionEnabled(spellCheckEnabled)
        view.autocapitalizationType = .sentences
        view.allowsEditingTextAttributes = false
        view.accessibilityLabel = "Message"
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: ImagePasteTextView, context: Context) {
        context.coordinator.parent = self
        view.onImagePaste = onImagePaste; view.onProviders = onProviders
        view.onSuccessfulTextPaste = onSuccessfulTextPaste
        view.textColor = UIColor(Palette.ink)
        view.setCorrectionEnabled(spellCheckEnabled)
        if view.text != text { view.text = text }
        if focused != view.isFirstResponder {
            DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in
                guard let view, let coordinator else { return }
                if coordinator.parent.focused { view.becomeFirstResponder() }
                else { view.resignFirstResponder() }
            }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ImagePasteTextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: min(180, max(44, height)))
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ImagePasteComposer
        init(_ parent: ImagePasteComposer) { self.parent = parent }
        func textViewDidChange(_ textView: UITextView) { parent.text = textView.text }
        func textViewDidBeginEditing(_ textView: UITextView) { parent.focused = true }
        func textViewDidEndEditing(_ textView: UITextView) { parent.focused = false }
    }
}

/// Feuille « Transparence » d'une conversation (issue #111) : moteurs utilisés et
/// recherches Web, comptés localement.
/// Aucun compteur n'est transmis à un service tiers.
private struct ConversationTransparencyView: View {
    let conversation: Conversation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Moteurs utilisés") {
                if conversation.engineUsages.isEmpty {
                    Text("Aucune réponse enregistrée avec un moteur marqué.").foregroundStyle(Palette.muted)
                }
                ForEach(conversation.engineUsages) { usage in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(usage.engine.badgeText(label: usage.label)).font(.body)
                            Text(usage.engine == .apple || usage.engine == .local
                                 ? "Génération sur l'appareil"
                                 : "Réseau vers le serveur choisi")
                                .font(.caption).foregroundStyle(Palette.muted)
                        }
                    } icon: {
                        Image(systemName: usage.engine.symbol).foregroundStyle(Palette.ink)
                    }
                    .badge("\(usage.count) réponse\(usage.count > 1 ? "s" : "")")
                }
            }
            Section("Réseau") {
                Label("Recherche Web · \(conversation.webSearchedResponseCount) réponse\(conversation.webSearchedResponseCount > 1 ? "s" : "")",
                      systemImage: "globe")
                    .foregroundStyle(Palette.ink)
                Label("Tentatives de recherche Web enregistrées : \(conversation.webSearchAttemptCount)",
                      systemImage: "arrow.up.arrow.down")
                    .foregroundStyle(Palette.ink)
            }
        }
        .scrollContentBackground(.hidden)
        .themedPanel()
        .navigationTitle("Transparence")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } }
        }
        .foregroundStyle(Palette.ink)
    }
}

// MARK: - Branche légère — feuille « Nouvelle conversation » (issue #208)

private struct BranchConversationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var title: String
    @Binding var lastMessage: String
    let messageCount: Int
    let sourceTitle: String
    let onCreate: (_ regenerate: Bool) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("\(messageCount) message\(messageCount > 1 ? "s" : "") copié\(messageCount > 1 ? "s" : "") depuis « \(sourceTitle) ». La conversation originale ne sera pas modifiée.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Section("Titre") {
                    TextField("Titre de la nouvelle conversation", text: $title)
                        .accessibilityIdentifier("branch.title")
                }
                Section("Dernier message (modifiable)") {
                    TextEditor(text: $lastMessage)
                        .frame(minHeight: 80)
                        .accessibilityIdentifier("branch.lastMessage")
                }
                Section {
                    Label("100 % local : aucun envoi réseau à la création.", systemImage: "lock.shield")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Nouvelle conversation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { onCancel(); dismiss() }
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button("Créer et régénérer") { onCreate(true); dismiss() }
                        .accessibilityIdentifier("branch.createAndRegenerate")
                    Button("Créer") { onCreate(false); dismiss() }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("branch.create")
                }
            }
        }
    }
}
