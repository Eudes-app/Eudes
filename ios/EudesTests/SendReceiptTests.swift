import XCTest
@testable import Eudes

/// Tests du reçu d'envoi (issue #164).
final class SendReceiptTests: XCTestCase {

    func testVolumeSummaryWithoutAttachments() {
        let receipt = SendReceipt(
            destination: .localGGUF,
            transport: .onDevice,
            state: .completed,
            historyMessageCount: 4,
            estimatedHistoryTokens: 800,
            hasInstructions: false,
            imageCount: 0,
            documentCount: 0,
            webSearchPerformed: false,
            webSourceCount: nil,
            createdAt: Date()
        )
        XCTAssertTrue(receipt.volumeSummary.contains("4 messages"))
        XCTAssertTrue(receipt.volumeSummary.contains("~800 tokens"))
        XCTAssertFalse(receipt.volumeSummary.contains("image"))
    }

    func testVolumeSummaryWithAttachments() {
        let receipt = SendReceipt(
            destination: .remoteServer,
            transport: .https,
            state: .completed,
            historyMessageCount: 2,
            estimatedHistoryTokens: nil,
            hasInstructions: true,
            imageCount: 2,
            documentCount: 1,
            webSearchPerformed: true,
            webSourceCount: 5,
            createdAt: Date()
        )
        XCTAssertTrue(receipt.volumeSummary.contains("2 images"))
        XCTAssertTrue(receipt.volumeSummary.contains("1 document"))
        XCTAssertTrue(receipt.volumeSummary.contains("5 sources Web"))
    }

    func testPrivacyNoteOnDevice() {
        let receipt = SendReceipt(
            destination: .appleOnDevice,
            transport: .onDevice,
            state: .completed,
            historyMessageCount: 0,
            estimatedHistoryTokens: nil,
            hasInstructions: false,
            imageCount: 0,
            documentCount: 0,
            webSearchPerformed: false,
            webSourceCount: nil,
            createdAt: Date()
        )
        XCTAssertEqual(receipt.privacyNote, "Aucun flux réseau associé à cette génération.")
    }

    func testPrivacyNoteRemoteServer() {
        let receipt = SendReceipt(
            destination: .remoteServer,
            transport: .https,
            state: .completed,
            historyMessageCount: 0,
            estimatedHistoryTokens: nil,
            hasInstructions: false,
            imageCount: 0,
            documentCount: 0,
            webSearchPerformed: false,
            webSourceCount: nil,
            createdAt: Date()
        )
        XCTAssertEqual(receipt.privacyNote, "Les messages ont été envoyés au serveur sélectionné.")
    }

    func testCodableRoundTrip() throws {
        let original = SendReceipt(
            destination: .localGGUF,
            transport: .onDevice,
            state: .interrupted,
            historyMessageCount: 10,
            estimatedHistoryTokens: 2000,
            hasInstructions: true,
            imageCount: 0,
            documentCount: 2,
            webSearchPerformed: false,
            webSourceCount: nil,
            createdAt: Date(timeIntervalSince1970: 1234567890)
        )
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(SendReceipt.self, from: encoded)
        XCTAssertEqual(original, decoded)
    }

    func testChatMessageWithReceiptDecodes() throws {
        // Un ancien message sans sendReceipt doit toujours décoder (champ optionnel).
        let json = """
        {"id": "D9E8B79C-8DF2-4AF5-93B0-83552D804D16", "role": "assistant", "text": "Bonjour", "state": "complete", "createdAt": 1234567890}
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let message = try decoder.decode(ChatMessage.self, from: json)
        XCTAssertNil(message.sendReceipt)
    }

    func testChatMessageWithReceiptEncodes() throws {
        var message = ChatMessage(role: .assistant, text: "Réponse")
        message.sendReceipt = SendReceipt(
            destination: .remoteServer,
            transport: .https,
            state: .completed,
            historyMessageCount: 3,
            estimatedHistoryTokens: 500,
            hasInstructions: false,
            imageCount: 0,
            documentCount: 0,
            webSearchPerformed: false,
            webSourceCount: nil,
            createdAt: Date(timeIntervalSince1970: 1234567890)
        )
        let encoded = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: encoded)
        XCTAssertEqual(decoded.sendReceipt, message.sendReceipt)
    }
}
