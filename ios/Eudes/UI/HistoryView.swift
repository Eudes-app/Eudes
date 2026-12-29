import SwiftUI

/// Texte replié (sans accents ni majuscules) et correspondance vers l’original.
struct HistoryFoldedText: Equatable {
    let source: String
    let folded: String
    /// Pour chaque caractère replié, l’index de son caractère d’origine.
    let originalIndex: [Int]

    func contains(foldedQuery: String) -> Bool {
        !foldedQuery.isEmpty && folded.contains(foldedQuery)
    }

    func matchRanges(foldedQuery: String) -> [Range<Int>] {
        guard !foldedQuery.isEmpty, !folded.isEmpty else { return [] }
        var ranges: [Range<Int>] = []
        var searchStart = folded.startIndex
        while searchStart < folded.endIndex,
              let found = folded.range(of: foldedQuery, range: searchStart..<folded.endIndex) {
            let lower = folded.distance(from: folded.startIndex, to: found.lowerBound)
            let upper = lower + foldedQuery.count
            guard upper <= originalIndex.count, lower < originalIndex.count else { break }
            let start = originalIndex[lower]
            let end = originalIndex[upper - 1] + 1
            if start < end { ranges.append(start..<end) }
            searchStart = found.upperBound
        }
        return ranges
    }
}

enum HistorySearchText {
    static let locale = Locale(identifier: "fr_FR")
    static let options: String.CompareOptions = [.diacriticInsensitive, .caseInsensitive, .widthInsensitive]

    static func fold(_ text: String) -> String {
        text.folding(options: options, locale: locale)
    }

    static func foldedText(_ text: String) -> HistoryFoldedText {
        var folded = ""
        var originalIndex: [Int] = []
        for (index, character) in text.enumerated() {
            let part = String(character).folding(options: options, locale: locale)
            for foldedCharacter in part {
                folded.append(foldedCharacter)
                originalIndex.append(index)
            }
        }
        return HistoryFoldedText(source: text, folded: folded, originalIndex: originalIndex)
    }

    static func excerpt(from source: String, query: String, limit: Int = 160) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return excerpt(from: source, foldedQuery: fold(trimmed), folded: foldedText(source), limit: limit)
    }

    static func excerpt(from source: String, foldedQuery: String, folded: HistoryFoldedText, limit: Int = 160) -> String {
        guard !source.isEmpty else { return "" }
        let characters = Array(source)
        let total = characters.count

        func display(_ slice: ArraySlice<Character>) -> String {
            var value = ""
            var lastWasSpace = false
            for character in slice {
                if character.isWhitespace {
                    if !lastWasSpace && !value.isEmpty { value.append(" ") }
                    lastWasSpace = true
                } else {
                    value.append(character)
                    lastWasSpace = false
                }
            }
            return value.trimmingCharacters(in: .whitespaces)
        }

        guard let match = folded.matchRanges(foldedQuery: foldedQuery).first else {
            var prefix = display(characters.prefix(limit))
            if !display(characters.dropFirst(limit)).isEmpty { prefix += " …" }
            return prefix
        }

        let matchLength = match.upperBound - match.lowerBound
        let budget = max(limit, matchLength)
        let context = max(0, budget - matchLength)
        var start = max(0, match.lowerBound - context / 2)
        var end = min(total, start + budget)
        if end - start < budget { start = max(0, end - budget) }
        if start > match.lowerBound { start = match.lowerBound }
        if end < match.upperBound { end = match.upperBound }
        while start < match.lowerBound && characters[start].isWhitespace { start += 1 }
        while end > match.upperBound && characters[end - 1].isWhitespace { end -= 1 }
        var snippet = display(characters[start..<end])
        if start > 0 { snippet = "… " + snippet }
        if end < total { snippet += " …" }
        return snippet
    }

    static func highlightedText(_ text: String, query: String) -> AttributedString {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !text.isEmpty else { return AttributedString(text) }
        let folded = foldedText(text)
        let ranges = folded.matchRanges(foldedQuery: fold(trimmed))
        guard !ranges.isEmpty else { return AttributedString(text) }
        let characters = Array(text)
        var result = AttributedString()
        var cursor = 0
        for range in ranges {
            let start = max(cursor, min(range.lowerBound, characters.count))
            let end = max(start, min(range.upperBound, characters.count))
            guard start < end else { continue }
            if start > cursor { result += AttributedString(String(characters[cursor..<start])) }
            var marked = AttributedString(String(characters[start..<end]))
            marked.backgroundColor = Palette.accent.opacity(0.16)
            marked.foregroundColor = Palette.ink
            result += marked
            cursor = end
        }
        if cursor < characters.count { result += AttributedString(String(characters[cursor...])) }
        return result
    }

    static func highlightedAttributed(_ attributed: AttributedString, query: String) -> AttributedString {
        let text = String(attributed.characters)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !text.isEmpty else { return attributed }
        let ranges = foldedText(text).matchRanges(foldedQuery: fold(trimmed))
        guard !ranges.isEmpty else { return attributed }
        var result = attributed
        for range in ranges {
            let lower = result.characters.index(result.characters.startIndex, offsetBy: range.lowerBound)
            let upper = result.characters.index(result.characters.startIndex, offsetBy: range.upperBound)
            result[lower..<upper].backgroundColor = Palette.accent.opacity(0.16)
            result[lower..<upper].foregroundColor = Palette.ink
        }
        return result
    }
}

