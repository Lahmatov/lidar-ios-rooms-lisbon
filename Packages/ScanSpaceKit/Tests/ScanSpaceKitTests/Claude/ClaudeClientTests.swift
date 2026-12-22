import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ClaudeClient request")
struct ClaudeClientRequestTests {
    @Test("POSTs to /v1/messages with the key, version and content-type headers")
    func requestHeaders() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let request = try #require(harness.transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(request.value(forHTTPHeaderField: "x-api-key") == ClaudeFixtures.apiKey)
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(request.value(forHTTPHeaderField: "content-type") == "application/json")
        #expect(ClaudeAPI.version == "2026-10-21")
    }

    @Test("the key is only in the x-api-key header: never in the URL or the body")
    func keyOnlyInHeader() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let request = try #require(harness.transport.requests.first)
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(!body.contains(ClaudeFixtures.apiKey))
        #expect(request.url?.absoluteString.contains(ClaudeFixtures.apiKey) == false)
        let otherHeaders = (request.allHTTPHeaderFields ?? [:]).filter { $0.key.lowercased() != "x-api-key" }
        #expect(!otherHeaders.values.contains { $0.contains(ClaudeFixtures.apiKey) })
    }

    @Test("a key with surrounding whitespace is sent trimmed")
    func keyIsTrimmed() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], apiKey: "  \(ClaudeFixtures.apiKey)\n")

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        #expect(harness.transport.requests.first?.value(forHTTPHeaderField: "x-api-key") == ClaudeFixtures.apiKey)
    }

    @Test("the body has model, max_tokens 16000, effort and tool_choice auto, and no sampling or thinking fields")
    func bodyShape() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let body = try harness.transport.body(at: 0)
        #expect(body["model"] == .string("claude-sonnet-5-6"))
        #expect(body["max_tokens"] == .number(16_000))
        let autoChoice: ClaudeJSONValue = ["type": "auto"]
        let lowEffort: ClaudeJSONValue = ["effort": "low"]
        #expect(body["tool_choice"] == autoChoice)
        #expect(body["output_config"] == lowEffort)
        #expect(body["system"] == .string("Answer by calling the tool."))
        for forbidden in ["temperature", "top_p", "top_k", "thinking", "stream"] {
            #expect(body[forbidden] == nil, "\(forbidden) must never be sent")
        }
        let messages = try #require(body["messages"]?.arrayValue)
        #expect(messages.count == 1)
        #expect(messages.first?["role"] == .string("user"))
        let tools = try #require(body["tools"]?.arrayValue)
        #expect(tools.first?["strict"] == .bool(true))
    }

    @Test("without tools there is no tools, tool_choice, system or container field; effort is always sent")
    func bodyWithoutTools() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.endTurnWithoutTool)])

        _ = try await harness.client.createMessage(ClaudeMessagesRequest(messages: [.user("Hi")], effort: .medium))

        let body = try harness.transport.body(at: 0)
        #expect(body["tools"] == nil)
        #expect(body["tool_choice"] == nil)
        let mediumEffort: ClaudeJSONValue = ["effort": "medium"]
        #expect(body["output_config"] == mediumEffort)
        #expect(body["system"] == nil)
        #expect(body["container"] == nil)
    }

    @Test(
        "allow-listed models send fallbacks: default and the server-side fallback beta header",
        arguments: ["claude-sonnet-5-6", "claude-opus-5-6", "claude-sonnet-5-5", "claude-opus-5-5"]
    )
    func fallbacksForAllowListedModel(model: String) async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], model: model)

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let request = try #require(harness.transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        #expect(try harness.transport.body(at: 0)["fallbacks"] == .string("default"))
    }

    @Test("the default model has a server-side fallback")
    func defaultModelHasFallback() {
        #expect(ClaudeAPI.supportsServerSideFallback(model: AppSettings.defaultClaudeModel))
    }

    @Test("other models send neither fallbacks nor the beta header", arguments: ["claude-haiku-5-5", "my-custom-model"])
    func noFallbacksForOtherModels(model: String) async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], model: model)

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let request = try #require(harness.transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == nil)
        #expect(try harness.transport.body(at: 0)["fallbacks"] == nil)
        #expect(try harness.transport.body(at: 0)["model"] == .string(model))
    }

    @Test("every new conversation reads the model from Settings")
    func modelReadAtCallTime() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess), .ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        harness.settings.save(AppSettings(claudeModel: "claude-opus-5-5"))
        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        #expect(try harness.transport.body(at: 0)["model"] == .string("claude-sonnet-5-6"))
        #expect(try harness.transport.body(at: 1)["model"] == .string("claude-opus-5-5"))
    }

    @Test("a missing or blank key throws missingAPIKey before any request", arguments: [nil, "", "  \n"] as [String?])
    func missingKey(key: String?) async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], apiKey: key)

        await #expect(throws: ClaudeError.missingAPIKey) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("a Keychain failure throws keychainUnavailable")
    func keychainFailure() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])
        harness.secrets.simulateFailure(.unexpectedStatus(-25308))

        await #expect(throws: ClaudeError.keychainUnavailable) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("the key is read for every request, so a key changed in Settings is used next time")
    func keyReadPerRequest() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess), .ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        try harness.secrets.setString("sk-ant-second-key", for: .claudeAPIKey)
        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        #expect(harness.transport.requests.last?.value(forHTTPHeaderField: "x-api-key") == "sk-ant-second-key")
    }
}

