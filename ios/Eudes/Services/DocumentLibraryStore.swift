import Foundation

struct DocumentLibraryItem: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var kind: DocumentKind
    var pageCount: Int?
    var sourceBytes: Int
    var text: String
    var createdAt: Date
    var autoDeletionDays: Int?
    var fileExtension: String

    init(id: UUID = UUID(), name: String, kind: DocumentKind, pageCount: Int? = nil,
         sourceBytes: Int, text: String, createdAt: Date = Date(),
         autoDeletionDays: Int? = nil, fileExtension: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.pageCount = pageCount
        self.sourceBytes = sourceBytes
        self.text = text
        self.createdAt = createdAt
        self.autoDeletionDays = autoDeletionDays
        self.fileExtension = fileExtension
    }

    var textBytes: Int { text.utf8.count }

    var attachment: DocumentAttachment {
        DocumentAttachment(name: name, kind: kind, pageCount: pageCount,
                           sourceBytes: sourceBytes, text: text, libraryID: id)
    }
}

enum DocumentLibraryError: LocalizedError, Equatable {
    case totalLimit
    case invalidName
    case invalidAutoDeletion
    case unreadable
    case unsupportedVersion
    case missingItem

    var errorDescription: String? {
        switch self {
        case .totalLimit:
            return "Bibliothèque pleine : 200 Mo maximum au total. Retire un document avant d’en ajouter un autre."
        case .invalidName:
            return "Le nom du document doit contenir au moins un caractère."
        case .invalidAutoDeletion:
            return "La suppression automatique doit être réglée entre 1 et 365 jours."
        case .unreadable:
            return "La bibliothèque n’a pas pu être lue ou enregistrée. Tes conversations sont inchangées."
        case .unsupportedVersion:
            return "Cette version de la bibliothèque n’est pas prise en charge. Elle a été conservée sans modification."
        case .missingItem:
            return "Ce document n’est plus dans la bibliothèque."
        }
    }
}

final class DocumentLibraryStore {
    static let maxTotalBytes = 200 * 1024 * 1024
    static let maxAutoDeletionDays = 365

    private struct Metadata: Codable {
        var schemaVersion = 1
        var documents: [DocumentLibraryItem]
    }

    private let manager: FileManager
    private let directory: URL
    private let filesDirectory: URL
    private let metadataFile: URL
    private let totalByteLimit: Int
    private(set) var documents: [DocumentLibraryItem] = []

    var totalBytes: Int {
        documents.reduce(0) { $0 + $1.sourceBytes }
    }