enum HistorySearchCacheField: Hashable {
    case title, message, documentText, documentName
}

struct HistorySearchCacheKey: Hashable {
    let conversationID: UUID
    let messageID: UUID?
    let documentID: UUID?
    let field: HistorySearchCacheField

    init(conversationID: UUID, messageID: UUID? = nil, documentID: UUID? = nil,
         field: HistorySearchCacheField) {
        self.conversationID = conversationID
        self.messageID = messageID
        self.documentID = documentID
        self.field = field
    }
}

/// Cache de texte replié réutilisé entre deux frappes de recherche.
final class HistorySearchCache {
    private struct Entry {
        let source: String
        let folded: HistoryFoldedText
    }

    private var entries: [HistorySearchCacheKey: Entry] = [:]
    private(set) var foldCount = 0

    func foldedText(_ source: String, key: HistorySearchCacheKey) -> HistoryFoldedText {
        if let entry = entries[key], entry.source == source { return entry.folded }
        let folded = HistorySearchText.foldedText(source)
        entries[key] = Entry(source: source, folded: folded)
        foldCount += 1
        return folded
    }

    func removeAll() {
        entries.removeAll()
    }
}

struct HistorySearchMatch: Equatable {
    let conversationID: UUID
    let query: String
    let messageID: UUID?
    let messagePosition: Int?
    let messageCount: Int
    let documentName: String?
    let documentKind: DocumentKind?
    let excerpt: String

    var isDocumentMatch: Bool { documentName != nil }

    var positionLabel: String {
        guard let messagePosition, messageCount > 0 else { return "Titre de la conversation" }
        return "Message \(messagePosition) sur \(messageCount)"
    }
}

/// Cible d’ouverture directe depuis un résultat de recherche ; `id` rejoue la mise en évidence.
struct MessageSearchFocus: Equatable {
    let id: UUID
    let conversationID: UUID
    let messageID: UUID
    let query: String

    init(conversationID: UUID, messageID: UUID, query: String) {
        self.id = UUID()
        self.conversationID = conversationID
        self.messageID = messageID
        self.query = query
    }
}

/// Prepared once per history/search/expansion change, never once per rendered row.
struct HistoryMenuSnapshot {
    static let emptyFolderMessage = "Aucune conversation dans ce dossier."

    static func folderAccessibilityLabel(name: String, count: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        let startsWithFolder: Bool
        if lower == "dossier" {
            startsWithFolder = true
        } else if lower.hasPrefix("dossier"), let next = lower.dropFirst("dossier".count).first {
            startsWithFolder = !next.isLetter
        } else {
            startsWithFolder = false
        }
        let title = startsWithFolder ? trimmed : "Dossier \(trimmed)"
        return count == 1 ? "\(title), 1 conversation" : "\(title), \(count) conversations"
    }

    /// Repère « Brouillon » (issue #230) : uniquement dans les conversations récentes,
    /// ni dans les dossiers ni dans les résultats de recherche.
    static func showsDraftBadge(inFolder: Bool, searching: Bool, hasDraft: Bool) -> Bool {
        !inFolder && !searching && hasDraft
    }

    enum Entry: Identifiable {
        enum ID: Hashable { case folder(UUID), emptyFolder(UUID), conversation(UUID) }
        case folder(ConversationFolder, count: Int, expanded: Bool)
        case emptyFolder(ConversationFolder)
        case conversation(Conversation)

        var id: ID {
            switch self {
            case .folder(let folder, _, _): .folder(folder.id)
            case .emptyFolder(let folder): .emptyFolder(folder.id)
            case .conversation(let conversation): .conversation(conversation.id)
            }
        }
        var conversationID: UUID? {
            if case .conversation(let conversation) = self { return conversation.id }
            return nil
        }
    }

    var folderEntries: [Entry] = []
    var recentConversations: [Conversation] = []
    var visibleConversationIDs: Set<UUID> = []
    var matchingCount = 0
    var isSearching = false
    var recentsExpanded = true
    var queryText = ""
    var searchMatches: [UUID: HistorySearchMatch] = [:]

    func match(for conversationID: UUID) -> HistorySearchMatch? {
        searchMatches[conversationID]
    }

