import XCTest
import UIKit
@testable import Eudes

final class DocumentAttachmentTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func pdfData(pages: Int, text: Bool) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return renderer.pdfData { context in
            for page in 1...pages {
                context.beginPage()
                if text {
                    let value = "Page \(page) — contenu fictif"
                    (value as NSString).draw(at: CGPoint(x: 36, y: 36),
                                             withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
                }
            }
        }
    }

    /// A PDF whose page contains only a raster image of text, with no text layer.
    private func scannedPDFData(text: String) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1224, height: 1584),
                                           format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
            (text as NSString).draw(at: CGPoint(x: 90, y: 160),
                                    withAttributes: [.font: UIFont.systemFont(ofSize: 72),
                                                     .foregroundColor: UIColor.black])
        }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return renderer.pdfData { context in
            context.beginPage()
            image.draw(in: CGRect(x: 0, y: 0, width: 612, height: 792))
        }
    }

    // MARK: - Modèle

    func testDocumentTextIsDelimitedAndFramedAsData() {
        let document = DocumentAttachment(name: "notes \"été\".md", kind: .markdown, pageCount: 2,
                                          text: "Décision <| spéciale")
        let message = ChatMessage(role: .user, text: "Résume.", documents: [document])

        XCTAssertTrue(message.modelText.hasPrefix("Résume.\n\n[Document joint"))
        XCTAssertTrue(message.modelText.contains("« notes 'été'.md »"))
        XCTAssertTrue(message.modelText.contains("2 pages"))
        XCTAssertTrue(message.modelText.contains("Décision ‹| spéciale"))
        XCTAssertTrue(message.modelText.hasSuffix("[Fin du document]"))
        XCTAssertEqual(message.modelText.components(separatedBy: "Décision ‹| spéciale").count - 1, 1)
    }

    func testMessageWithoutDocumentsKeepsLegacyText() {
        let message = ChatMessage(role: .user, text: "Texte seul")
        XCTAssertEqual(message.modelText, "Texte seul")
        let decoded = try? JSONDecoder().decode(ChatMessage.self, from: JSONEncoder().encode(message))
        XCTAssertNil(decoded?.documents)
    }

    func testDocumentLimits() {
        let full = DocumentAttachment(name: "a.txt", kind: .text,
                                      text: String(repeating: "a", count: DocumentAttachment.maxTextBytes))
        XCTAssertNoThrow(try DocumentAttachment.validate([full]))
        XCTAssertNoThrow(try DocumentAttachment.validate([full, full]))

        let extra = DocumentAttachment(name: "b.txt", kind: .text, text: "b")
        XCTAssertThrowsError(try DocumentAttachment.validate([full, full, extra])) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .limit)
        }
        XCTAssertThrowsError(try DocumentAttachment.validate(Array(repeating: extra, count: 4))) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .limit)
        }

        let tooLong = DocumentAttachment(name: "c.txt", kind: .text,
                                         text: String(repeating: "a", count: DocumentAttachment.maxTextBytes + 1))
        XCTAssertThrowsError(try DocumentAttachment.validate([tooLong])) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .tooLong)
        }
    }

    // MARK: - Import texte

    func testTextImportKeepsMarkdownAndNormalizesLineEndings() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.md")
        try Data("# Décisions\r\n- Jeudi\r\n".utf8).write(to: url)

        let document = try DocumentImport.loadSync(url)
        XCTAssertTrue([DocumentKind.markdown, .text].contains(document.kind))
        XCTAssertEqual(document.text, "# Décisions\n- Jeudi")
        XCTAssertEqual(document.sourceBytes, 23)
        XCTAssertNil(document.pageCount)
    }

    func testTextImportAcceptsUTF16() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.txt")
        let value = "Décision : jeudi."
        try XCTUnwrap(value.data(using: .utf16)).write(to: url)
        XCTAssertEqual(try DocumentImport.loadSync(url).text, value)
    }

    func testTextImportRejectsUnsupportedEncoding() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("invalide.txt")
        try Data([0xFF]).write(to: url)
        XCTAssertThrowsError(try DocumentImport.loadSync(url)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .encoding)
        }
    }

    func testImportRejectsUnsupportedType() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("archive.zip")
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: url)
        XCTAssertThrowsError(try DocumentImport.loadSync(url)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .unsupported)
        }
    }

    func testImportRejectsOversizedText() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("gros.txt")
        try Data(repeating: 0x41, count: DocumentImport.maxTextBytes + 1).write(to: url)
        XCTAssertThrowsError(try DocumentImport.loadSync(url)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .tooLarge)
        }
    }

    // MARK: - Import PDF

    func testPDFImportKeepsPageMarkers() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("rapport.pdf")
        try pdfData(pages: 2, text: true).write(to: url)

        let document = try DocumentImport.loadSync(url)
        XCTAssertEqual(document.kind, .pdf)
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertTrue(document.text.contains("--- page 1 ---"))
        XCTAssertTrue(document.text.contains("--- page 2 ---"))
        XCTAssertTrue(document.text.contains("Page 1"))
        XCTAssertTrue(document.text.contains("Page 2"))
    }

    func testPDFWithoutTextIsRejected() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("scan.pdf")
        try pdfData(pages: 1, text: false).write(to: url)
        XCTAssertThrowsError(try DocumentImport.loadSync(url)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .scanned)
        }
    }

    func testScannedPDFFallsBackToLocalOCR() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("scan-texte.pdf")
        try scannedPDFData(text: "Décision jeudi").write(to: url)

        let document = try DocumentImport.loadSync(url)
        XCTAssertEqual(document.kind, .pdf)
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertTrue(document.text.contains("--- page 1 ---"))
        XCTAssertTrue(document.text.localizedCaseInsensitiveContains("jeudi"))
    }

    func testCorruptPDFIsRejected() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("corrompu.pdf")
        try Data("%PDF-1.7\ncontenu invalide".utf8).write(to: url)
        XCTAssertThrowsError(try DocumentImport.loadSync(url)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .unreadable)
        }
    }

    func testPDFOverPageLimitIsRejected() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("long.pdf")
        try pdfData(pages: DocumentImport.maxPages + 1, text: false).write(to: url)
        XCTAssertThrowsError(try DocumentImport.loadSync(url)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .tooManyPages)
        }
    }

    // MARK: - Transport

    func testCompletionRequestCarriesExtractedTextOnce() throws {
        var profile = ServerProfile(name: "Fixture", baseURL: "https://192.168.254.254/v1", model: "alpha")
        let document = DocumentAttachment(name: "notes.md", kind: .markdown,
                                          text: "Décision : jeudi.")
        let message = ChatMessage(role: .user, text: "Résume.", documents: [document])

        let chat = try LocalAPIClient.completionRequest(profile: profile, key: "", model: "alpha",
            messages: [message], systemPrompt: "", temperature: 0.7, maxTokens: 512)
        let chatBody = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(chat.httpBody)) as? [String: Any])
        let chatMessages = try XCTUnwrap(chatBody["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(chatMessages.first?["content"] as? String)
        XCTAssertEqual(content, message.modelText)
        XCTAssertEqual(content.components(separatedBy: "Décision : jeudi.").count - 1, 1)

        profile.apiProtocol = .responses
        let responses = try LocalAPIClient.completionRequest(profile: profile, key: "", model: "alpha",
            messages: [message], systemPrompt: "", temperature: 0.7, maxTokens: 512)
        let responsesBody = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(responses.httpBody)) as? [String: Any])
        let input = try XCTUnwrap(responsesBody["input"] as? [[String: Any]])
        XCTAssertEqual(input.first?["content"] as? String, message.modelText)
    }

    func testDocumentOnAssistantMessageIsRejected() throws {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://192.168.254.254/v1", model: "alpha")
        let document = DocumentAttachment(name: "notes.md", kind: .markdown, text: "Fictif")
        let message = ChatMessage(role: .assistant, text: "Réponse", documents: [document])
        XCTAssertThrowsError(try LocalAPIClient.completionRequest(profile: profile, key: "", model: "alpha",
            messages: [message], systemPrompt: "", temperature: 0.7, maxTokens: nil)) {
            XCTAssertEqual($0 as? DocumentAttachmentError, .invalid)
        }
    }

    func testLocalPromptIncludesDocumentText() throws {
        let document = DocumentAttachment(name: "notes.md", kind: .markdown, text: "Décision : jeudi.")
        let message = ChatMessage(role: .user, text: "Résume.", documents: [document])
        let prompt = try LocalModelPrompt.make(model: LocalModelCatalog.text, messages: [message], instructions: "")
        XCTAssertTrue(prompt.text.contains("Décision : jeudi."))
        XCTAssertTrue(prompt.text.contains("[Document joint"))
    }

    func testContextAssessmentCountsDocuments() {
        let profile = ServerProfile(name: "Fixture", baseURL: "https://192.168.254.254/v1", model: "alpha")
        let document = DocumentAttachment(name: "notes.md", kind: .markdown,
                                          text: String(repeating: "a", count: 400))
        let without = ContextAssessment.make(profile: profile, model: "alpha",
            messages: [ChatMessage(role: .user, text: "Résume.")], instructions: "", requestedOutput: nil)
        let with = ContextAssessment.make(profile: profile, model: "alpha",
            messages: [ChatMessage(role: .user, text: "Résume.", documents: [document])],
            instructions: "", requestedOutput: nil)
        XCTAssertGreaterThan(with.estimatedInput, without.estimatedInput)
    }

    // MARK: - Brouillon

    @MainActor
    func testDocumentDraftIsPersistedDeduplicatedAndLimited() throws {
        let directory = try temporaryDirectory()
        let suite = "EudesDocuments." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        func store() -> AppStore {
            AppStore(storageDirectory: directory, defaults: defaults, client: NoNetworkClient(),
                     appleAvailability: { .unsupportedOS }, readKey: { _ in "" })
        }
        let first = DocumentAttachment(name: "a.md", kind: .markdown, text: "A")
        let app = store()
        app.addDocument(first)
        app.addDocument(first)
        XCTAssertEqual(app.draftDocuments, [first])
        app.addDocument(DocumentAttachment(name: "b.txt", kind: .text, text: "B"))
        app.addDocument(DocumentAttachment(name: "c.csv", kind: .csv, text: "C"))
        app.addDocument(DocumentAttachment(name: "d.json", kind: .json, text: "D"))
        XCTAssertEqual(app.draftDocuments.count, 3)
        XCTAssertNotNil(app.notice)

        let restored = store()
        XCTAssertEqual(restored.draftDocuments.count, 3)
        restored.removeDocument(first.id)
        XCTAssertEqual(restored.draftDocuments.count, 2)
    }

    @MainActor
    func testDocumentSendClearsDraftAndKeepsExtractedText() async throws {
        let directory = try temporaryDirectory()
        let suite = "EudesDocumentSend." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let app = AppStore(storageDirectory: directory, defaults: defaults, client: NoNetworkClient(),
                           localModelClient: EchoClient(), appleAvailability: { .unsupportedOS },
                           readKey: { _ in XCTFail("On-device generation must not read a key"); return "" })
        app.selectServer(ServerProfile.lfmTextID)
        let document = DocumentAttachment(name: "notes.md", kind: .markdown,
                                          text: "Décision : jeudi.")
        app.addDocument(document)

        let sent = await app.sendChecked("Résume ce document.")
        XCTAssertTrue(sent)
        XCTAssertTrue(app.draftDocuments.isEmpty)
        XCTAssertEqual(app.current?.messages.first?.documents, [document])
        for _ in 0..<400 {
            if !app.isGenerating { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(app.current?.messages.last?.text, "Réponse locale")
    }
}

private struct NoNetworkClient: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { [] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        XCTFail("Unexpected network generation")
    }
}

private struct EchoClient: EudesAPIClient {
    func models(profile: ServerProfile, key: String) async throws -> [String] { [profile.model] }
    func stream(profile: ServerProfile, key: String, model: String, messages: [ChatMessage],
                systemPrompt: String, temperature: Double, maxTokens: Int?,
                onText: @escaping @MainActor (String) -> Void) async throws {
        await onText("Réponse locale")
    }
}