@Suite("ClaudeClient responses")
struct ClaudeClientResponseTests {
    @Test("a tool_use turn returns the decoded tool input")
    func toolUseSuccess() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])

        let call = try await harness.client.requireToolInput(
            ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
        )

        #expect(call.input == ClaudeTestSupport.StrictProduct(name: "KIVIK 3-seat sofa, Tibbleby beige/grey", widthCm: 228))
        #expect(call.toolUseID == "toolu_01Record")
        #expect(call.serverToolErrors.isEmpty)
        #expect(call.turn.response.stopReason == .toolUse)
        #expect(harness.transport.requestCount == 1)
    }

    @Test("a thinking block before tool_use does not matter: content is searched by type")
    func thinkingFirst() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.thinkingThenToolUse)])

        let call = try await harness.client.requireToolInput(
            ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
        )

        #expect(call.input.name == "BILLY Bookcase, white")
        #expect(call.turn.content.first?.type == "thinking")
    }

    @Test("end_turn without the tool: one reminder is appended to the history, then the tool call succeeds")
    func reminderThenSuccess() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.endTurnWithoutTool), .ok(ClaudeFixtures.toolUseSuccess)])

        let call = try await harness.client.requireToolInput(
            ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
        )

        #expect(call.input.widthCm == 228)
        #expect(harness.transport.requestCount == 2)
        let first = try #require(try harness.transport.body(at: 0)["messages"]?.arrayValue)
        let second = try #require(try harness.transport.body(at: 1)["messages"]?.arrayValue)
        #expect(second.count == 3)
        #expect(Array(second.prefix(1)) == first, "earlier turns stay unchanged (append-only)")
        #expect(second[1]["role"] == .string("assistant"))
        let fixtureContent = try ClaudeJSONValue.parse(Data(ClaudeFixtures.endTurnWithoutTool.utf8))["content"]
        #expect(second[1]["content"] == fixtureContent, "the assistant content, thinking included, is sent back unchanged")
        #expect(second[2]["role"] == .string("user"))
        let reminder = second[2]["content"]?[0]?["text"]?.stringValue ?? ""
        #expect(reminder.contains("record_ikea_product"))
    }

    @Test("end_turn without the tool twice throws missingToolUse after exactly one reminder")
    func missingToolUse() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.endTurnWithoutTool), .ok(ClaudeFixtures.endTurnWithoutTool)])

        await #expect(throws: ClaudeError.missingToolUse) {
            try await harness.client.requireToolInput(
                ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
        #expect(harness.transport.requestCount == 2)
    }

    @Test("pause_turn resends the same messages plus the assistant content unchanged, without a new user message")
    func pauseTurnResume() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.pauseTurn), .ok(ClaudeFixtures.toolUseSuccess)])

        let call = try await harness.client.requireToolInput(
            ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
        )

        #expect(call.input.widthCm == 228)
        #expect(harness.transport.requestCount == 2)
        let first = try harness.transport.body(at: 0)
        let second = try harness.transport.body(at: 1)
        let resent = try #require(second["messages"]?.arrayValue)
        #expect(resent.count == 2)
        #expect(resent[0] == first["messages"]?[0])
        #expect(resent.last?["role"] == .string("assistant"), "no Continue message is added")
        let pausedContent = try ClaudeJSONValue.parse(Data(ClaudeFixtures.pauseTurn.utf8))["content"]
        #expect(resent[1]["content"] == pausedContent)
        #expect(second["tools"] == first["tools"])
        #expect(second["system"] == first["system"])
        #expect(call.turn.content.count == 5, "the turn collects the paused and the final content")
    }

    @Test("five resumes are allowed; a sixth pause throws pauseLimitExceeded")
    func pauseLimit() async {
        let pauses = Array(repeating: ClaudeFakeTransport.Step.ok(ClaudeFixtures.pauseTurn), count: 6)
        let harness = ClaudeTestSupport.harness(pauses + [.ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: ClaudeError.pauseLimitExceeded) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 6)
        #expect(ClaudeAPI.maxPauseResumes == 5)
    }

    @Test("five pauses then a final answer succeed")
    func fivePausesSucceed() async throws {
        let pauses = Array(repeating: ClaudeFakeTransport.Step.ok(ClaudeFixtures.pauseTurn), count: 5)
        let harness = ClaudeTestSupport.harness(pauses + [.ok(ClaudeFixtures.toolUseSuccess)])

        let turn = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        #expect(turn.response.stopReason == .toolUse)
        #expect(harness.transport.requestCount == 6)
    }

    @Test("refusal is checked first and throws with its category")
    func refusal() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.refusal)])

        await #expect(throws: ClaudeError.refusal(category: "cyber")) {
            try await harness.client.requireToolInput(
                ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
        #expect(harness.transport.requestCount == 1, "a refusal is not retried")
    }

    @Test("max_tokens throws maxTokens and never parses the partial tool input")
    func maxTokens() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.maxTokens)])

        await #expect(throws: ClaudeError.maxTokens) {
            try await harness.client.requireToolInput(
                ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
        #expect(harness.transport.requestCount == 1)
    }

    @Test("a web_fetch error object without a following tool_use throws serverToolFailed, with no reminder")
    func webFetchError() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.webFetchError)])

        await #expect(throws: ClaudeError.serverToolFailed(tool: "web_fetch", code: "url_not_accessible")) {
            try await harness.client.requireToolInput(
                ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
        #expect(harness.transport.requestCount == 1)
    }

    @Test("a server tool error is reported next to a tool_use that follows it")
    func serverToolErrorWithToolUse() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.webFetchErrorThenEmptyTool)])

        let call = try await harness.client.requireToolInput(
            IKEAProductToolInput.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
        )

        #expect(call.serverToolErrors == [ClaudeServerToolError(tool: "web_fetch", code: "too_many_requests")])
        #expect(call.input.name == nil)
    }

    @Test("a 200 that is not JSON throws invalidResponse and is not retried")
    func notJSON() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.notJSON), .ok(ClaudeFixtures.toolUseSuccess)])

        let error = await #expect(throws: ClaudeError.self) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(error?.claudeTestIsInvalidResponse == true)
        #expect(harness.transport.requestCount == 1)
    }

    @Test("a 200 JSON body that is not a message throws invalidResponse")
    func notAMessage() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.notAMessage)])

        let error = await #expect(throws: ClaudeError.self) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(error?.claudeTestIsInvalidResponse == true)
    }

    @Test("tool input that does not decode throws invalidToolInput naming the field")
    func malformedToolInput() async {
        let input = #"{"name": "KIVIK", "widthCm": "wide"}"#
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUse(input: input))])

        let error = await #expect(throws: ClaudeError.self) {
            try await harness.client.requireToolInput(
                ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
        #expect(error?.claudeTestInvalidToolInputReason?.contains("widthCm") == true)
    }

    @Test("tool input that is not an object throws invalidToolInput")
    func toolInputNotAnObject() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUse(input: #""oops""#))])

        let error = await #expect(throws: ClaudeError.self) {
            try await harness.client.requireToolInput(
                IKEAProductToolInput.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
        #expect(error?.claudeTestInvalidToolInputReason != nil)
    }

    @Test("a tool_use of another tool does not count; the reminder path runs")
    func otherToolName() async {
        let other = ClaudeFixtures.toolUse(input: ClaudeFixtures.kivikInput, toolName: "something_else")
        let harness = ClaudeTestSupport.harness([.ok(other), .ok(other)])

        await #expect(throws: ClaudeError.missingToolUse) {
            try await harness.client.requireToolInput(
                ClaudeTestSupport.StrictProduct.self, toolName: "record_ikea_product", request: ClaudeTestSupport.toolRequest()
            )
        }
    }

    @Test("end_turn text is returned by createMessage")
    func textTurn() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.endTurnWithoutTool)])

        let turn = try await harness.client.createMessage(ClaudeMessagesRequest(messages: [.user("Size?")], effort: .medium))

        #expect(turn.text == "The sofa is 228 cm wide.")
        #expect(turn.response.stopReason == .endTurn)
        #expect(turn.messages.count == 2)
        #expect(turn.messages.last?.role == .assistant)
    }

    @Test("URLError.cancelled propagates as CancellationError and is never retried")
    func urlCancelled() async {
        let harness = ClaudeTestSupport.harness([.failure(URLError(.cancelled)), .ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: CancellationError.self) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 1)
        #expect(harness.sleeps.recorded.isEmpty)
    }

    @Test("CancellationError from the transport propagates and is never retried")
    func cancellationError() async {
        let harness = ClaudeTestSupport.harness([.failure(CancellationError()), .ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: CancellationError.self) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 1)
    }

    @Test("a cancelled task sends nothing")
    func cancelledBeforeStart() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(harness.transport.requestCount == 0)
    }
}