    init(folders: [ConversationFolder] = [], conversations: [Conversation] = [],
         search: String = "", expandedFolderIDs: Set<UUID> = [], recentsExpanded: Bool = true,
         cache: HistorySearchCache = HistorySearchCache()) {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let foldedQuery = HistorySearchText.fold(query)
        isSearching = !query.isEmpty
        queryText = query
        self.recentsExpanded = recentsExpanded || isSearching
        let folderIDs = Set(folders.map(\.id))
        let matches: [Conversation]
        if query.isEmpty {
            matches = conversations
        } else {
            var found: [Conversation] = []
            for conversation in conversations {
                if let match = Self.searchMatch(for: conversation, query: query,
                                                foldedQuery: foldedQuery, cache: cache) {
                    searchMatches[conversation.id] = match
                    found.append(conversation)
                }
            }
            matches = found
        }
        let sortedMatches = matches.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id.uuidString < $1.id.uuidString : $0.updatedAt > $1.updatedAt
        }
        matchingCount = sortedMatches.count
        let grouped = Dictionary(grouping: sortedMatches.filter { $0.folderID.map(folderIDs.contains) == true }) { $0.folderID! }
        for folder in folders.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let children = grouped[folder.id] ?? []
            // A search displays only matching groups, regardless of their saved disclosure state.
            guard !isSearching || !children.isEmpty else { continue }
            let expanded = expandedFolderIDs.contains(folder.id) || isSearching
            folderEntries.append(.folder(folder, count: children.count, expanded: expanded))
            if expanded {
                if children.isEmpty {
                    folderEntries.append(.emptyFolder(folder))
                } else {
                    folderEntries.append(contentsOf: children.map(Entry.conversation))
                    visibleConversationIDs.formUnion(children.map(\.id))
                }
            }
        }
        // Older histories may reference a deleted/missing folder. Keep those chats reachable.
        recentConversations = sortedMatches.filter { $0.folderID.map(folderIDs.contains) != true }
        if self.recentsExpanded { visibleConversationIDs.formUnion(recentConversations.map(\.id)) }
    }

    private static func searchMatch(for conversation: Conversation, query: String,
                                    foldedQuery: String, cache: HistorySearchCache) -> HistorySearchMatch? {
        let conversationID = conversation.id
        let titleKey = HistorySearchCacheKey(conversationID: conversationID, field: .title)
        let titleFolded = cache.foldedText(conversation.title, key: titleKey)
        let titleMatches = titleFolded.contains(foldedQuery: foldedQuery)
        let total = conversation.messages.count
        for (index, message) in conversation.messages.enumerated() {
            let messageKey = HistorySearchCacheKey(conversationID: conversationID,
                                                   messageID: message.id, field: .message)
            let messageFolded = cache.foldedText(message.text, key: messageKey)
            if messageFolded.contains(foldedQuery: foldedQuery) {
                return HistorySearchMatch(
                    conversationID: conversationID,
                    query: query,
                    messageID: message.id,
                    messagePosition: index + 1,
                    messageCount: total,
                    documentName: nil,
                    documentKind: nil,
                    excerpt: HistorySearchText.excerpt(from: message.text, foldedQuery: foldedQuery,
                                                       folded: messageFolded)
                )
            }
            for document in message.documents ?? [] {
                let documentKey = HistorySearchCacheKey(conversationID: conversationID,
                                                        messageID: message.id, documentID: document.id,
                                                        field: .documentText)
                let documentFolded = cache.foldedText(document.text, key: documentKey)
                if documentFolded.contains(foldedQuery: foldedQuery) {
                    return HistorySearchMatch(
                        conversationID: conversationID,
                        query: query,
                        messageID: message.id,
                        messagePosition: index + 1,
                        messageCount: total,
                        documentName: document.name,
                        documentKind: document.kind,
                        excerpt: HistorySearchText.excerpt(from: document.text, foldedQuery: foldedQuery,
                                                           folded: documentFolded)
                    )
                }
            }
            for document in message.documents ?? [] {
                let nameKey = HistorySearchCacheKey(conversationID: conversationID,
                                                    messageID: message.id, documentID: document.id,
                                                    field: .documentName)
                let nameFolded = cache.foldedText(document.name, key: nameKey)
                if nameFolded.contains(foldedQuery: foldedQuery) {
                    let useDocumentText = !document.text.isEmpty
                    let source = useDocumentText ? document.text : document.name
                    let folded: HistoryFoldedText
                    if useDocumentText {
                        let documentKey = HistorySearchCacheKey(conversationID: conversationID,
                                                                messageID: message.id, documentID: document.id,
                                                                field: .documentText)
                        folded = cache.foldedText(document.text, key: documentKey)
                    } else {
                        folded = nameFolded
                    }
                    return HistorySearchMatch(
                        conversationID: conversationID,
                        query: query,
                        messageID: message.id,
                        messagePosition: index + 1,
                        messageCount: total,
                        documentName: document.name,
                        documentKind: document.kind,
                        excerpt: HistorySearchText.excerpt(from: source, foldedQuery: foldedQuery, folded: folded)
                    )
                }
            }
        }
        if titleMatches {
            return HistorySearchMatch(conversationID: conversationID, query: query, messageID: nil,
                                      messagePosition: nil, messageCount: total, documentName: nil,
                                      documentKind: nil, excerpt: "")
        }
        return nil
    }
}

