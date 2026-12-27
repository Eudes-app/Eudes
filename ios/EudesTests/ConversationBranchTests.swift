import XCTest
@testable import Eudes

/// Tests des branches légères (issue #166).
final class ConversationBranchTests: XCTestCase {

    private func makeConversation() -> Conversation {
        var conv = Conversation(
            id: UUID(),
            title: "Originale",
            serverID: UUID(),
            model: "test-model"
        )
        conv.messages = [
            ChatMessage(role: .user, text: "Question 1"),
            ChatMessage(role: .assistant, text: "Réponse 1"),
            ChatMessage(role: .user, text: "Question 2"),
            ChatMessage(role: .assistant, text: "Réponse 2")
        ]
        return conv
    }

    func testBranchContainsMessagesUpToTarget() throws {
        let source = makeConversation()
        let targetID = source.messages[1].id
        let branch = try ConversationBranch.createBranch(from: source, atMessage: targetID, title: "Branche")
        XCTAssertEqual(branch.messages.count, 2)
        XCTAssertEqual(branch.messages[0].text, "Question 1")
        XCTAssertEqual(branch.messages[1].text, "Réponse 1")
    }

    func testBranchHasNewIDs() throws {
        let source = makeConversation()
        let targetID = source.messages[1].id
        let branch = try ConversationBranch.createBranch(from: source, atMessage: targetID)
        XCTAssertNotEqual(branch.id, source.id)
        XCTAssertEqual(branch.parentConversationID, source.id)
        XCTAssertEqual(branch.branchFromMessageID, targetID)
        for (index, message) in branch.messages.enumerated() {
            XCTAssertNotEqual(message.id, source.messages[index].id)
        }
    }

    func testOriginalConversationUnchanged() throws {
        let source = makeConversation()
        let originalMessageIDs = source.messages.map { $0.id }
        let targetID = source.messages[1].id
        _ = try ConversationBranch.createBranch(from: source, atMessage: targetID)
        XCTAssertEqual(source.messages.map { $0.id }, originalMessageIDs)
        XCTAssertNil(source.parentConversationID)
    }

    func testBranchFromUnknownMessageThrows() {
        let source = makeConversation()
        XCTAssertThrowsError(try ConversationBranch.createBranch(from: source, atMessage: UUID())) { error in
            XCTAssertEqual(error as? ConversationBranch.BranchError, .messageNotFound)
        }
    }

    func testBranchFromStreamingMessageThrows() {
        var source = makeConversation()
        var streaming = ChatMessage(role: .assistant, text: "")
        streaming.state = .streaming
        source.messages.append(streaming)
        XCTAssertThrowsError(try ConversationBranch.createBranch(from: source, atMessage: streaming.id)) { error in
            XCTAssertEqual(error as? ConversationBranch.BranchError, .pendingResponse)
        }
    }

    func testContextCheckpointRemapped() throws {
        var source = makeConversation()
        source.contextSummary = "Résumé"
        source.contextSummaryThrough = source.messages[0].id
        let branch = try ConversationBranch.createBranch(from: source, atMessage: source.messages[1].id)
        XCTAssertEqual(branch.contextSummary, "Résumé")
        XCTAssertNotNil(branch.contextSummaryThrough)
        XCTAssertNotEqual(branch.contextSummaryThrough, source.messages[0].id)
        XCTAssertEqual(branch.contextSummaryThrough, branch.messages[0].id)
    }

    func testIsBranch() {
        var conv = makeConversation()
        XCTAssertFalse(ConversationBranch.isBranch(conv))
        conv.parentConversationID = UUID()
        XCTAssertTrue(ConversationBranch.isBranch(conv))
    }

    func testCodableBackwardCompatibility() throws {
        let json = """
        {"id": "D9E8B79C-8DF2-4AF5-93B0-83552D804D16", "title": "Test", "serverID": "857A8B34-CDB7-4DA8-9CF7-67700E3E9501", "model": "m", "messages": [], "updatedAt": 1234567890}
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let conv = try decoder.decode(Conversation.self, from: json)
        XCTAssertNil(conv.parentConversationID)
        XCTAssertNil(conv.branchFromMessageID)
    }
}
