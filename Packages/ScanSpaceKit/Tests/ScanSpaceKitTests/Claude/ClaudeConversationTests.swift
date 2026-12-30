import Foundation
import Testing
@testable import ScanSpaceKit

/// What a conversation keeps from one request to the next, and which answers may be used:
/// `schema_enforcement_failed`, tool calls by stop reason, the model and the container.
@Suite("ClaudeClient conversation")
struct ClaudeConversationTests {
    typealias Product = ClaudeTestSupport.StrictProduct

    static let toolName = "record_ikea_product"

    /// `body` with another stop reason, everything else unchanged.
    static func fixture(_ body: String, stopReason: String) -> String {
        ["tool_use", "end_turn"].reduce(body) { text, reason in
            text.replacingOccurrences(of: "\"stop_reason\": \"\(reason)\"", with: "\"stop_reason\": \"\(stopReason)\"")
        }
    }

    /// `body` with a code execution container.
    static func fixture(_ body: String, containerID: String) -> String {
        body.replacingOccurrences(
            of: "\"stop_reason\":",
            with: "\"container\": {\"id\": \"\(containerID)\", \"expires_at\": \"2027-01-21T00:00:00Z\"}, \"stop_reason\":"
        )
    }

    static let schemaFailure = fixture(ClaudeFixtures.toolUseSuccess, stopReason: "schema_enforcement_failed")

    private func requireProduct(_ harness: ClaudeTestSupport.Harness) async throws -> ClaudeToolCall<Product> {
        try await harness.client.requireToolInput(
            Product.self, toolName: Self.toolName, request: ClaudeTestSupport.toolRequest()
        )
    }

    private func bodies(_ harness: ClaudeTestSupport.Harness) -> [Data] {
        harness.transport.requests.map { $0.httpBody ?? Data() }
    }

    // MARK: schema_enforcement_failed

    @Test("schema_enforcement_failed: the answer is dropped and the identical request is sent once more")
    func schemaFailureResends() async throws {
        let harness = ClaudeTestSupport.harness([.ok(Self.schemaFailure), .ok(ClaudeFixtures.thinkingThenToolUse)])

        let call = try await requireProduct(harness)

        #expect(call.input.name == "BILLY Bookcase, white", "the input comes from the second answer")
        #expect(call.turn.messages.count == 2, "nothing of the failed answer is in the history")
        let sent = bodies(harness)
        try #require(sent.count == 2)
        #expect(sent[0] == sent[1])
    }

    @Test("schema_enforcement_failed twice throws, and the complete-looking tool call is never used")
    func schemaFailureTwice() async {
        let harness = ClaudeTestSupport.harness([
            .ok(Self.schemaFailure), .ok(Self.schemaFailure), .ok(ClaudeFixtures.toolUseSuccess),
        ])

        await #expect(throws: ClaudeError.schemaEnforcementFailed) { try await requireProduct(harness) }

        #expect(harness.transport.requestCount == 1 + ClaudeAPI.maxSchemaResends)
    }