private enum HistoryMenuAction {
    case open(Conversation), select(Conversation), move(Conversation), removeFromFolder(Conversation), delete(Conversation)
    case toggleFolder(UUID), renameFolder(ConversationFolder), deleteFolder(ConversationFolder)
}

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onClose: (() -> Void)? = nil
    /// Demande de sortie du mode éphémère, remise à l’appelant quand la fermeture de
    /// l’historique doit précéder l’alerte (feuille en cours de dismissal).
    var onLeaveEphemeral: ((PendingEphemeralExitAction) -> Void)? = nil
    var transparentTop: Bool = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var pendingDeletion: Conversation?
    @State private var selecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var bulkDeletion: BulkConversationDeletion?
    @State private var expandedFolderIDs: Set<UUID> = []
    @State private var folderEditor: HistoryFolderEditor?
    @State private var folderToDelete: ConversationFolder?
    @State private var movingSelection: HistoryMoveSelection?
    @State private var menu = HistoryMenuSnapshot()
    @State private var searchCache = HistorySearchCache()
    @State private var autoSortCoordinator: AutoSortCoordinator?
    @State private var showingAutoSortPlan = false

    var body: some View {
        VStack(spacing: 0) {
            if !transparentTop {
                Button(action: close) {
                    Color.clear.frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Fermer les conversations")
                .accessibilityHint("Zone au-dessus de l’en-tête")
                .accessibilityIdentifier("history.topDismiss")
            }
            NavigationStack {
                List {
                    if store.isEphemeralMode {
                        Section {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "eye.slash")
                                    .font(.subheadline)
                                    .foregroundStyle(Palette.ink)
                                    .accessibilityHidden(true)
                                Text("Mode éphémère actif. Ouvrir une autre conversation effacera l’échange en cours.")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 6)
                            .listRowBackground(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Palette.surface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Palette.muted.opacity(0.65),
                                                          style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                    )
                            )
                            .listRowInsets(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14))
                            .accessibilityIdentifier("history.ephemeralNotice")
                        }
                    }
                    if selecting && !menu.visibleConversationIDs.isEmpty {
                        SelectAllConversationsRow(
                            filtered: menu.isSearching,
                            total: menu.visibleConversationIDs.count,
                            selected: selectedIDs.intersection(menu.visibleConversationIDs).count,
                            action: toggleAllVisibleConversations
                        )
                        .listRowBackground(Palette.surface)
                        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                    }
                    if !(menu.isSearching && menu.matchingCount == 0) {
                    Section {
                        ForEach(menu.folderEntries) { entry in
                            HistoryMenuEntryRow(entry: entry, selecting: selecting, selectedIDs: selectedIDs,
                                                searching: menu.isSearching, searchQuery: menu.queryText,
                                                searchMatch: entry.conversationID.flatMap { menu.match(for: $0) },
                                                action: handle)
                                .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                                .listRowBackground(entry.conversationID == store.data.selectedConversationID
                                                   && entry.conversationID != nil ? Palette.userBubble : Palette.surface)
                        }
                        if menu.folderEntries.isEmpty && !menu.isSearching {
                            Button { folderEditor = HistoryFolderEditor(folder: nil) } label: {
                                Label("Créer un dossier", systemImage: "folder.badge.plus")
                                    .font(.body).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Palette.surface)
                            .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                        }
                    } header: {
                        HistoryFoldersHeader { folderEditor = HistoryFolderEditor(folder: nil) }
                    }
                    Section {
                        HistoryRecentsHeader(count: menu.recentConversations.count,
                                             expanded: menu.recentsExpanded, searching: menu.isSearching) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                store.setRecentConversationsExpanded(!store.recentConversationsExpanded)
                                refreshMenu()
                            }
                        }
                        .listRowBackground(Palette.surface)
                        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                        if menu.recentsExpanded {
                            ForEach(menu.recentConversations) { conversation in
                                HistoryConversationRow(conversation: conversation, inFolder: false,
                                                       selecting: selecting, isSelected: selectedIDs.contains(conversation.id),
                                                       showsDraft: HistoryMenuSnapshot.showsDraftBadge(
                                                           inFolder: false, searching: menu.isSearching,
                                                           hasDraft: store.hasDraft(for: conversation.id)),
                                                       searchQuery: menu.queryText,
                                                       searchMatch: menu.match(for: conversation.id),
                                                       action: handle)
                                    .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                                    .listRowBackground(conversation.id == store.data.selectedConversationID
                                                       ? Palette.userBubble : Palette.surface)
                            }
                            if menu.recentConversations.isEmpty && !menu.isSearching {
                                Text("Tes conversations sans dossier apparaîtront ici.")
                                    .font(.subheadline).foregroundStyle(Palette.muted)
                                    .padding(.vertical, 12)
                                    .listRowBackground(Palette.surface)
                            }
                        }
                    }
                    } else {
                        Section {
                            HistoryEmptySearchState(query: menu.queryText)
                                .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                                .listRowBackground(Palette.historyBackground)
                                .listRowSeparator(.hidden)
                        }
                    }
                    if let autoSort = autoSortCoordinator, case .applied(let count) = autoSort.state {
                        Section {
                            AutoSortUndoBanner(appliedCount: count, onUndo: autoSort.undo)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Palette.historyBackground)
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(20)
                .environment(\.defaultMinListRowHeight, 44)
                .listRowSeparatorTint(Palette.border)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .contentMargins(.top, 0, for: .scrollContent)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .themedPanel(background: Palette.historyBackground)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HistorySearchBar(search: $search, focused: $searchFocused)
                }
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    HistoryMenuHeader(selecting: selecting, newConversation: {
                        leaveEphemeral(.leaveToEmpty)
                    }, startEphemeral: {
                        leaveEphemeral(.startNewEphemeral)
                    }, cancelSelection: {
                        selecting = false; selectedIDs.removeAll()
                    }, autoSortDot: autoSortCoordinator?.showRedDot ?? false, autoSort: {
                        guard let autoSort = autoSortCoordinator else { return }
                        showingAutoSortPlan = true
                        Task { await autoSort.buildPlan() }
                    }, close: close)
                }
                .toolbar {
                    ToolbarItemGroup(placement: .bottomBar) {
                        if selecting {
                            Button { moveSelection(selectedIDs) } label: {
                                Label("Déplacer", systemImage: "folder")
                                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(selectedIDs.isEmpty)
                            .accessibilityIdentifier("history.bulkMove")
                            Spacer()
                            Button {
                                let ids = selectedIDs.intersection(menu.visibleConversationIDs)
                                if !ids.isEmpty { bulkDeletion = BulkConversationDeletion(ids: ids) }
                            } label: { Label("Supprimer (\(selectedIDs.count))", systemImage: "trash") }
                            .disabled(selectedIDs.isEmpty).frame(minHeight: 44)
                            .accessibilityIdentifier("history.bulkDelete")
                        }
                    }
                }
                .onReceive(store.$data) { data in refreshMenu(data: data) }
                .onChange(of: search) { _, _ in
                    selectedIDs.removeAll()
                    refreshMenu()
                }
                .onChange(of: store.recentConversationsExpanded) { _, _ in refreshMenu() }
            }
        }
        .background(Palette.historyBackground)
        .task {
            if autoSortCoordinator == nil {
                autoSortCoordinator = AutoSortCoordinator(store: store, makeClassifier: store.makeAutoSortClassifier)
            }
        }
        .sheet(isPresented: $showingAutoSortPlan) {
            if let autoSort = autoSortCoordinator { AutoSortPlanView(coordinator: autoSort) }
        }
        .sheet(item: $pendingDeletion) { conversation in
            ConversationDeletionSheet(conversation: conversation)
        }
        .sheet(item: $bulkDeletion) { selection in
            BulkConversationDeletionSheet(selection: selection) {
                selectedIDs.removeAll(); selecting = false
            }
        }
        .sheet(item: $folderEditor) { editor in
            HistoryFolderEditorSheet(folder: editor.folder) { name in
                if let folder = editor.folder { return store.renameFolder(folder.id, name: name) }
                return store.createFolder(name: name) != nil
            }
        }
        .sheet(item: $movingSelection) { selection in
            HistoryMoveToFolderSheet(ids: selection.ids) {
                selectedIDs.removeAll(); selecting = false
            }
        }
        .alert("Supprimer ce dossier ?", isPresented: Binding(
            get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }
        ), presenting: folderToDelete) { folder in
            Button("Annuler", role: .cancel) { folderToDelete = nil }
            Button("Supprimer le dossier", role: .destructive) {
                _ = store.deleteFolder(folder.id)
                expandedFolderIDs.remove(folder.id)
                refreshMenu()
                folderToDelete = nil
            }
        } message: { folder in
            Text("Le dossier « \(folder.name) » sera supprimé. Ses conversations seront conservées.")
        }
    }

    private func refreshMenu(data: AppData? = nil) {
        let data = data ?? store.data
        menu = HistoryMenuSnapshot(folders: data.folders ?? [], conversations: data.conversations,
                                   search: search, expandedFolderIDs: expandedFolderIDs,
                                   recentsExpanded: store.recentConversationsExpanded,
                                   cache: searchCache)
        // Collapsing a group must never leave hidden chats selected for a bulk action.
        selectedIDs.formIntersection(menu.visibleConversationIDs)
    }

    private func handle(_ action: HistoryMenuAction) {
        switch action {
        case .open(let conversation):
            if selecting {
                if selectedIDs.contains(conversation.id) { selectedIDs.remove(conversation.id) }
                else { selectedIDs.insert(conversation.id) }
            } else if let match = menu.match(for: conversation.id), let messageID = match.messageID {
                leaveEphemeral(.openConversationAtMessage(conversation, messageID: messageID, query: match.query))
            } else {
                leaveEphemeral(.openConversation(conversation))
            }
        case .select(let conversation):
            guard !selecting else { return }
            searchFocused = false; selecting = true; selectedIDs = [conversation.id]
        case .move(let conversation): moveSelection([conversation.id])
        case .removeFromFolder(let conversation): _ = store.moveConversations(ids: [conversation.id], to: nil)
        case .delete(let conversation):
            if store.requestConversationDeletion(conversation) { pendingDeletion = conversation }
        case .toggleFolder(let id):
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                if expandedFolderIDs.contains(id) { expandedFolderIDs.remove(id) }
                else { expandedFolderIDs.insert(id) }
                refreshMenu()
            }
        case .renameFolder(let folder): folderEditor = HistoryFolderEditor(folder: folder)
        case .deleteFolder(let folder): folderToDelete = folder
        }
    }

    private func toggleAllVisibleConversations() {
        let ids = menu.visibleConversationIDs
        if ids.isSubset(of: selectedIDs) { selectedIDs.subtract(ids) }
        else { selectedIDs.formUnion(ids) }
    }
    private func moveSelection(_ ids: Set<UUID>) {
        let existing = ids.intersection(menu.visibleConversationIDs)
        guard !existing.isEmpty else { return }
        searchFocused = false
        movingSelection = HistoryMoveSelection(ids: existing)
    }
    private func close() { if let onClose { onClose() } else { dismiss() } }

    /// Quitte l’historique puis demande la sortie du mode éphémère. L’appelant peut
    /// différer la demande jusqu’à la fin de la fermeture de la feuille : avant
    /// iOS 17.4, une alerte présentée pendant ce dismissal n’apparaît pas.
    private func leaveEphemeral(_ action: PendingEphemeralExitAction) {
        close()
        if let onLeaveEphemeral { onLeaveEphemeral(action) } else { store.requestLeaveEphemeral(action) }
    }
}

