import XCTest
@testable import Eudes

/// Tests pour le parsing des tool_calls dans les chunks SSE (fix #105).
/// Avant le fix, les tool_calls streamés par les modèles locaux (Qwen via llama.cpp)
/// étaient ignorés : aucun mécanisme ne les extrayait du delta.
final class SSEDecoderToolCallsTests: XCTestCase {

    // Construit un payload SSE Chat Completions avec les tool_calls donnés.
    private func chunkPayload(toolCalls: [[String: Any]]?, content: String? = nil) -> String {
        var delta: [String: Any] = [:]
        if let content { delta["content"] = content }
        if let toolCalls { delta["tool_calls"] = toolCalls }
        let choice: [String: Any] = ["delta": delta, "finish_reason": NSNull()]
        let chunk: [String: Any] = ["choices": [choice]]
        let data = try! JSONSerialization.data(withJSONObject: chunk)
        return String(data: data, encoding: .utf8)!
    }

    private func webSearchCall(id: String, query: String, index: Int? = nil) -> [String: Any] {
        var call: [String: Any] = [
            "id": id,
            "type": "function",
            "function": [
                "name": "web_search",
                "arguments": "{\"query\":\"" + query + "\"}"
            ]
        ]
        if let index { call["index"] = index }
        return call
    }

    func testParseToolCallsWebSearch() {
        let payload = chunkPayload(toolCalls: [webSearchCall(id: "call_1", query: "météo Paris")])
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertNotNil(calls)
        XCTAssertEqual(calls?.count, 1)
        XCTAssertEqual(calls?.first?.id, "call_1")
        XCTAssertEqual(calls?.first?.name, "web_search")
        XCTAssertEqual(calls?.first?.arguments, "{\"query\":\"météo Paris\"}")
    }

    func testParseToolCallsWebFetch() {
        let call: [String: Any] = [
            "id": "call_2", "type": "function",
            "function": ["name": "web_fetch", "arguments": "{\"source\":3}"]
        ]
        let calls = CompletionChunk.parseToolCalls(chunkPayload(toolCalls: [call]))
        XCTAssertEqual(calls?.first?.name, "web_fetch")
        XCTAssertEqual(calls?.first?.arguments, "{\"source\":3}")
    }

    func testParseToolCallsMultipleInOneChunk() {
        let payload = chunkPayload(toolCalls: [
            webSearchCall(id: "a", query: "a", index: 0),
            webSearchCall(id: "b", query: "b", index: 1)
        ])
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertEqual(calls?.count, 2)
        XCTAssertEqual(calls?[0].id, "a")
        XCTAssertEqual(calls?[0].index, 0)
        XCTAssertEqual(calls?[1].id, "b")
        XCTAssertEqual(calls?[1].index, 1)
    }

    func testParseToolCallsContinuationPreservesIndex() {
        // Chunk de continuation : index + arguments seuls, sans id (streaming)
        let continuation: [String: Any] = [
            "index": 1,
            "function": ["arguments": "{\"query\":\"suite\"}"]
        ]
        let calls = CompletionChunk.parseToolCalls(chunkPayload(toolCalls: [continuation]))
        XCTAssertEqual(calls?.first?.index, 1)
        XCTAssertNil(calls?.first?.id)
        XCTAssertEqual(calls?.first?.arguments, "{\"query\":\"suite\"}")
    }

    func testParseToolCallsEmptyWhenNoCalls() {
        let calls = CompletionChunk.parseToolCalls(chunkPayload(toolCalls: nil, content: "texte normal"))
        XCTAssertNotNil(calls)
        XCTAssertTrue(calls?.isEmpty == true)
    }

    func testParseToolCallsDoneMarker() {
        let calls = CompletionChunk.parseToolCalls("[DONE]")
        XCTAssertNotNil(calls)
        XCTAssertTrue(calls?.isEmpty == true)
    }

    func testParseToolCallsInvalidPayloadReturnsNil() {
        XCTAssertNil(CompletionChunk.parseToolCalls("pas du json"))
        let errorPayload = String(data: try! JSONSerialization.data(withJSONObject: ["error": ["message": "bad"]]), encoding: .utf8)!
        // Un payload d'erreur valide en JSON retourne un tableau vide, pas nil
        XCTAssertEqual(CompletionChunk.parseToolCalls(errorPayload), [])
    }

    func testParseStillWorksAlongsideToolCalls() {
        // Le parsing texte existant ne doit pas être cassé par la présence de tool_calls
        let payload = chunkPayload(toolCalls: [webSearchCall(id: "c", query: "x")], content: "Bonjour")
        let (text, _, finished, _) = try! CompletionChunk.parse(payload)
        XCTAssertEqual(text, "Bonjour")
        XCTAssertFalse(finished)
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertEqual(calls?.count, 1)
    }

    func testParseToolCallsToleratesMalformedCall() {
        // Un tool_call mal formé (function en string au lieu d'objet) ne doit pas faire échouer
        // l'extraction des autres appels ni le stream texte.
        let badCall: [String: Any] = ["id": "bad", "function": "pas un objet"]
        let payload = chunkPayload(toolCalls: [badCall, webSearchCall(id: "ok", query: "test")], content: "Hello")
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertEqual(calls?.count, 2) // le call mal formé est quand même retourné (name/arguments nil)
        XCTAssertEqual(calls?[1].name, "web_search")
        let (text, _, _, _) = try! CompletionChunk.parse(payload)
        XCTAssertEqual(text, "Hello")
    }
}