    @Test("an empty schema_enforcement_failed answer is resent too, without a reminder")
    func emptySchemaFailure() async throws {
        let empty = Self.fixture(
            #"{"id": "msg_empty", "type": "message", "role": "assistant", "content": [], "stop_reason": "end_turn"}"#,
            stopReason: "schema_enforcement_failed"
        )
        let harness = ClaudeTestSupport.harness([.ok(empty), .ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await requireProduct(harness)

        let sent = bodies(harness)
        try #require(sent.count == 2)
        #expect(sent[0] == sent[1])
    }

    @Test("the resend is counted per turn: a pause_turn resume does not allow another one")
    func schemaResendIsPerTurn() async {
        let harness = ClaudeTestSupport.harness([
            .ok(Self.schemaFailure), .ok(ClaudeFixtures.pauseTurn), .ok(Self.schemaFailure),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        await #expect(throws: ClaudeError.schemaEnforcementFailed) { try await requireProduct(harness) }

        #expect(harness.transport.requestCount == 3)
    }

    // MARK: Tool calls by stop reason

    @Test(
        "an unknown stop reason is an error, whatever the content holds",
        arguments: ["model_context_window_exceeded", "something_new"]
    )
    func unknownStopReasonFails(stopReason: String) async {
        let bodies = [ClaudeFixtures.toolUseSuccess, ClaudeFixtures.endTurnWithoutTool]
        for body in bodies {
            let harness = ClaudeTestSupport.harness([.ok(Self.fixture(body, stopReason: stopReason))])

            let error = await #expect(throws: ClaudeError.self) {
                try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
            }

            #expect(error?.claudeTestIsInvalidResponse == true)
            #expect(harness.transport.requestCount == 1)
        }
    }

    @Test("a tool call in a turn that did not stop for tool use is not used, and that history is not continued")
    func toolCallNeedsToolUseStop() async {
        let harness = ClaudeTestSupport.harness([
            .ok(Self.fixture(ClaudeFixtures.toolUseSuccess, stopReason: "end_turn")), .ok(ClaudeFixtures.toolUseSuccess),
        ])

        await #expect(throws: ClaudeError.missingToolUse) { try await requireProduct(harness) }

        #expect(harness.transport.requestCount == 1, "a tool_use without a tool_result would be a 400")
    }

    @Test("a call of another tool is answered with a tool_result, never with text alone")
    func otherToolIsAnswered() async throws {
        let other = ClaudeFixtures.toolUse(input: ClaudeFixtures.kivikInput, toolName: "something_else")
        let harness = ClaudeTestSupport.harness([.ok(other), .ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await requireProduct(harness)

        let messages = try #require(try harness.transport.body(at: 1)["messages"]?.arrayValue)
        let blocks = try #require(messages.last?["content"]?.arrayValue)
        #expect(blocks.count == 1)
        #expect(blocks.first?["type"] == .string("tool_result"))
        #expect(blocks.first?["tool_use_id"] == .string("toolu_01Record"))
        #expect(blocks.first?["is_error"] == .bool(true))
        #expect(blocks.first?["content"]?.stringValue?.contains(Self.toolName) == true)
    }

    // MARK: Server tool errors

    @Test("a web_fetch error the model recovered from gets the reminder, not serverToolFailed")
    func recoveredServerToolError() async throws {
        let recovered = #"""
        {
          "id": "msg_recovered", "type": "message", "role": "assistant", "model": "claude-sonnet-5-6",
          "content": [
            {"type": "web_fetch_tool_result", "tool_use_id": "srvtoolu_1",
             "content": {"type": "web_fetch_tool_error", "error_code": "too_many_requests"}},
            {"type": "web_fetch_tool_result", "tool_use_id": "srvtoolu_2",
             "content": {"type": "web_fetch_result", "url": "https://www.ikea.com/pt/en/p/x/"}},
            {"type": "text", "text": "The sofa is 228 cm wide."}
          ],
          "stop_reason": "end_turn"
        }
        """#
        let harness = ClaudeTestSupport.harness([.ok(recovered), .ok(ClaudeFixtures.toolUseSuccess)])

        let call = try await requireProduct(harness)

        #expect(call.input.widthCm == 228)
        #expect(call.serverToolErrors == [ClaudeServerToolError(tool: "web_fetch", code: "too_many_requests")])
        #expect(harness.transport.requestCount == 2)
    }

    // MARK: Model and container

    @Test("a model changed in Settings during a conversation applies to the next conversation only")
    func modelIsPinned() async throws {
        let harness = ClaudeTestSupport.harness([
            .ok(ClaudeFixtures.endTurnWithoutTool), .ok(ClaudeFixtures.toolUseSuccess), .ok(ClaudeFixtures.toolUseSuccess),
        ])
        let first = ClaudeTestSupport.toolRequest()

        let turn = try await harness.client.createMessage(first)
        harness.settings.save(AppSettings(claudeModel: "claude-op"))
        _ = try await harness.client.createMessage(first.continued(after: turn, with: .user("Go on")))
        _ = try await harness.client.createMessage(first)

        #expect(try harness.transport.body(at: 1)["model"] == .string(AppSettings.defaultClaudeModel))
        #expect(try harness.transport.body(at: 1)["fallbacks"] == .string("default"))
        #expect(try harness.transport.body(at: 2)["model"] == .string("claude-op"))
    }

    @Test("the last container id goes with every later request, also after a response without one")
    func containerIsResent() async throws {
        let harness = ClaudeTestSupport.harness([
            .ok(Self.fixture(ClaudeFixtures.pauseTurn, containerID: "container_01")),
            .ok(ClaudeFixtures.pauseTurn),
            .ok(ClaudeFixtures.endTurnWithoutTool),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await requireProduct(harness)

        try #require(harness.transport.requestCount == 4)
        #expect(try harness.transport.body(at: 0)["container"] == nil)
        for index in 1...3 {
            #expect(try harness.transport.body(at: index)["container"] == .string("container_01"))
        }
    }

    // MARK: Limits

    @Test("the time limits leave room for a long non-streaming turn")
    func timeLimits() {
        #expect(ClaudeAPI.requestTimeout == 600)
        #expect(ClaudeAPI.resourceTimeout > ClaudeAPI.requestTimeout)
    }
}