    init(directory: URL? = nil, totalByteLimit: Int = DocumentLibraryStore.maxTotalBytes) throws {
        precondition(totalByteLimit > 0)
        let manager = FileManager.default
        self.manager = manager
        let base = try directory ?? manager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appendingPathComponent("EudesPrivate", isDirectory: true)
        self.directory = base.appendingPathComponent("DocumentLibrary", isDirectory: true)
        self.filesDirectory = self.directory.appendingPathComponent("files", isDirectory: true)
        self.metadataFile = self.directory.appendingPathComponent("documents.json")
        self.totalByteLimit = totalByteLimit
        try manager.createDirectory(at: filesDirectory, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.complete])
        try protect(self.directory)
        try protect(filesDirectory)
    }

    @discardableResult
    func load(now: Date = Date()) throws -> [DocumentLibraryItem] {
        guard manager.fileExists(atPath: metadataFile.path) else {
            documents = []
            return documents
        }
        try protect(metadataFile)
        let data = try Data(contentsOf: metadataFile)
        let metadata = try JSONDecoder().decode(Metadata.self, from: data)
        guard metadata.schemaVersion == 1 else { throw DocumentLibraryError.unsupportedVersion }
        guard Set(metadata.documents.map(\.id)).count == metadata.documents.count else {
            throw DocumentLibraryError.unreadable
        }
        var referencedNames: Set<String> = []
        for item in metadata.documents {
            let name = try validatedName(item.name)
            guard item.name == name,
                  item.fileExtension == normalizedExtension(item.fileExtension),
                  item.sourceBytes >= 0,
                  item.textBytes <= DocumentAttachment.maxTextBytes,
                  validAutoDeletion(item.autoDeletionDays) else {
                throw DocumentLibraryError.unreadable
            }
            referencedNames.insert(try fileURL(for: item).lastPathComponent)
        }
        try cleanupUnreferencedFiles(referencedNames: referencedNames)
        for item in metadata.documents {
            let url = try fileURL(for: item)
            let attributes = try manager.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? NSNumber, size.intValue == item.sourceBytes else {
                throw DocumentLibraryError.unreadable
            }
            try protect(url)
        }
        documents = metadata.documents.sorted { $0.createdAt > $1.createdAt }
        try purgeExpired(now: now)
        return documents
    }

    func add(attachment: DocumentAttachment, original: DocumentImport.Original,
             now: Date = Date()) throws -> DocumentLibraryItem {
        try DocumentAttachment.validate([attachment])
        guard !original.data.isEmpty else { throw DocumentLibraryError.unreadable }
        let perDocumentLimit = attachment.kind == .pdf ? DocumentImport.maxPDFBytes : DocumentImport.maxTextBytes
        guard original.data.count <= perDocumentLimit else { throw DocumentAttachmentError.tooLarge }
        guard totalBytes + original.data.count <= totalByteLimit else { throw DocumentLibraryError.totalLimit }
        let item = DocumentLibraryItem(
            name: try validatedName(attachment.name),
            kind: attachment.kind,
            pageCount: attachment.pageCount,
            sourceBytes: original.data.count,
            text: attachment.text,
            createdAt: now,
            fileExtension: normalizedExtension(original.fileExtension)
        )
        let url = try fileURL(for: item)
        try original.data.write(to: url, options: [.atomic, .completeFileProtection])
        try protect(url)
        let previous = documents
        documents = (documents + [item]).sorted { $0.createdAt > $1.createdAt }
        do {
            try persistMetadata()
        } catch {
            documents = previous
            try? manager.removeItem(at: url)
            throw error
        }
        return item
    }

    func rename(id: UUID, to newName: String) throws -> DocumentLibraryItem {
        guard let index = documents.firstIndex(where: { $0.id == id }) else {
            throw DocumentLibraryError.missingItem
        }
        let previous = documents
        documents[index].name = try validatedName(newName)
        do {
            try persistMetadata()
        } catch {
            documents = previous
            throw error
        }
        return documents[index]
    }

    func setAutoDeletion(id: UUID, days: Int?) throws -> DocumentLibraryItem {
        guard validAutoDeletion(days) else { throw DocumentLibraryError.invalidAutoDeletion }
        guard let index = documents.firstIndex(where: { $0.id == id }) else {
            throw DocumentLibraryError.missingItem
        }
        let previous = documents
        documents[index].autoDeletionDays = days
        do {
            try persistMetadata()
        } catch {
            documents = previous
            throw error
        }
        return documents[index]
    }

    func remove(id: UUID) throws {
        guard let item = documents.first(where: { $0.id == id }) else {
            throw DocumentLibraryError.missingItem
        }
        try remove(items: [item])
    }

    func purgeExpired(now: Date = Date()) throws {
        let expired = documents.filter { item in
            guard let days = item.autoDeletionDays else { return false }
            let interval = TimeInterval(days) * 24 * 60 * 60
            return now >= item.createdAt.addingTimeInterval(interval)
        }
        guard !expired.isEmpty else { return }
        try remove(items: expired)
    }

    func fileURL(for item: DocumentLibraryItem) throws -> URL {
        guard item.fileExtension == normalizedExtension(item.fileExtension) else {
            throw DocumentLibraryError.unreadable
        }
        let suffix = item.fileExtension.isEmpty ? "" : ".\(item.fileExtension)"
        return filesDirectory.appendingPathComponent(item.id.uuidString + suffix)
    }

    private func remove(items: [DocumentLibraryItem]) throws {
        let previous = documents
        let identifiers = Set(items.map(\.id))
        documents.removeAll { identifiers.contains($0.id) }
        do {
            try persistMetadata()
        } catch {
            documents = previous
            throw error
        }
        var firstError: Error?
        for item in items {
            let url = try fileURL(for: item)
            guard manager.fileExists(atPath: url.path) else { continue }
            do {
                try manager.removeItem(at: url)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    private func cleanupUnreferencedFiles(referencedNames: Set<String>) throws {
        let urls = try manager.contentsOfDirectory(at: filesDirectory,
                                                   includingPropertiesForKeys: [.isRegularFileKey],
                                                   options: [])
        for url in urls where !referencedNames.contains(url.lastPathComponent) {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            try manager.removeItem(at: url)
        }
    }

    private func persistMetadata() throws {
        let metadata = Metadata(documents: documents)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(metadata)
        try data.write(to: metadataFile, options: [.atomic, .completeFileProtection])
        try protect(metadataFile)
    }

    private func validatedName(_ value: String) throws -> String {
        var filtered = ""
        for scalar in value.unicodeScalars
        where scalar != "\n" && scalar != "\t" && !CharacterSet.controlCharacters.contains(scalar) {
            filtered.unicodeScalars.append(scalar)
        }
        let name = String(filtered.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !name.isEmpty else { throw DocumentLibraryError.invalidName }
        return name
    }

    private func normalizedExtension(_ value: String) -> String {
        let filtered = value.lowercased().filter { $0.isLetter || $0.isNumber }
        return String(filtered.prefix(16))
    }

    private func validAutoDeletion(_ days: Int?) -> Bool {
        guard let days else { return true }
        return (1...DocumentLibraryStore.maxAutoDeletionDays).contains(days)
    }

    private func protect(_ value: URL) throws {
        var url = value
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }
}
