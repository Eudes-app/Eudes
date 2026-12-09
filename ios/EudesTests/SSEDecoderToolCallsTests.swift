import XCTest
@testable import Eudes

/// Tests pour le parsing des tool_calls dans les chunks SSE (fix #105).
/// Avant le fix, CompletionChunk.Delta ignorait le champ tool_calls :
/// les modèles locaux (Qwen via llama.cpp) ne pouvaient pas signaler leurs appels.
final class SSEDecoderToolCallsTests: XCTestCase {

    func testParseToolCallsWebSearch() {
        let payload = #"{"choices":[{"delta":{"tool_calls":[{"id":"call_1","type":"function","function":{"name":"web_search","arguments":"{"query":"météo Paris"}"}}]},"finish_reason":null}]}"#
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertNotNil(calls)
        XCTAssertEqual(calls?.count, 1)
        XCTAssertEqual(calls?.first?.id, "call_1")
        XCTAssertEqual(calls?.first?.function?.name, "web_search")
        XCTAssertEqual(calls?.first?.function?.arguments, "{\"query\":\"météo Paris\"}")
    }

    func testParseToolCallsWebFetch() {
        let payload = #"{"choices":[{"delta":{"tool_calls":[{"id":"call_2","type":"function","function":{"name":"web_fetch","arguments":"{"source":3}"}}]}}]}"#
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertEqual(calls?.first?.function?.name, "web_fetch")
        XCTAssertEqual(calls?.first?.function?.arguments, "{\"source\":3}")
    }

    func testParseToolCallsMultipleInOneChunk() {
        let payload = #"{"choices":[{"delta":{"tool_calls":[{"id":"a","type":"function","function":{"name":"web_search","arguments":"{\"query\":\"a\"}"}},{"id":"b","type":"function","function":{"name":"web_search","arguments":"{\"query\":\"b\"}"}}]}}]}"#
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertEqual(calls?.count, 2)
        XCTAssertEqual(calls?[0].id, "a")
        XCTAssertEqual(calls?[1].id, "b")
    }

    func testParseToolCallsEmptyWhenNoCalls() {
        let payload = #"{"choices":[{"delta":{"content":"texte normal"},"finish_reason":null}]}"#
        let calls = CompletionChunk.parseToolCalls(payload)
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
        XCTAssertNil(CompletionChunk.parseToolCalls(#"{"error":{"message":"bad"}}"#))
    }

    func testParseToolCallsStreamingDelta() {
        // Chunk 1 : début de l'appel (nom)
        let chunk1 = #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_x","type":"function","function":{"name":"web_search"}}]}}]}"#
        let calls1 = CompletionChunk.parseToolCalls(chunk1)
        XCTAssertEqual(calls1?.first?.function?.name, "web_search")
        XCTAssertNil(calls1?.first?.function?.arguments)

        // Chunk 2 : arguments partiels (streaming)
        let chunk2 = #"{"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"query\":\"a"}}]}}]}"#
        let calls2 = CompletionChunk.parseToolCalls(chunk2)
        XCTAssertEqual(calls2?.first?.function?.arguments, "{\"query\":\"a")
    }

    func testParseStillWorksAlongsideToolCalls() {
        // Le parsing texte existant ne doit pas être cassé par la présence de tool_calls
        let payload = #"{"choices":[{"delta":{"content":"Bonjour","tool_calls":[{"id":"c","type":"function","function":{"name":"web_search","arguments":"{}"}}]},"finish_reason":null}]}"#
        let (text, _, finished, _) = try! CompletionChunk.parse(payload)
        XCTAssertEqual(text, "Bonjour")
        XCTAssertFalse(finished)
        let calls = CompletionChunk.parseToolCalls(payload)
        XCTAssertEqual(calls?.count, 1)
    }
}
