import Foundation
import SwiftUI

enum DocumentLibraryPresentation {
    static func usage(_ count: Int) -> String {
        "utilisé dans \(count) " + (count > 1 ? "conversations" : "conversation")
    }

    static func count(_ value: Int) -> String {
        "\(value) " + (value > 1 ? "conversations" : "conversation")
    }

    static func meta(_ document: DocumentLibraryItem, usage: Int) -> String {
        "\(document.kind.title) · \(DocumentPresentation.bytes(document.sourceBytes)) · \(Self.usage(usage))"
    }
}

struct DocumentLibraryRow: View {
    let document: DocumentLibraryItem
    let usage: Int

    var body: some View {
        HStack(spacing: 12) {
            DocumentKindBadge(kind: document.kind, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(document.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(DocumentLibraryPresentation.meta(document, usage: usage))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

struct DocumentLibrarySettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showImporter = false
    @State private var importing = false
    @State private var selectedDocument: DocumentLibraryItem?

    var body: some View {
        Form {
            if let error = store.libraryLoadError {
                Section("ERREUR") {
                    Text(error)
                        .foregroundStyle(Palette.warningText)
                }
            }
            Section("DOCUMENTS GARDÉS") {
                if store.libraryDocuments.isEmpty {
                    Text("Aucun document conservé. L’import ci-dessous est toujours explicite.")
                        .font(.callout)
                        .foregroundStyle(Palette.muted)
                }
                ForEach(store.libraryDocuments) { document in
                    Button { selectedDocument = document } label: {
                        DocumentLibraryRow(document: document, usage: store.libraryUsageCount(id: document.id))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.document.\(document.id.uuidString)")
                }
            }
            Section("AJOUTER") {
                Button {
                    showImporter = true
                } label: {
                    Label("Importer un document", systemImage: "plus.doc")
                }
                .disabled(importing)
                .accessibilityIdentifier("library.import")
                if importing {
                    ProgressView("Lecture du document…")
                }
                Text("PDF, Markdown, TXT, CSV, JSON ou code source. Le fichier d’origine et son texte extrait seront conservés uniquement après cette action.")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
            Section("STOCKAGE") {
                LabeledContent("Espace utilisé", value: "\(DocumentPresentation.bytes(store.libraryTotalBytes)) / \(DocumentPresentation.bytes(DocumentLibraryStore.maxTotalBytes))")
                Text("Limites : 200 Mo au total, 20 Mo par PDF et 2 Mo par autre document. Les fichiers sont protégés et exclus des sauvegardes iOS.")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            }
        }
        .scrollContentBackground(.hidden)
        .themedPanel()
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: DocumentImport.allowedContentTypes,
                      allowsMultipleSelection: false,
                      onCompletion: importDocument)
        .sheet(item: $selectedDocument) { document in
            DocumentLibraryDetailView(document: document)
                .environmentObject(store)
        }
        .onAppear { store.refreshLibrary() }
    }

    private func importDocument(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first, !importing else { return }
            importing = true
            Task { @MainActor in
                do {
                    let imported = try await DocumentImport.loadPreservingOriginal(url)
                    _ = store.importToLibrary(attachment: imported.attachment, original: imported.original)
                } catch {
                    store.notice = friendlyError(error)
                }
                importing = false
            }
        case .failure(let error):
            if (error as NSError).code == NSUserCancelledError { return }
            store.notice = friendlyError(error)
        }
    }
}

struct DocumentLibraryDetailView: View {
    let document: DocumentLibraryItem
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var autoDeletionEnabled: Bool
    @State private var days: Int
    @State private var confirmDeletion = false
    @State private var showText = false

    init(document: DocumentLibraryItem) {
        self.document = document
        _name = State(initialValue: document.name)
        _autoDeletionEnabled = State(initialValue: document.autoDeletionDays != nil)
        _days = State(initialValue: document.autoDeletionDays ?? 30)
    }

    private var currentDocument: DocumentLibraryItem {
        store.libraryDocuments.first { $0.id == document.id } ?? document
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        DocumentKindBadge(kind: currentDocument.kind, size: 42)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(currentDocument.name)
                                .font(.headline)
                                .lineLimit(2)
                            Text(DocumentPresentation.bytes(currentDocument.sourceBytes))
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
                Section("INFORMATIONS") {
                    LabeledContent("Type", value: currentDocument.kind.title)
                    LabeledContent("Texte extrait", value: "\(currentDocument.text.count.formatted()) caractères")
                    LabeledContent("Utilisé dans", value: DocumentLibraryPresentation.count(store.libraryUsageCount(id: currentDocument.id)))
                    LabeledContent("Ajouté le", value: currentDocument.createdAt.formatted(date: .abbreviated, time: .omitted))
                }
                Section("GESTION") {
                    TextField("Nom du document", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Enregistrer le nom") { saveName() }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || name == currentDocument.name)
                    Toggle("Suppression automatique", isOn: Binding(
                        get: { autoDeletionEnabled },
                        set: { enabled in
                            let newDays = enabled ? days : nil
                            if store.setLibraryDocumentAutoDeletion(id: currentDocument.id, days: newDays) {
                                autoDeletionEnabled = enabled
                                if !store.libraryDocuments.contains(where: { $0.id == currentDocument.id }) {
                                    dismiss()
                                }
                            }
                        }
                    ))
                    Text("Désactivée par défaut. Le délai court à partir de l’ajout du document.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                    if autoDeletionEnabled {
                        Stepper("Après \(days) jours", value: Binding(
                            get: { days },
                            set: { newValue in
                                if store.setLibraryDocumentAutoDeletion(id: currentDocument.id, days: newValue) {
                                    days = newValue
                                    if !store.libraryDocuments.contains(where: { $0.id == currentDocument.id }) {
                                        dismiss()
                                    }
                                }
                            }
                        ), in: 1...DocumentLibraryStore.maxAutoDeletionDays)
                    }
                    Button("Voir le texte extrait") { showText = true }
                    Button(role: .destructive) { confirmDeletion = true } label: {
                        Label("Retirer de la bibliothèque", systemImage: "trash")
                    }
                    Text("Les extraits déjà envoyés restent dans l’historique. Le fichier d’origine n’est jamais joint comme fichier au modèle.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .themedPanel()
            .navigationTitle(currentDocument.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarAccessibilityName(currentDocument.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .alert("Retirer ce document ?", isPresented: $confirmDeletion) {
            Button("Annuler", role: .cancel) {}
            Button("Retirer", role: .destructive) {
                if store.deleteLibraryDocument(id: currentDocument.id) { dismiss() }
            }
        } message: {
            Text("Le fichier d’origine et le texte conservé dans la bibliothèque seront supprimés. Les conversations ne seront pas modifiées.")
        }
        .sheet(isPresented: $showText) {
            DocumentTextSheet(document: currentDocument.attachment)
        }
        .onAppear { synchronize() }
    }

    private func synchronize() {
        name = currentDocument.name
        autoDeletionEnabled = currentDocument.autoDeletionDays != nil
        days = currentDocument.autoDeletionDays ?? 30
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            store.notice = DocumentLibraryError.invalidName.localizedDescription
            return
        }
        if store.renameLibraryDocument(id: currentDocument.id, name: trimmed) {
            name = trimmed
        }
    }
}

struct DocumentLibraryPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("DOCUMENTS GARDÉS") {
                    if store.libraryDocuments.isEmpty {
                        Text("La bibliothèque est vide. Ajoute un document depuis Réglages › Bibliothèque.")
                            .foregroundStyle(Palette.muted)
                    }
                    ForEach(store.libraryDocuments) { document in
                        Button {
                            if store.addDocument(document.attachment) { dismiss() }
                        } label: {
                            DocumentLibraryRow(document: document, usage: store.libraryUsageCount(id: document.id))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("library.picker.\(document.id.uuidString)")
                    }
                }
                Section {
                    Text("Le texte extrait sera joint au prochain message. Le fichier d’origine ne sera jamais transmis.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }
            .scrollContentBackground(.hidden)
            .themedPanel()
            .navigationTitle("Depuis la bibliothèque")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarAccessibilityName("Depuis la bibliothèque")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
            }
        }
        .onAppear { store.refreshLibrary() }
    }
}