@Suite("Claude content blocks")
struct ClaudeContentBlockTests {
    @Test("unknown blocks and cited text are kept raw and re-encoded unchanged")
    func otherBlocksRoundTrip() throws {
        let raw = try ClaudeJSONValue.parse(Data(ClaudeFixtures.citedText.utf8))
        let response = try JSONDecoder().decode(ClaudeMessagesResponse.self, from: Data(ClaudeFixtures.citedText.utf8))

        #expect(response.content.count == 2)
        guard case .other = response.content[0] else {
            Issue.record("cited text must stay raw")
            return
        }
        #expect(response.content[0].textValue == "228 cm wide")
        #expect(response.content[1].type == "fallback")
        let reencoded = try ClaudeJSONValue(encoding: response.content)
        #expect(reencoded == raw["content"])
    }

    @Test("thinking, server_tool_use and web_fetch_tool_result blocks round-trip unchanged")
    func serverBlocksRoundTrip() throws {
        let raw = try ClaudeJSONValue.parse(Data(ClaudeFixtures.toolUseSuccess.utf8))
        let response = try JSONDecoder().decode(ClaudeMessagesResponse.self, from: Data(ClaudeFixtures.toolUseSuccess.utf8))

        #expect(try ClaudeJSONValue(encoding: response.content) == raw["content"])
        #expect(response.content.map(\.type) == ["server_tool_use", "web_fetch_tool_result", "tool_use"])
        #expect(response.content.compactMap(\.serverToolError).isEmpty, "a successful fetch is not an error")
        #expect(response.usage?.inputTokens == 5120)
    }