private struct HistoryMenuHeader: View {
    let selecting: Bool
    let newConversation: () -> Void
    let startEphemeral: () -> Void
    let cancelSelection: () -> Void
    let autoSortDot: Bool
    let autoSort: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Eudes").font(.title3.weight(.medium))
                Spacer(minLength: 0)
                if selecting {
                    RoundButton(symbol: "arrow.uturn.backward", label: "Annuler la sélection", action: cancelSelection)
                        .accessibilityIdentifier("history.cancelSelection")
                } else {
                    AutoSortEntryButton(showRedDot: autoSortDot, action: autoSort)
                    RoundButton(symbol: "eye.slash", label: "Conversation éphémère", action: startEphemeral)
                        .accessibilityIdentifier("history.newEphemeral")
                    RoundButton(symbol: "square.and.pencil", label: "Nouvelle conversation", action: newConversation)
                        .accessibilityIdentifier("history.newConversation")
                }
                RoundButton(symbol: "xmark", label: "Fermer les conversations", action: close)
                    .accessibilityIdentifier("history.close")
            }
            Text("Conversations").font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        .background(Palette.historyBackground)
    }
}

private struct HistorySearchBar: View {
    @Binding var search: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted).accessibilityHidden(true)
            TextField("Rechercher", text: $search)
                .focused(focused).autocorrectionDisabled().submitLabel(.search)
                .onSubmit { focused.wrappedValue = false }
                .accessibilityLabel("Rechercher dans les conversations et documents joints")
                .accessibilityIdentifier("history.search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Effacer la recherche")
                .accessibilityIdentifier("history.clearSearch")
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityIdentifier("history.searchSurface")
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Palette.historyBackground)
    }
}

