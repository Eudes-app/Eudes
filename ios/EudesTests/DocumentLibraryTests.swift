import Foundation
import XCTest
@testable import Eudes

final class DocumentLibraryTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func original(_ value: String, extension fileExtension: String = "txt") -> DocumentImport.Original {
        DocumentImport.Original(data: Data(value.utf8), fileExtension: fileExtension)
    }

    func testLibraryPersistsOriginalAndMetadataWithPrivateProtection() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("notes.md")
        let bytes = Data("# Décisions fictives\n- Jeudi".utf8)
        try bytes.write(to: source)
        let imported = try DocumentImport.loadSyncPreservingOriginal(source)
        let library = try DocumentLibraryStore(directory: directory)
        let createdAt = Date(timeIntervalSince1970: 1_000_000)

        let item = try library.add(attachment: imported.attachment, original: imported.original, now: createdAt)

        XCTAssertNil(item.autoDeletionDays)
        XCTAssertEqual(item.sourceBytes, bytes.count)
        XCTAssertEqual(library.totalBytes, bytes.count)
        XCTAssertEqual(item.attachment.libraryID, item.id)
        let file = try library.fileURL(for: item)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        let restored = try DocumentLibraryStore(directory: directory)
        XCTAssertEqual(try restored.load(now: createdAt), [item])
        var ordinary = item.attachment
        ordinary.libraryID = nil
        XCTAssertEqual(item.attachment.wireText, ordinary.wireText)
    }

    func testLibraryEnforcesTotalLimitWithoutRemovingExistingDocument() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try DocumentLibraryStore(directory: directory, totalByteLimit: 5)
        let first = DocumentImport.Original(data: Data("1234".utf8), fileExtension: "txt")
        let firstAttachment = DocumentAttachment(name: "a.txt", kind: .text, text: "1234")
        let item = try library.add(attachment: firstAttachment, original: first)

        let second = DocumentImport.Original(data: Data("56".utf8), fileExtension: "txt")
        let secondAttachment = DocumentAttachment(name: "b.txt", kind: .text, text: "56")
        XCTAssertThrowsError(try library.add(attachment: secondAttachment, original: second)) {
            XCTAssertEqual($0 as? DocumentLibraryError, .totalLimit)
        }
        XCTAssertEqual(library.documents.map(\.id), [item.id])
        XCTAssertEqual(try Data(contentsOf: library.fileURL(for: item)), first.data)
    }

    func testLibraryLoadRemovesOnlyUnreferencedFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try DocumentLibraryStore(directory: directory)
        let original = original("A")
        let item = try library.add(
            attachment: DocumentAttachment(name: "a.txt", kind: .text, text: "A"),
            original: original
        )
        let referencedFile = try library.fileURL(for: item)
        let orphan = directory.appendingPathComponent("DocumentLibrary/files/orphan.txt")
        try Data("orphelin".utf8).write(to: orphan)

        let restored = try DocumentLibraryStore(directory: directory)
        XCTAssertEqual(try restored.load().map(\.id), [item.id])

        XCTAssertTrue(FileManager.default.fileExists(atPath: referencedFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    func testLibraryEnforcesPerDocumentLimit() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try DocumentLibraryStore(directory: directory)
        let original = DocumentImport.Original(
            data: Data(repeating: 0x41, count: DocumentImport.maxTextBytes + 1),
            fileExtension: "txt"
        )
        let attachment = DocumentAttachment(name: "large.txt", kind: .text, text: "A")

        XCTAssertThrowsError(try library.add(attachment: attachment, original: original)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .tooLarge)
        }
        XCTAssertTrue(library.documents.isEmpty)
    }

    func testLibraryRenamesMetadataWithoutChangingOriginal() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try DocumentLibraryStore(directory: directory)
        let original = original("Contenu fictif", extension: "md")
        let attachment = DocumentAttachment(name: "notes.md", kind: .markdown, text: "Contenu fictif")
        let item = try library.add(attachment: attachment, original: original)

        let renamed = try library.rename(id: item.id, to: "  nouveau-nom.md  ")

        XCTAssertEqual(renamed.name, "nouveau-nom.md")
        XCTAssertEqual(try Data(contentsOf: library.fileURL(for: renamed)), original.data)
        XCTAssertThrowsError(try library.rename(id: item.id, to: " \n ")) {
            XCTAssertEqual($0 as? DocumentLibraryError, .invalidName)
        }
    }

    func testLibraryAutoDeletionIsOptInAndPurgesOnlyExpiredItems() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try DocumentLibraryStore(directory: directory)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let expiring = try library.add(
            attachment: DocumentAttachment(name: "expiring.txt", kind: .text, text: "A"),
            original: original("A"), now: now
        )
        let kept = try library.add(
            attachment: DocumentAttachment(name: "kept.txt", kind: .text, text: "B"),
            original: original("B"), now: now
        )
        XCTAssertNil(expiring.autoDeletionDays)
        XCTAssertNil(kept.autoDeletionDays)
        XCTAssertThrowsError(try library.setAutoDeletion(id: expiring.id, days: 0)) {
            XCTAssertEqual($0 as? DocumentLibraryError, .invalidAutoDeletion)
        }
        _ = try library.setAutoDeletion(id: expiring.id, days: 1)
        let expiringFile = try library.fileURL(for: expiring)
        let keptFile = try library.fileURL(for: kept)

        let restored = try DocumentLibraryStore(directory: directory)
        let loaded = try restored.load(now: now.addingTimeInterval(2 * 24 * 60 * 60))

        XCTAssertEqual(Set(loaded.map(\.id)), Set([kept.id]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: expiringFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptFile.path))
    }

    func testLibraryOriginalBytesStayOutOfAttachmentAndMetadata() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try DocumentLibraryStore(directory: directory)
        let original = DocumentImport.Original(data: Data("%PDF-fictif\u{0}\u{1}".utf8), fileExtension: "pdf")
        let attachment = DocumentAttachment(name: "fictif.pdf", kind: .pdf,
                                            sourceBytes: original.data.count, text: "Texte extrait fictif")
        let item = try library.add(attachment: attachment, original: original)

        let encodedAttachment = try JSONEncoder().encode(item.attachment)
        let metadata = try Data(contentsOf: directory.appendingPathComponent("DocumentLibrary/documents.json"))
        XCTAssertNil(encodedAttachment.range(of: original.data))
        XCTAssertNil(metadata.range(of: original.data))
        XCTAssertFalse(item.attachment.wireText.contains("%PDF"))
    }

    @MainActor
    func testDirectImportLinksDraftAndDeletionPreservesHistory() async throws {
        let directory = try temporaryDirectory()
        let suite = "EudesDocumentLibrary." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        let app = AppStore(storageDirectory: directory, defaults: defaults,
                           client: LibraryNoNetworkClient(), localModelClient: LibraryEchoClient(),
                           appleAvailability: { .unsupportedOS }, readKey: { _ in "" })
        app.selectServer(ServerProfile.lfmTextID)
        let attachment = DocumentAttachment(name: "notes.md", kind: .markdown, text: "Décision fictive")
        let original = original("Décision fictive", extension: "md")

        XCTAssertTrue(app.addDocument(attachment))
        XCTAssertTrue(app.libraryDocuments.isEmpty)
        app.removeDocument(attachment.id)
        let item = try XCTUnwrap(app.importToLibrary(attachment: attachment, original: original))
        XCTAssertTrue(app.addDocument(item.attachment))
        XCTAssertEqual(app.draftDocuments.first?.libraryID, item.id)

        let firstSend = await app.sendChecked("Résume.")
        XCTAssertTrue(firstSend)
        for _ in 0..<400 {
            if !app.isGenerating { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(app.current?.messages.first?.documents?.first?.libraryID, item.id)
        XCTAssertEqual(app.libraryUsageCount(id: item.id), 1)

        app.newConversation()
        XCTAssertTrue(app.addDocument(item.attachment))
        let secondSend = await app.sendChecked("Résume encore.")
        XCTAssertTrue(secondSend)
        for _ in 0..<400 {
            if !app.isGenerating { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(app.data.conversations.count, 2)
        XCTAssertEqual(app.libraryUsageCount(id: item.id), 2)

        XCTAssertTrue(app.renameLibraryDocument(id: item.id, name: "renomme.md"))
        XCTAssertEqual(app.libraryDocuments.first?.name, "renomme.md")
        XCTAssertEqual(app.current?.messages.first?.documents?.first?.name, "notes.md")
        XCTAssertTrue(app.deleteLibraryDocument(id: item.id))
        XCTAssertTrue(app.libraryDocuments.isEmpty)
        for conversation in app.data.conversations {
            XCTAssertEqual(conversation.messages.first?.documents?.first?.text, "Décision fictive")
            XCTAssertEqual(conversation.messages.first?.documents?.first?.libraryID, item.id)
        }
    }

    @MainActor
    func testDirectLibraryImportCanBeAttachedAndReloaded() throws {
        let directory = try temporaryDirectory()
        let suite = "EudesDocumentLibraryReload." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: directory)
            defaults.removePersistentDomain(forName: suite)
        }
        func makeStore() -> AppStore {
            AppStore(storageDirectory: directory, defaults: defaults,
                     client: LibraryNoNetworkClient(), localModelClient: LibraryEchoClient(),
                     appleAvailability: { .unsupportedOS }, readKey: { _ in "" })
        }
        let app = makeStore()
        let original = original("Texte réutilisable", extension: "txt")
        let attachment = DocumentAttachment(name: "reuse.txt", kind: .text, text: "Texte réutilisable")
        let item = try XCTUnwrap(app.importToLibrary(attachment: attachment, original: original))

        XCTAssertTrue(app.addDocument(item.attachment))
        XCTAssertEqual(app.draftDocuments.first?.libraryID, item.id)
        let restored = makeStore()
        XCTAssertEqual(restored.libraryDocuments.map(\.id), [item.id])
        XCTAssertEqual(restored.draftDocuments.first?.libraryID, item.id)
        let library = try DocumentLibraryStore(directory: directory)
        let storedItems = try library.load()
        let storedItem = try XCTUnwrap(storedItems.first { $0.id == item.id })
        XCTAssertEqual(try Data(contentsOf: library.fileURL(for: storedItem)), original.data)
    }
}

private struct LibraryNoNetworkClient: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { [] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        XCTFail("Unexpected network generation")
    }
}

private struct LibraryEchoClient: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        await onText("Réponse fictive")
    }
}