    @Test("a server tool result whose content is an error object is detected by JSON type")
    func serverToolErrorDetection() throws {
        let response = try JSONDecoder().decode(ClaudeMessagesResponse.self, from: Data(ClaudeFixtures.webFetchError.utf8))

        #expect(response.content.compactMap(\.serverToolError) == [ClaudeServerToolError(tool: "web_fetch", code: "url_not_accessible")])
    }

    @Test("a web_search error object is detected too, while a result list is not an error")
    func webSearchErrorDetection() throws {
        let error: ClaudeJSONValue = [
            "type": "web_search_tool_result", "tool_use_id": "srvtoolu_1",
            "content": ["type": "web_search_tool_result_error", "error_code": "max_uses_exceeded"],
        ]
        let list: ClaudeJSONValue = [
            "type": "web_search_tool_result", "tool_use_id": "srvtoolu_2",
            "content": [["type": "web_search_result", "url": "https://www.ikea.com/pt/en/p/x/", "title": "X"]],
        ]

        let errorBlock = try error.decoded(as: ClaudeContentBlock.self)
        let listBlock = try list.decoded(as: ClaudeContentBlock.self)

        #expect(errorBlock.serverToolError == ClaudeServerToolError(tool: "web_search", code: "max_uses_exceeded"))
        #expect(listBlock.serverToolError == nil)
    }

    @Test("client blocks encode to the API shape")
    func clientBlocksEncode() throws {
        let blocks: [ClaudeContentBlock] = [
            .text("Hi"),
            .toolResult(toolUseID: "toolu_1", content: "2 violations", isError: true),
        ]

        let value = try ClaudeJSONValue(encoding: blocks)

        let expected: ClaudeJSONValue = [
            ["type": "text", "text": "Hi"],
            ["type": "tool_result", "tool_use_id": "toolu_1", "content": "2 violations", "is_error": true],
        ]
        #expect(value == expected)
    }

    @Test("unknown stop reasons are kept")
    func unknownStopReason() {
        #expect(ClaudeStopReason(rawValue: "model_context_window_exceeded") == .other("model_context_window_exceeded"))
        #expect(ClaudeStopReason(rawValue: "pause_turn") == .pauseTurn)
        #expect(ClaudeStopReason(rawValue: "schema_enforcement_failed") == .schemaEnforcementFailed)
        #expect(ClaudeStopReason.schemaEnforcementFailed.rawValue == "schema_enforcement_failed")
        #expect(ClaudeStopReason.refusal.rawValue == "refusal")
    }
}