private struct HistoryFoldersHeader: View {
    let add: () -> Void
    var body: some View {
        HStack {
            Text("DOSSIERS").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: add) {
                Image(systemName: "folder.badge.plus").font(.system(size: 20))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Créer un dossier")
            .accessibilityIdentifier("history.addFolder")
        }
        .textCase(nil)
    }
}

private struct HistoryRecentsHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let count: Int
    let expanded: Bool
    let searching: Bool
    let toggle: () -> Void
    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        Button(action: toggle) {
            layout {
                Text("Récentes").font(.body.weight(.semibold))
                if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                HStack {
                    Text(count, format: .number)
                        .font(dynamicTypeSize.isAccessibilitySize ? .caption : .body)
                        .foregroundStyle(Palette.muted).monospacedDigit()
                    if dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                }
            }
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 8 : 0)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(searching)
        .accessibilityLabel(count == 1 ? "Récentes, 1 conversation" : "Récentes, \(count) conversations")
        .accessibilityValue(expanded ? "Dépliées" : "Repliées")
        .accessibilityHint(searching ? "Les résultats restent visibles pendant la recherche." : "Afficher ou masquer les conversations récentes.")
        .accessibilityIdentifier("history.toggleRecents")
    }
}

private struct HistoryMenuEntryRow: View {
    let entry: HistoryMenuSnapshot.Entry
    let selecting: Bool
    let selectedIDs: Set<UUID>
    let searching: Bool
    let searchQuery: String
    let searchMatch: HistorySearchMatch?
    let action: (HistoryMenuAction) -> Void

    var body: some View {
        VStack(spacing: 0) {
            switch entry {
            case .folder(let folder, let count, let expanded):
                HistoryFolderRow(folder: folder, count: count, expanded: expanded, searching: searching,
                                 toggle: { action(.toggleFolder(folder.id)) },
                                 rename: { action(.renameFolder(folder)) },
                                 delete: { action(.deleteFolder(folder)) })
            case .emptyFolder(let folder):
                HistoryEmptyFolderRow(folder: folder)
            case .conversation(let conversation):
                HistoryConversationRow(conversation: conversation, inFolder: true, selecting: selecting,
                                       isSelected: selectedIDs.contains(conversation.id), showsDraft: false,
                                       searchQuery: searchQuery, searchMatch: searchMatch, action: action)
            }
        }
    }
}

private struct HistoryEmptyFolderRow: View {
    let folder: ConversationFolder

    var body: some View {
        Text(HistoryMenuSnapshot.emptyFolderMessage)
            .font(.subheadline)
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 44)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("history.folderEmpty.\(folder.id.uuidString)")
    }
}

private struct HistoryFolderRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let folder: ConversationFolder
    let count: Int
    let expanded: Bool
    let searching: Bool
    let toggle: () -> Void
    let rename: () -> Void
    let delete: () -> Void
    var body: some View {
        let detailsLayout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: "folder").font(.system(size: 17))
                    .frame(width: 32, height: 32)
                    .background(Palette.userBubble, in: RoundedRectangle(cornerRadius: 10))
                detailsLayout {
                    Text(folder.name).font(.body).lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(count, format: .number)
                        .font(dynamicTypeSize.isAccessibilitySize ? .caption : .body)
                        .foregroundStyle(Palette.muted).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
            }
            .foregroundStyle(Palette.ink)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(searching)
        .contextMenu {
            Button("Renommer", systemImage: "pencil", action: rename)
            Button("Supprimer le dossier", systemImage: "trash", role: .destructive, action: delete)
        }
        .accessibilityLabel(HistoryMenuSnapshot.folderAccessibilityLabel(name: folder.name, count: count))
        .accessibilityValue(expanded ? "Ouvert" : "Fermé")
        .accessibilityAction(named: Text("Renommer"), rename)
        .accessibilityAction(named: Text("Supprimer le dossier"), delete)
        .accessibilityIdentifier("history.folder.\(folder.id.uuidString)")
    }
}

/// Pastille discrète « Brouillon » avec crayon, fidèle à la maquette de l’issue #230.
private struct HistoryDraftBadge: View {
    let conversationID: UUID

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "pencil")
                .font(.system(size: 9, weight: .semibold))
            Text("Brouillon")
                .font(.system(size: 9.5, weight: .semibold))
        }
        .foregroundStyle(Palette.muted)
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .background(Palette.surface, in: Capsule())
        .overlay(Capsule().stroke(Palette.border, lineWidth: 0.5))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Brouillon")
        .accessibilityIdentifier("history.draftBadge.\(conversationID.uuidString)")
    }
}

private struct HistoryConversationRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var store: AppStore
    let conversation: Conversation
    let inFolder: Bool
    let selecting: Bool
    let isSelected: Bool
    let showsDraft: Bool
    let searchQuery: String
    let searchMatch: HistorySearchMatch?
    let action: (HistoryMenuAction) -> Void

    var body: some View {
        Button { action(.open(conversation)) } label: {
            HStack(spacing: 10) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(Palette.accent)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(HistorySearchText.highlightedText(conversation.title, query: searchQuery))
                        .font(.body).foregroundStyle(Palette.ink)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    Text(store.serverSummary(serverID: conversation.serverID, model: conversation.model))
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                    if let match = searchMatch, !searchQuery.isEmpty {
                        if let documentName = match.documentName, let documentKind = match.documentKind {
                            resultDocumentChip(name: documentName, kind: documentKind)
                        }
                        if !match.excerpt.isEmpty {
                            Text(HistorySearchText.highlightedText(match.excerpt, query: searchQuery))
                                .font(.footnote)
                                .foregroundStyle(Palette.ink.opacity(0.8))
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("history.result.excerpt.\(conversation.id.uuidString)")
                        }
                        Text(resultMeta(match))
                            .font(.caption2)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .accessibilityIdentifier("history.result.meta.\(conversation.id.uuidString)")
                    }
                    if let parentID = conversation.parentConversationID,
                       let parent = store.data.conversations.first(where: { $0.id == parentID }) {
                        Label("À partir de « \(parent.title) »", systemImage: "link")
                            .font(.caption2)
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsDraft {
                    HistoryDraftBadge(conversationID: conversation.id)
                }
            }
            .padding(.leading, inFolder ? 12 : 0)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !selecting {
                Button("Déplacer vers un dossier", systemImage: "folder") { action(.move(conversation)) }
                if inFolder {
                    Button("Retirer du dossier", systemImage: "folder.badge.minus") { action(.removeFromFolder(conversation)) }
                }
                Button("Sélectionner", systemImage: "checkmark.circle") { action(.select(conversation)) }
                Button("Supprimer", systemImage: "trash", role: .destructive) { action(.delete(conversation)) }
            }
        }
        .accessibilityAction(named: Text("Activer la sélection multiple")) { action(.select(conversation)) }
        .accessibilityAction(named: Text("Déplacer vers un dossier")) { action(.move(conversation)) }
        .accessibilityAction(named: Text("Supprimer")) { action(.delete(conversation)) }
        .accessibilityValue(selecting ? (isSelected ? "Sélectionnée" : "Non sélectionnée") : "")
        .accessibilityIdentifier("history.conversation.\(conversation.id.uuidString)")
        .swipeActions(allowsFullSwipe: false) {
            if !selecting {
                Button("Supprimer", systemImage: "trash") { action(.delete(conversation)) }.tint(Palette.accent)
                Button("Déplacer", systemImage: "folder") { action(.move(conversation)) }.tint(.gray)
            }
        }
    }

    private func resultDocumentChip(name: String, kind: DocumentKind) -> some View {
        HStack(spacing: 6) {
            Text(kind.badge)
                .font(.system(size: 9, weight: .bold))
                .tracking(0.2)
                .foregroundStyle(Palette.background)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Palette.ink, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityHidden(true)
            Text(HistorySearchText.highlightedText(name, query: searchQuery))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 4)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .background(Palette.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Palette.border, lineWidth: Palette.separatorWidth)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Document joint : \(name)")
        .accessibilityIdentifier("history.result.document.\(conversation.id.uuidString)")
    }

    private static let resultDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "d MMMM"
        return formatter
    }()

    private func resultMeta(_ match: HistorySearchMatch) -> String {
        let date = Self.resultDateFormatter.string(from: conversation.updatedAt)
        return "\(match.positionLabel) · \(date)"
    }
}

private struct HistoryEmptySearchState: View {
    let query: String

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Palette.muted)
                .frame(width: 48, height: 48)
                .background(Palette.surface, in: Circle())
                .accessibilityHidden(true)
            Text("Aucun résultat.")
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.ink)
            Text("Aucune conversation ni pièce jointe ne contient « \(query) ».")
                .font(.footnote)
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 88)
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("history.emptySearch")
    }
}

private struct HistoryFolderEditor: Identifiable {
    let id = UUID()
    let folder: ConversationFolder?
}

private struct HistoryFolderEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let folder: ConversationFolder?
    let save: (String) -> Bool
    @State private var name: String
    @State private var saveFailed = false
    init(folder: ConversationFolder?, save: @escaping (String) -> Bool) {
        self.folder = folder; self.save = save; _name = State(initialValue: folder?.name ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nom du dossier", text: $name).submitLabel(.done)
                    .accessibilityIdentifier("history.folderName")
                if saveFailed {
                    Text("Impossible d’enregistrer le dossier. Réessaie.")
                        .foregroundStyle(.red).accessibilityIdentifier("history.folderSaveError")
                }
            }
            .navigationTitle(folder == nil ? "Nouveau dossier" : "Renommer le dossier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        if save(name) { dismiss() } else { saveFailed = true }
                    }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("history.saveFolder")
                }
            }
        }.presentationDetents([.medium, .large])
    }
}

private struct HistoryMoveSelection: Identifiable {
    let id = UUID()
    let ids: Set<UUID>
}

private struct HistoryMoveToFolderSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let ids: Set<UUID>
    let completed: () -> Void
    @State private var creatingFolder = false
    @State private var newFolderName = ""
    @State private var moveFailed = false
    private var folders: [ConversationFolder] { (store.data.folders ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    var body: some View {
        NavigationStack {
            List {
                if moveFailed {
                    Text("Impossible d’enregistrer le déplacement. Réessaie.")
                        .foregroundStyle(.red).accessibilityIdentifier("history.moveError")
                }
                ForEach(folders) { folder in
                    Button { move(to: folder.id) } label: {
                        Label(folder.name, systemImage: "folder")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("history.moveTo.\(folder.id.uuidString)")
                }
                Button { creatingFolder = true } label: {
                    Label("Nouveau dossier", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityIdentifier("history.moveNewFolder")
                Button { move(to: nil) } label: {
                    Label("Sans dossier", systemImage: "tray")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }.accessibilityIdentifier("history.moveUnfiled")
            }
            .navigationTitle(ids.count == 1 ? "Déplacer la conversation" : "Déplacer les conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } } }
            .alert("Nouveau dossier", isPresented: $creatingFolder) {
                TextField("Nom du dossier", text: $newFolderName)
                Button("Annuler", role: .cancel) { newFolderName = "" }
                Button("Créer et déplacer") {
                    if let id = store.createFolder(name: newFolderName) { move(to: id) }
                    else { moveFailed = true }
                    newFolderName = ""
                }.disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.presentationDetents([.medium, .large])
    }
    private func move(to folderID: UUID?) {
        if store.moveConversations(ids: ids, to: folderID) { completed(); dismiss() }
        else { moveFailed = true }
    }
}

private struct SelectAllConversationsRow: View {
    let filtered: Bool
    let total: Int
    let selected: Int
    let action: () -> Void

    private var allSelected: Bool { total > 0 && selected == total }
    private var symbol: String {
        allSelected ? "checkmark.circle.fill" : (selected > 0 ? "minus.circle.fill" : "circle")
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Palette.accent)
                if allSelected {
                    Text(filtered ? "Désélectionner tous les résultats" : "Désélectionner toutes les conversations")
                } else {
                    Text(filtered ? "Sélectionner tous les résultats" : "Sélectionner toutes les conversations")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(allSelected ? "Tout sélectionné" : (selected > 0 ? "Sélection partielle" : "Aucune sélection"))
        .accessibilityIdentifier("history.selectAll")
    }
}

struct ConversationDeletionSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let conversation: Conversation
    @State private var doNotAskAgain = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Supprimer cette conversation ?").font(.title2.bold())
                Text(conversation.title).font(.headline).lineLimit(3)
                Text("Cette conversation sera supprimée de cet appareil. Les autres conversations seront conservées.")
                    .foregroundStyle(Palette.muted)
                Toggle(isOn: $doNotAskAgain) {
                    Label("Ne plus demander", systemImage: doNotAskAgain ? "checkmark.square.fill" : "square")
                }
                .toggleStyle(.button)
                .accessibilityIdentifier("deletion.doNotAskAgain")
                Text("Pour les prochaines suppressions individuelles de conversations.")
                    .font(.caption).foregroundStyle(Palette.muted)
                HStack {
                    Button("Annuler", role: .cancel) { dismiss() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Supprimer") {
                        store.confirmConversationDeletion(conversation, doNotAskAgain: doNotAskAgain)
                        dismiss()
                    }.buttonStyle(.borderedProminent).tint(Palette.accent).foregroundStyle(Palette.onAccent)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.surface)
        }
        .presentationDetents([.medium, .large])
    }
}

private struct BulkConversationDeletion: Identifiable {
    let id = UUID()
    let ids: Set<UUID>
}

private struct BulkConversationDeletionSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let selection: BulkConversationDeletion
    let completed: () -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if selection.ids.count == 1 {
                        Text("Supprimer 1 conversation ?").font(.title2.bold())
                    } else {
                        Text("Supprimer \(selection.ids.count) conversations ?").font(.title2.bold())
                    }
                    Text("Seules les conversations sélectionnées seront supprimées de cet appareil. Cette action est irréversible.")
                    Button("Annuler", role: .cancel) { dismiss() }.buttonStyle(.bordered)
                    Button(role: .destructive) {
                        if store.confirmConversationDeletions(ids: selection.ids) { completed(); dismiss() }
                    } label: {
                        if selection.ids.count == 1 {
                            Text("Supprimer 1 conversation")
                        } else {
                            Text("Supprimer \(selection.ids.count) conversations")
                        }
                    }.buttonStyle(PrimaryButtonStyle())
                }.padding(24)
            }.background(Palette.surface)
        }.presentationDetents([.medium, .large])
    }
}
